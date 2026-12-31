#!/usr/bin/env bats
# Unit tests for tools/ship.sh -- exercises the pure description validation and
# body-generation paths without invoking `gh`, `git push`, or any network.
# Loaded via SHIP_TESTMODE=1 so main body of ship.sh is skipped.

setup() {
  TOOL="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)/tools/ship.sh"
  WORK="$(mktemp -d)"
  export REPO_ROOT="$WORK"
  export SHIP_TESTMODE=1
}

teardown() {
  rm -rf "$WORK"
  unset REPO_ROOT SHIP_TESTMODE
}

_source_ship() {
  # shellcheck source=/dev/null
  source "$TOOL"
}

@test "generated description starts with the supplied change and observable validation" {
  _source_ship
  run _generate_body "Retries no longer create duplicate orders." "Retry regression: one order created." ""
  [ "$status" -eq 0 ]
  [[ "$output" == "Retries no longer create duplicate orders."* ]]
  [[ "$output" == *"Retry regression: one order created."* ]]
}

@test "review metadata never replaces the summary or leaks into the body" {
  echo "v1|abc123|PASS|2026-04-01|min-score=9.2" > "$WORK/.code-review-cleared"
  _source_ship
  run _generate_body "Restore saved drafts after restart." "" "https://github.com/x/y/issues/42"
  [ "$status" -eq 0 ]
  [[ "$output" == "Restore saved drafts after restart."* ]]
  [[ "$output" == *"https://github.com/x/y/issues/42"* ]]
  [[ "$output" != *"9.2"* && "$output" != *"PASS"* && "$output" != *"abc123"* ]]
  [[ "$output" != *"Test plan"* ]]
}

@test "blank summary is rejected" {
  _source_ship
  run _generate_body "" "" ""
  [ "$status" -eq 1 ]
  run _generate_body $' \t\n' "" ""
  [ "$status" -eq 1 ]
}

# Exercise the real entrypoint using commands that log any remote mutation.
_mock_commands() {
  mkdir -p "$WORK/bin"
  cat > "$WORK/bin/git" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  config) echo 'bordenet@users.noreply.github.com' ;;
  rev-parse) echo 'feat/test' ;;
  push) echo push >> "$REPO_ROOT/operations" ;;
esac
EOF
  cat > "$WORK/bin/gh" <<'EOF'
