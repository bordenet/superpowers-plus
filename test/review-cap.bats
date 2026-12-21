#!/usr/bin/env bats

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd -P)"
  HOOK="$REPO_ROOT/tools/claude-hooks/pre-tool-use-review-cap.sh"
  TEST_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/review-cap.XXXXXX")"
  TEST_HOME="$TEST_ROOT/home"
  STATE="$TEST_ROOT/state"
  mkdir -p "$TEST_HOME" "$STATE"
}

teardown() {
  rm -rf "$TEST_ROOT"
}

make_repo() {
  local branch="$1"
  REPO="$TEST_ROOT/repo-$branch"
  git init -q -b "$branch" "$REPO"
  git -C "$REPO" config user.email "test@example.com"
  git -C "$REPO" config user.name "Test User"
  git -C "$REPO" commit -q --allow-empty -m init
}

payload() {
  local cwd="$1" tool="$2" desc="$3" sub="$4" prompt="$5" where="${6:-top}"
  if [[ "$where" == "input" ]]; then
    jq -cn --arg cwd "$cwd" --arg tool "$tool" --arg desc "$desc" --arg sub "$sub" --arg prompt "$prompt" \
      '{tool_name:$tool, tool_input:{cwd:$cwd, description:$desc, subagent_type:$sub, prompt:$prompt}}'
  else
    jq -cn --arg cwd "$cwd" --arg tool "$tool" --arg desc "$desc" --arg sub "$sub" --arg prompt "$prompt" \
      '{cwd:$cwd, tool_name:$tool, tool_input:{description:$desc, subagent_type:$sub, prompt:$prompt}}'
  fi
}

launch() {
  HOME="$TEST_HOME" SUPERPOWERS_REVIEW_CAP_DIR="$STATE" \
    run bash "$HOOK" <<<"$1"
}

key_for() {
  local top branch sum
  top="$(git -C "$1" rev-parse --show-toplevel)"
  branch="$(git -C "$1" rev-parse --abbrev-ref HEAD)"
  sum="$(printf '%s' "${top}|${branch}" | sha256sum | awk '{print $1}')"
  printf '%s' "${sum:0:16}"
}

l_lines() {
  local file="$STATE/$(key_for "$1").ledger"
  if [[ ! -f "$file" ]]; then
    printf '0'
    return 0
  fi
  awk -F'|' '$1=="L"{n++} END{print n+0}' "$file"
}

@test "non-review launches are never counted" {
  make_repo feature
  launch "$(payload "$REPO" Agent "implement the parser" "" "critical preview review feedback")"
  [ "$status" -eq 0 ]
  [ "$(l_lines "$REPO")" -eq 0 ]
}

@test "a third review launch is blocked" {
  local allow
  make_repo feature
  launch "$(payload "$REPO" Agent "Review the change" "" "")"
  [ "$status" -eq 0 ]
  launch "$(payload "$REPO" Agent "Review the change" "" "")"
  [ "$status" -eq 0 ]
  launch "$(payload "$REPO" Agent "Review the change" "" "")"
  [ "$status" -eq 2 ]
  [[ "$output" == *"REVIEW GATE:"* ]]
  [[ "$output" == *"Do not launch the reviewer."* ]]
  allow="$STATE/$(key_for "$REPO").allow"
  [[ "$output" == *"echo 2 > $allow"* ]]
  [ "$(l_lines "$REPO")" -eq 2 ]
}

@test "agent, Agent, and Task share one cap" {
  make_repo feature
  launch "$(payload "$REPO" agent "Review the change" "" "")"
  [ "$status" -eq 0 ]
  launch "$(payload "$REPO" Agent "Review the change" "" "")"
  [ "$status" -eq 0 ]
  launch "$(payload "$REPO" Task "Review the change" "" "")"
  [ "$status" -eq 2 ]
}

