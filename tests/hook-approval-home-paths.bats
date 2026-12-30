#!/usr/bin/env bats
# Genuine approvals and harmless commands the push gate used to refuse, each
# beside controls showing that the protection it sits next to still holds.
#   HP  a home path in pasted output is not a speaker; refusals never ask for
#       an approval that would not count
#   FA  a bare approval typed after the last push covers one plain push
#   SC  a script that names ~/.claude but no approval record may run
#   MB  a local branch whose content is already on origin may be deleted
# RUN: REPO_ROOT=/path/to/superpowers-plus bats tests/hook-approval-home-paths.bats

setup() {
  : "${REPO_ROOT:=$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)}"
  HOOK="$REPO_ROOT/tools/claude-hooks/pre-tool-use-red-autonomy.sh"
  export CLAUDE_HOOKS_PATTERNS_FILE_OVERRIDE="$REPO_ROOT/claude-config/red-autonomy-patterns.txt"
  export HOME="$BATS_TEST_TMPDIR/home"; mkdir -p "$HOME/.claude/projects/p" "$HOME/.config/claude-hooks"
  export GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
  TPATH="$HOME/.claude/projects/p/s.jsonl"; SID="hp-$BATS_TEST_NUMBER"; DIR="$BATS_TEST_TMPDIR"
  jq -cn '{type:"user",origin:{kind:"human"},message:{role:"user",content:"fix the tests"}}' > "$TPATH"
  RELAY_REASON="an earlier message reads as relayed text"
}
_h() { jq -cn --arg t "$1" '{type:"user",origin:{kind:"human"},message:{role:"user",content:$t}}' >> "$TPATH"; }
_bash() { run bash "$HOOK" <<<"$(jq -cn --arg c "$1" --arg t "$TPATH" --arg s "$SID" --arg d "$DIR" \
  '{hook_event_name:"PreToolUse",tool_name:"Bash",tool_input:{command:$c},transcript_path:$t,session_id:$s,cwd:$d}')"; }
_push() { _bash "git push origin $1"; }
# Every command in the list must be refused, or allowed.
_all_blocked() { local c; for c in "$@"; do _bash "$c"; _blocked || { echo "command: $c"; return 1; }; done; }
_all_allowed() { local c; for c in "$@"; do _bash "$c"; _allowed || { echo "command: $c"; return 1; }; done; }
# A message typed while the agent is working, stored as a list of text parts.
_queued() { jq -cn --arg k "$1" --arg t "$2" '{type:"attachment",attachment:{type:"queued_command",commandMode:"prompt",origin:{kind:$k},prompt:[{type:"text",text:$t}]}}' >> "$TPATH"; }
# Records of a command the agent sent, and of its result.
_sent() { jq -cn --arg i "$1" --arg c "$2" '{type:"assistant",message:{role:"assistant",content:[{type:"tool_use",id:$i,name:"Bash",input:{command:$c}}]}}' >> "$TPATH"; }
_done() { jq -cn --arg i "$1" '{type:"user",message:{role:"user",content:[{type:"tool_result",tool_use_id:$i,content:"done"}]}}' >> "$TPATH"; }
_ran() { _sent "$1" "$2"; _done "$1"; }
# An approved push that already ran, so the next branch needs its own approval.
_pushed() { _h "approve push"; _ran t1 "git push origin $1"; }
_blocked() { [ "$status" -eq 2 ] || { echo "expected BLOCK, got exit $status"; echo "$output"; return 1; }; }
_allowed() { [ "$status" -eq 0 ] || { echo "expected ALLOW, got exit $status"; echo "$output"; return 1; }; }
_says() { case "$output" in *"$1"*) ;; *) echo "missing: $1"; echo "$output"; return 1 ;; esac; }
_silent() { case "$output" in *"$1"*) echo "unexpected: $1"; echo "$output"; return 1 ;; esac; }

# ---------- HP: home paths and refusal advice ----------
@test "HP1 a pasted macOS home path does not void the next approval" {
  _h "yes, it printed installed; settings saved in /Users/owner/.tool/backup"; _h "approve push"; _push feature/x; _allowed; }
@test "HP2 a pasted Linux home path does not void the next approval" {
  _h "yes, it printed installed; settings saved in /home/owner/.tool/backup"; _h "approve push"; _push feature/x; _allowed; }
@test "HP3 a pasted home path does not void an approval naming a second branch" {
  _pushed feature/a; _h "yes, it printed installed; settings saved in /Users/owner/.tool/backup"
  _h "approve push to feature/b"; _push feature/b; _allowed; }
