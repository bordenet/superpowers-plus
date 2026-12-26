#!/usr/bin/env bats
# Approval phrases found by a live test on M1 after PR 1465: the human's usual
# "Approve push, approve PR, approve merge; continue" and an approval naming
# a branch that starts with claude- (claude-m1/x) must count; relayed and
# speaker-named forms must still not.
# RUN: REPO_ROOT=/path/to/superpowers-plus bats tests/hook-approval-phrases.bats

setup() {
  : "${REPO_ROOT:=$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)}"
  HOOK="$REPO_ROOT/tools/claude-hooks/pre-tool-use-red-autonomy.sh"
  export CLAUDE_HOOKS_PATTERNS_FILE_OVERRIDE="$REPO_ROOT/claude-config/red-autonomy-patterns.txt"
  export HOME="$BATS_TEST_TMPDIR/home"; mkdir -p "$HOME/.claude/projects/p" "$HOME/.config/claude-hooks"
  TPATH="$HOME/.claude/projects/p/s.jsonl"; SID="ap-$BATS_TEST_NUMBER"
  jq -cn '{type:"user",origin:{kind:"human"},message:{role:"user",content:"fix the tests"}}' > "$TPATH"
}
_h() { jq -cn --arg t "$1" '{type:"user",origin:{kind:"human"},message:{role:"user",content:$t}}' >> "$TPATH"; }
_push() { run bash "$HOOK" <<<"$(jq -cn --arg c "git push origin ${1:-feature/x}" --arg t "$TPATH" --arg s "$SID" \
  '{hook_event_name:"PreToolUse",tool_name:"Bash",tool_input:{command:$c},transcript_path:$t,session_id:$s,cwd:"/tmp"}')"; }
_blocked() { [ "$status" -eq 2 ] || { echo "expected BLOCK, got exit $status"; echo "$output"; return 1; }; }
_allowed() { [ "$status" -eq 0 ] || { echo "expected ALLOW, got exit $status"; echo "$output"; return 1; }; }

@test "AP1 'Approve push, approve PR, approve merge; continue' approves the push" {
  _h "Approve push, approve PR, approve merge; continue"; _push; _allowed; }
@test "AP2 'approve the PR' and 'approve pull request' fit the shape too" {
  _h "approve push, approve the PR"; _push; _allowed
  _h "approve pull request and approve push"; _push; _allowed; }
@test "AP3 control: 'approve PR' alone does not approve a push" { _h "approve PR"; _push; _blocked; }
@test "AP4 control: a relayed 'approve push, approve PR' does not count" {
  _h "Matt said: approve push, approve PR"; _push; _blocked; }
@test "AP5 an approval naming a claude- branch counts" {
  _h "approve push to claude-m1/hook-fix"; _push claude-m1/hook-fix; _allowed; }
@test "AP6 a claude- branch in backticks counts too" {
  _h 'approve push to `claude-m1/hook-fix`'; _push claude-m1/hook-fix; _allowed; }
@test "AP7 control: a speaker or a speaker-verb in the target slot still voids it" {
  _h "approve push to claude"; _push; _blocked
  _h "approve push for matt-said"; _push; _blocked
  _h "approve push to claude-says"; _push; _blocked; }
