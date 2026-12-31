#!/usr/bin/env bash
# tools/ship.sh -- push current branch, open PR, wait for CI events, merge.
#
# Usage:
#   ship.sh --title "fix: prevent duplicate orders" \
#           --summary "Retrying checkout no longer creates a second order." \
#           --test-plan "Retry test: the same request creates one order."
#   ship.sh --title "..." --summary "..." --base main
#   ship.sh --title "..." --summary "..." --no-merge
#   ship.sh --title "..." --body-file FILE   # complete caller-written body
#   ship.sh --wait-checks PR_URL [--all]    # leaves PR open, requires gh event listen
#
# Generated descriptions require --summary; --test-plan and --ticket are
# optional. Review evidence stays in existing review artifacts and checks.
# Supplied body files must be readable and contain non-whitespace text.
# Input is validated before pushing. Never invent validation to fill a section.
#
# Environment:
#   CLAUDE_HOOKS_BYPASS=1   skip the red-autonomy hook (audit-logged by the hook)
#
# Adapted for GitHub / gh CLI. Feature branches target 'dev' by default.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Allow test harness to supply REPO_ROOT via environment (SHIP_TESTMODE=1).
: "${REPO_ROOT:="$(cd "$SCRIPT_DIR/.." && pwd)"}"

# When sourced for unit testing, skip arg-parse and main body.
if [[ "${SHIP_TESTMODE:-0}" == "1" || "${1:-}" == "--wait-checks" ]]; then
  true
else

###############################################################################
# Args
###############################################################################
TITLE=""
SUMMARY=""
TARGET_BRANCH="dev"    # feature branches merge into dev, not main
NO_MERGE=0
PR_BODY_FILE=""
TICKET_URL=""
TEST_PLAN=""
TEST_PLAN_FILE=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --title|--summary|--base|--target-branch|--body-file|--ticket|--test-plan|--test-plan-file)
      [[ $# -ge 2 && "$2" != --* ]] || { echo "ERROR: $1 requires a value" >&2; exit 1; }
      case "$1" in
        --title) TITLE="$2" ;;
        --summary) SUMMARY="$2" ;;
        --base|--target-branch) TARGET_BRANCH="$2" ;;
        --body-file) PR_BODY_FILE="$2" ;;
        --ticket) TICKET_URL="$2" ;;
        --test-plan) TEST_PLAN="$2" ;;
        --test-plan-file) TEST_PLAN_FILE="$2" ;;
      esac
      shift 2 ;;
    --no-merge)       NO_MERGE=1;          shift ;;
    -h|--help)
      grep '^#' "$0" | grep -v '^#!/' | sed 's/^# //'
      exit 0 ;;
    *) echo "Unknown flag: $1" >&2; exit 1 ;;
  esac
done

[[ "$TITLE" =~ [^[:space:]] ]] || { echo "ERROR: --title is required" >&2; exit 1; }

###############################################################################
# Identity guard -- personal-repo default; override with SHIP_EXPECTED_EMAIL.
###############################################################################
ACTUAL_EMAIL=$(git config user.email 2>/dev/null || echo "")
EXPECTED_EMAIL="${SHIP_EXPECTED_EMAIL:-bordenet@users.noreply.github.com}"
if [[ "$ACTUAL_EMAIL" != "$EXPECTED_EMAIL" ]]; then
  echo "ERROR: git identity is '$ACTUAL_EMAIL'; expected '$EXPECTED_EMAIL'" >&2
  echo "  (override via SHIP_EXPECTED_EMAIL env var)" >&2
  exit 1
fi

command -v gh >/dev/null 2>&1 || { echo "ERROR: gh CLI not found on PATH" >&2; exit 1; }

fi  # end SHIP_TESTMODE else block

###############################################################################
# Generate the description from caller-provided facts, never review metadata.
###############################################################################
_generate_body() {
  local summary="$1" test_plan_text="$2" ticket="$3"
  [[ "$summary" =~ [^[:space:]] ]] || {
    echo "ERROR: --summary must describe the problem or resulting behavior" >&2
    return 1
  }
  printf '%s\n' "$summary"
  [[ ! "$ticket" =~ [^[:space:]] ]] || printf '\nRelated: %s\n' "$ticket"
  [[ ! "$test_plan_text" =~ [^[:space:]] ]] || printf '\n## Test plan\n\n%s\n' "$test_plan_text"
}