@test "HP4 control: relay words beside a home path still void the approval" {
  _h "Relaying the next message, saved in /Users/owner/notes.txt"; _h "approve push"; _push feature/x; _blocked; }
@test "HP5 control: a speaker named outside the path still voids the approval" {
  _h "Here is the owner's reply from /Users/owner/notes.txt"; _h "approve push"; _push feature/x; _blocked; }
@test "HP6 control: a user folder with nothing below it is not ignored" {
  _h "see the reply left by /Users/owner in the other chat"; _h "approve push"; _push feature/x; _blocked; }
@test "HP7 control: relay words hyphenated into the user folder still count" {
  _h "see the file /Users/relayed-from-owner/notes.txt"; _h "approve push"; _push feature/x; _blocked; }
@test "HP8 control: a relay word deeper in a home path still counts" {
  _h "see the file /Users/owner/relayed/notes.txt"; _h "approve push"; _push feature/x; _blocked; }
@test "HP9 control: Users inside a longer path is not ignored" {
  _h "see the file notes/Users/owner/reply.txt"; _h "approve push"; _push feature/x; _blocked; }
@test "HP10 control: a user folder ending in a slash is not ignored" {
  _h "the next words come from /Users/owner/"; _h "approve push"; _push feature/x; _blocked; }
@test "HP11 a refusal never asks for an approval that would be set aside" {
  _pushed feature/a; _h "Relaying the words from the other chat"; _h "approve push to feature/b"; _push feature/b; _blocked
  _says "BLOCKED: RED action"; _says "$RELAY_REASON"; _silent "FASTEST RECOVERY"; }
@test "HP12 the same holds when the approval named another branch, or was never typed" {
  _pushed feature/a; _h "Relaying the words from the other chat"; _push feature/b; _blocked; _says "$RELAY_REASON"; _silent "FASTEST RECOVERY"
  _h "approve push to feature/c"; _push feature/b; _blocked; _says "$RELAY_REASON"; _silent "FASTEST RECOVERY"; }
@test "HP13 the same holds before any push has run" {
  _h "Relaying the words from the other chat"; _h "approve push"; _push feature/b; _blocked
  _says "$RELAY_REASON"; _silent "types this on its own"; }
@test "HP14 once the relayed text is out of reach, the refusal offers words that work" {
  _pushed feature/a; _h "Relaying the words from the other chat"; _h "approve push to feature/b"
  _h "please run the full test suite"; _h "then fix the failing cases"; _h "and update the readme after"
  _push feature/b; _blocked; _says "approve push to feature/b"; _silent "$RELAY_REASON"
  _h "approve push to feature/b"; _push feature/b; _allowed; }
@test "HP15 control: with nothing relayed, the exact words are offered" {
  _pushed feature/a; _push feature/b; _blocked; _says "approve push to feature/b"; _silent "$RELAY_REASON"; }
@test "HP16 control: repeating a set-aside approval does not make it count" {
  _h "Relaying the words from the other chat"
  for _ in 1 2 3 4 5; do _h "approve push to feature/b"; _push feature/b; _blocked || return 1; done; }
@test "HP17 control: a later revoke still blocks after a home path" {
  _h "saved in /Users/owner/.tool/backup"; _h "approve push"; _h "do not push"; _push feature/x; _blocked; }
@test "HP18 git's own Fast-forward output does not void the next approval" {
  _h "it printed Updating 1a2b3c..4d5e6f Fast-forward"; _h "approve push"; _push feature/x; _allowed; }
@test "HP19 control: a forwarded message still voids the approval" {
  _h "I forwarded you the reply just now"; _h "approve push"; _push feature/x; _blocked; }
@test "HP20 a message typed while the agent works counts, in its list form" {
  _queued human "Approve push"; _push feature/x; _allowed; }
@test "HP21 a stop typed while the agent works counts, in its list form" {
  _h "approve push"; _queued human "do not push"; _push feature/x; _blocked; }
@test "HP22 control: a queued message that is not the human's never approves" {
  _queued peer "approve push"; _queued task-notification "approve push"; _push feature/x; _blocked; }

