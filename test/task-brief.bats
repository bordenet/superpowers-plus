#!/usr/bin/env bats

# Behavioral tests for skills/engineering/subagent-driven-development/scripts/task-brief.
# Covers the plan-scoped-workspace port: task-brief passes PLAN_FILE through
# to sdd-workspace so its default OUTFILE lands under the plan-scoped dir
# (.superpowers/sdd/<plan-basename>/task-<N>-brief.md) instead of the old
# shared .superpowers/sdd/ dir.
#
# NOTE on the "old 2-arg form" case below: task-brief's own arg-count check
# already requires a minimum of 2 args (PLAN_FILE, TASK_NUMBER) as read from
# the script today, so an old-style 2-arg call (TASK_NUMBER OUTFILE, no
# PLAN_FILE) does NOT trip the "usage: ..." arg-count message -- it still
# satisfies the count check, then fails one step later because the value in
# the PLAN_FILE slot (e.g. a bare task number) is not a real file. Verified
# by direct invocation rather than assumed; see the final report for detail.

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
SCRIPT="$REPO_ROOT/skills/engineering/subagent-driven-development/scripts/task-brief"

setup() {
    # Physical path up front -- see sdd-workspace.bats for why (macOS
    # /var/folders symlink vs `git rev-parse --show-toplevel`'s physical
    # output).
    SANDBOX="$(cd "$BATS_TEST_TMPDIR" && pwd -P)/repo"
    mkdir -p "$SANDBOX"
    cd "$SANDBOX"
    git init -q -b main
    git config user.email "test@example.com"
    git config user.name "Test"

    cat > plan.md <<'EOF'
# Plan

## Task 1
Do the first thing.
More detail.

## Task 2
Do the second thing.
EOF
}

@test "task-brief: old 2-arg form (missing PLAN_FILE) -> exit 2, error names the bad plan-file value" {
    run bash "$SCRIPT" 3 outfile.md
    [ "$status" -eq 2 ]
    [[ "$output" == *"no such plan file: 3"* ]]
}

@test "task-brief: 0 args -> exit 2 with usage message" {
    run bash "$SCRIPT"
    [ "$status" -eq 2 ]
    [[ "$output" == *"usage: task-brief PLAN_FILE TASK_NUMBER"* ]]
}

@test "task-brief: PLAN_FILE N (valid) writes the brief under the plan-scoped dir" {
    run bash "$SCRIPT" plan.md 1
    [ "$status" -eq 0 ]

    expected="$SANDBOX/.superpowers/sdd/plan/task-1-brief.md"
    [[ "$output" == "wrote ${expected}: "*"lines" ]]
    [ -f "$expected" ]
    [[ "$(cat "$expected")" == *"Task 1"* ]]
    [[ "$(cat "$expected")" == *"Do the first thing."* ]]
    [[ "$(cat "$expected")" != *"Task 2"* ]]
}

@test "task-brief: PLAN_FILE N shares the workspace's .gitignore, not a per-task one" {
    run bash "$SCRIPT" plan.md 2
    [ "$status" -eq 0 ]
    [ -f "$SANDBOX/.superpowers/sdd/.gitignore" ]
    [ "$(cat "$SANDBOX/.superpowers/sdd/.gitignore")" = "*" ]
}

@test "task-brief: Task 6 stops before sibling 6b even with a plain Task notes heading" {
    cat > plan.md <<'PLAN'
## Task 6: Configure
### Task notes
Keep this.
## Task 6b: Publish
Leave this out.
PLAN
    run bash "$SCRIPT" plan.md 6 "my brief.md"
    [ "$status" -eq 0 ]
    [ "$output" = "wrote my brief.md: 3 lines" ]
    [ "$(cat "my brief.md")" = $'## Task 6: Configure\n### Task notes\nKeep this.' ]
}

@test "task-brief: last task inherits the plan header and stops before peer verification" {
    cat > "my plan.md" <<'PLAN'
# Migration
## Constraints
Use the existing schema.

## Task 1: Prepare
Create fixtures.
## Task 2: Migrate
### Instructions
Run the migration.
```md
## Verification example
```
## Verification
Check the entire plan.
PLAN
    run bash "$SCRIPT" "my plan.md" 2
    [ "$status" -eq 0 ]
    brief="$SANDBOX/.superpowers/sdd/my plan/task-2-brief.md"
    [ "$output" = "wrote $brief: 10 lines" ]
    [ "$(cat "$brief")" = "$(sed -n '1,4p;7,12p' "my plan.md")" ]
}