###############################################################################
# Aggregate `gh pr checks` output into one state.
#
# Usage: _aggregate_check_state "<gh pr checks output>"
# Prints exactly one of: pending | running | failed | success
#
# Input is <name>\t<bucket> lines (see the --json/@tsv call site below).
# Column 2 is gh's BUCKET, not the raw state:
#   pass | fail | pending | skipping | cancel
# (`gh pr checks --help`; a check whose state is SUCCESS prints as "pass").
# Raw-state names like "cancelled"/"timed_out" are NOT emitted here by
# current gh -- they are kept in the failed set only so an older gh that
# does emit raw states still fails closed.
#
# Pure awk, deliberately NOT `grep -E`. The previous implementation used
#   grep -qE '^(pending|in_progress|queued|)$'
# which carries an EMPTY final alternative. GNU/BSD grep tolerate it, but
# ugrep -- a common Homebrew `grep` replacement on macOS -- rejects it as
# "empty (sub)expression" and exits 2. That non-zero exit made the `elif`
# false, so a PR whose checks were still RUNNING fell through to "success"
# and ship.sh merged it WITHOUT waiting for CI. Observed live on PR #1210
# (2026-08-25); only branch protection prevented an unverified merge.
###############################################################################
_aggregate_check_state() {
  local checks_out="$1"
  [[ -n "$checks_out" ]] || { echo "pending"; return 0; }
  printf '%s\n' "$checks_out" | awk -F'\t' '
    BEGIN { n = 0; failed = 0; running = 0 }
    {
      if ($0 ~ /^[[:space:]]*$/) next
      n++
      if (NF != 2 || $1 == "") { failed = 1; next }
      s = $2
      # ALLOWLIST, deliberately inverted. Only pass/skipping count as
      # complete; ANY unrecognized value -- a future gh bucket, an empty
      # column -- falls through to "running" so the loop keeps waiting and
      # eventually aborts when the stream ends, rather than merging unverified
      # code. A denylist here is how the original bug shipped.
      if (s == "fail" || s == "cancel" || s == "cancelled" || s == "failure" || \
          s == "action_required" || s == "timed_out" || s == "startup_failure") failed = 1
      else if (s == "pass" || s == "success" || s == "skipping" || s == "skipped" || s == "neutral") ;
      else running = 1
    }
    END {
      if (n == 0)       print "pending"
      else if (failed)  print "failed"
      else if (running) print "running"
      else              print "success"
    }'
}

###############################################################################
# Subscribe before taking the initial snapshot. Completions during that query
# stay queued on the pipe. Standalone --all also reconciles once at EOF
# because a push workflow can finish without a corresponding PR event.
_open_pr_head() {
  gh pr view "$1" --json state,headRefOid --jq 'select(.state == "OPEN") | .headRefOid'
}

SHIP_LISTENER_DIR=''
SHIP_LISTENER_PID=''
BODY_TMPFILE=''

_stop_listener() {
  if [[ -n "${SHIP_LISTENER_PID:-}" ]]; then
    kill "$SHIP_LISTENER_PID" 2>/dev/null || :
    wait "$SHIP_LISTENER_PID" 2>/dev/null || :
    unset SHIP_LISTENER_PID
  fi
  if [[ -n "${SHIP_LISTENER_DIR:-}" ]]; then
    rm -rf "$SHIP_LISTENER_DIR"
    unset SHIP_LISTENER_DIR
  fi
}

_ship_cleanup() {
  _stop_listener
  if [[ -n "${BODY_TMPFILE:-}" ]]; then rm -f "$BODY_TMPFILE"; fi
}