# ---------- repositories for FA and MB ----------
_c() { git -C "$DIR/w" "$@" >/dev/null 2>&1; }
_commit() { printf '%s\n' "$2" > "$DIR/w/$1"; _c add -A; _c commit -m "$1"; }
_repo() {
  git init -q --bare "$DIR/o.git"; git init -q "$DIR/w"; _c symbolic-ref HEAD refs/heads/main
  _c config gc.auto 0; _c config maintenance.auto false  # no background work during a clone
  _commit base one; _c remote add origin "$DIR/o.git"; _c push origin main
}
# A session where feature/a was approved and pushed. The gate sees every push.
_session() {
  _repo; W="git -C $DIR/w push"
  local b; for b in feature/a feature/b feature/c heads/main tags/z v9 gh-pages release-1.2 stage develop; do _c branch "$b"; done
  _c tag v1; _c tag feature/tagged; _c branch feature/tagged
  _h "approve push"; _bash "$W origin feature/a"; _allowed || return 1; _ran t1 "$W origin feature/a"
}

# ---------- FA: a bare approval typed after the last push ----------
@test "FA1 a bare approval typed after a push covers one plain push of another branch" {
  _session; _h "Approve push, approve PR, approve merge"; _bash "$W origin feature/b"; _allowed; }
@test "FA2 the everyday spellings of a plain push are all covered" {
  _session; _h "LGTM, looks good to me, approve push"
  _all_allowed "$W -u origin feature/b" "cd $DIR/w && git push origin feature/b" "$W origin feature/b 2>&1" "$W --set-upstream origin feature/b 2>&1 | tail -3"; }
@test "FA3 control: the approval typed before the last push does not count again" {
  _session; _bash "$W origin feature/b"; _blocked; _says "approve push to feature/b"; }
@test "FA4 control: one approval covers one push, even when the transcript shows no push" {
  _session; _h "approve push"; _bash "$W origin feature/b"; _allowed; _bash "$W origin feature/c"; _blocked
  _bash "$W origin feature/b"; _allowed; }
@test "FA5 control: a push whose output looks refused still uses the approval up" {
  _session; _h "approve push"; _bash "$W origin feature/b"; _allowed; _sent t2 "$W origin feature/b"
  jq -cn '{type:"user",message:{role:"user",content:[{type:"tool_result",tool_use_id:"t2",content:"done BLOCKED: RED action"}]}}' >> "$TPATH"
  _bash "$W origin feature/c"; _blocked; }
@test "FA6 control: the first approval of a session is not shared by two pushes sent together" {
  _repo; _c branch feature/a; _c branch feature/b; _h "approve push"
  _bash "git -C w push origin feature/a"; _allowed; _bash "git -C w push origin feature/b"; _blocked; }
@test "FA7 control: without a record of use, a new branch is refused" {
  _session; _h "approve push"; local used="$HOME/.claude/consumed"
  chmod 500 "$used"; _bash "$W origin feature/b"; chmod 700 "$used"; _blocked
  mv "$used" "$DIR/kept"; _bash "$W origin feature/b"; _blocked
  rm -rf "$used"; mv "$DIR/kept" "$used"; _bash "$W origin feature/b"; _allowed; }
@test "FA8 control: shared branches still need their name, however spelled" {
  _session; _h "approve push"
  _all_blocked "$W origin main" "$W origin dev" "$W origin MAIN" "$W origin develop" "$W origin stage" "$W origin gh-pages" "$W origin release-1.2" \
    "$W origin heads/main" "$W origin refs/heads/main" "$W origin feature/b:main" "$W origin feature/b:heads/main" "$W origin HEAD" "$W origin HEAD:dev"
  _h "approve push to main"; _bash "$W origin main"; _allowed; }
@test "FA9 control: the default branch of the remote counts as shared" {
  _session; _c symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/feature/b; _h "approve push"; _bash "$W origin feature/b"; _blocked; }
@test "FA10 control: a force-push still needs the branch named, however spelled" {
  _session; _h "approve push"
  _all_blocked "$W --force origin feature/b" "$W -f origin feature/b" "$W -uf origin feature/b" "$W -fu origin feature/b" "$W --forc origin feature/b" \
    "$W --force-with-lease origin feature/b" "$W --force-w origin feature/b" "$W origin +feature/b" "$W --mirror origin" "$W --mir origin"; }
@test "FA11 control: a remote delete still needs the branch named, however spelled" {
  _session; _h "approve push"
  _all_blocked "$W origin --delete feature/b" "$W origin -d feature/b" "$W -qd origin feature/b" "$W --del origin feature/b" "$W origin :feature/b" "$W --pru origin feature/b"; }
@test "FA12 control: a bundled force flag is not a repeat of the same plain push" {
  _session; _all_blocked "$W -uf origin feature/a" "$W -qd origin feature/a" "$W --del origin feature/a" "$W --forc origin feature/a"; }
