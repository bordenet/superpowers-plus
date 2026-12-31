#!/usr/bin/env bats

setup() {
    ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd -P)"
    SANDBOX="$(cd "$BATS_TEST_TMPDIR" && pwd -P)"
    export HOME="$SANDBOX/home with spaces" CODEX_HOME
    CODEX_HOME="$HOME/.codex"
    export CODEX_SKILLS_DIR="$CODEX_HOME/skills"
    PROJECT="$SANDBOX/project with spaces"
    mkdir -p "$PROJECT/.ai-guidance" "$HOME/.augment/rules" \
        "$HOME/.claude/hooks" "$CODEX_HOME/hooks" "$CODEX_SKILLS_DIR/fixture-handler"
    git init -q "$PROJECT"
    printf 'Fixture invariants.\n' > "$PROJECT/.ai-guidance/invariants.md"
    printf 'Fixture rules.\n' > "$HOME/.augment/rules/core.md"
    cat > "$CODEX_SKILLS_DIR/fixture-handler/skill.md" <<'SKILL'
---
name: fixture-handler
description: Handle fixture requests
triggers: [fixture-handler]
---
Handle fixture requests.
SKILL
    for name in session-start-rules-integrity.sh user-prompt-submit-skill-router.sh; do
        cp "$ROOT/tools/claude-hooks/$name" "$HOME/.claude/hooks/$name"
        cp "$ROOT/tools/claude-hooks/$name" "$CODEX_HOME/hooks/$name"
    done
    SESSION_INPUT="$(printf '{"hook_event_name":"SessionStart","session_id":"fixture","cwd":"%s","source":"startup","permission_mode":"default"}' "$PROJECT")"
    PROMPT_INPUT="$(printf '{"hook_event_name":"UserPromptSubmit","session_id":"fixture","cwd":"%s","prompt":"fixture-handler","turn_id":"fixture-turn","permission_mode":"default"}' "$PROJECT")"
}

@test "Codex SessionStart returns native JSON context when guidance exists" {
    run "$CODEX_HOME/hooks/session-start-rules-integrity.sh" <<< "$SESSION_INPUT"
    [ "$status" -eq 0 ]
    python3 -c 'import json,sys; d=json.loads(sys.argv[1])["hookSpecificOutput"]; assert d["hookEventName"]=="SessionStart"; assert "rules-file integrity OK" in d["additionalContext"]; assert ".ai-guidance/invariants.md" in d["additionalContext"]' "$output"
}

@test "Claude SessionStart retains its plain-text context" {
    run "$HOME/.claude/hooks/session-start-rules-integrity.sh" <<< "$SESSION_INPUT"
    [ "$status" -eq 0 ]
    [[ "$output" == "[claude-hooks/SessionStart] rules-file integrity OK; invariants at $PROJECT/.ai-guidance/invariants.md" ]]
}

@test "Codex prompt router returns a native JSON advisory" {
    run "$CODEX_HOME/hooks/user-prompt-submit-skill-router.sh" <<< "$PROMPT_INPUT"
    [ "$status" -eq 0 ]
    python3 -c 'import json,sys; d=json.loads(sys.argv[1])["hookSpecificOutput"]; assert d["hookEventName"]=="UserPromptSubmit"; assert "fixture-handler" in d["additionalContext"]' "$output"
}

@test "Codex router leaves Claude cache and metrics untouched" {
    printf '{"version":999,"entries":[]}\n' > "$HOME/.claude/hooks/skill-router-cache.json"
    printf 'Claude metrics sentinel.\n' > "$HOME/.claude/hooks/skill-router-metrics.jsonl"
    cp "$HOME/.claude/hooks/skill-router-cache.json" "$SANDBOX/cache-before"
    cp "$HOME/.claude/hooks/skill-router-metrics.jsonl" "$SANDBOX/metrics-before"
    run "$CODEX_HOME/hooks/user-prompt-submit-skill-router.sh" <<< "$PROMPT_INPUT"
    [ "$status" -eq 0 ]
    cmp "$SANDBOX/cache-before" "$HOME/.claude/hooks/skill-router-cache.json"
    cmp "$SANDBOX/metrics-before" "$HOME/.claude/hooks/skill-router-metrics.jsonl"
    [ -s "$CODEX_HOME/hooks/skill-router-cache.json" ]
    [ -s "$CODEX_HOME/hooks/skill-router-metrics.jsonl" ]
}

