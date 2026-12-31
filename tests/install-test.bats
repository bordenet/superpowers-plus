#!/usr/bin/env bats
# Native skill CLI lifecycle and pre-CLI installation migrations.
REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"

setup() {
    export HOME="$BATS_TEST_TMPDIR/profile with spaces"
    export CODEX_DIR="$HOME/.codex" CLAUDE_CONFIG_DIR="$HOME/.claude"
    export CODEX_HOME="$CODEX_DIR" VERBOSE=false
    SCRIPT_DIR="$REPO_ROOT"
    CLI="$CODEX_DIR/superpowers-cli/superpowers-cli.js"
    MIGRATION="$REPO_ROOT/lib/install/retire-legacy.py"
    mkdir -p "$HOME"
    source "$REPO_ROOT/lib/install/logging.sh"
    source "$REPO_ROOT/lib/install/deploy.sh"
}

@test "--help documents skill directories and neutral CLI" {
    run bash "$REPO_ROOT/install.sh" --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"Grok Build"* && "$output" == *"Antigravity"* ]]
    [[ "$output" == *"~/.codex/superpowers-cli/superpowers-cli.js"* ]]
    [[ "$output" == *"~/.claude/skills/"* && "$output" == *"~/.agents/skills/"* ]]
}

@test "--check reports all three targets without creating a profile" {
    run bash "$REPO_ROOT/install.sh" --check --verbose
    [ "$status" -eq 0 ]
    for target in .codex .claude .agents; do
        [[ "$output" == *"$HOME/$target/skills"* ]]
        [[ ! -d "$HOME/$target" ]]
    done
}

@test "CLI runs from installed libraries, supports reinstall and preserves unrelated files on uninstall" {
    install_skill_cli
    [ ! -d "$HOME/.augment" ]
    [ ! -d "$CODEX_DIR/superpowers-cli/lib/install" ]
    run node "$CLI" find-skills
    [ "$status" -eq 0 ]
    touch "$CODEX_DIR/superpowers-cli/lib/custom.js"
    install_skill_cli
    mkdir -p "$CODEX_DIR/superpowers-plus/install-state"
    touch "$CODEX_DIR/superpowers-plus/install-state/skills.manifest"
    run bash "$REPO_ROOT/uninstall.sh" --dry-run
    [ "$status" -eq 0 ]
    [ -f "$CLI" ]
    run bash "$REPO_ROOT/uninstall.sh" --yes
    [ "$status" -eq 0 ]
    [ ! -f "$CLI" ]
    [ ! -f "$CODEX_DIR/superpowers-cli/lib/skill-router.js" ]
    [ -f "$CODEX_DIR/superpowers-cli/lib/custom.js" ]
}

@test "failed CLI validation keeps the previously installed CLI" {
    install_skill_cli
    SCRIPT_DIR="$BATS_TEST_TMPDIR/broken"
    mkdir -p "$SCRIPT_DIR"
    echo '!!!!!' > "$SCRIPT_DIR/superpowers-cli.js"
    run install_skill_cli
    [ "$status" -ne 0 ]
    cmp "$CLI" "$REPO_ROOT/superpowers-cli.js"
}

@test "legacy dry-run and migration preserve unrelated hooks and archive tagged skills" {
    local old="$HOME/.augment"
    mkdir -p "$old/skills/owned" "$old/skills/foreign" "$old/rules"
    printf -- '---\nsource: superpowers-plus\n---\n' > "$old/skills/owned/SKILL.md"
    printf -- '---\nname: user\n---\nsource: superpowers-plus\n' > "$old/skills/foreign/SKILL.md"
    echo custom > "$old/rules/core.always.md"
    cat > "$old/settings.json" <<'JSON'
{"hooks":{"PreToolUse":[{"matcher":"agent","hooks":[
{"type":"command","command":"$HOME/.augment/hooks/pre-tool-use-review-cap.sh","timeout":10000},
{"type":"command","command":"custom"}]}]},"theme":"dark"}
JSON
    run python3 -I "$MIGRATION" "$HOME" --dry-run
    [ "$status" -eq 0 ]
    grep -q 'review-cap' "$old/settings.json"
    [ -f "$old/skills/owned/SKILL.md" ]
    install_skill_cli
    [ ! -d "$old/skills/owned" ]
    [ -f "$old/skills/foreign/SKILL.md" ]
    grep -qx custom "$old/rules/core.always.md"
    grep -q 'source: superpowers-plus' "$HOME"/.superpowers-retired-*/owned/SKILL.md
    python3 - "$old/settings.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
assert data == {"hooks": {"PreToolUse": [{"matcher":"agent","hooks":[{"type":"command","command":"custom"}]}]}, "theme":"dark"}
PY
}

