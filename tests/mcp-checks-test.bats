#!/usr/bin/env bats
# Exercise the dependency checker through the same entry point as doctor.
REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
MCP_CHECKS="$REPO_ROOT/tools/doctor-modules/mcp-checks.sh"

setup() {
    export HOME="$BATS_TEST_TMPDIR"
    mkdir -p "$HOME/bin"
    cat > "$HOME/bin/claude" <<'STUB'
#!/bin/bash
[[ "$1 $2" == "mcp list" ]] || exit 1
cat "$HOME/servers"
STUB
    chmod +x "$HOME/bin/claude"
    : > "$HOME/servers"
}

_run_mcp_checks() {
    run /bin/bash -c '
        set -euo pipefail
        PATH="$2"
        ERRORS=0 WARNINGS=0
        source "$1"
        _doctor_mcp_checks
        echo "ERRORS=$ERRORS WARNINGS=$WARNINGS"
    ' bash "$MCP_CHECKS" "${1:-$HOME/bin:$PATH}"
    [[ "$status" -eq 0 ]]
}

@test "doctor: missing Claude Code CLI is silently skipped" {
    _run_mcp_checks "$HOME/empty"
    [[ "$output" == "ERRORS=0 WARNINGS=0" ]]
}

@test "doctor: HTTP, SSE and npx servers need no local dependency check" {
    cat > "$HOME/servers" <<'LIST'
Checking MCP server health...
claude.ai docs: https://example.com (HTTP) - connected
events: http://example.com (SSE) - connected
package: npx -y example - connected
LIST
    _run_mcp_checks
    [[ "$output" == "ERRORS=0 WARNINGS=0" ]]
}

@test "doctor: warns on unrecognized list output" {
    echo 'unexpected format' > "$HOME/servers"
    _run_mcp_checks
    [[ "$output" == *"format may have changed"* ]]
    [[ "$output" == *"ERRORS=0 WARNINGS=1"* ]]
}

@test "doctor: reports missing commands without printing extra arguments" {
    cat > "$HOME/servers" <<'LIST'
Checking MCP server health...
global: missing-spp-example-binary --token private-argument - failed
absolute: /nonexistent/spp-binary - failed
LIST
    _run_mcp_checks
    [[ "$output" == *"command not found: missing-spp-example-binary"* ]]
    [[ "$output" == *"binary not found: /nonexistent/spp-binary"* ]]
    [[ "$output" != *"private-argument"* ]]
    [[ "$output" == *"ERRORS=2 WARNINGS=0"* ]]
}

@test "doctor: checks a local Node server entry point and its dependencies" {
    echo '{}' > "$HOME/package.json"
    echo "example: node $HOME/server.js --flag - failed" > "$HOME/servers"
    _run_mcp_checks
    [[ "$output" == *"entry point not found: $HOME/server.js"* ]]
    [[ "$output" == *"node_modules missing at $HOME"* ]]
    [[ "$output" == *"ERRORS=2 WARNINGS=0"* ]]

    mkdir -p "$HOME/node_modules"
    touch "$HOME/server.js" "$HOME/node_modules/.package-lock.json"
    _run_mcp_checks
    [[ "$output" == *"MCP server dependencies intact"* ]]
    [[ "$output" == *"ERRORS=0 WARNINGS=0"* ]]
}