_wait_for_checks() {
  local url=$1 rc=0
  [[ "$url" =~ ^https://[[:alnum:].:-]+/[[:alnum:]_.-]+/[[:alnum:]_.-]+/pull/[0-9]+$ ]] || {
    echo 'Expected a GitHub pull request URL.' >&2
    return 2
  }
  SHIP_LISTENER_DIR=$(mktemp -d) || return 1
  if ! mkfifo "$SHIP_LISTENER_DIR/events"; then
    _stop_listener
    return 1
  fi
  gh event listen --resource "$url" --follow --timeout 30m \
    --event com.github.pull_request.check_suite.status.changed.v1 \
    --event com.github.pull_request.head.changed.v1 \
    --event com.github.pull_request.state.changed.v1 \
    --jq '[.type, .id] | @tsv' > "$SHIP_LISTENER_DIR/events" 2>&1 &
  SHIP_LISTENER_PID=$!
  _read_check_events "$@" < "$SHIP_LISTENER_DIR/events" || rc=$?
  _stop_listener
  return "$rc"
}

_read_check_events() {
  local url=$1 line event_id checks state last='' seen=' ' rc head=${3:-}
  local query=(pr checks "$url")
  if [[ "${2:-}" != --all ]]; then query+=(--required); fi
  local subscribed=0 final=0
  while :; do
    if ! IFS= read -r line; then
      [[ "${2:-}" == --all && "$subscribed" == 1 && "$final" == 0 ]] || break
      final=1
    else
      case "$line" in
        'Listening for events.'*)
          subscribed=1
          # A new subscription can have missed a change during a disconnect.
          if [[ -z "$head" ]]; then
            head=$(_open_pr_head "$url") || return 1
            [[ -n "$head" ]] || return 1
          fi ;;
        com.github.pull_request.check_suite.status.changed.v1$'\t'*)
          IFS=$'\t' read -r _ event_id <<< "$line"
          [[ -n "$event_id" && "$seen" != *" $event_id "* ]] || continue
          seen+="$event_id " ;;
        com.github.pull_request.head.changed.v1*|com.github.pull_request.state.changed.v1*)
          echo '[ship] PR head or lifecycle changed. Recheck the candidate.' >&2
          return 1 ;;
        *) continue ;;
      esac
    fi
    rc=0
    checks=$(gh "${query[@]}" --json name,bucket \
      --jq '.[] | [.name, .bucket] | @tsv' 2>"$SHIP_LISTENER_DIR/check-error") || rc=$?
    # gh exits 1 before Actions registers any checks. Only this diagnostic
    # means pending. An authentication or API error must still stop the wait.
    if [[ "$rc" == 1 && -z "$checks" ]] &&
       grep -Eq '^no (required )?checks reported on the .* branch$' "$SHIP_LISTENER_DIR/check-error"; then
      rc=8
    fi
    if (( rc != 0 && rc != 8 )); then
      cat "$SHIP_LISTENER_DIR/check-error" >&2
      echo "[ship] Could not verify checks (gh exit $rc). Stopping." >&2
      return 1
    fi
    state=$(_aggregate_check_state "$checks")
    if [[ "$state" == success ]]; then
      if [[ "$rc" -ne 0 || -z "$head" || "$(_open_pr_head "$url")" != "$head" ]]; then
        echo '[ship] Could not confirm green checks for the original open PR head.' >&2
        return 1
      fi
    fi
    if [[ "$state" != "$last" ]]; then
      echo "[ship] PR #${url##*/} checks: $state"
      last=$state
    fi
    case "$state" in
      success) return 0 ;;
      failed) return 1 ;;
    esac
  done
  echo '[ship] No green result before the event stream ended. Check gh event listen support or resume with --wait-checks.' >&2
  return 1
}