#!/usr/bin/env bash
if [[ "$1 $2" == 'pr create' ]]; then
  echo create >> "$REPO_ROOT/operations"
  while [[ $# -gt 0 ]]; do
    if [[ "$1" == '--body-file' ]]; then cp "$2" "$REPO_ROOT/published"; break; fi
    shift
  done
  echo 'https://github.com/example/project/pull/1'
fi
EOF
  chmod +x "$WORK/bin/git" "$WORK/bin/gh"
}

@test "missing or whitespace summary fails before any push" {
  _mock_commands
  run env SHIP_TESTMODE=0 PATH="$WORK/bin:$PATH" bash "$TOOL" --title 'fix: retries' --no-merge
  [ "$status" -eq 1 ]
  [ ! -f "$WORK/operations" ]
  run env SHIP_TESTMODE=0 PATH="$WORK/bin:$PATH" bash "$TOOL" --title 'fix: retries' --summary '   ' --no-merge
  [ "$status" -eq 1 ]
  [ ! -f "$WORK/operations" ]
}

@test "missing option value produces an actionable error" {
  run env SHIP_TESTMODE=0 bash "$TOOL" --summary
  [ "$status" -eq 1 ]
  [[ "$output" == *'--summary requires a value'* ]]
}

@test "empty and unreadable body files fail before pushing" {
  _mock_commands
  printf ' \n' > "$WORK/blank body"
  run env SHIP_TESTMODE=0 PATH="$WORK/bin:$PATH" bash "$TOOL" --title 'fix: retries' --body-file "$WORK/blank body" --no-merge
  [ "$status" -eq 1 ]
  [ ! -f "$WORK/operations" ]
  run env SHIP_TESTMODE=0 PATH="$WORK/bin:$PATH" bash "$TOOL" --title 'fix: retries' --body-file "$WORK/absent" --no-merge
  [ "$status" -eq 1 ]
  [ ! -f "$WORK/operations" ]
}

@test "caller body survives publication byte for byte including spaces in path" {
  _mock_commands
  printf 'Customers retain saved drafts.\n\nValidated restart recovery.\n' > "$WORK/custom body"
  run env SHIP_TESTMODE=0 PATH="$WORK/bin:$PATH" bash "$TOOL" --title 'fix: drafts' --body-file "$WORK/custom body" --no-merge
  [ "$status" -eq 0 ]
  cmp "$WORK/custom body" "$WORK/published"
  [ "$(cat "$WORK/operations")" = $'push\ncreate' ]
}

@test "generated PR accepts summary alone without invented test results" {
  _mock_commands
  run env SHIP_TESTMODE=0 PATH="$WORK/bin:$PATH" bash "$TOOL" --title 'docs: spelling' --summary 'Correct spelling in the installation guide.' --no-merge
  [ "$status" -eq 0 ]
  [ "$(cat "$WORK/published")" = 'Correct spelling in the installation guide.' ]
}

@test "invalid test plan file fails before pushing" {
  _mock_commands
  run env SHIP_TESTMODE=0 PATH="$WORK/bin:$PATH" bash "$TOOL" --title 'fix: retries' --summary 'Retries create one order.' --test-plan-file "$WORK/absent" --no-merge
  [ "$status" -eq 1 ]
  [ ! -f "$WORK/operations" ]
}

# --- _aggregate_check_state -------------------------------------------------
# Regression guard for the CI-bypass bug. ship.sh previously reduced check
# states with:
#     grep -qE '^(pending|in_progress|queued|)$'
# The empty final alternative is rejected by ugrep (a common Homebrew `grep`
# replacement on macOS) as "empty (sub)expression", exiting 2. The non-zero
# exit made that `elif` false, so a PR with checks still RUNNING fell through
# to "success" and ship.sh merged it without waiting for CI. Observed live on
# PR #1210 (2026-08-25). These tests pin every branch of the state machine.

@test "_aggregate_check_state: all pass -> success" {
  _source_ship
  run _aggregate_check_state "$(printf 'Tests\tpass\nLint\tpass')"
  [ "$status" -eq 0 ]
  [ "$output" = "success" ]
}

@test "_aggregate_check_state: a pending check -> running (never success)" {
  _source_ship
  run _aggregate_check_state "$(printf 'Tests\tpass\nLint\tpending')"
  [ "$status" -eq 0 ]
  [ "$output" = "running" ]
}

@test "_aggregate_check_state: in_progress -> running" {
  _source_ship
  run _aggregate_check_state "$(printf 'Tests\tpass\nLint\tin_progress')"
  [ "$output" = "running" ]
}

@test "_aggregate_check_state: queued -> running" {
  _source_ship
  run _aggregate_check_state "$(printf 'Tests\tpass\nLint\tqueued')"
  [ "$output" = "running" ]
}

@test "_aggregate_check_state: empty state column -> running" {
  _source_ship
  run _aggregate_check_state "$(printf 'Tests\tpass\nLint\t')"
  [ "$output" = "running" ]
}

@test "_aggregate_check_state: a failing check -> failed" {
  _source_ship
  run _aggregate_check_state "$(printf 'Tests\tpass\nLint\tfail')"
  [ "$output" = "failed" ]
}

@test "_aggregate_check_state: failure outranks a still-pending check" {
  _source_ship
  run _aggregate_check_state "$(printf 'Tests\tpending\nLint\tfail')"
  [ "$output" = "failed" ]
}

@test "_aggregate_check_state: gh's real 'cancel' bucket -> failed (not success)" {
  # REGRESSION: gh pr checks TSV column 2 emits the BUCKET, and gh's cancelled
  # bucket is "cancel", NOT "cancelled". The first version of this function
  # matched only "cancelled", so a genuinely cancelled check fell through the
  # denylist to "success" and ship.sh merged without passing CI -- the exact
  # failure this function exists to prevent.
  _source_ship
  run _aggregate_check_state "$(printf 'A\tcancel')"
  [ "$output" = "failed" ]
}

@test "_aggregate_check_state: cancel outranks a passing check" {
  _source_ship
  run _aggregate_check_state "$(printf 'A\tpass\nB\tcancel')"
  [ "$output" = "failed" ]
}

@test "_aggregate_check_state: unknown/future bucket fails CLOSED to running" {
  # The aggregator is an allowlist: anything unrecognized keeps the event
  # listener waiting for a check change until the stream ends.
  _source_ship
  run _aggregate_check_state "$(printf 'A\tfuturebucket')"
  [ "$output" = "running" ]
  run _aggregate_check_state "$(printf 'A\tpass\nB\tstale')"
  [ "$output" = "running" ]
}

@test "_aggregate_check_state: cancelled/action_required/timed_out -> failed" {
  _source_ship
  run _aggregate_check_state "$(printf 'A\tcancelled')"
  [ "$output" = "failed" ]
  run _aggregate_check_state "$(printf 'A\taction_required')"
  [ "$output" = "failed" ]
  run _aggregate_check_state "$(printf 'A\ttimed_out')"
  [ "$output" = "failed" ]
}

@test "_aggregate_check_state: skipping counts as complete -> success" {
  _source_ship
  run _aggregate_check_state "$(printf 'Tests\tpass\nLint\tskipping')"
  [ "$output" = "success" ]
}

@test "_aggregate_check_state: ALL checks skipping -> success (intentional)" {
  # Pinned decision, not an accident. gh buckets a skipped OR neutral check as
  # "skipping", and path-filtered workflows legitimately skip every check on a
  # docs-only PR. ship.sh mirrors branch protection rather than inventing a
  # stricter rule, so an all-skipped required set counts as satisfied. If that
  # is ever wrong for this repo, the fix is branch protection config, not a
  # divergent rule here. See the --required rationale in tools/ship.sh.
  _source_ship
  run _aggregate_check_state "$(printf 'A\tskipping\nB\tskipping')"
  [ "$output" = "success" ]
}

@test "_aggregate_check_state: no required checks found -> pending, never success" {
  # An empty required set means protection is missing/unreadable. That must
  # leave the PR pending until a check event arrives, never resolve to a merge.
  _source_ship
  run _aggregate_check_state ""
  [ "$output" = "pending" ]
  run _aggregate_check_state "$(printf '\n\n')"
  [ "$output" = "pending" ]
}

@test "_aggregate_check_state: empty input -> pending" {
  _source_ship
  run _aggregate_check_state ""
  [ "$output" = "pending" ]
}

_event_fixture() {
  _mock_commands
  cat > "$WORK/bin/gh" <<'MOCK'
#!/usr/bin/env bash
set -eu
echo "$*" >> "$REPO_ROOT/calls"
case "$1 $2" in
  'event listen')
    if [[ -n "${NO_EVENTS_CLI:-}" ]]; then exit 1; fi
    echo "Listening for events." >&2
    if [[ -n "${LIVE_EVENTS_CLI:-}" ]]; then
      printf '%s\n' "$$" > "$REPO_ROOT/listener-pid"
      exec cat "$REPO_ROOT/hold-open"
    fi
    cat "$REPO_ROOT/events"
    exit 8
    ;;
  'pr view')
    if [[ -f "$REPO_ROOT/change" && -f "$REPO_ROOT/queried" ]]; then echo different; else echo feat/test; fi ;;
  'pr create') echo 'https://github.com/example/project/pull/11' ;;
  'pr merge') echo merged >> "$REPO_ROOT/operations" ;;
  'pr checks')
    touch "$REPO_ROOT/queried"
    n=$(grep -c '^pr checks ' "$REPO_ROOT/calls")
    if [[ -n "${CHECKS_NOT_REGISTERED:-}" && "$n" == 1 ]]; then
      if [[ "$*" == *--required* ]]; then
        echo "no required checks reported on the 'feat/test' branch" >&2
      else
        echo "no checks reported on the 'feat/test' branch" >&2
      fi
      exit 1
    fi
    cat "$REPO_ROOT/state-$n" || exit 1
    ;;
  *) exit 1 ;;