@test "other tools are never gated" {
  make_repo feature
  SUPERPOWERS_REVIEW_CAP=0 launch "$(payload "$REPO" Bash "Review the change" "" "")"
  [ "$status" -eq 0 ]
  [ "$(l_lines "$REPO")" -eq 0 ]
}

@test "main and a non-repo cwd are exempt" {
  local plain
  make_repo main
  SUPERPOWERS_REVIEW_CAP=0 launch "$(payload "$REPO" Agent "Review the change" "" "")"
  [ "$status" -eq 0 ]
  [ "$(l_lines "$REPO")" -eq 0 ]
  plain="$TEST_ROOT/not-a-repo"
  mkdir -p "$plain"
  SUPERPOWERS_REVIEW_CAP=0 launch "$(payload "$plain" Agent "Review the change" "" "")"
  [ "$status" -eq 0 ]
}

@test "master, develop, and a detached HEAD are exempt" {
  make_repo master
  SUPERPOWERS_REVIEW_CAP=0 launch "$(payload "$REPO" Agent "Review the change" "" "")"
  [ "$status" -eq 0 ]
  git -C "$REPO" checkout -q --orphan develop
  git -C "$REPO" commit -q --allow-empty -m develop
  SUPERPOWERS_REVIEW_CAP=0 launch "$(payload "$REPO" Agent "Review the change" "" "")"
  [ "$status" -eq 0 ]
  git -C "$REPO" checkout -q --detach
  SUPERPOWERS_REVIEW_CAP=0 launch "$(payload "$REPO" Agent "Review the change" "" "")"
  [ "$status" -eq 0 ]
}

@test "both bypass variables allow a review and do not count it" {
  make_repo feature
  CLAUDE_HOOKS_BYPASS=1 launch "$(payload "$REPO" Agent "Review the change" "" "")"
  [ "$status" -eq 0 ]
  SUPERPOWERS_REVIEW_CAP=off launch "$(payload "$REPO" Agent "Review the change" "" "")"
  [ "$status" -eq 0 ]
  [ "$(l_lines "$REPO")" -eq 0 ]
  launch "$(payload "$REPO" Agent "Review the change" "" "")"
  [ "$status" -eq 0 ]
  launch "$(payload "$REPO" Agent "Review the change" "" "")"
  [ "$status" -eq 0 ]
  launch "$(payload "$REPO" Agent "Review the change" "" "")"
  [ "$status" -eq 2 ]
}

@test "a non-numeric design max still enforces the launch cap" {
  make_repo feature
  SUPERPOWERS_DESIGN_MAX=lots launch "$(payload "$REPO" Agent "Review the change" "" "")"
  [ "$status" -eq 0 ]
  SUPERPOWERS_DESIGN_MAX=lots launch "$(payload "$REPO" Agent "Review the change" "" "")"
  [ "$status" -eq 0 ]
  SUPERPOWERS_DESIGN_MAX=lots launch "$(payload "$REPO" Agent "Review the change" "" "")"
  [ "$status" -eq 2 ]
  [ "$(l_lines "$REPO")" -eq 2 ]
}

@test "a non-numeric cap fails open and is not counted" {
  make_repo feature
  SUPERPOWERS_REVIEW_CAP=lots launch "$(payload "$REPO" Agent "Review the change" "" "")"
  [ "$status" -eq 0 ]
  [ "$(l_lines "$REPO")" -eq 0 ]
}

@test "malformed JSON is allowed" {
  make_repo feature
  launch "{"
  [ "$status" -eq 0 ]
  [ "$(l_lines "$REPO")" -eq 0 ]
}

@test "an oversized design doc is blocked without consuming a launch" {
  make_repo feature
  mkdir -p "$REPO/docs/superpowers/specs"
  head -c 12001 /dev/zero > "$REPO/docs/superpowers/specs/design.md"
  launch "$(payload "$REPO" Agent "Review the change" "" "read docs/superpowers/specs/design.md")"
  [ "$status" -eq 2 ]
  [[ "$output" == *"REVIEW GATE:"* ]]
  [ "$(l_lines "$REPO")" -eq 0 ]
}

