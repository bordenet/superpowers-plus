#!/usr/bin/env bash
# pre-tool-use-red-autonomy.sh — block RED-band actions without an explicit
# human approval token in the current session transcript.
#
# Codex Desktop variant. Keep native per-part provenance checks when updating this hook.
# RED actions: git push, force push, branch deletion, TODO.md writes, etc.
# Approval phrases (case-insensitive, word-bounded): "approve push",
# "approve release", "release approved", "you may push", "proceed with push".
# File-based tokens are single-use; transcript-based tokens are reusable (phrase
# persists in transcript). Consumed hashes stored in ~/.claude/consumed/.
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

# Fail open when session_id is absent — a shared fallback file would permanently
# block all session-less pushes after the first consumed token. An adversarial
# session_id consisting entirely of special characters also sanitizes to empty
# and hits this path; that is acceptable given this hook's threat model (Claude
# autonomy, not external actors controlling hook input).
if [[ -z "$SESSION_ID" ]]; then
  echo "WARNING: no session_id in hook input — RED action allowed without approval check." >&2
  log 0 "no-session-id-fail-open"
  exit 0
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

  # Method 2: scan transcript for approval phrase in last user message.
  [[ -f "$TRANSCRIPT" ]] || return 0
  python3 - "$TRANSCRIPT" 3<<<"$INPUT" <<'EOF'
import sys, json, re
import os
import subprocess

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

transcript_path = sys.argv[1]
last_user_text = ""
with open(transcript_path, encoding='utf-8', errors='replace') as f:
    for line in f:
        line = line.strip()
        if not line:
            continue
        try:
            obj = json.loads(line)
        except json.JSONDecodeError:
            continue
        # Support both transcript formats:
        # Legacy: {"role":"user","content":...}
        # Current: {"type":"user","message":{"role":"user","content":...}}
        if obj.get("role") == "user":
            t = legacy_approval_text(obj.get("content", ""), obj)
            if t is not None:
                last_user_text = t
        elif obj.get("type") == "user":
            msg = obj.get("message", {})
            if isinstance(msg, dict) and msg.get("role") == "user":
                t = legacy_approval_text(msg.get("content", ""), obj, msg)
                if t is not None:
                    last_user_text = t
        elif obj.get("type") == "response_item":
            # Codex also records injected context with role:user. Only
            # native per-part user provenance is evidence of direct approval.
            msg = obj.get("payload", {})
            if isinstance(msg, dict) and msg.get("type") == "message" and msg.get("role") == "user":
                t = codex_approval_text(msg, obj)
                if t is not None:
                    last_user_text = t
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
                    last_user_text = t or "[empty direct user message]"

if not last_user_text:
    sys.exit(0)


def exact_push_request(text):
    """Bind a branch-and-commit approval to one ordinary HEAD update on origin."""
    scope = re.fullmatch(
        r"(?i:approve[ \t]+push[ \t]+for)[ \t]+([A-Za-z0-9][A-Za-z0-9._/-]*)"
        r"[ \t]+(?i:at)[ \t]+([0-9a-fA-F]{7,40})[.!]?", text.strip())
    if not scope:
        return False
    branch, revision = scope.groups()
    with os.fdopen(3, encoding="utf-8") as stream:
        event = json.load(stream)
    cmd = event.get("tool_input", {}).get("command", "")
    # No shell expressions, alternate remotes, implicit refspecs or force/delete options.
    if not isinstance(cmd, str) or not re.fullmatch(
            r"git[ \t]+push[ \t]+(?:(?:-u|--set-upstream)[ \t]+)?origin[ \t]+"
            r"HEAD:refs/heads/" + re.escape(branch), cmd):
        return False
    cwd = event.get("cwd")
    if (not isinstance(cwd, str) or not os.path.isabs(cwd)
            or os.path.realpath(cwd) != os.path.realpath(os.getcwd())):
        return False
    # Read the actual checkout even when invoked under another repository's Git hooks.
    env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}

    def query(*args):
        return subprocess.check_output(
            ["git", *args], cwd=cwd, env=env, stdin=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL, text=True, timeout=3,
        ).strip()

    try:
        if query("symbolic-ref", "--quiet", "HEAD") != "refs/heads/" + branch:
            return False
        head = query("rev-parse", "--verify", "HEAD^{commit}")
        return (re.fullmatch(r"[a-f0-9]{40}", head) is not None
                and query("rev-parse", "--disambiguate=" + revision.lower()) == head)
    except (OSError, ValueError, subprocess.SubprocessError):
        return False


if exact_push_request(last_user_text):
    print("push:tr")
    sys.exit(0)

# Treat quotation, blockquotes and code as discussion, not authority. A
# direct, affirmative clause must contain one existing approval phrase.
text_lower = last_user_text.lower()
if re.search(r"```[\s\S]*?```|`[^`]*`|\"[^\"]*\"|“[^”]*”|‘[^’]*’|(?<!\w)'[^'\n]*'(?!\w)|(?m:^\s*>[^\n]*)", text_lower) \
        or re.search(r'["“”`]', text_lower):
    sys.exit(0)
if re.search(r"\b(?:if|unless|until|once|when|after|before|pending|provided|subject\s+to|as\s+long\s+as)\b", text_lower):
    sys.exit(0)
if re.search(r"\b(?:revoke|withdraw|cancel|rescind)\b[^.!?;\n]{0,80}\b(?:approval|authorization|permission)\b", text_lower) \
        or re.search(r"\b(?:revoke|withdraw|cancel|rescind)\s+(?:that|it)\b", text_lower) \
        or re.search(r"\b(?:do\s+not|don't|never|must\s+not|may\s+not|cannot|can\s+not|can't|not)\s+(?:approve\s+)?(?:push|release)\b", text_lower) \
        or re.search(r"\b(?:stop|hold|pause)\s+(?:the\s+)?(?:push|release)\b", text_lower):
    sys.exit(0)
affirmative = r"^\s*(?:(?:yes|ok(?:ay)?|sure|thanks|thank you)[,!.:\s]+)*(?:please\s+)?(?:i\s+(?:explicitly\s+)?(?:do\s+)?)?"
# An approval clause can end, name a simple target, or be followed by the
# existing explicit command-list vocabulary. Extra prose cannot grant approval.
command_tail = r"\s*(?:(?:to\s+[a-z0-9][a-z0-9._/-]*|the\s+[a-z0-9][a-z0-9._/-]*\s+branch)\s*)?(?:[,;]\s*(?:approve\s+(?:push|pr|merge|release)|continue)\s*)*[.!]?\s*"
for phrase in APPROVAL_PHRASES:
    m = re.search(affirmative + phrase, text_lower)
    if m:
        remainder = text_lower[m.end():]
        if not re.fullmatch(command_tail, remainder):
            continue
        # Determine category (push vs release); suffix ":tr" marks transcript origin.
        if "push" in phrase:
            print("push:tr")
        else:
            print("release:tr")
        sys.exit(0)

sys.exit(0)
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
# Transcript-based tokens are reusable (the phrase persists in the transcript).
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
