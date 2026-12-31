#!/usr/bin/env bash
# Codex PreToolUse. The publisher verifies explicit task authorization.
# This hook checks the operation, never the conversation or a grant file.
set -euo pipefail
if [[ "${CLAUDE_HOOKS_BYPASS:-0}" == "1" ]]; then exit 0; fi

LOG="$HOME/.claude/hooks/hook-audit.log"
mkdir -p "$(dirname "$LOG")"
log() { echo "$(date -u +%FT%TZ) red-autonomy exit=$1 reason=$2" >> "$LOG"; }
block() {
  log 2 "$1"
  printf 'BLOCKED: %s. %s\n' "$1" "$2" >&2
  exit 2
}

INPUT="$(cat)"
CMD="$(jq -r '.tool_input.command // empty' <<<"$INPUT")" || block invalid-event "Check the Codex hook input."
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

# Always classify literal pushes, even on a partial installation.
if [[ ! "$CMD" =~ (^|[^[:alnum:]_])git[[:space:]]+push([[:space:]]|$) ]] && ! is_red_action "$CMD"; then
  log 0 not-red
  exit 0
fi

# Accept only the publisher's normal single-branch form. Read the original
# command again so shell substitution cannot trim control characters.
if ! decision="$(python3 -I - 3<<<"$INPUT" <<'PY'
import json
import os
import re
import subprocess


def ordinary_push(event):
    tool = event["tool_input"]
    # Single-quoted literal diagnostics have no executable command operands.
    if re.fullmatch(r"(?:printf|echo)(?:[ \t]+'[^']*')+", tool["command"]):
        return "literal-diagnostic"
    # A literal search or one quoted fixture body is data. Require the
    # first delimiter to end the entire command. Never evaluate the text.
    command = tool["command"]
    if re.fullmatch(r"""(?:rg|grep) -n (?:'[^'\n]+'|"[A-Za-z0-9 _./:-]+") [a-zA-Z0-9_./-]+""", command):
        return "literal-diagnostic"
    header, _, body = command.partition("\n")
    fixture = re.fullmatch(r"cat > (?:test|tests)/[A-Za-z0-9_/-]+\.(?:py|js|bats|sh) <<'([A-Za-z_][A-Za-z_0-9]*)'", header)
    if fixture:
        lines = (body[:-1] if body.endswith("\n") else body).split("\n")
        marker = fixture.group(1)
        if lines[-1] == marker and marker not in lines[:-1]:
            return "literal-diagnostic"
    match = re.fullmatch(
        r"(?:PRE_PUSH_TEST_TIMEOUT=[1-9][0-9]*[ \t]+)?git[ \t]+push[ \t]+"
        r"(?:(?:-u|--set-upstream)[ \t]+)?origin[ \t]+"
        r"(HEAD:refs/heads/)?([A-Za-z0-9][A-Za-z0-9._/-]*)",
        tool["command"])
    if not match:
        return "separate-policy-required"
    explicit, branch = match.groups()
    if branch in ("main", "master", "dev", "HEAD") or branch.startswith(("release/", "tagged-release/")):
        return "protected-destination"
    if (event.get("tool_target_is_remote", False) is not False
            or event.get("review_only", False) is not False
            or event.get("tool_name", "Bash") != "Bash"
            or event.get("hook_event_name", "PreToolUse") != "PreToolUse"):
        return "unsupported-executor"

    # The host resolves cwd for this command. Its launcher may be in another
    # repository. A linked worktree is an ordinary checkout in its own right.
    cwd = event.get("cwd")
    if not isinstance(cwd, str) or not os.path.isabs(cwd) or not os.path.isdir(cwd):
        return "missing-checkout"
    for key in ("cwd", "workdir"):
        if key in tool and (not isinstance(tool[key], str) or not os.path.isabs(tool[key])
                            or os.path.realpath(tool[key]) != os.path.realpath(cwd)):
            return "conflicting-checkout"
    env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
    def git(*args, optional=False):
        result = subprocess.run(["git", *args], cwd=cwd, env=env, stdin=subprocess.DEVNULL,
                                stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=3, text=True)
        if optional and result.returncode == 1:
            return None
        result.check_returncode()
        return result.stdout.rstrip("\n")

    if git("symbolic-ref", "--quiet", "HEAD") != "refs/heads/" + branch:
        return "branch-mismatch"
    if (not explicit and git("config", "--get-all", "remote.origin.push", optional=True) is not None
            or git("config", "--bool", "push.followTags", optional=True) == "true"
            or git("config", "--bool", "remote.origin.mirror", optional=True) == "true"):
        return "configured-push-scope"
    return "ordinary-push"


try:
    with os.fdopen(3, encoding="utf-8") as stream:
        print(ordinary_push(json.load(stream)))
except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError):
    print("unverified-checkout")
PY
)"; then
  block hook-error "Check the Codex hook dependencies."
fi
case "$decision" in
  ordinary-push|literal-diagnostic) log 0 "$decision" ;;
  configured-push-scope) block "$decision" "Check the origin refspec, mirroring and automatic tags." ;;
  separate-policy-required|protected-destination)
    block "$decision" "Only a normal push of the current feature branch to origin is supported here. Use the applicable procedure for other actions." ;;
  *) block "$decision" "Check the execution directory, local branch and destination. Repeating approval will not change this decision." ;;
esac