esac
MOCK
  export PATH="$WORK/bin:$PATH"
  _source_ship
  url=https://github.com/example/project/pull/11
  complete=com.github.pull_request.check_suite.status.changed.v1
  printf 'build\tpending\n' > "$WORK/state-1"
  printf 'build\tpass\n' > "$WORK/state-2"
  : > "$WORK/events"
}

@test "check wait: a quiet stream performs one snapshot, never retries or merges" {
  _event_fixture
  run _wait_for_checks "$url"
  [ "$status" -ne 0 ]
  [ "$(grep -c '^pr checks ' "$WORK/calls")" -eq 1 ]
  [ "$(grep -c '^event listen ' "$WORK/calls")" -eq 1 ]
  ! grep -q 'pr merge' "$WORK/calls"
}

@test "check wait: only distinct completion events refresh the snapshot, unchanged progress stays quiet" {
  _event_fixture
  cp "$WORK/state-1" "$WORK/state-2"
  printf 'build\tpass\n' > "$WORK/state-3"
  printf '%s\ta\n%s\ta\n%s\tb\n' "$complete" "$complete" "$complete" > "$WORK/events"
  run _wait_for_checks "$url"
  [ "$status" -eq 0 ]
  [ "$(grep -c '^pr checks ' "$WORK/calls")" -eq 3 ]
  [ "$(grep -c '^event listen ' "$WORK/calls")" -eq 1 ]
  [ "$(grep -c 'running' <<< "$output")" -eq 1 ]
  grep -q -- '--required' "$WORK/calls"
}

