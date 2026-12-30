#!/usr/bin/env bash
# pre-tool-use-red-autonomy.sh — block RED-band actions without an explicit
# human approval token in the current session transcript.
#
# Codex Desktop variant. Keep native per-part provenance checks when updating this hook.
# RED actions: git push, force push, branch deletion, TODO.md writes, etc.
# Approval phrases (case-insensitive, word-bounded): "approve push",
# "approve release", "release approved", "you may push", "proceed with push".
# Claim each transcript push once, before execution. A new direct grant is needed
# after an attempt. Unrelated follow-ups do not revoke an outstanding push.
# In addition to native Codex response items, the transcript scan recognizes legacy {"role":"user",...},
# current {"type":"user","message":{"role":"user",...}}, and mid-turn queued
# commands {"type":"attachment","attachment":{"type":"queued_command",...}} --
# the last covers approval phrases typed while Claude is still working.
# Exit codes: 0 = allow, 2 = block (stderr shown to model as reason).
set -euo pipefail
if [[ "${CLAUDE_HOOKS_BYPASS:-0}" == "1" ]]; then exit 0; fi

LOG="$HOME/.claude/hooks/hook-audit.log"; mkdir -p "$(dirname "$LOG")"
log() { echo "$(date -u +%FT%TZ) red-autonomy exit=$1 reason=$2" >> "$LOG"; }

# Portable SHA256 shim — capability resolved once at script load, not per call.
if command -v sha256sum &>/dev/null; then
  _sha256() { sha256sum | cut -d' ' -f1; }
else
  _sha256() { shasum -a 256 | cut -d' ' -f1; }
fi

INPUT="$(cat)"
CMD="$(jq -r '.tool_input.command // empty' <<<"$INPUT")"
TRANSCRIPT="$(jq -r '.transcript_path // empty' <<<"$INPUT")"
# Sanitize SESSION_ID immediately at intake — it is used in a file path below.
# Characters outside [a-zA-Z0-9_-] are stripped; result capped at 128 chars.
SESSION_ID="$(jq -r '.session_id // empty' <<<"$INPUT" | tr -cd 'a-zA-Z0-9_-' | cut -c1-128)"
# Fallback: transcript_path removed from Claude Code hook payload in newer versions.
# If absent, locate the transcript by session_id under ~/.claude/projects/.
if [[ ! -f "$TRANSCRIPT" && -n "$SESSION_ID" ]]; then
  # SESSION_ID is sanitized before either session-specific lookup.
  TRANSCRIPT="$(find "$HOME/.claude/projects/" -maxdepth 3 -name "${SESSION_ID}.jsonl" 2>/dev/null | head -1 || true)"
  if [[ ! -f "$TRANSCRIPT" ]]; then
    TRANSCRIPT="$(find "$HOME/.codex/sessions/" -maxdepth 4 -name "*-${SESSION_ID}.jsonl" 2>/dev/null | head -1 || true)"
  fi
fi

PATTERNS_FILE="${CLAUDE_HOOKS_PATTERNS_FILE_OVERRIDE:-$HOME/.config/claude-hooks/red-autonomy-patterns.txt}"

# Check if command matches any RED pattern.
is_red_action() {
  local cmd="$1"
  [[ -s "$PATTERNS_FILE" ]] || return 1
  local TMP_PAT rc=0
  TMP_PAT="$(mktemp)"
  grep -v '^\s*#' "$PATTERNS_FILE" | grep -v '^\s*$' > "$TMP_PAT" || true
  if [[ ! -s "$TMP_PAT" ]]; then
    rm -f "$TMP_PAT"
    return 1
  fi
  grep -qE -f "$TMP_PAT" <<<"$cmd" 2>/dev/null || rc=$?
  rm -f "$TMP_PAT"
  # rc=2 means grep encountered an error (e.g., malformed pattern in file).
  # Fail closed: treat as a RED action so the approval gate fires rather than
  # silently allowing an unblocked push due to a broken patterns file.
  [[ $rc -eq 2 ]] && return 0
  return $rc
}

is_red_action "$CMD" || { log 0 not-red; exit 0; }

# A one-use authorization needs a stable session identity.
if [[ -z "$SESSION_ID" ]]; then
  echo "BLOCKED: no session_id for RED action." >&2
  log 2 no-session-id
  exit 2
fi