@test "task-brief: a shallower section ends a task even after a nested instruction" {
    printf '### Task 1\n#### Check\nRun this.\n## Final checks\n' > plan.md
    run bash "$SCRIPT" plan.md 1 brief.md
    [ "$status" -eq 0 ]
    [ "$(cat brief.md)" = $'### Task 1\n#### Check\nRun this.' ]
}

@test "task-brief: an indented sibling cannot become part of the plan header" {
    printf '# Plan\n  ## Task 1\nEarlier work\n   ## Task 2\nDo this\n## Checks\n' > plan.md
    run bash "$SCRIPT" plan.md 2 brief.md
    [ "$status" -eq 0 ]
    [ "$(cat brief.md)" = $'# Plan\n   ## Task 2\nDo this' ]
}

@test "task-brief: a header alone cannot satisfy a missing task" {
    run bash "$SCRIPT" plan.md 3 brief.md
    [ "$status" -eq 3 ]
    [[ "$output" == *"task 3 not found"* ]]
    [ ! -e brief.md ]
}

@test "task-brief: select A1 separately from A10" {
    printf '## Task A1: First\n## Task A10: Later\n' > plan.md
    run bash "$SCRIPT" plan.md A1
    [ "$status" -eq 0 ]
    [ "$(cat .superpowers/sdd/plan/task-A1-brief.md)" = "## Task A1: First" ]
}

@test "task-brief: dotted IDs match literally and can be selected independently" {
    printf '## Task 201\n## Task 2\n### Task 2.1: Detail\n## Task 2.10\n' > plan.md
    run bash "$SCRIPT" plan.md 2.1 brief.md
    [ "$status" -eq 0 ]
    [ "$(cat brief.md)" = "### Task 2.1: Detail" ]
}

@test "task-brief: keep deeper letter and dotted substeps but stop at an unrelated deeper task" {
    cat > plan.md <<'PLAN'
## Task 7
### Task 7a
### Task 8
## Task 2
### Task 2.1
### Task 20
PLAN
    run bash "$SCRIPT" plan.md 7 brief.md
    [ "$status" -eq 0 ]
    [ "$(cat brief.md)" = $'## Task 7\n### Task 7a' ]
    run bash "$SCRIPT" plan.md 2 brief.md
    [ "$status" -eq 0 ]
    [ "$(cat brief.md)" = $'## Task 2\n### Task 2.1' ]
}

@test "task-brief: refuse a brief when an unclosed fence hides its end" {
    printf '## Task 1\n```bash\nexample\n## Task 2\n' > plan.md
    run bash "$SCRIPT" plan.md 1 brief.md
    [ "$status" -eq 4 ]
    [[ "$output" == *"line 2"*"never closes"* ]]
    [ ! -s brief.md ]
}

@test "task-brief: explain when an unclosed fence hides the requested heading" {
    printf '## Task 1\n```bash\nexample\n## Task 2\n' > plan.md
    run bash "$SCRIPT" plan.md 2 brief.md
    [ "$status" -eq 3 ]
    [[ "$output" == *"line 2"*"never closes"*"task 2 not found"* ]]
    [ ! -s brief.md ]
}

@test "task-brief: keep a closed example intact and warn on a harmless trailing fence" {
    printf '## Task 1\n```md\n## Task 9\n```\nEnd\n```\n' > plan.md
    run bash "$SCRIPT" plan.md 1 brief.md
    [ "$status" -eq 0 ]
    [[ "$output" == *"warning"*"line 6"* ]]
    cmp plan.md brief.md
}

@test "task-brief: four backticks enclose shorter fences and example headings" {
    cat > plan.md <<'PLAN'
## Task 1
````markdown
```sh
## Task 9
```
```` trailing text
## Task 8
`````
End
## Task 2
PLAN
    run bash "$SCRIPT" plan.md 1 brief.md
    [ "$status" -eq 0 ]
    [ "$(cat brief.md)" = "$(head -n 9 plan.md)" ]
}

@test "task-brief: indented tilde fence ignores backticks and closes with whitespace" {
    cat > plan.md <<'PLAN'
## Task 1
   ~~~markdown
```
## Task 9
  ~~~~
End
## Task 2
PLAN
    run bash "$SCRIPT" plan.md 1 brief.md
    [ "$status" -eq 0 ]
    [ "$(cat brief.md)" = "$(head -n 6 plan.md)" ]
}
