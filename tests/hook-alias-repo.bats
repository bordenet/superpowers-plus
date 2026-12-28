#!/usr/bin/env bats
# A git alias clears a command only when the hook can tell which repo's config
# will define it: git is the first command, and only -C/-c/-P style options
# precede the alias. Anything else is treated as a push (fail closed).
# RUN: REPO_ROOT=/path/to/superpowers-plus bats tests/hook-alias-repo.bats

setup() {
  : "${REPO_ROOT:=$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)}"
  HOOK="$REPO_ROOT/tools/claude-hooks/pre-tool-use-red-autonomy.sh"
  export CLAUDE_HOOKS_PATTERNS_FILE_OVERRIDE="$REPO_ROOT/claude-config/red-autonomy-patterns.txt"
  export HOME="$BATS_TEST_TMPDIR/home"; mkdir -p "$HOME/.claude/projects/p" "$HOME/.config/claude-hooks"
  TPATH="$HOME/.claude/projects/p/s.jsonl"; SID="al-$BATS_TEST_NUMBER"
  jq -cn '{type:"user",origin:{kind:"human"},message:{role:"user",content:"fix the tests"}}' > "$TPATH"
  A="$BATS_TEST_TMPDIR/a"; B="$BATS_TEST_TMPDIR/b"
  git init -q "$A"; git init -q "$B"
  git -C "$A" config alias.st status
  git -C "$B" config alias.st push
  git -C "$B" config alias.only status
}
_bash() { run bash -c 'cd "$1" && bash "$2"' _ "$A" "$HOOK" <<<"$(jq -cn --arg c "$1" --arg t "$TPATH" --arg s "$SID" --arg w "$A" \
  '{hook_event_name:"PreToolUse",tool_name:"Bash",tool_input:{command:$c},transcript_path:$t,session_id:$s,cwd:$w}')"; }
_blocked() { [ "$status" -eq 2 ] || { echo "expected BLOCK, got exit $status"; echo "$output"; return 1; }; }
_allowed() { [ "$status" -eq 0 ] || { echo "expected ALLOW, got exit $status"; echo "$output"; return 1; }; }

@test "AL1 git -C <repo> uses that repo's alias: a push alias is blocked" { _bash "git -C $B st origin x"; _blocked; }
@test "AL2 git -C <repo> uses that repo's alias: a read alias is allowed" { _bash "git -C $B only --short"; _allowed; }
@test "AL3 chained and relative -C options resolve in order" { _bash "git -C .. -C b st origin x"; _blocked; }
@test "AL4 cd before the alias" { _bash "cd $B && git st origin x"; _blocked; }
@test "AL5 cd in a subshell before the alias" { _bash "(cd $B; git st origin x)"; _blocked; }
@test "AL6 the alias is redefined earlier in the same command" { _bash "cp $B/.git/config .git/config && git st origin x"; _blocked; }
@test "AL7 a shell wrapper after cd" { _bash "cd $B && bash -c 'git st origin x'"; _blocked; }
@test "AL8 GIT_DIR in the environment" { _bash "GIT_DIR=$B/.git git st origin x"; _blocked; }
@test "AL9 --git-dir selects another repo" { _bash "git --git-dir=$B/.git st origin x"; _blocked; }
@test "AL10 -c include.path can define the alias" {
  printf '[alias]\n\tst = push\n' > "$BATS_TEST_TMPDIR/inc"
  _bash "git -c include.path=$BATS_TEST_TMPDIR/inc st origin x"; _blocked; }
@test "AL11 a command substitution can change config first" { _bash "git st \$(cp $B/.git/config .git/config) origin x"; _blocked; }
@test "AL12 -C with an unknown value" { _bash 'git -C "$SOMEWHERE_UNSET" st origin x'; _blocked; }
@test "AL13 inline alias names are case-insensitive, as in git" { git -C "$A" config alias.p push
  _bash "git -c alias.ST=p st origin x"; _blocked; }
@test "AL19 a shell keyword does not hide the alias" {
  git -C "$A" config alias.p push
  _bash "! git p origin x"; _blocked
  _bash "if true; then git p origin x; fi"; _blocked; }
@test "AL20 an inline alias chain stays inline" {
  git -C "$A" config alias.p push
  _bash "git -c alias.go=st -c alias.st=p go origin x"; _blocked; }