@test "design doc growth over 10 percent is blocked and 8 percent is allowed" {
  make_repo feature
  mkdir -p "$REPO/docs/superpowers/specs"
  head -c 5000 /dev/zero > "$REPO/docs/superpowers/specs/design.md"
  SUPERPOWERS_REVIEW_CAP=4 launch "$(payload "$REPO" Agent "Review the change" "" "read docs/superpowers/specs/design.md")"
  [ "$status" -eq 0 ]
  head -c 5600 /dev/zero > "$REPO/docs/superpowers/specs/design.md"
  SUPERPOWERS_REVIEW_CAP=4 launch "$(payload "$REPO" Agent "Review the change" "" "read docs/superpowers/specs/design.md")"
  [ "$status" -eq 2 ]
  [ "$(l_lines "$REPO")" -eq 1 ]

  mkdir -p "$REPO/docs/plans"
  head -c 5000 /dev/zero > "$REPO/docs/plans/other.md"
  SUPERPOWERS_REVIEW_CAP=4 launch "$(payload "$REPO" Agent "Review the change" "" "read docs/plans/other.md")"
  [ "$status" -eq 0 ]
  head -c 5400 /dev/zero > "$REPO/docs/plans/other.md"
  SUPERPOWERS_REVIEW_CAP=4 launch "$(payload "$REPO" Agent "Review the change" "" "read docs/plans/other.md")"
  [ "$status" -eq 0 ]
}

@test "an allowance admits exactly N launches" {
  local key now allow
  make_repo feature
  key="$(key_for "$REPO")"
  now="$(date +%s)"
  printf 'L|%s\nL|%s\n' "$now" "$now" > "$STATE/${key}.ledger"
  allow="$STATE/${key}.allow"
  printf '2\n' > "$allow"
  launch "$(payload "$REPO" Agent "Review the change" "" "")"
  [ "$status" -eq 0 ]
  launch "$(payload "$REPO" Agent "Review the change" "" "")"
  [ "$status" -eq 0 ]
  launch "$(payload "$REPO" Agent "Review the change" "" "")"
  [ "$status" -eq 2 ]
  [ "$(tr -d '[:space:]' < "$allow")" = "0" ]
}

@test "an allowance of -3 does not admit a launch" {
  local key now
  make_repo feature
  key="$(key_for "$REPO")"
  now="$(date +%s)"
  printf 'L|%s\nL|%s\n' "$now" "$now" > "$STATE/${key}.ledger"
  printf -- '-3\n' > "$STATE/${key}.allow"
  launch "$(payload "$REPO" Agent "Review the change" "" "")"
  [ "$status" -eq 2 ]
  [ "$(l_lines "$REPO")" -eq 2 ]
}

@test "the hook is registered for Claude and Augment" {
  python3 - "$REPO_ROOT/claude-config/settings-hooks-spec.json" <<'PY'
import json, sys
spec = json.load(open(sys.argv[1]))
blocks = [b for b in spec["hooks"]["PreToolUse"] if b.get("matcher") == "Agent|Task"]
assert len(blocks) == 1, blocks
cmd = blocks[0]["hooks"][0]["command"]
assert cmd.endswith("pre-tool-use-review-cap.sh"), cmd
PY
  python3 - "$REPO_ROOT/claude-config/augment-hooks-spec.json" <<'PY'
import json, sys
spec = json.load(open(sys.argv[1]))
block = spec["hooks"]["PreToolUse"][0]
assert block["matcher"] == "agent", block
hook = block["hooks"][0]
assert hook["command"].endswith("pre-tool-use-review-cap.sh"), hook
assert hook["timeout"] == 10000, hook
PY
  grep -q 'pre-tool-use-review-cap.sh' "$REPO_ROOT/setup/install-claude-guardrails.sh"
  awk '
    /AUGMENT_HOOK_ALLOWLIST=\(/ {inside=1}
    inside {print}
    inside && /\)/ {exit}
  ' "$REPO_ROOT/setup/install-claude-guardrails.sh" | grep -q 'pre-tool-use-review-cap.sh'
}