@test "check wait: abort on a head change before reading any later success" {
  _event_fixture
  printf 'com.github.pull_request.head.changed.v1\tnew\n%s\tlate\n' "$complete" > "$WORK/events"
  run _wait_for_checks "$url"
  [ "$status" -ne 0 ]
  [ "$(grep -c '^pr checks ' "$WORK/calls")" -eq 1 ]
}

@test "check wait: unsupported CLI refuses once with no polling fallback" {
  _event_fixture
  export NO_EVENTS_CLI=1
  run _wait_for_checks "$url"
  [ "$status" -ne 0 ]
  grep -q '^event listen ' "$WORK/calls"
  ! grep -q '^pr checks ' "$WORK/calls"
}

@test "check wait: standalone --all includes optional checks and cannot publish" {
  _event_fixture
  printf 'build\tpass\n' > "$WORK/state-1"
  run env SHIP_TESTMODE=0 /bin/bash "$TOOL" --wait-checks "$url" --all
  [ "$status" -eq 0 ]
  ! grep -q -- '--required' "$WORK/calls"
  ! grep -Eq '^pr (create|merge)' "$WORK/calls"
  [ ! -f "$WORK/operations" ]
}

@test "check wait: reconcile once after a reconnect that missed the final check" {
  _event_fixture
  printf 'Listening for events.\n' > "$WORK/events"
  run _wait_for_checks "$url"
  [ "$status" -eq 0 ]
  [ "$(grep -c '^pr checks ' "$WORK/calls")" -eq 2 ]
  [ "$(grep -c '^event listen ' "$WORK/calls")" -eq 1 ]
}

