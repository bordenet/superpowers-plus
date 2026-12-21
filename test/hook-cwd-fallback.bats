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

@test "git-identity uses tool_input.cwd when top-level cwd is absent" {
  local hook payload
  make_repo
  git -C "$REPO" remote set-url origin "https://github.com/example/repo.git"
  cat > "$REPO/AGENTS.md" <<'EOF'
# Test identity

| Context | Email | Git User |
|---------|-------|----------|
| github.com/* | expected@example.com | Test User |
EOF
  hook="$REPO_ROOT/tools/claude-hooks/pre-tool-use-git-identity.sh"
  payload="$(jq -cn --arg cwd "$REPO" \
    '{tool_name:"Bash", tool_input:{command:"git commit -m test", cwd:$cwd}}')"
  HOME="$TEST_HOME" run bash "$hook" <<<"$payload"
  [ "$status" -eq 2 ]
  [[ "$output" == *"identity mismatch"* ]]
}

@test "session-start uses tool_input.cwd when top-level cwd is absent" {
  local hook payload plain
  make_repo
  mkdir -p "$REPO/.ai-guidance"
  printf 'invariants ok\n' > "$REPO/.ai-guidance/invariants.md"
  plain="$TEST_ROOT/plain"
  mkdir -p "$plain"
  hook="$REPO_ROOT/tools/claude-hooks/session-start-rules-integrity.sh"
  payload="$(jq -cn --arg cwd "$REPO" \
    '{hook_event_name:"SessionStart", session_id:"cwd-test", tool_input:{cwd:$cwd}}')"
  HOME="$TEST_HOME" run bash -c 'cd "$1" && exec bash "$2"' _ "$plain" "$hook" <<<"$payload"
  [ "$status" -eq 0 ]
  [[ "$output" == *"integrity OK"* ]]
  [[ "$output" == *"$REPO/.ai-guidance/invariants.md"* ]]
}

@test "pre-compact reinject uses tool_input.cwd when top-level cwd is absent" {
  local hook payload plain
  make_repo
  printf 'REINJECT-MARKER\n' > "$REPO/CLAUDE.md"
  plain="$TEST_ROOT/plain"
  mkdir -p "$plain"
  hook="$REPO_ROOT/tools/claude-hooks/pre-compact-reinject.sh"
  payload="$(jq -cn --arg cwd "$REPO" \
    '{hook_event_name:"PreCompact", session_id:"cwd-test", tool_input:{cwd:$cwd}}')"
  HOME="$TEST_HOME" run bash -c 'cd "$1" && exec bash "$2"' _ "$plain" "$hook" <<<"$payload"
  [ "$status" -eq 0 ]
  [[ "$output" == *"REINJECT-MARKER"* ]]
}

@test "pre-compact context ferry uses tool_input.cwd when top-level cwd is absent" {
  local hook payload plain ferry
  make_repo
  plain="$TEST_ROOT/plain"
  mkdir -p "$plain"
  hook="$REPO_ROOT/tools/claude-hooks/pre-compact-context-ferry.sh"
  payload="$(jq -cn --arg cwd "$REPO" \
    '{hook_event_name:"PreCompact", session_id:"cwd-test", tool_input:{cwd:$cwd}}')"
  HOME="$TEST_HOME" run bash -c 'cd "$1" && exec bash "$2"' _ "$plain" "$hook" <<<"$payload"
  [ "$status" -eq 0 ]
  ferry="$(find "$TEST_HOME" -name 'context-ferry-*.md' -print -quit)"
  [ -n "$ferry" ]
  grep -F "Working directory: $REPO" "$ferry"
}
