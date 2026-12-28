#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# pre-push-ip-scan-gate.sh
#
# Gate 3 scans the commit range for each ref going to a public remote.
# The composer separately requires private mirrors to use audited origin SHAs.
# The code-review gate applies to every destination.
# -----------------------------------------------------------------------------
set -euo pipefail

unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX

REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || true)"
if [[ -z "$REPO_ROOT" ]]; then
    REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fi

# shellcheck source=tools/lib/pre-push-diff-range.sh
source "$REPO_ROOT/tools/lib/pre-push-diff-range.sh"

RED='\033[0;31m'
NC='\033[0m'

REMOTE_NAME="${1:-origin}"

# Prefer the hook destination. Standalone runs resolve the push URL.
REMOTE_URL="${2:-$(git remote get-url --push "$REMOTE_NAME" 2>/dev/null || true)}"
# Required unconditionally, matching the pre-split monolith: this check ran
# regardless of whether the current remote is public, so a private-to-private
# (or unrecognized-origin) push with no audit script still failed closed
# rather than silently skipping. Only the actual SCAN invocation below is
# skipped for private remotes -- the script's presence is not optional.
IP_AUDIT_SCRIPT="$REPO_ROOT/tools/public-repo-ip-check.sh"
if [[ ! -f "$IP_AUDIT_SCRIPT" ]]; then
    echo -e "${RED}Missing tools/public-repo-ip-check.sh — push blocked.${NC}"
    exit 1
fi

if ! public_push_url "$REMOTE_URL"; then
    echo "  [ip-scan-gate] (skipped — private mirror)"
    exit 0
fi

ERRORS=0
while IFS= read -r _line; do
    read -r _ local_sha remote_ref remote_sha <<< "$_line"
    [[ "$local_sha" == "0000000000000000000000000000000000000000" ]] && continue

    resolve_diff_range "$local_sha" "$remote_sha" "$REMOTE_NAME"
    echo "  Checking commits: $RANGE (${remote_ref#refs/heads/})"

    bash "$IP_AUDIT_SCRIPT" --range "$RANGE" || ERRORS=$((ERRORS + 1))
done

exit $(( ERRORS > 0 ? 1 : 0 ))