@test "check wait: reject an old green snapshot when the candidate was replaced" {
  _event_fixture
  touch "$WORK/change"
  printf 'build\tpass\n' > "$WORK/state-1"
  run _wait_for_checks "$url"
  [ "$status" -ne 0 ]
  [[ "$output" != *"checks: success"* ]]
}

@test "check wait: a malformed green row cannot merge" {
  _event_fixture
  printf 'build\tpass\textra\n' > "$WORK/state-1"
  run _wait_for_checks "$url"
  [ "$status" -ne 0 ]
}

@test "check wait: cancelling the script terminates the listener and cleans temp files" {
  _event_fixture
  mkdir "$WORK/temp"
  mkfifo "$WORK/output" "$WORK/hold-open"
  LIVE_EVENTS_CLI=1 TMPDIR="$WORK/temp" env SHIP_TESTMODE=0 \
    /bin/bash "$TOOL" --wait-checks "$url" --all > "$WORK/output" 2>&1 &
  local ship_pid=$! listener_pid line rc=0
  IFS= read -r -t 5 line < "$WORK/output" || rc=$?
  kill -TERM "$ship_pid"
  wait "$ship_pid" || [ "$?" -eq 143 ]
  listener_pid=$(cat "$WORK/listener-pid")
  if kill -0 "$listener_pid" 2>/dev/null; then
    kill "$listener_pid"
    return 1
  fi
  [ "$rc" -eq 0 ]
  [[ "$line" == *"checks: running" ]]
  [ -z "$(ls -A "$WORK/temp")" ]
}

@test "ship: completion authorizes only the original head, and cancellation leaves it open" {
  _event_fixture
  printf '%s\tfinal\n' "$complete" > "$WORK/events"
  printf 'build\tcancel\n' > "$WORK/state-2"
  run env SHIP_TESTMODE=0 bash "$TOOL" --title "Fix" --summary "Avoid status loops"
  [ "$status" -ne 0 ]
  ! grep -q '^pr merge' "$WORK/calls"
  : > "$WORK/calls"
  printf 'build\tpass\n' > "$WORK/state-2"
  run env SHIP_TESTMODE=0 bash "$TOOL" --title "Fix" --summary "Avoid status loops"
  [ "$status" -eq 0 ]
  grep -q '^pr merge 11 .*--match-head-commit feat/test' "$WORK/calls"
}

@test "check wait: registration race stays on the same listener" {
  _event_fixture
  export CHECKS_NOT_REGISTERED=1
  printf '%s\tfirst\n' "$complete" > "$WORK/events"
  run _wait_for_checks "$url" --all
  [ "$status" -eq 0 ]
  [[ "$output" == *"checks: pending"* ]]
  [ "$(grep -c '^event listen ' "$WORK/calls")" -eq 1 ]
}

@test "required checks: registration race does not drop the subscription" {
  _event_fixture
  export CHECKS_NOT_REGISTERED=1
  printf '%s\tfirst\n' "$complete" > "$WORK/events"
  run _wait_for_checks "$url" --required
  [ "$status" -eq 0 ]
  [[ "$output" == *"checks: pending"* ]]
  [ "$(grep -c '^event listen ' "$WORK/calls")" -eq 1 ]
}

@test "standalone all: reconcile a missed terminal event exactly once" {
  _event_fixture
  run _wait_for_checks "$url" --all
  [ "$status" -eq 0 ]
  [ "$(grep -c '^pr checks ' "$WORK/calls")" -eq 2 ]
  ! grep -q 'pr merge' "$WORK/calls"
}

@test "standalone all: final snapshot refuses a changed candidate" {
  _event_fixture
  touch "$WORK/change"
  run _wait_for_checks "$url" --all
  [ "$status" -ne 0 ]
  [[ "$output" != *"checks: success"* ]]
}