@test "the installer copies the hook to Claude and Augment" {
  local fake
  fake="$TEST_ROOT/install-home"
  mkdir -p "$fake"
  HOME="$fake" bash "$REPO_ROOT/setup/install-claude-guardrails.sh" >/dev/null
  [ -x "$fake/.claude/hooks/pre-tool-use-review-cap.sh" ]
  [ -x "$fake/.augment/hooks/pre-tool-use-review-cap.sh" ]
  python3 - "$fake/.augment/settings.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
block = data["hooks"]["PreToolUse"][0]
assert block["matcher"] == "agent"
assert block["hooks"][0]["timeout"] == 10000
assert block["hooks"][0]["command"].endswith("pre-tool-use-review-cap.sh")
PY
}

@test "prompt words critical, preview, and review feedback are not counted" {
  make_repo feature
  launch "$(payload "$REPO" Agent "implement the parser" "" "This is a critical bug in the preview pane. Please address the review feedback.")"
  [ "$status" -eq 0 ]
  [ "$(l_lines "$REPO")" -eq 0 ]
}

@test "description words critical, preview, criticism, and reviewed are not reviews" {
  local word
  make_repo feature
  for word in critical preview criticism reviewed; do
    launch "$(payload "$REPO" Agent "$word" "" "")"
    [ "$status" -eq 0 ]
  done
  [ "$(l_lines "$REPO")" -eq 0 ]
}

@test "an oversized design doc does not block a non-review launch" {
  make_repo feature
  mkdir -p "$REPO/docs/superpowers/specs"
  head -c 12001 /dev/zero > "$REPO/docs/superpowers/specs/design.md"
  launch "$(payload "$REPO" Agent "implement the parser" "" "read docs/superpowers/specs/design.md")"
  [ "$status" -eq 0 ]
  [ "$(l_lines "$REPO")" -eq 0 ]
}

@test "subagent_type reviewer is classified as a review" {
  make_repo feature
  launch "$(payload "$REPO" Agent "look at the diff" "reviewer" "")"
  [ "$status" -eq 0 ]
  [ "$(l_lines "$REPO")" -eq 1 ]
  launch "$(payload "$REPO" Agent "look at the diff" "code-reviewer" "")"
  [ "$status" -eq 0 ]
  launch "$(payload "$REPO" Agent "look at the diff" "cr-battery" "")"
  [ "$status" -eq 2 ]
}

@test "each branch has its own cap" {
  make_repo feature
  launch "$(payload "$REPO" Agent "Review the change" "" "")"
  launch "$(payload "$REPO" Agent "Review the change" "" "")"
  launch "$(payload "$REPO" Agent "Review the change" "" "")"
  [ "$status" -eq 2 ]
  git -C "$REPO" checkout -q -b other
  launch "$(payload "$REPO" Agent "Review the change" "" "")"
  [ "$status" -eq 0 ]
  launch "$(payload "$REPO" Agent "Review the change" "" "")"
  [ "$status" -eq 0 ]
  [ "$(l_lines "$REPO")" -eq 2 ]
}

@test "a stale lock is cleared and the cap is still enforced" {
  local key lock
  make_repo feature
  key="$(key_for "$REPO")"
  lock="$STATE/${key}.lock"
  mkdir "$lock"
  python3 -c 'import os, sys, time; t=time.time()-40; os.utime(sys.argv[1], (t, t))' "$lock"
  launch "$(payload "$REPO" Agent "Review the change" "" "")"
  [ "$status" -eq 0 ]
  [ ! -d "$lock" ]
  launch "$(payload "$REPO" Agent "Review the change" "" "")"
  [ "$status" -eq 0 ]
  launch "$(payload "$REPO" Agent "Review the change" "" "")"
  [ "$status" -eq 2 ]
}

