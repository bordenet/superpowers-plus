#!/usr/bin/env bats

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd -P)"
  TEST_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/hook-cwd.XXXXXX")"
  TEST_HOME="$TEST_ROOT/home"
  mkdir -p "$TEST_HOME"
}

teardown() {
  rm -rf "$TEST_ROOT"
}

make_repo() {
  REPO="$TEST_ROOT/repo"
  git init -q -b feature "$REPO"
  git -C "$REPO" config user.email "wrong@example.com"
  git -C "$REPO" config user.name "Test User"
  git -C "$REPO" commit -q --allow-empty -m init
  git -C "$REPO" remote add origin "https://example.com/repo.git"
}

@test "internal-terms uses tool_input.cwd when top-level cwd is absent" {
  local hook payload log
  make_repo
  hook="$REPO_ROOT/tools/claude-hooks/pre-tool-use-internal-terms.sh"
  payload="$(jq -cn --arg cwd "$REPO" \
    '{tool_name:"Bash", tool_input:{command:"git push origin main", cwd:$cwd}}')"
  HOME="$TEST_HOME" run bash "$hook" <<<"$payload"
  [ "$status" -eq 0 ]
  log="$(cat "$TEST_HOME/.claude/hooks/hook-audit.log")"
  [[ "$log" == *"not-github"* ]]
  [[ "$log" != *"cwd-missing"* ]]
}