# It's a RED action — check for approval token in transcript.
# SESSION_ENV_DIR: approval files (push-approval) live here — classifier-sensitive path.
# CONSUMED_DIR: consumed-token records live here — writable by the hook without classifier.
SESSION_ENV_DIR="$HOME/.claude/session-env"
CONSUMED_DIR="$HOME/.claude/consumed"
mkdir -p "$SESSION_ENV_DIR" "$CONSUMED_DIR"
CONSUMED_FILE="$CONSUMED_DIR/${SESSION_ID}.consumed-approvals.txt"

extract_approval_token() {
  # Method 1: explicit approval file written by Claude via Write tool.
  # Format: single line containing the token category (push|release).
  # This avoids the transcript-timing race condition entirely.
  local APPROVAL_FILE="$SESSION_ENV_DIR/${SESSION_ID}.push-approval"
  if [[ -f "$APPROVAL_FILE" ]]; then
    local token_text; token_text="$(tr -cd '[:lower:]' < "$APPROVAL_FILE" | head -c 10)"
    case "$token_text" in push|release) echo "$token_text"; return 0 ;; esac
  fi

  # Method 2: evaluate direct grants, withdrawals and attempts in transcript order.
  [[ -f "$TRANSCRIPT" ]] || return 0
  python3 - "$TRANSCRIPT" "$CONSUMED_DIR" 3<<<"$INPUT" <<'EOF'
import hashlib
import json
import os
import re
import subprocess
import sys
from pathlib import Path

with os.fdopen(3, encoding="utf-8") as stream:
    event = json.load(stream)


APPROVAL_PHRASES = [
    r'\bapprove\s+push\b',
    r'\bapprove\s+release\b',
    r'\brelease\s+approved\b',
    r'\byou\s+may\s+push\b',
    r'\bproceed\s+with\s+push\b',
]

def extract_text(content):
    if isinstance(content, list):
        return " ".join(p.get("text", "") for p in content
                        if isinstance(p, dict) and isinstance(p.get("text", ""), str))
    return content if isinstance(content, str) else ""

def approval_text(content):
    text = extract_text(content)
    # Harness wrappers are not direct approvals, even if a legacy record
    # claims role:user or a wrapper was accidentally labeled user text.
    if re.search(r"<(?:environment_context|codex_delegation)(?:\s|>)", text, re.I):
        return "[non-human wrapper]"
    tag = "send_user_message_question_reply"
    if not text.lstrip().startswith("<" + tag + ">"):
        return text
    match = re.fullmatch(r"\s*<" + tag + r">\s*(.*?)\s*</" + tag + r">\s*", text, re.S)
    if match:
        try:
            replies = json.loads(match.group(1))
            if isinstance(replies, list) and replies and all(
                isinstance(item, dict) and isinstance(item.get("answer"), str)
                for item in replies
            ):
                answer_text = " ".join(item["answer"] for item in replies)
                return answer_text if answer_text.strip() else "[empty user reply]"
        except (ValueError, TypeError):
            pass
    return "[invalid user reply]"

def codex_approval_text(msg, obj):
    """Return direct user text, None for known machine-only records, or a denial marker."""
    content = msg.get("content")
    metadata = msg.get("internal_chat_message_metadata_passthrough")
    if not isinstance(metadata, dict) or not isinstance(content, list):
        return "[unclassified Codex user record]"
    kinds = metadata.get("content_item_kinds")
    items = metadata.get("content_item_metadata")
    if not isinstance(kinds, list) or not isinstance(items, list) or not content \
            or len(content) != len(kinds) or len(content) != len(items):
        return "[unclassified Codex user record]"

    direct = []
    for part, kind, item in zip(content, kinds, items):
        provenance = item.get("provenance") if isinstance(item, dict) else None
        source = provenance.get("type") if isinstance(provenance, dict) else None
        if source == "user" and kind == "user.text" and isinstance(part, dict) \
                and part.get("type") == "input_text" and isinstance(part.get("text"), str):
            direct.append(part)
        elif source in ("harness", "assistant", "agent", "tool", "developer", "system"):
            continue
        else:
            # Unknown provenance may be a newer human instruction. It must
            # neither supply approval nor leave an older one active.
            return "[unclassified Codex user record]"
    if direct:
        if explicitly_nonhuman(obj) or explicitly_nonhuman(msg):
            return "[contradictory Codex user provenance]"
        return approval_text(direct) or "[empty direct user message]"
    if explicitly_human(obj) or explicitly_human(msg):
        return "[contradictory Codex user provenance]"
    return None

def explicitly_nonhuman(record):
    origin = record.get("origin")
    return (record.get("isMeta") is True or record.get("isSidechain") is True
            or record.get("promptSource") == "system"
            or (origin is not None and (not isinstance(origin, dict) or origin.get("kind") != "human")))