@test "installer refreshes only the two registered Codex copies without changing registration" {
    python3 - "$HOME" <<'JSON'
import json,sys,pathlib
h=pathlib.Path(sys.argv[1]); hooks={}
for event,name in [('SessionStart','session-start-rules-integrity.sh'),('UserPromptSubmit','user-prompt-submit-skill-router.sh')]:
    hooks[event]=[{'hooks':[{'type':'command','command':"'"+str(h/'.codex/hooks'/name)+"'"}]}]
hooks['Stop']=[{'hooks':[{'type':'command','command':'echo unrelated'}]}]
(h/'.codex/hooks.json').write_text(json.dumps({'hooks':hooks})+'\n')
JSON
    cp "$CODEX_HOME/hooks.json" "$SANDBOX/registration-before"
    printf 'stale\n' > "$CODEX_HOME/hooks/session-start-rules-integrity.sh"
    printf 'stale\n' > "$CODEX_HOME/hooks/user-prompt-submit-skill-router.sh"
    run bash "$ROOT/setup/install-claude-guardrails.sh"
    [ "$status" -eq 0 ]
    cmp "$SANDBOX/registration-before" "$CODEX_HOME/hooks.json"
    for name in session-start-rules-integrity.sh user-prompt-submit-skill-router.sh; do
        cmp "$ROOT/tools/claude-hooks/$name" "$CODEX_HOME/hooks/$name"
        [ -x "$CODEX_HOME/hooks/$name" ]
    done
}

@test "registered approval hook detects drift and preserves custom policy and registrations" {
    name=pre-tool-use-red-autonomy.sh
    target="$CODEX_HOME/hooks/$name"
    checker="$ROOT/setup/registered-codex-guardrails.py"
    printf '{"hooks":{"PreToolUse":[{"hooks":[{"type":"command","command":"%s"}]}]}}\n' "'$target'" > "$CODEX_HOME/hooks.json"
    cp "$CODEX_HOME/hooks.json" "$SANDBOX/before"
    run python3 -I "$checker"
    [ "$status" -eq 1 ]
    bash "$ROOT/setup/install-claude-guardrails.sh"
    python3 -I "$checker"
    cmp "$target" "$ROOT/tools/codex-hooks/$name"
    cmp "$SANDBOX/before" "$CODEX_HOME/hooks.json"
    printf 'custom\n' > "$target"
    run python3 -I "$checker" --apply
    [ "$status" -eq 1 ]
    [ "$(cat "$target")" = custom ]
}

@test "installer leaves an unregistered Codex copy alone" {
    printf 'unmanaged\n' > "$CODEX_HOME/hooks/session-start-rules-integrity.sh"
    run bash "$ROOT/setup/install-claude-guardrails.sh"
    [ "$status" -eq 0 ]
    [ "$(cat "$CODEX_HOME/hooks/session-start-rules-integrity.sh")" = unmanaged ]
}

@test "Codex upgrades the released push hook and uninstalls only managed entries" {
    name=pre-tool-use-red-autonomy.sh
    target="$CODEX_HOME/hooks/$name"
    git -C "$ROOT" show "90794d4d5c34be27c151bca1fea18ca62d8c5165:tools/codex-hooks/$name" > "$target"
    chmod +x "$target"
    printf '{"hooks":{"PreToolUse":[{"hooks":[{"type":"command","command":"/usr/local/bin/bash %s"},{"type":"command","command":"echo user"}]}]}}\n' "'$target'" > "$CODEX_HOME/hooks.json"
    python3 -I "$ROOT/setup/registered-codex-guardrails.py" --apply
    cmp "$target" "$ROOT/tools/codex-hooks/$name"
    CODEX_RED_HOOK="$target" python3 -B -m unittest discover -s "$ROOT/tests" -p 'codex_push_policy_test.py'
    bash "$ROOT/uninstall.sh" --dry-run
    [ -x "$target" ]
    bash "$ROOT/uninstall.sh" --yes
    [ ! -e "$target" ]
    jq -e '.hooks.PreToolUse[0].hooks == [{"type":"command","command":"echo user"}]' "$CODEX_HOME/hooks.json"
}