@test "legacy migration does not follow symlinks or remove customized files" {
    mkdir -p "$HOME/.augment/hooks" "$CODEX_DIR/superpowers-augment" "$HOME/foreign/sample"
    printf -- '---\nsource: superpowers-plus\n---\n' > "$HOME/foreign/sample/SKILL.md"
    ln -s "$HOME/foreign" "$HOME/.augment/skills"
    echo custom > "$HOME/.augment/hooks/pre-tool-use-review-cap.sh"
    echo custom > "$CODEX_DIR/superpowers-augment/superpowers-augment.js"
    python3 -I "$MIGRATION" "$HOME"
    grep -qx custom "$HOME/.augment/hooks/pre-tool-use-review-cap.sh"
    grep -qx custom "$CODEX_DIR/superpowers-augment/superpowers-augment.js"
    [ -f "$HOME/foreign/sample/SKILL.md" ]
}

@test "installer refreshes only the exact retired TODO honeypot" {
    source "$REPO_ROOT/lib/install/migrate.sh"
    export TODO_FILE_PATH="$HOME/my-real-tasks.md"
    # Keep the test profile removable even when immutable flags are available.
    chflags() { :; }
    chattr() { :; }
    mkdir -p "$CODEX_DIR"
    local file="$CODEX_DIR/TODO.md"
    sed -e 's/superpowers-cli/superpowers-augment/g' \
        -e 's/echo >, or direct file edits/echo >, save-file, or str-replace-editor/' \
        "$REPO_ROOT/tools/honeypot-content.txt" > "$file"
    cp "$file" "$HOME/custom"
    echo 'custom' >> "$HOME/custom"
    deploy_todo_honeypot
    cmp "$file" "$REPO_ROOT/tools/honeypot-content.txt"
    mv -f "$HOME/custom" "$file"
    deploy_todo_honeypot
    grep -qx custom "$file"
}

@test "Codex name collision survives reinstall and uninstall while Claude and shared copies stay managed" {
    SKILLS_DIR="$CODEX_DIR/skills"
    CLAUDE_SKILLS_DIR="$HOME/.claude/skills"
    AGENT_SKILLS_DIR="$HOME/.agents/skills"
    SCRIPT_DIR="$BATS_TEST_TMPDIR/fixture"
    mkdir -p "$SKILLS_DIR/sp-debug" "$SCRIPT_DIR/skills/debug"
    local third_party="$SKILLS_DIR/sp-debug/SKILL.md"
    printf -- '---\nname: sp-debug\nsource: other\n---\nsource: superpowers-plus\n' > "$third_party"
    cp "$third_party" "$HOME/expected"
    printf -- '---\nname: debug\nsource: superpowers-plus\nagent_skill: true\ntriggers: ["/sp-debug"]\n---\n' > "$SCRIPT_DIR/skills/debug/skill.md"
    install_skills
    install_skills
    cmp "$third_party" "$HOME/expected"
    [ -f "$CLAUDE_SKILLS_DIR/sp-debug/skill.md" ]
    [ -f "$AGENT_SKILLS_DIR/sp-debug/SKILL.md" ]
    run bash "$REPO_ROOT/uninstall.sh" --yes
    [ "$status" -eq 0 ]
    cmp "$third_party" "$HOME/expected"
    [ ! -d "$CLAUDE_SKILLS_DIR/sp-debug" ]
    [ ! -d "$AGENT_SKILLS_DIR/sp-debug" ]
}

@test "uninstall reads CRLF ownership across all roots and keeps unrelated manifest matches" {
    local state="$CODEX_DIR/superpowers-plus/install-state" client
    mkdir -p "$state"
    printf 'managed\nforeign\n' > "$state/skills.manifest"
    for client in .codex .claude .agents; do
        mkdir -p "$HOME/$client/skills/"{managed,foreign}
        printf -- '---\r\nname: managed\r\nsource: superpowers-plus\r\n---\r\n' > "$HOME/$client/skills/managed/SKILL.md"
        printf -- '---\nname: foreign\nsource: superpowers-overlay\n---\nsource: superpowers-plus\n' > "$HOME/$client/skills/foreign/skill.md"
    done
    run bash "$REPO_ROOT/uninstall.sh" --yes
    [ "$status" -eq 0 ]
    for client in .codex .claude .agents; do
        [ ! -d "$HOME/$client/skills/managed" ]
        [ -f "$HOME/$client/skills/foreign/skill.md" ]
    done
}

@test "prune never removes other overlays, with or without a manifest" {
    local target="$CODEX_DIR/skills" manifest="$HOME/skills.manifest"
    mkdir -p "$target/other"
    printf -- '---\nsource: superpowers-overlay\n---\n' > "$target/other/skill.md"
    prune_stale_managed_skills "$target" "$manifest" current
    [ -f "$target/other/skill.md" ]
    echo other > "$manifest"
    prune_stale_managed_skills "$target" "$manifest" current
    [ -f "$target/other/skill.md" ]
}