@test "AL21 a wrapper operand does not hide git" {
  git -C "$A" config alias.p push
  _bash "timeout 10 git -C $B st origin x"; _blocked
  _bash "nice -n 5 git p origin x"; _blocked
  _bash "env -C $B git st origin x"; _blocked
  _bash "timeout 10 grep git README.md"; _allowed; }
@test "AL22 a later include overrides an inline alias" {
  printf '[alias]\n\tst = push\n' > "$BATS_TEST_TMPDIR/inc"
  _bash "git -c alias.st=status -c include.path=$BATS_TEST_TMPDIR/inc st origin x"; _blocked; }
@test "AL23 an alias chain past the depth cap is a push" {
  for p in a:b b:c c:d d:e e:push; do git -C "$A" config "alias.${p%:*}" "${p#*:}"; done
  _bash "git a origin x"; _blocked; }
@test "AL24 control: -C ~/repo resolves" { mv "$B" "$HOME/b"; _bash "git -C ~/b only --short"; _allowed; }
@test "AL25 a wrapper operand does not hide a shell or eval" {
  _bash "timeout 10 bash -c \"git -C $B st origin x\""; _blocked
  _bash "cd $B && sudo -u me sh -c \"git st\""; _blocked
  _bash "cd $B && nice -n 5 eval git st"; _blocked; }
@test "AL26 other wrapper operand shapes" {
  _bash "timeout .5 git -C $B st"; _blocked
  _bash "timeout \"\$UNSET_VAR\" git -C $B st"; _blocked
  _bash "sudo -u me -g us git -C $B st"; _blocked
  _bash "env -u X FOO=1 git -C $B st"; _blocked
  _bash "echo push origin x | xargs -n 2 git"; _blocked
  _bash "sudo -n git status"; _allowed
  _bash "command -v git"; _allowed; }
@test "AL27 guessing wrapper operands never unblocks a literal push" {
  local c
  for c in 'sudo -n git-push origin x' 'env -i git-send-pack origin x' 'command -p git-push origin x' \
           'env $G push origin x' 'nohup $G push' 'sudo -E $GIT push' 'env -i "$(which git)" push origin x'; do
    _bash "$c"; _blocked
  done; }
@test "AL14 control: a read alias in the current repo" { _bash "git st --short"; _allowed; }
@test "AL15 control: a read alias piped or followed by more commands" {
  _bash "git st --short | head"; _allowed
  _bash "git -P st && echo ok"; _allowed; }
@test "AL16 control: an inline read alias needs no repo" { _bash "cd $B && git -c alias.z=status z"; _allowed; }
@test "AL17 control: built-ins are unaffected by cd" { _bash "cd $B && git status && git log -1"; _allowed; }
@test "AL18 the usual approval phrase still approves the push" {
  jq -cn '{type:"user",origin:{kind:"human"},message:{role:"user",content:"Approve push, approve PR, approve merge; continue"}}' >> "$TPATH"
  _bash "git -C $B st origin feature/x"; _allowed; }
@test "AL28 any other -c can switch on an includeIf that redefines the alias" {
  printf '[alias]\n\tst = push\n' > "$BATS_TEST_TMPDIR/inc"
  git -C "$A" config 'includeIf.hasconfig:remote.*.url:https://example.invalid/**.path' "$BATS_TEST_TMPDIR/inc"
  local u='remote.x.url=https://example.invalid/a'
  [ "$(git -C "$A" -c "$u" config --get alias.st)" = push ]
  _bash "git -c $u st origin x"; _blocked
  _bash "git -c$u st origin x"; _blocked; }
@test "AL29 control: other -c options leave built-ins and inline aliases alone" {
  _bash "git -c user.name=x status"; _allowed
  _bash "git -c user.name=x -c alias.z=status z"; _allowed; }
@test "AL30 the subsection alias form (git 2.54+) is read from config" {
  git -C "$A" config alias.sub.command push
  _bash "git sub origin x"; _blocked
  git -C "$A" config alias.st.command push
  _bash "git st origin x"; _blocked; }
@test "AL31 an inline subsection alias cannot hide behind a repo alias" {
  _bash "git -c alias.st.command=send-pack st origin x"; _blocked
  _bash "git -c alias.st=status -c alias.st.command=push st origin x"; _blocked; }
@test "AL32 control: a read alias in the subsection form is allowed" {
  git -C "$A" config alias.look.command status
  _bash "git look --short"; _allowed; }