@test "Codex purge removes nine registrations and ten shipped scripts without touching user hooks" {
    python3 - "$ROOT" "$CODEX_HOME" <<'PY'
import json, pathlib, shlex, shutil, sys
root, base = map(pathlib.Path,sys.argv[1:])
hooks = {}
for name in ("post-tool-use-verify", "pre-compact-context-ferry", "pre-compact-reinject",
             "pre-tool-use-git-identity", "pre-tool-use-internal-terms", "pre-tool-use-red-autonomy",
             "session-start-rules-integrity", "subagent-stop-claims-evidence",
             "user-prompt-submit-context-ferry", "user-prompt-submit-skill-router"):
    script = base/"hooks"/(name+".sh")
    shutil.copy(root/"tools/claude-hooks"/script.name, script)
    if name != "subagent-stop-claims-evidence":
        event = {"pre-compact":"PreCompact","pre-tool":"PreToolUse","post-tool":"PostToolUse",
                 "user-prompt":"UserPromptSubmit","session-start":"SessionStart"}["-".join(name.split("-")[:2])]
        hooks.setdefault(event, []).append({"hooks":[{"type":"command","command":shlex.quote(str(script))}]})
custom = base/"hooks/pre-tool-use-review-cap.sh"
custom.write_text("my local policy")
user = [{"type":"command","command":cmd} for cmd in (
        "echo note " + shlex.quote(str(script)), shlex.quote(str(custom)), "echo personal")]
hooks["PreToolUse"][0]["hooks"].extend(user)
(base/"hooks.json").write_text(json.dumps({"hooks":hooks,"other":12}))
(base/"expected.json").write_text(json.dumps({"hooks":{"PreToolUse":[{"hooks":user}]},"other":12}))
PY
    cp "$CODEX_HOME/hooks.json" "$SANDBOX/before"
    bash "$ROOT/uninstall.sh" --dry-run --purge
    cmp "$CODEX_HOME/hooks.json" "$SANDBOX/before"
    for _ in 1 2; do
        bash "$ROOT/uninstall.sh" --yes --purge
        diff <(jq -S . "$CODEX_HOME/expected.json") <(jq -S . "$CODEX_HOME/hooks.json")
        [ "$(find "$CODEX_HOME/hooks" -name '*.sh' | wc -l | tr -d ' ')" = 1 ]
        [ "$(cat "$CODEX_HOME/hooks/pre-tool-use-review-cap.sh")" = "my local policy" ]
    done
    cmp "$SANDBOX/before" "$CODEX_HOME"/hooks.json.pre-uninstall.*
}

@test "Codex invalid configuration leaves scripts and registrations intact" {
    echo 'not json' > "$CODEX_HOME/hooks.json"
    run bash "$ROOT/uninstall.sh" --yes
    [ "$status" -ne 0 ]
    [ "$(cat "$CODEX_HOME/hooks.json")" = 'not json' ]
    [ -x "$CODEX_HOME/hooks/session-start-rules-integrity.sh" ]
    [[ "$output" != *"Uninstall Complete"* ]]
}

@test "Codex unregisters missing and old hooks and recognizes interpreter commands" {
    stale=user-prompt-submit-skill-router.sh
    git -C "$ROOT" show "dfab58334ee37b20cc8469f4f0629e976003dd73:tools/claude-hooks/$stale" > "$CODEX_HOME/hooks/$stale"
    old="$CODEX_HOME/hooks/$stale"
    cp "$old" "$SANDBOX/old"
    python3 - "$CODEX_HOME" <<'PY'
import json, pathlib, shlex, sys
base=pathlib.Path(sys.argv[1])
entries = [{"type":"command","command":"/usr/bin/env bash " + shlex.quote(str(base/"hooks"/name))}
           for name in ("pre-tool-use-red-autonomy.sh","user-prompt-submit-skill-router.sh",
                        "session-start-rules-integrity.sh")]
(base/"hooks.json").write_text(json.dumps({"hooks":{"PreToolUse":[{"hooks":entries}]}}))
PY
    bash "$ROOT/uninstall.sh" --yes
    jq -e '.hooks == {}' "$CODEX_HOME/hooks.json"
    cmp "$old" "$SANDBOX/old"
    [ ! -e "$CODEX_HOME/hooks/session-start-rules-integrity.sh" ]
    python3 -I "$ROOT/setup/registered-codex-guardrails.py" --apply
    [ ! -e "$CODEX_HOME/hooks/pre-tool-use-red-autonomy.sh" ]
}