def explicitly_human(record):
    origin = record.get("origin")
    return isinstance(origin, dict) and origin.get("kind") == "human"

def legacy_approval_text(content, *records):
    human = any(explicitly_human(record) for record in records)
    nonhuman = any(explicitly_nonhuman(record) for record in records)
    if nonhuman and not human:
        return None
    if not human or nonhuman:
        return "[unclassified or contradictory user record]"
    return approval_text(content) or "[empty direct user message]"

# A transcript can include our own pending call. Tool text is never authority.
# A previous attempt counts even if no result was recorded (including on upgrade).
def prior_push(record):
    if record.get("type") != "response_item":
        return False
    item = record.get("payload")
    if not isinstance(item, dict) or item.get("type") not in ("function_call", "custom_tool_call"):
        return False
    name = item.get("name")
    if name not in ("exec_command", "functions.exec_command", "shell", "shell_command",
                    "Bash", "exec", "functions.exec"):
        return False
    if event.get("tool_use_id") and item.get("call_id") == event["tool_use_id"]:
        return False
    raw = item.get("arguments", item.get("input"))
    # Codex Desktop can wrap exec_command in a JS tool call. Inspect only
    # executable inputs, never evaluate the wrapper or trust its text.
    if name in ("exec", "functions.exec") and isinstance(raw, str) and not raw.lstrip().startswith("{"):
        return bool(re.search(
            r"""\bexec_command\s*\(\s*\{[^}]*?["']?\bcmd\b["']?\s*:\s*[\x22\x27\x60]"""
            r"[ \t]*(?:\S+/)?git\b[^;\n]*\bpush\b", raw))
    try:
        args = json.loads(raw) if isinstance(raw, str) else raw
        command = args.get("cmd", args.get("command"))
        if isinstance(command, list):
            command = "\n".join(command)
        if isinstance(command, str):
            return bool(re.search(r"(?:^|[;&|\n])[ \t]*(?:\S+/)?git[ \t]+"
                                  r"(?:-{1,2}\S+[ \t]+(?:\S+[ \t]+)?)*push(?:\s|$)", command))
    except (AttributeError, ValueError, TypeError):
        pass
    return True


# Match the complete human instruction. An unmatched discussion of authority
# cannot modify an existing grant into a different one.
scope_pattern = re.compile(
    r"(?i:approve[ \t]+push[ \t]+for)[ \t]+([A-Za-z0-9][A-Za-z0-9._/-]*)"
    r"[ \t]+(?i:at)[ \t]+([0-9a-fA-F]{7,40})[.!]?")
affirmative = r"^\s*(?:(?:yes|ok(?:ay)?|sure|thanks|thank you)[,!.:\s]+)*(?:please\s+)?(?:i\s+(?:explicitly\s+)?(?:do\s+)?)?"
command_tail = r"\s*(?:(?:to\s+([a-z0-9][a-z0-9._/-]*)|the\s+([a-z0-9][a-z0-9._/-]*)\s+branch)\s*)?(?:[,;]\s*(?:approve\s+(?:push|pr|merge|release)|continue)\s*)*[.!]?\s*"


def grant_for(text):
    scoped = scope_pattern.fullmatch(text.strip())
    if scoped:
        return ("push", *scoped.groups())
    for phrase in APPROVAL_PHRASES:
        match = re.fullmatch(affirmative + phrase + command_tail, text, re.I)
        if match:
            return ("push" if "push" in phrase else "release", match[1] or match[2], None)
    return None


def cancels(text):
    # Ordinary work, progress questions and frustration about repeated approval
    # prompts are neutral. A hold, condition or scope change needs a fresh grant.
    return re.search(
        r"\b(?:stop|hold|pause|wait|cancel|withdraw|revoke|rescind|suspend|halt|delay|abort|"
        r"no|not|never|cannot|don['’]t|can['’]t|won['’]t|mustn['’]t|instead|only|except|"
        r"if|unless|until|once|after|before|pending|provided|subject\s+to|as\s+long\s+as|"
        r"push|pushing|publish|publishing|release|merge|force|refspec|branch|remote|"
        r"approve|authorization|permission|relay|relaying|disallow|defer|deny|block|"
        r"restriction|conditions?|retract|disapprove|wrong|scope|destination|refuse|reject|"
        r"refused|denied|decline|revert|undo|change\s+(?:the\s+)?(?:target|repo|commit))\b|"
        r"\bwhen\s+(?:ready|green|approved|done)\b|^\s*\[", text, re.I) is not None