# Push (skip when sourced for testing: SHIP_TESTMODE=1)
###############################################################################
[[ "${SHIP_TESTMODE:-0}" == "1" ]] && return 0
trap _ship_cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP
if [[ "${1:-}" == "--wait-checks" ]]; then
  if [[ $# -lt 2 || $# -gt 3 || "${3:---all}" != --all ]]; then
    echo "Usage: ship.sh --wait-checks PR_URL [--all]" >&2
    exit 2
  fi
  _wait_for_checks "$2" "${3:---required}"
  exit $?
fi
BRANCH=$(git rev-parse --abbrev-ref HEAD)
if [[ "$BRANCH" == "$TARGET_BRANCH" ]]; then
  echo "ERROR: current branch equals target '$TARGET_BRANCH' -- create a feature branch first." >&2
  exit 1
fi
# ship.sh is a FEATURE-branch tool: it pushes the current branch and finishes
# with `gh pr merge --merge --delete-branch`. Run from dev/main that
# --delete-branch targets a canonical long-lived branch. Branch protection is
# the only thing that refuses the deletion today -- do not rely on it.
case "$BRANCH" in
  dev|main)
    echo "ERROR: refusing to ship FROM canonical branch '$BRANCH'." >&2
    echo "  ship.sh merges with --delete-branch, which would target '$BRANCH'." >&2
    echo "  For dev->main promotions use:" >&2
    echo "    gh pr create --base <target> --head $BRANCH ... && gh pr merge <N> --merge" >&2
    echo "  (no --delete-branch). See AGENTS.md '2-Tier promotion'." >&2
    exit 1
    ;;
esac

###############################################################################
# Build PR body
###############################################################################
BODY_TMPFILE=$(mktemp -t ship-pr-body.XXXXXX)

if [[ -n "$PR_BODY_FILE" ]]; then
  [[ -f "$PR_BODY_FILE" && -r "$PR_BODY_FILE" ]] || {
    echo "ERROR: --body-file must be a readable file" >&2; exit 1;
  }
  grep -q '[^[:space:]]' "$PR_BODY_FILE" || {
    echo "ERROR: --body-file is empty" >&2; exit 1;
  }
  cp "$PR_BODY_FILE" "$BODY_TMPFILE"
else
  if [[ -n "$TEST_PLAN_FILE" ]]; then
    [[ -f "$TEST_PLAN_FILE" && -r "$TEST_PLAN_FILE" ]] || {
      echo "ERROR: --test-plan-file must be a readable file" >&2; exit 1;
    }
    TEST_PLAN="$(cat "$TEST_PLAN_FILE")"
    [[ "$TEST_PLAN" =~ [^[:space:]] ]] || {
      echo "ERROR: --test-plan-file is empty" >&2; exit 1;
    }
  fi
  _generate_body "$SUMMARY" "$TEST_PLAN" "$TICKET_URL" > "$BODY_TMPFILE"
fi

SHIP_HEAD=$(git rev-parse HEAD)
echo "[ship] pushing $BRANCH -> origin"
git push --set-upstream origin "$BRANCH"

###############################################################################
# Create PR (use --body-file so a body that starts with '-' is not misparsed
# as a flag, and so long bodies do not blow argv limits on any platform).
###############################################################################
echo "[ship] creating PR: $TITLE"
PR_URL=$(gh pr create \
  --base "$TARGET_BRANCH" \
  --head "$BRANCH" \
  --title "$TITLE" \
  --body-file "$BODY_TMPFILE")
echo "[ship] PR: $PR_URL"

# GitHub PR URLs are of the form https://github.com/OWNER/REPO/pull/N
PR_NUMBER="${PR_URL##*/}"
[[ "$PR_NUMBER" =~ ^[0-9]+$ ]] || { echo "ERROR: could not parse PR number from '$PR_URL'" >&2; exit 1; }

###############################################################################
# Merge path
###############################################################################
if [[ "$NO_MERGE" -eq 1 ]]; then
  echo "[ship] --no-merge set; skipping merge."
  echo "[ship] URL: $PR_URL"
  exit 0
fi

if ! _wait_for_checks "$PR_URL" --required "$SHIP_HEAD"; then
  echo "[ship] Leaving PR #$PR_NUMBER open. No merge attempted." >&2
  exit 1
fi

# --merge = create a real merge commit (non-squash mode). Use --squash if you
# want a single squashed commit on the target branch instead.
gh pr merge "$PR_NUMBER" --merge --match-head-commit "$SHIP_HEAD" --delete-branch
echo "[ship] done. PR #$PR_NUMBER merged."