@test "a tool_input.cwd on main does not exempt the process branch" {
  local decoy body
  make_repo feature
  decoy="$TEST_ROOT/main-decoy"
  git init -q -b main "$decoy"
  git -C "$decoy" config user.email "test@example.com"
  git -C "$decoy" config user.name "Test User"
  git -C "$decoy" commit -q --allow-empty -m init
  body="$(payload "$decoy" Agent "Review the change" "" "" input)"
  launch_from_repo() {
    (
      cd "$REPO" || exit 99
      HOME="$TEST_HOME" SUPERPOWERS_REVIEW_CAP_DIR="$STATE" bash "$HOOK" <<<"$1"
    )
  }
  run launch_from_repo "$body"
  [ "$status" -eq 0 ]
  run launch_from_repo "$body"
  [ "$status" -eq 0 ]
  run launch_from_repo "$body"
  [ "$status" -eq 2 ]
  [ "$(l_lines "$REPO")" -eq 2 ]
  [ "$(l_lines "$decoy")" -eq 0 ]
}

@test "cwd under tool_input is honored" {
  local body
  make_repo feature
  body="$(payload "$REPO" Agent "Review the change" "" "" input)"
  launch_from() {
    (
      cd "$TEST_ROOT" || exit 99
      HOME="$TEST_HOME" SUPERPOWERS_REVIEW_CAP_DIR="$STATE" bash "$HOOK" <<<"$1"
    )
  }
  run launch_from "$body"
  [ "$status" -eq 0 ]
  run launch_from "$body"
  [ "$status" -eq 0 ]
  run launch_from "$body"
  [ "$status" -eq 2 ]
  [ "$(l_lines "$REPO")" -eq 2 ]
}

@test "ledger lines older than 14 days expire and are pruned" {
  local key now old
  make_repo feature
  key="$(key_for "$REPO")"
  now="$(date +%s)"
  old="$((now - 15 * 24 * 60 * 60))"
  printf 'L|%s\nL|%s\n' "$old" "$now" > "$STATE/${key}.ledger"
  launch "$(payload "$REPO" Agent "Review the change" "" "")"
  [ "$status" -eq 0 ]
  [ "$(l_lines "$REPO")" -eq 2 ]
  grep -q "^L|${old}$" "$STATE/${key}.ledger" && return 1
  return 0
}

@test "a missing jq fails open and does not count" {
  make_repo feature
  mkdir -p "$TEST_ROOT/bin"
  ln -s "$(command -v bash)" "$TEST_ROOT/bin/bash"
  PATH="$TEST_ROOT/bin" HOME="$TEST_HOME" SUPERPOWERS_REVIEW_CAP_DIR="$STATE" \
    run bash "$HOOK" <<<"$(payload "$REPO" Agent "Review the change" "" "")"
  [ "$status" -eq 0 ]
  [ "$(l_lines "$REPO")" -eq 0 ]
}

@test "two parallel launches do not both pass a one-launch cap" {
  local body rc1 rc2 pid1 pid2
  make_repo feature
  body="$(payload "$REPO" Agent "Review the change" "" "")"
  rc1=0
  rc2=0
  HOME="$TEST_HOME" SUPERPOWERS_REVIEW_CAP_DIR="$STATE" SUPERPOWERS_REVIEW_CAP=1 \
    bash "$HOOK" <<<"$body" >"$TEST_ROOT/out1" 2>"$TEST_ROOT/err1" &
  pid1=$!
  HOME="$TEST_HOME" SUPERPOWERS_REVIEW_CAP_DIR="$STATE" SUPERPOWERS_REVIEW_CAP=1 \
    bash "$HOOK" <<<"$body" >"$TEST_ROOT/out2" 2>"$TEST_ROOT/err2" &
  pid2=$!
  wait "$pid1" || rc1=$?
  wait "$pid2" || rc2=$?
  [[ "$rc1 $rc2" == "0 2" || "$rc1 $rc2" == "2 0" ]]
}
