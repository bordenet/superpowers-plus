#!/usr/bin/env bats
# Tests for export_agent_skills() and _extract_sp_trigger()
# in lib/install/deploy.sh

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
DEPLOY_SH="$REPO_ROOT/lib/install/deploy.sh"

# Source only the functions we need from deploy.sh (skip install machinery)
setup() {
    export TEST_HOME
    TEST_HOME="$(mktemp -d)"
    export HOME="$TEST_HOME"
    export SKILLS_DIR="$TEST_HOME/skills"
    export AGENT_SKILLS_DIR="$TEST_HOME/agents/skills"
    export VERBOSE=false
    mkdir -p "$SKILLS_DIR" "$AGENT_SKILLS_DIR"

    # Minimal stubs so deploy.sh sources cleanly without running installs
    log_info()    { :; }
    log_verbose() { :; }
    log_warn()    { echo "WARN: $*" >&2; }
    log_success() { :; }
    log_error()   { echo "ERROR: $*" >&2; }

    # shellcheck source=../lib/install/deploy.sh
    source "$DEPLOY_SH"
}

teardown() {
    rm -rf "$TEST_HOME"
}

# --- helper: make a minimal skill dir ---
_make_skill() {
    local name="$1" trigger="$2" quote="${3:-double}"
    local dir="$SKILLS_DIR/$name"
    mkdir -p "$dir"
    if [[ "$trigger" == "none" ]]; then
        printf -- "---\nname: %s\nsource: superpowers-plus\nagent_skill: true\ntriggers: []\n---\n" "$name" > "$dir/skill.md"
    elif [[ "$quote" == "single" ]]; then
        printf -- "---\nname: %s\nsource: superpowers-plus\nagent_skill: true\ntriggers: ['%s']\n---\n" "$name" "$trigger" > "$dir/skill.md"
    else
        printf -- "---\nname: %s\nsource: superpowers-plus\nagent_skill: true\ntriggers: [\"%s\"]\n---\n" "$name" "$trigger" > "$dir/skill.md"
    fi
}

# --- _extract_sp_trigger tests ---

@test "_extract_sp_trigger: double-quoted inline array" {
    _make_skill "brainstorming" "/sp-brainstorm"
    result=$(_extract_sp_trigger "$SKILLS_DIR/brainstorming/skill.md")
    [[ "$result" == "/sp-brainstorm" ]]
}

@test "_extract_sp_trigger: single-quoted inline array (Linux compat)" {
    _make_skill "brainstorming" "/sp-brainstorm" single
    result=$(_extract_sp_trigger "$SKILLS_DIR/brainstorming/skill.md")
    [[ "$result" == "/sp-brainstorm" ]]
}

@test "_extract_sp_trigger: block list format" {
    local dir="$SKILLS_DIR/debate"
    mkdir -p "$dir"
    printf -- "---\nname: debate\ntriggers:\n  - /sp-debate\n  - compare approaches\n---\n" > "$dir/skill.md"
    result=$(_extract_sp_trigger "$dir/skill.md")
    [[ "$result" == "/sp-debate" ]]
}

@test "_extract_sp_trigger: no /sp-* trigger returns empty" {
    _make_skill "notrigger" "something else"
    result=$(_extract_sp_trigger "$SKILLS_DIR/notrigger/skill.md")
    [[ -z "$result" ]]
}

@test "_extract_sp_trigger: missing file returns empty" {
    result=$(_extract_sp_trigger "/nonexistent/skill.md")
    [[ -z "$result" ]]
}

# --- export_agent_skills tests ---

@test "export: copies skill and SKILL.md exists in destination" {
    _make_skill "brainstorming" "/sp-brainstorm"
    export_agent_skills "superpowers-plus"
    # SKILL.md must exist (case-insensitive FS: skill.md and SKILL.md are same inode on macOS)
    [[ -f "$AGENT_SKILLS_DIR/sp-brainstorm/SKILL.md" ]]
    # No _skill_tmp.md should be left behind from the two-step rename
    [[ ! -f "$AGENT_SKILLS_DIR/sp-brainstorm/_skill_tmp.md" ]]
}