transcript_path = sys.argv[1]
grant = None
relayed = False
with open(transcript_path, encoding='utf-8', errors='replace') as f:
    for number, line in enumerate(f):
        if not line.strip():
            continue
        try:
            obj = json.loads(line)
        except json.JSONDecodeError:
            grant = None
            continue
        if not isinstance(obj, dict) or (grant and prior_push(obj)):
            grant = None
            continue
        t = None
        # Support both transcript formats:
        # Legacy: {"role":"user","content":...}
        # Current: {"type":"user","message":{"role":"user","content":...}}
        if obj.get("role") == "user":
            t = legacy_approval_text(obj.get("content", ""), obj)
        elif obj.get("type") == "user":
            msg = obj.get("message", {})
            if isinstance(msg, dict) and msg.get("role") == "user":
                t = legacy_approval_text(msg.get("content", ""), obj, msg)
        elif obj.get("type") == "response_item":
            # Codex also records injected context with role:user. Only
            # native per-part user provenance is evidence of direct approval.
            msg = obj.get("payload", {})
            if isinstance(msg, dict) and msg.get("type") == "message" and msg.get("role") == "user":
                t = codex_approval_text(msg, obj)
        elif obj.get("type") == "attachment":
            # Messages the user sends while Claude is mid-turn are queued and
            # surfaced as {"type":"attachment","attachment":{"type":"queued_command",
            # "prompt":"...","origin":{"kind":"human"}}} -- a THIRD transcript shape
            # neither branch above recognizes. Without this, an approval phrase typed
            # mid-turn is silently invisible to this scan (confirmed via a real
            # session transcript where "approve push" sent mid-turn never satisfied
            # this check, but the identical phrase sent as a fresh standalone message
            # did). Require origin.kind == "human" so only user-authored queued
            # commands count, not any other attachment type this shape might gain.
            att = obj.get("attachment", {})
            if isinstance(att, dict) and att.get("type") == "queued_command":
                origin = att.get("origin", {})
                if isinstance(origin, dict) and origin.get("kind") == "human":
                    t = approval_text(att.get("prompt", ""))
                    t = t or "[empty direct user message]"
        if t is None:
            continue
        direct = grant_for(t)
        if direct:
            # Native message IDs survive transcript rewriting. Legacy fixtures
            # without IDs use a position and content fingerprint.
            msg = obj.get("payload") or obj.get("message") or {}
            key = msg.get("id") if isinstance(msg, dict) else None
            if not isinstance(key, str) or not key:
                key = obj.get("timestamp") or [number, t]
            grant = None if relayed else (direct, key)
        elif not t.strip() or cancels(t) or (grant and grant[0][0] == "release"):
            grant = None
        relayed = bool(re.search(r"\b(?:relay(?:ing)?|forwarding|(?:they|he|she|matt|user|reviewer)\s+said)\b", t, re.I))


def absolute_directory(path):
    if not isinstance(path, str) or not os.path.isabs(path) or not os.path.isdir(path):
        raise ValueError("missing execution directory")
    return os.path.realpath(path)


def checkout_matches(branch, revision):
    """Codex PreToolUse.cwd is the resolved tool cwd. The hook starts in the workspace."""
    cwd = absolute_directory(event.get("cwd"))
    workspace = os.getcwd()
    if "workspace_cwd" in event and absolute_directory(event["workspace_cwd"]) != workspace:
        return False
    if event.get("tool_target_is_remote", False) is not False or event.get("review_only", False) is not False:
        return False
    if event.get("tool_name", "Bash") != "Bash" or event.get("hook_event_name", "PreToolUse") != "PreToolUse":
        return False
    tool = event["tool_input"]
    for name in ("cwd", "workdir"):
        if name in tool and absolute_directory(tool[name]) != cwd:
            return False
    env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}

    def git(directory, *args):
        return subprocess.check_output(
            ["git", *args], cwd=directory, env=env, stdin=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL, timeout=3,
        ).decode().rstrip("\n")

    target = git(cwd, "rev-parse", "--show-toplevel")
    if cwd != workspace:
        family = git(cwd, "rev-parse", "--path-format=absolute", "--git-common-dir")
        try:
            anchor = git(workspace, "rev-parse", "--path-format=absolute", "--git-common-dir")
        except subprocess.CalledProcessError:
            if os.path.commonpath([workspace, target]) != workspace:
                return False
        else:
            if os.path.realpath(anchor) != os.path.realpath(family):
                return False
        if "worktree " + target not in git(cwd, "worktree", "list", "--porcelain", "-z").split("\0"):
            return False
    if git(cwd, "symbolic-ref", "--quiet", "HEAD") != "refs/heads/" + branch:
        return False
    head = git(cwd, "rev-parse", "--verify", "HEAD^{commit}")
    return (re.fullmatch(r"[a-f0-9]{40}", head) is not None and
            (not revision or git(cwd, "rev-parse", "--disambiguate=" + revision.lower()) == head))