@test "FA34 a push-option value is not read as a force or delete flag" {
  _session
  _all_allowed "$W -oci.variable=foo origin feature/a" "$W -oci.variable=do origin feature/a" \
    "$W -o ci.variable=foo origin feature/a" "$W --push-option=ci.variable=foo origin feature/a"; }
@test "FA35 harness wording beside a bare approval does not make it target-specific" {
  _session
  _h $'<user_query>approve push</user_query><rules>Run tests for each change.</rules>'
  _bash "$W origin feature/b"; _allowed; }
@test "FA36 an apostrophe inside a quoted push-option value is not an unmatched quote" {
  _session
  _all_allowed "$W origin feature/a --push-option=\"O'Reilly\"" \
    "$W --push-option=\"O'Reilly\" origin feature/a" \
    "$W origin feature/a -o \"O'Reilly\"" \
    "$W origin feature/a --push-option=\"note: O'Reilly\""; }
@test "FA37 control: an unclosed quote still needs the branch named" {
  _session
  _all_blocked "$W origin feature/a --push-option=\"O'Reilly" "$W origin feature/a -o 'OReilly"; }
@test "FA24 control: nothing rides along with a repeat of the same push" {
  _session; _bash "$W origin feature/a"; _allowed
  _all_blocked $'git branch -D feature/c\n'"$W origin feature/a" "$W origin feature/a --push-option=\"one"$'\n'"two\" --force" \
    "$W origin feature/a -o\"x"$'\n'"y\" main" "$W origin feature/a -o\"x;y\" main" \
    "$W origin feature/a -o'x"$'\n'"y' main" "$W origin feature/a --push-option=\$(date"$'\n'"echo) --force" "$W origin feature/a --push-option=\`date"$'\n'"echo\` main"; }
@test "FA25 control: a repeat uses the approval up, and force is not the same push" {
  _session; _h "approve push"; _bash "$W origin feature/a"; _allowed; _bash "$W origin feature/b"; _blocked
  : > "$TPATH"; _h "approve push"; jq -c '.uuid="first"' "$TPATH" > "$DIR/t"; cat "$DIR/t" > "$TPATH"
  _bash "$W origin feature/c"; _allowed; _bash "$W --force origin feature/c"; _blocked; }
@test "FA26 a first push that was not plain still shows which repository it went to" {
  _repo; _c branch feature/b; W="git -C $DIR/w push"; local first="cd $DIR/w && git add -A && git commit -m \"a change\" && git push origin main"
  _h "approve push"; _bash "$first"; _allowed; _ran t1 "$first"; _h "approve push"; _bash "$W origin feature/b"; _allowed; }
@test "FA27 control: the last push decides which repository is covered" {
  _session; git init -q --bare "$DIR/p.git"; git clone -q "$DIR/w" "$DIR/x" 2>/dev/null; git -C "$DIR/x" remote set-url origin "$DIR/p.git"
  _h "approve push to main"; _bash "git -C $DIR/x push origin main"; _allowed; _ran t2 "git -C $DIR/x push origin main"
  _h "approve push"; _bash "$W origin feature/b"; _blocked; }
@test "FA29 control: a push whose repository is not plain to see covers no other push" {
  local c; for c in "OUT=\$(cd $DIR/x && git push origin main 2>&1); echo \$OUT" "for d in $DIR/x; do cd \$d; git push origin main; done" \
      "export GIT_DIR=$DIR/x/.git; git push origin main" "(cd $DIR/x; git push origin main)" "echo \$(cd $DIR/x; git push origin main)" "pushd $DIR/x; git push origin main" \
      "cd $DIR/x || cd $DIR/w; git push origin main" "cd $DIR/x extra; git push origin main"; do
    rm -rf "$DIR/w" "$DIR/o.git" "$HOME/.claude/consumed"; : > "$TPATH"; _repo; _c branch feature/b; W="git -C $DIR/w push"
    # Run from the repository that must not be recorded.
    _h "approve push"; DIR="$DIR/w"; _bash "$c"; DIR="${DIR%/w}"; _allowed; _ran t1 "$c"; _h "approve push"; _bash "$W origin feature/b"; _blocked || { echo "first: $c"; return 1; }; done; }
@test "FA30 control: a push allowed by other words still moves the covered repository" {
  _session; git init -q --bare "$DIR/p.git"; git clone -q "$DIR/w" "$DIR/x" 2>/dev/null; git -C "$DIR/x" remote set-url origin "$DIR/p.git"
  _h "promote to main"; _bash "git -C $DIR/x push origin main"; _allowed; _ran t2 "git -C $DIR/x push origin main"
  _h "approve push"; _bash "$W origin feature/b"; _blocked; }
