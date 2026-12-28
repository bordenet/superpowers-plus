#!/usr/bin/env bash
# pre-push-diff-range.sh
#
# Shared push-range resolution, sourced by the pre-push gates that need to
# know which commits are being pushed for a given ref (the code-review gate,
# the IP-scan gate, and the PHR gate). Not needed by the test gate (tests the
# whole working tree, not a specific range) or the branch-flow gate (only
# cares about the target branch name + pushed SHA, not the diff range).
#
# Each gate is invoked as its own process by the composer, so this range
# computation can't be shared via in-process variables the way a single
# monolithic script could -- every gate that needs it sources this file and
# calls resolve_diff_range() once per pushed ref.

# The mirror check and IP gate must agree on the destination. Compare only
# the hostname, never a username or repository path. An unresolved target
# still needs a scan, but a missing origin cannot establish mirror ancestry.
public_push_url() {
    local authority host digest domain
    [[ -n "$1" ]] || return 0
    # An SCP path begins at the colon. Only URL syntax permits a password
    # or port in the authority. Neither may consume an @ in the project path.
    case "$1" in
        *://*) authority=${1#*://}; authority=${authority%%/*} ;;
        *) authority=${1%%[:/]*} ;;
    esac
    authority=${authority##*@}
    host=${authority%%:*}
    # A local path is a mirror. A malformed network URL still needs a scan.
    if [[ -z "$host" ]]; then
        [[ "$1" == *://* && "$1" != file://* ]]
        return
    fi
    host=$(printf '%s' "${host%.}" | LC_ALL=C tr '[:upper:]' '[:lower:]') || return 0
    case "$host" in
        github.com|*.github.com|bitbucket.org|*.bitbucket.org) return 0 ;;
        *.com) ;;
        *) return 1 ;;
    esac
    # Match the hosted glab domain and its SSH subdomains by fingerprint.
    # The public IP policy omits the provider name, including in hook code.
    # An unavailable classifier must not silently skip the audit.
    domain=${host%.com}
    domain=${domain##*.}.com
    digest=$(printf '%s' "$domain" | python3 -I -c '
import hashlib, sys
print(hashlib.sha256(sys.stdin.buffer.read()).hexdigest())
') || return 0
    [[ -n "$digest" ]] || return 0
    [[ "$digest" == "20a83b42cd540c2fcdee61e4f14793ede774fa8258835683a7c8e885a8c270c2" ]]
}

# resolve_push_base_ref <remote_name> [<anchor_sha>]
# Finds the best available ref to diff against: the branch's own upstream
# tracking ref first, then the pushed remote's canonical flow branches, then
# any other known remote's, in that order. Prints the resolved ref name on
# stdout; returns 1 if none exist.
#
# When <anchor_sha> is provided, only refs that are ancestors of that SHA are
# considered. This prevents a stale tracking ref (e.g. origin/fix/foo pointing
# to an old pre-rebase commit that is no longer an ancestor of local HEAD) from
# being chosen -- in that case the ref exists but is not an ancestor of the new
# HEAD, so it would produce a wildly expanded range.
resolve_push_base_ref() {
    local remote_name="$1" anchor_sha="${2:-}"
    local candidate tracking
    tracking="$(git rev-parse --abbrev-ref '@{upstream}' 2>/dev/null || true)"

    for candidate in \
        "$tracking" \
        "$remote_name/dev" "$remote_name/main" "$remote_name/master" \
        origin/dev origin/main origin/master \
        upstream/dev upstream/main upstream/master
    do
        [[ -n "$candidate" ]] || continue
        if git rev-parse --verify "$candidate" >/dev/null 2>&1; then
            if [[ -n "$anchor_sha" ]]; then
                git merge-base --is-ancestor "$candidate" "$anchor_sha" 2>/dev/null || continue
            fi
            echo "$candidate"
            return 0
        fi
    done

    return 1
}

# resolve_diff_range <local_sha> <remote_sha> <remote_name>
# Sets (does not print, so callers keep plain variables rather than a
# subshell-losing command substitution):
#   RANGE               -- the range to diff (A..B for an existing branch, or
#                           a bare SHA when no merge-base could be found)
#   NEW_BRANCH_NO_BASE  -- "true" when RANGE is a bare SHA because no common
#                           ancestor exists; callers must fail closed (treat
#                           the range as code, or enumerate the full history)
#                           rather than trust a single-commit diff-tree, which
#                           would miss earlier commits in the same push.
# shellcheck disable=SC2034  # RANGE and NEW_BRANCH_NO_BASE are output vars consumed by callers after sourcing
resolve_diff_range() {
    local local_sha="$1" remote_sha="$2" remote_name="$3"
    NEW_BRANCH_NO_BASE=false

    if [[ "$remote_sha" == "0000000000000000000000000000000000000000" ]]; then
        # New branch -- find merge-base with the repo's actual workflow base branch.
        local remote_default merge_base
        remote_default="$(resolve_push_base_ref "$remote_name" "$local_sha" || true)"
        if [[ -n "$remote_default" ]]; then
            merge_base=$(git merge-base "$local_sha" "$remote_default" 2>/dev/null || true)
            if [[ -n "$merge_base" ]]; then
                RANGE="$merge_base..$local_sha"
            else
                # No common ancestor -- cannot enumerate only new commits safely.
                RANGE="$local_sha"
                NEW_BRANCH_NO_BASE=true
            fi
        else
            RANGE="$local_sha"
            NEW_BRANCH_NO_BASE=true
        fi
    elif git merge-base --is-ancestor "$remote_sha" "$local_sha" 2>/dev/null; then
        # Normal update: remote tip is a direct ancestor of the new local SHA.
        RANGE="$remote_sha..$local_sha"
    else
        # Force-push / rebased branch: remote_sha is NOT an ancestor of
        # local_sha, so remote_sha..local_sha would span unrelated history.
        # Fall back to merge-base with the canonical flow branch instead.
        # Pass local_sha as anchor so stale tracking refs are skipped.
        local remote_default merge_base
        remote_default="$(resolve_push_base_ref "$remote_name" "$local_sha" || true)"
        if [[ -n "$remote_default" ]]; then
            merge_base=$(git merge-base "$local_sha" "$remote_default" 2>/dev/null || true)
            if [[ -n "$merge_base" ]]; then
                RANGE="$merge_base..$local_sha"
            else
                RANGE="$local_sha"
                NEW_BRANCH_NO_BASE=true
            fi
        else
            RANGE="$local_sha"
            NEW_BRANCH_NO_BASE=true
        fi
    fi
}

# already_reviewed_on_trusted_branch <sha> <remote_name>
#
# True when <sha> is already reachable from origin/main --
# i.e. it already passed every review gate to land there. Content in this
# state needs no second review just because it is being pushed again under a
# different branch name: the common case is a promotion back-sync
# (`chore/sync-dev-with-main`, always cut directly from main's tip per
# AGENTS.md) or a re-push of an already-merged branch. A branch with new
# commits on top of main (e.g. an in-progress hotfix cut from main) is NOT an
# ancestor of main's current tip, so this correctly does not exempt it.
#
# Deliberately does not fetch: relies on the local remote-tracking refs
# already present from the push/PR flow that got here. If those refs are
# stale-behind, the check just fails to exempt (falls back to requiring a
# real sentinel) -- fail-closed, never fail-open.
already_reviewed_on_trusted_branch() {
    local sha="$1" remote_name="$2"
    local ref="$remote_name/main"
    git rev-parse --verify -q "$ref" >/dev/null 2>&1 || return 1
    git merge-base --is-ancestor "$sha" "$ref" 2>/dev/null && return 0
    return 1
}