def matches_push(branch, revision):
    cmd = event["tool_input"]["command"]
    # A bare grant covers an ordinary update of the checked-out branch on
    # origin. Keep branch + revision requests on the explicit HEAD refspec.
    match = re.fullmatch(
        r"git[ \t]+push[ \t]+(?:(?:-u|--set-upstream)[ \t]+)?origin[ \t]+"
        r"(HEAD:refs/heads/)?([A-Za-z0-9][A-Za-z0-9._/-]*)", cmd)
    if not match or (revision and not match[1]) or (branch and match[2] != branch):
        return False
    return checkout_matches(match[2], revision)


def claim_once(key):
    # Atomic creation makes a second hook racing the first one fail closed.
    identity = json.dumps([event["session_id"], key], separators=(",", ":")).encode()
    receipt = Path(sys.argv[2]) / ("codex-push-" + hashlib.sha256(identity).hexdigest())
    try:
        fd = os.open(receipt, os.O_EXCL | os.O_CREAT | os.O_WRONLY, 0o600)
    except OSError:
        return False
    os.close(fd)
    return True


if grant:
    (category, branch, revision), key = grant
    if category == "release":
        # This Codex rule set contains no release command. A release-only grant
        # can never stand in for a push or an unrelated RED action.
        sys.exit(0)
    else:
        try:
            if matches_push(branch, revision) and claim_once(key):
                print("push:tr")
        except (KeyError, OSError, TypeError, ValueError, subprocess.SubprocessError):
            pass
EOF
}

TOKEN_CATEGORY_RAW="$(extract_approval_token)"
# Constrain to known literals only. ":tr" suffix marks transcript-sourced tokens;
# bare "push"/"release" are from the file-based approval mechanism.
TOKEN_SOURCE="file"
case "$TOKEN_CATEGORY_RAW" in
  push)             TOKEN_CATEGORY="push" ;;
  release)          TOKEN_CATEGORY="release" ;;
  push:tr)          TOKEN_CATEGORY="push";    TOKEN_SOURCE="transcript" ;;
  release:tr)       TOKEN_CATEGORY="release"; TOKEN_SOURCE="transcript" ;;
  *)                TOKEN_CATEGORY="" ;;
esac

if [[ -z "$TOKEN_CATEGORY" ]]; then
  {
    echo "BLOCKED: RED action without explicit approval in current session."
    # Collapse newlines in CMD to prevent injection of fake BLOCKED lines into
    # the model-visible stderr output.
    echo "  command: $(printf '%s' "$CMD" | tr '\n' ' ')"
    echo "  Use a direct approval. For a scoped push, use 'approve push for BRANCH at COMMIT' with the current branch and 7+ hex digits."
  } >&2
  log 2 no-approval
  exit 2
fi

# File-based tokens are single-use: check and update consumed hash.
# The transcript scanner already reserved push approval before returning it.
if [[ "$TOKEN_SOURCE" == "file" ]]; then
  # NOTE: check-then-append is not atomic. Claude Code serializes pre-tool-use
  # hooks within a session, making concurrent races impossible in practice.
  TOKEN_HASH="$(printf '%s:%s' "$SESSION_ID" "$TOKEN_CATEGORY" | _sha256)"
  if [[ -f "$CONSUMED_FILE" ]] && grep -qF "$TOKEN_HASH" "$CONSUMED_FILE" 2>/dev/null; then
    {
      echo "BLOCKED: RED action approval token already consumed in this session."
      echo "  command: $(printf '%s' "$CMD" | tr '\n' ' ')"
      echo "  The '$TOKEN_CATEGORY' token was already used. Request a new approval."
    } >&2
    log 2 token-consumed
    exit 2
  fi
  echo "$TOKEN_HASH" >> "$CONSUMED_FILE"
  # Remove file-based approval token (it is single-use by design).
  rm -f "$SESSION_ENV_DIR/${SESSION_ID}.push-approval" 2>/dev/null || true
fi

log 0 "approved-${TOKEN_CATEGORY}(${TOKEN_SOURCE})"
exit 0