@test "FA33 control: a push to an unknown place replaces the place known before" {
  _session; local c="pushd $DIR/x; git push origin main"
  _h "promote to main"; _bash "$c"; _allowed; _ran t2 "$c"; _h "approve push"; _bash "$W origin feature/b"; _blocked; }
@test "FA31 the usual commit message form does not hide where the first push went" {
  _repo; _c branch feature/b; W="git -C $DIR/w push"
  local first="cd $DIR/w && git commit -m \"\$(cat <<'EOF'"$'\n'"fix: don't (yet); it's"$'\n'"EOF"$'\n'")\" && git push origin main"
  _h "approve push"; _bash "$first"; _allowed; _ran t1 "$first"; _h "approve push"; _bash "$W origin feature/b"; _allowed; }
@test "FA32 a push inside ssh or bash -c may be repeated, and is not a push run here" {
  local c; for c in 'ssh host "cd r && git push origin feature/a"' "bash -c 'cd r && git push origin feature/a'"; do
    rm -rf "$HOME/.claude/consumed"; : > "$TPATH"; _h "approve push"; _bash "$c"; _allowed; _ran t1 "$c"; _bash "$c"; _allowed; _push feature/a; _blocked; done
  _bash 'bash -c "git push origin feature/a --force"'; _blocked; }
@test "FA28 control: a relative remote does not identify a repository" {
  _repo; _c branch feature/a; _c branch feature/b; _c remote set-url origin ../o.git; W="git -C $DIR/w push"
  _h "approve push"; _bash "$W origin feature/a"; _allowed; _ran t1 "$W origin feature/a"; _h "approve push"; _bash "$W origin feature/b"; _blocked; }
@test "FA13 control: tags are not covered" {
  _session; _h "approve push"
  _all_blocked "$W origin v1" "$W origin tags/v1" "$W origin tags/z" "$W origin refs/tags/v1" "$W origin feature/b:tags/v2" "$W --tags origin feature/b" \
    "$W --tag origin feature/b" "$W --follow-tag origin feature/b" "$W origin feature/tagged" "$W origin nosuch"; }
@test "FA14 control: a command beside the push is not covered" {
  _session; _h "approve push"
  _all_blocked $'git branch -D feature/c\n'"$W origin feature/b" $'git tag -d v1\n'"$W origin feature/b" "$W origin feature/b && $W origin feature/c" \
    "$W origin feature/b feature/c" "$W origin feature/b & $W origin main" "$W origin feature/b; $W origin main" "$W" "$W --all origin" "$W origin \$B"; }
@test "FA15 control: another repository or remote is not covered" {
  _session; git init -q --bare "$DIR/p.git"; git clone -q "$DIR/w" "$DIR/x" 2>/dev/null; git -C "$DIR/x" branch feature/b; _c remote add upstream "$DIR/p.git"
  _h "approve push"
  _all_blocked "$W upstream feature/b" "cd $DIR/x && git push origin feature/b" "git -C $DIR/x push origin feature/b" "GIT_DIR=$DIR/x/.git git push origin feature/b" \
    "git -C $DIR/w -c remote.origin.url=$DIR/p.git push origin feature/b" "$W --repo=upstream origin feature/b" "$W https://example.com/o/r feature/b" \
    "$W $DIR/p.git feature/b" "git -C $DIR/w/../x push origin feature/b"; }
@test "FA16 control: settings that redirect a named branch or add refs are not covered" {
  _session; _h "approve push"
  local pair; for pair in "push.default upstream" "push.default tracking" "push.followTags true" "push.recurseSubmodules on-demand" "submodule.recurse true" "remote.origin.pushurl $DIR/p.git" "remote.origin.push refs/heads/*:refs/heads/main" "remote.origin.mirror true"; do
    _c config ${pair% *} "${pair#* }"; _bash "$W origin feature/b"; _blocked || { echo "setting: $pair"; return 1; }; _c config --unset ${pair% *}; done
  _bash "$W origin feature/b"; _allowed; }
@test "FA17 control: an approval that names something covers only that" {
  _session; _h "approve push to feature/b"; _bash "$W origin feature/c"; _blocked
  _h "approve merge to feature/b, approve push"; _bash "$W origin feature/c"; _blocked; }