@test "export: name: field updated to sp-* label (portable python rewrite)" {
    _make_skill "brainstorming" "/sp-brainstorm"
    export_agent_skills "superpowers-plus"
    grep -q "^name: sp-brainstorm$" "$AGENT_SKILLS_DIR/sp-brainstorm/SKILL.md"
}

@test "export: fallback to skill name when no /sp-* trigger, emits warn" {
    _make_skill "notrigger" "none"
    output=$(export_agent_skills "superpowers-plus" 2>&1)
    [[ -f "$AGENT_SKILLS_DIR/notrigger/SKILL.md" ]]
    [[ "$output" == *"No /sp-* trigger"* ]]
}

@test "export: prunes stale sp-* dir when removed from curated list" {
    _make_skill "brainstorming" "/sp-brainstorm"
    # Pre-populate a stale skill with the source: tag
    mkdir -p "$AGENT_SKILLS_DIR/sp-old"
    printf -- "---\nsource: superpowers-plus\n---\n" > "$AGENT_SKILLS_DIR/sp-old/SKILL.md"

    export_agent_skills "superpowers-plus"
    [[ ! -d "$AGENT_SKILLS_DIR/sp-old" ]]
}

@test "export: does not prune user-added skills without source tag" {
    _make_skill "brainstorming" "/sp-brainstorm"
    mkdir -p "$AGENT_SKILLS_DIR/my-custom-skill"
    printf -- "---\nname: my-custom-skill\n---\nsource: superpowers-plus\n" > "$AGENT_SKILLS_DIR/my-custom-skill/SKILL.md"

    export_agent_skills "superpowers-plus"
    [[ -d "$AGENT_SKILLS_DIR/my-custom-skill" ]]
}

@test "export: body examples and other overlays do not opt skills in" {
    mkdir -p "$SKILLS_DIR/sample" "$SKILLS_DIR/overlay"
    printf -- '---\nsource: superpowers-plus\n---\nagent_skill: true\n' > "$SKILLS_DIR/sample/skill.md"
    printf -- '---\nsource: superpowers-overlay\nagent_skill: true\n---\n' > "$SKILLS_DIR/overlay/skill.md"
    export_agent_skills "superpowers-plus"
    [[ ! -d "$AGENT_SKILLS_DIR/sample" && ! -d "$AGENT_SKILLS_DIR/overlay" ]]
}

@test "export: preserves a third-party directory occupying a command name" {
    _make_skill "brainstorming" "/sp-brainstorm"
    mkdir -p "$AGENT_SKILLS_DIR/sp-brainstorm"
    echo custom > "$AGENT_SKILLS_DIR/sp-brainstorm/SKILL.md"
    export_agent_skills "superpowers-plus"
    grep -qx custom "$AGENT_SKILLS_DIR/sp-brainstorm/SKILL.md"
}

@test "export: repeated installation aligns shared name and alias, keeping native skill unchanged" {
    _make_skill "sp-debate" "/sp-debate"
    printf -- '---\nname: debate\nsource: superpowers-plus\nagent_skill: true\ntriggers: ["/sp-debate"]\n---\n' > "$SKILLS_DIR/sp-debate/skill.md"
    export_agent_skills "superpowers-plus"
    export_agent_skills "superpowers-plus"
    grep -qx 'name: sp-debate' "$AGENT_SKILLS_DIR/sp-debate/SKILL.md"
    grep -qx 'name: debate' "$SKILLS_DIR/sp-debate/skill.md"
}

@test "nested source metadata grants no ownership and nested agent_skill cannot opt in" {
    _make_skill "debug" "/sp-debug"
    mkdir -p "$AGENT_SKILLS_DIR/sp-debug" "$SKILLS_DIR/nested"
    printf -- '---\nname: custom\nmetadata:\n  source: superpowers-plus\n---\n' > "$AGENT_SKILLS_DIR/sp-debug/SKILL.md"
    printf -- '---\nsource: superpowers-plus\nmetadata:\n  agent_skill: true\n---\n' > "$SKILLS_DIR/nested/skill.md"
    export_agent_skills superpowers-plus
    grep -qx 'name: custom' "$AGENT_SKILLS_DIR/sp-debug/SKILL.md"
    [ ! -d "$AGENT_SKILLS_DIR/nested" ]
}
