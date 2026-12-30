#!/usr/bin/env bats
# Run with bats tests/hook-codex-notice-matrices.bats. For a staged Codex
# installation, set CODEX_RED_HOOK to its absolute path before running.

setup() {
  hook="${CODEX_RED_HOOK:-$BATS_TEST_DIRNAME/../tools/codex-hooks/pre-tool-use-red-autonomy.sh}"
  [[ -f "$hook" && -r "$hook" ]] || { echo "Missing Codex hook" >&2; return 1; }
  export CLAUDE_HOOKS_PATTERNS_FILE_OVERRIDE="$BATS_TEST_DIRNAME/../claude-config/red-autonomy-patterns.txt"
  unset CLAUDE_HOOKS_BYPASS
}

@test "Codex push scope checks origin, checkout, revision and worktree" {
  CODEX_RED_HOOK="$hook" python3 -B -m unittest discover -s "$BATS_TEST_DIRNAME" -p 'codex_scoped_push_test.py'
}

@test "Codex keeps an unused push approval across unrelated messages" {
  CODEX_RED_HOOK="$hook" python3 -B -m unittest discover -s "$BATS_TEST_DIRNAME" -p 'codex_approval_persistence_test.py'
}

@test "Codex notice provenance: approval matrix with user controls" {
  python3 "$BATS_TEST_DIRNAME/codex_notice_matrix.py" "$hook" approval
}

@test "Codex notice provenance: revocation matrix with user controls" {
  python3 "$BATS_TEST_DIRNAME/codex_notice_matrix.py" "$hook" revocation
}