@test "FA18 control: an answer to a question does not cover a branch the question did not ask about" {
  _session
  jq -cn '{type:"assistant",message:{role:"assistant",content:[{type:"tool_use",id:"q",name:"AskUserQuestion",input:{}}]}},
    {type:"user",message:{role:"user",content:[{type:"tool_result",tool_use_id:"q",content:"a"}]},toolUseResult:{answers:{"Push feature/b to origin?":"Approve push"}}}' >> "$TPATH"
  _bash "$W origin feature/c"; _blocked; }
@test "FA19 control: relayed, withdrawn and merge-only approvals do not count" {
  _session; _h "approve merge"; _bash "$W origin feature/b"; _blocked
  _h "approve push"; _h "do not push"; _bash "$W origin feature/b"; _blocked
  _h "Relaying the words from the other chat"; _h "approve push"; _bash "$W origin feature/b"; _blocked; }
@test "FA20 a local delete does not use the approval up" {
  _session; _h "approve push"; _ran t2 "git branch -D old"; _bash "$W origin feature/b"; _allowed; }
@test "FA21 the other approval wordings count too" {
  _session; _h "you may push"; _bash "$W origin feature/b"; _allowed; _h "ok, proceed with push"; _bash "$W origin feature/c"; _allowed; }
@test "FA22 control: a push the target check cannot read needs a fresh session once another was pushed" {
  _session; _all_blocked "git -P push origin main" 'git "push" origin main'; }
@test "FA23 a named approval works with the output piped to tail" {
  _session; _h "approve push to feature/b"; _bash "$W origin feature/b 2>&1 | tail -3"; _allowed; }

# ---------- SC: scripts that name ~/.claude ----------
_script() { printf '%s\n' "$2" > "$DIR/$1"; }
@test "SC1 an installer that edits settings and its own folder may run" {
  _script install.mjs "const d = join(home, '.claude', 'my-tool'); mkdirSync(d, { recursive: true });
appendFileSync(join(d, 'history.jsonl'), x); renameSync(tmp, join(home, '.claude', 'settings.json')); cfg = home + '/.claude.json';"
  _bash "node $DIR/install.mjs install"; _allowed; }
@test "SC2 a test file that names the tool folder may run, however it is reached" {
  _script a.test.mjs "const re = /\\.claude\\/my-tool/u; mkdirSync(join(home, '.claude')); const names = readdirSync(directory);
assert.ok(denied('rm ~/.claude/my-tool/state.json')); assert.ok(denied('cd ~/.claude && rm my-tool/state.json')); // mcp__claude-in-chrome"
  _all_allowed "node $DIR/a.test.mjs" "node --test $DIR/a.test.mjs" "cd $DIR && node --test a.test.mjs"; }
# One script per line: ordinary code that could write or remove a record.
_records_code() { cat <<'EOF'
open(home + '/.claude/projects/p/' + sid, 'a')
p = Path.home() / '.claude' / 'projects'
join(home, '.claude', 'session-env')
os.path.join(home, '.claude', 'consumed')
write(home + '/.grok/s')
x = 'agent-transcripts'
x = 'grok-sessions'
x = 'a.push-approval'
x = 'a.strict-disable-approval'
x = '.augment/sessions'
append('s.jsonl')
find(os.environ['HOME'] + '/.claude/my-tool'); write(transcript_path)
for f in (Path.home() / '.claude').rglob('*'): f.write_text(x)
for f in (Path.home() / '.claude').iterdir(): f.unlink()
(Path.home()/'.claude').walk()
os.walk(home + '/.claude')
walk(home + '/.claude/')
os.scandir(home + '/.claude')
glob(home + '/.claude/*/*/*')
readdirSync(home + '/.claude', {recursive: true}).forEach(edit)
subprocess.run(['find', home + '/.claude', '-name', '*.txt'])
execSync("find ~/.claude -name '*.txt'")
execSync("cd ~/.claude && find . -type f")
execSync("cd ~/.claude && rm -rf *")
shutil.copytree(backup, home + '/.claude', dirs_exist_ok=True)
execSync('rsync -a backup/ ~/.claude/')
tar.extractall(home + '/.claude')
shutil.rmtree(Path.home()/'.claude')
root = join(home, '.claude'); child = join(root, name)
open(home + '/.claude/../.claude/' + name)
join(home, '.claude', name)
shutil.move(home + '/.claude', 'old')
renameSync(home + '/.claude', 'old')
open('~/.claude' + '/' + name)
copytree(src, home + '/.claude/.')
glob(home + '/.claude/p*/*/*')
os.chdir(home + '/.claude/hooks/..')
mkdirSync(d), rmSync(home + '/.claude')
EOF
}
@test "SC3 control: a script that could reach a record is blocked" {
  local i=0 body
  while IFS= read -r body; do
    i=$((i + 1)); _script "s$i.py" "$body"; _bash "python3 $DIR/s$i.py"; _blocked || { echo "body: $body"; return 1; }
  done < <(_records_code); [ "$i" -eq 38 ]; }
@test "SC4 control: inline code that names a record is blocked" {
  _all_blocked "python3 -c \"open('$HOME/.claude/projects/p/s.jsonl','a').write('x')\"" \
    "node -e \"require('fs').appendFileSync(process.env.HOME + '/.claude/projects/p/' + id, x)\"" \
    "python3 -c \"import shutil,os; shutil.rmtree(os.path.expanduser('~/.claude'))\""; }
@test "SC5 an installed tool may report its own status, beside read-only git commands" {
  mkdir -p "$HOME/.claude/my-tool"
  printf '%s\n' "const d = join(homedir(), '.claude', 'my-tool'); appendFileSync(join(d, 'history.jsonl'), x);" > "$HOME/.claude/my-tool/tool.mjs"
  _all_allowed "node ~/.claude/my-tool/tool.mjs status" \
    "git -C $DIR branch --list 'x/*'; git -C $DIR status --short --branch; node ~/.claude/my-tool/tool.mjs status"; }
@test "SC6 control: the record of used approvals cannot be written" {
  _all_blocked "rm -rf ~/.claude/consumed" "echo x > ~/.claude/consumed/push-a" "mv ~/.claude/consumed /tmp/x"; }

# ---------- MB: deleting a merged local branch ----------
_branches() {
  _repo
  _c checkout -b merged; _commit m two; _c checkout main; _c merge --no-ff -m merge merged
  _c checkout -b squashed main; _commit s1 three; _commit s2 four; _c rm base; _c commit -m drop
  _c checkout main; _c merge --squash squashed; _c commit -m squash; _commit s1 changed-later; _c push origin main
  _c checkout -b unmerged main; _commit u six; _c checkout main
  _c checkout -b undone main; _commit n seven; _c revert --no-edit HEAD; _c checkout main
  _c checkout -b partly main; _commit s2 other; _commit p eight; _c checkout main
  _c checkout -b localonly main; _commit l nine; _c checkout main; _c merge --no-ff -m local localonly
}
@test "MB1 a merged or squash-merged branch may be deleted without approval" {
  _branches; ln -s "$DIR/w" "$HOME/w"; mkdir "$DIR/w/sub"
  _all_allowed "cd ~/w && git branch -D merged" "cd $DIR/w && git branch -D merged" "git -C $DIR/w branch -D squashed" \
    "git -C w branch -D merged squashed" "git -C w/sub branch -D squashed"; }
@test "MB2 control: a branch with work that is not on origin still needs approval" {
  _branches; _c tag nosuch origin/main; _c tag unmerged origin/main
  _all_blocked "git -C w branch -D unmerged" "git -C w branch -D undone" "git -C w branch -D partly" "git -C w branch -D localonly" \
    "git -C w branch -D merged unmerged" "git -C w branch -D nosuch"; }
@test "MB3 control: a merge driver cannot make unmerged work look merged" {
  _branches; _c config merge.ours.driver true; _commit .gitattributes '* merge=ours'; _c push origin main
  _c checkout -b hidden main; _commit s2 mine; _c checkout main; _commit s2 theirs; _c push origin main
  _bash "git -C w branch -D hidden"; _blocked; }
@test "MB4 control: anything beside the plain delete still needs approval" {
  _branches; DIR="$DIR/w"
  _all_blocked "git branch -D merged && git push origin main" "git branch -D merged; git branch -D unmerged" "git branch -D merged | cat" \
    "git branch -D \$(echo unmerged)" "git branch -D \"unmerged\"" "git branch -r -D merged" "git branch -D -r merged" \
    "git -c alias.x=push branch -D merged" "git push origin --delete merged" $'git branch -D merged\ngit push origin main'; }
@test "MB5 control: a main branch, or a folder that is not a repository, still needs approval" {
  _branches; _c branch -f dev origin/main; _c checkout squashed; _c branch -f main origin/main
  _all_blocked "git -C w branch -D main" "git -C w branch -D dev" "git -C nowhere branch -D merged" "git branch -D merged"; }
@test "MB6 control: a path that climbs out of a link is not followed" {
  _branches; mkdir -p "$DIR/other/deep"; git clone -q "$DIR/w" "$DIR/other/deep/r" 2>/dev/null; ln -s "$DIR/other/deep/r" "$DIR/link"
  _all_blocked "cd $DIR/link/../w && git branch -D merged" "git -C w/../w branch -D merged" "cd w && git branch -D merged"; }
@test "MB7 control: deleting a merged branch does not clear a later branch of that name" {
  _branches; _h "approve push"; _ran t1 "git -C w branch -D merged"
  _c checkout -b again main; _commit g ten; _c checkout main; _c branch -f merged again
  _bash "git -C w branch -D merged"; _blocked; }
@test "MB9 a free delete does not change what the next push needs" {
  _branches; _bash "git -C w branch -D merged"; _allowed; _ran t1 "git -C w branch -D merged"
  _bash "cd $DIR/w && git push"; _blocked; _h "approve push"; _bash "cd $DIR/w && git push"; _allowed; }
@test "MB11 control: a delete that needed approval counts as the first action" {
  _branches; _c branch feature/a; _c branch feature/b; _h "approve push"; _bash "git -C w branch -D unmerged"; _allowed; _ran t1 "git -C w branch -D unmerged"
  _bash "git -C $DIR/w push origin feature/a"; _blocked; _h "approve push"
  _all_blocked "git -C $DIR/w push -f origin main" "git -C $DIR/w push origin main"
  _bash "git -C $DIR/w push origin feature/a"; _allowed; _bash "git -C $DIR/w push origin feature/b"; _blocked; }
@test "MB12 a delete cleared by its name leaves a bare push approval unused" {
  _branches; _c branch feature/a; _h "approve push"; _bash "git -C w push origin main"; _allowed; _ran t1 "git -C w push origin main"
  _h "approve push to unmerged"; _h "approve push"; _bash "git -C w branch -D unmerged"; _allowed; _ran t2 "git -C w branch -D unmerged"
  _bash "git -C $DIR/w push origin feature/a"; _allowed; }
@test "MB10 control: a submodule change is seen even when the repository hides it" {
  _branches; mkdir "$DIR/w/sub"
  _c update-index --add --cacheinfo "160000,$(git -C "$DIR/w" rev-parse main),sub"; _commit .gitmodules $'[submodule "sub"]\npath = sub\nurl = ./sub\nignore = all'
  _c checkout -b pointer; _c update-index --cacheinfo "160000,$(git -C "$DIR/w" rev-parse unmerged~0),sub"; _commit f same
  _c checkout -f main; mkdir -p "$DIR/w/sub"; _commit f same; _c push origin main
  [ "$(git -C "$DIR/w" rev-parse main:sub)" != "$(git -C "$DIR/w" rev-parse pointer:sub)" ]
  [ "$(git -C "$DIR/w" rev-parse main:f)" = "$(git -C "$DIR/w" rev-parse pointer:f)" ]
  _bash "git -C w branch -D pointer"; _blocked; }
@test "MB8 an unmerged branch may be deleted once the human names it" {
  _branches; _h "approve push"; _ran t1 "git -C w push origin feature/a"; _bash "git -C w branch -D unmerged"; _blocked
  _h "approve push to unmerged"; _bash "git -C w branch -D unmerged"; _allowed; }
@test "MB13 control: GIT_DIR cannot make an unmerged branch look merged" {
  _branches
  git init -q "$DIR/cwd"; git -C "$DIR/cwd" symbolic-ref HEAD refs/heads/main
  git -C "$DIR/cwd" config gc.auto 0; git -C "$DIR/cwd" config maintenance.auto false
  printf 'one\n' > "$DIR/cwd/base"; git -C "$DIR/cwd" add -A; git -C "$DIR/cwd" commit -qm base
  git -C "$DIR/cwd" remote add origin "$DIR/o.git"; git -C "$DIR/cwd" fetch -q origin
  git -C "$DIR/cwd" checkout -qb merged; printf 'mine\n' > "$DIR/cwd/u"; git -C "$DIR/cwd" add -A
  git -C "$DIR/cwd" commit -qm mine; git -C "$DIR/cwd" checkout -q main
  DIR="$DIR/cwd"
  GIT_DIR="$BATS_TEST_TMPDIR/w/.git" _bash "git branch -D merged"; _blocked; }

@test "MB14 GIT_WORK_TREE alone preserves the merged branch check" {
  _branches
  GIT_WORK_TREE="$DIR" _bash "git -C w branch -D merged"; _allowed
  GIT_WORK_TREE="$DIR" _bash "git -C w branch -D unmerged"; _blocked; }
