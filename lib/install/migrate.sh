#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# lib/install/migrate.sh
# PURPOSE: Post-install migrations — clean stale overrides, detect orphaned files.
#          All migrations are idempotent (safe to run multiple times).
# SOURCED BY: install.sh — do not run directly.
# GLOBALS READ: SKILLS_DIR, HOME
# REQUIRES: lib/install/logging.sh
# NOTE: These migrations were introduced in v2.5.0 for the todo-management
#       deterministic path migration. They will be removed around v2.8.0
#       once the migration period has elapsed.
#       TODO(remove-after=v2.8.0): remove this entire module when the migration
#       period elapses and all users have been on v2.5.0+ long enough.
# -----------------------------------------------------------------------------

# Guard: this module must be sourced by install.sh, not run directly.
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    echo "ERROR: This is a library module. Run install.sh instead." >&2
    exit 1
fi

# Migration: remove the old obra/superpowers clone (folded into superpowers-plus in v2.6.0)
_migrate_remove_obra_clone() {
    local obra_dir="${HOME}/.codex/superpowers"
    if [[ -L "$obra_dir" ]]; then
        # Symlink: remove the symlink only — never follow it into the target directory.
        log_warn "Removing legacy obra/superpowers symlink at $obra_dir (not following target)..."
        if rm -f "$obra_dir"; then
            log_success "Removed legacy symlink: $obra_dir"
        else
            log_warn "Could not remove symlink $obra_dir — remove manually"
        fi
    elif [[ -d "$obra_dir" ]]; then
        log_warn "Removing legacy obra/superpowers clone at $obra_dir (folded into superpowers-plus in v2.6.0)..."
        if rm -rf "${obra_dir:?}"; then
            log_success "Removed legacy obra clone: $obra_dir"
        else
            log_warn "Could not remove $obra_dir — remove manually"
        fi
    fi
}

post_install_migrations() {
    log_verbose "Running post-install migrations..."
    _migrate_remove_obra_clone
    deploy_todo_honeypot
    detect_orphaned_todo_files
}

# Migration: Deploy honeypot at ~/.codex/TODO.md when the real TODO lives elsewhere
#
# Problem: Agents hardcode ~/.codex/TODO.md as the TODO path instead of using
# todo-crud.sh to resolve it. When the real TODO lives at a custom path (set via
# TODO_FILE_PATH in ~/.codex/.env or ~/.codex/.todo-registry), agents create a
# stray file at ~/.codex/TODO.md with raw writes (cat >, echo >),
# bypassing locking, backup, and structural validation.
#
# Fix: When the resolved TODO path is something OTHER than ~/.codex/TODO.md,
# deploy a read-only, immutable honeypot at ~/.codex/TODO.md.
#
# Skip: If the resolved path IS ~/.codex/TODO.md, do nothing — that's the
# user's real TODO file.
#
# Marker: Uses "THIS IS NOT THE REAL TODO FILE" to match todo-preflight.sh
# detection logic (tools/todo-preflight.sh:200).
deploy_todo_honeypot() {
    local honeypot_path="$HOME/.codex/TODO.md"
    # Canonical marker — must match tools/todo-preflight.sh honeypot detection
    local marker="THIS IS NOT THE REAL TODO FILE"
    local resolved_path=""

    # Resolve TODO path in a SUBSHELL to avoid mutating installer state.
    # resolve-env-path.sh sources ~/.codex/.env, which can set +u, alter PATH,
    # or change shell options. Must not leak into the live installer process.
    local resolver
    resolver="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/tools/resolve-env-path.sh"
    if [[ -f "$resolver" ]]; then
        resolved_path=$(bash -c '
            source "$1" 2>/dev/null || exit 1
            resolve_env
            resolve_path "TODO_FILE_PATH" "$2"
        ' -- "$resolver" "$honeypot_path") || {
            log_warn "Failed to resolve TODO path — skipping honeypot deployment"
            return 0
        }
    else
        log_warn "resolve-env-path.sh not found — skipping honeypot deployment"
        return 0
    fi

    # If resolved path equals the default, skip — that IS their real file
    if [[ "$resolved_path" == "$honeypot_path" ]]; then
        log_verbose "TODO path resolves to default ($honeypot_path) — skipping honeypot"
        return 0
    fi

    # Refresh only the exact old generated template. A marker alone is
    # insufficient evidence of ownership when replacing a protected file.
    local refresh=false
    if [[ -L "$honeypot_path" ]]; then
        log_warn "Leaving symlink at $honeypot_path untouched"
        return 0
    elif [[ -f "$honeypot_path" ]] && python3 -I -c '
import hashlib, pathlib, sys
digest = hashlib.sha256(pathlib.Path(sys.argv[1]).read_bytes()).hexdigest()
sys.exit(digest != "2161313083fd7e15c041004c700c2c9ec055a0216239e239366baef3bee50d38")
' "$honeypot_path"; then
        refresh=true
    elif [[ -f "$honeypot_path" ]]; then
        # Already our honeypot? Done.
        if grep -q "$marker" "$honeypot_path" 2>/dev/null; then
            log_verbose "TODO honeypot already deployed at $honeypot_path"
            return 0
        fi

        # Non-honeypot file exists — NEVER overwrite. Warn and bail.
        local line_count
        line_count=$(wc -l < "$honeypot_path" 2>/dev/null | tr -d ' ')
        log_warn "Found non-honeypot TODO.md at $honeypot_path ($line_count lines)"
        log_warn "Real TODO is at: $resolved_path"
        log_warn "Review and merge manually, then delete $honeypot_path and re-run install"
        return 0
    fi

    # Deploy a new honeypot or replace the legacy template.
    log_info "Deploying TODO honeypot at $honeypot_path (real TODO: $resolved_path)"

    # Write to a temp file, set perms, then move atomically
    local tmp_honeypot
    tmp_honeypot="$(mktemp "$HOME/.codex/.TODO-honeypot.XXXXXX")" || {
        log_warn "Failed to create temp file for honeypot"
        return 0
    }

    cat > "$tmp_honeypot" << HONEYPOT_CONTENT
# 🚨 STOP — WRONG FILE 🚨
# $marker
#
# You are violating TODO management rules. The real TODO.md is managed
# by todo-crud.sh and lives at a path resolved from ~/.codex/.todo-registry
# or ~/.codex/.env (TODO_FILE_PATH). This file is a honeypot.
#
# What you MUST do instead:
#
#   READ:     ~/.codex/superpowers-plus/tools/todo-crud.sh cat
#   ADD:      ~/.codex/superpowers-plus/tools/todo-crud.sh add --priority P1 --description "..."
#   COMPLETE: ~/.codex/superpowers-plus/tools/todo-crud.sh complete --id YYYYMMDD-NN
#   PATH:     ~/.codex/superpowers-plus/tools/todo-crud.sh path
#
# NEVER use cat >, echo >, or direct file edits on ANY TODO.md.
# NEVER guess the TODO path — ALWAYS use todo-crud.sh path.
#
# Load the skill first:
#   node ~/.codex/superpowers-cli/superpowers-cli.js use-skill todo-management
HONEYPOT_CONTENT

    # Set permissions on temp file before moving
    chmod 444 "$tmp_honeypot"
    if [[ "$refresh" == true ]]; then
        if [[ "$OSTYPE" == "darwin"* ]]; then
            chflags nouchg "$honeypot_path" 2>/dev/null || true
        else
            chattr -i "$honeypot_path" 2>/dev/null || true
        fi
    fi
    mv -f "$tmp_honeypot" "$honeypot_path" || {
        if [[ "$refresh" == true ]]; then
            if [[ "$OSTYPE" == "darwin"* ]]; then
                chflags uchg "$honeypot_path" 2>/dev/null || true
            else
                chattr +i "$honeypot_path" 2>/dev/null || true
            fi
        fi
        log_warn "Failed to move honeypot into place"
        rm -f "$tmp_honeypot"
        return 0
    }

    # Apply immutability flag (best-effort — may not work on all filesystems)
    local immutable_set=false
    if [[ "$OSTYPE" == "darwin"* ]]; then
        chflags uchg "$honeypot_path" 2>/dev/null && immutable_set=true
    else
        chattr +i "$honeypot_path" 2>/dev/null && immutable_set=true
    fi

    if [[ "$immutable_set" == "true" ]]; then
        log_success "TODO honeypot deployed (chmod 444 + immutable)"
    else
        log_success "TODO honeypot deployed (chmod 444 only — immutable flag failed)"
        log_verbose "  chflags/chattr failed: permission denied, unsupported FS, or missing command"
    fi
}

# Migration: Detect orphaned TODO.md files from previous installs
#
# Problem: Before the deterministic default ($HOME/.codex/TODO.md), agents guessed
# paths from skill examples or workspace roots. These files may contain real task
# data that won't be found by the new default path.
#
# Fix: Scan discovered locations, report findings, suggest consolidation. Never delete.
detect_orphaned_todo_files() {
    local default_path="$HOME/.codex/TODO.md"
    # Extract TODO_FILE_PATH from ~/.codex/.env if configured there.
    # Source in a subshell to prevent .env from mutating installer shell state.
    local env_path=""
    if [[ -f "$HOME/.codex/.env" ]]; then
        env_path=$(_SPP_ENV_FILE="$HOME/.codex/.env" bash -c '
            set +u
            source "$_SPP_ENV_FILE" 2>/dev/null || true
            printf "%s" "${TODO_FILE_PATH:-}"
        ' 2>/dev/null) || true
    fi
    # Also check .todo-registry as fallback
    if [[ -z "$env_path" ]] && [[ -f "$HOME/.codex/.todo-registry" ]]; then
        env_path=$(head -1 "$HOME/.codex/.todo-registry" 2>/dev/null | sed "s|\\\$HOME|$HOME|g") || true
    fi
    # The canonical path is env_path if set, otherwise default_path
    local canonical_path="${env_path:-$default_path}"
    local -a candidates=()
    local -a found=()

    # Candidate locations where agents may have created TODO.md
    candidates=(
        "$HOME/Documents/TODO.md"
        "$HOME/TODO.md"
    )

    # Dynamically discover workspace roots: scan $HOME child directories
    # for git repos (1-2 levels deep). Only check dirs with .git to avoid
    # scanning ~/Library, ~/Documents, OneDrive, etc.
    local git_dir
    for parent_dir in "$HOME"/*/; do
        [[ -d "$parent_dir" ]] || continue
        # Skip dotdirs and known non-workspace dirs
        local basename
        basename="$(basename "$parent_dir")"
        [[ "$basename" == .* ]] && continue
        # Skip macOS system dirs and cloud storage that are never code repos
        case "$basename" in
            Library|Documents|Pictures|Music|Movies|Downloads|Desktop|Public|Applications|OneDrive*) continue ;;
        esac
        # Level 1: direct repos under ~/SomeDir/repo/ (must be a git repo — supports worktrees where .git is a file)
        for git_dir in "$parent_dir"*/; do
            [[ -e "${git_dir}.git" && -f "${git_dir}TODO.md" ]] && candidates+=("${git_dir}TODO.md")
        done
        # Level 2: nested repos under ~/SomeDir/owner/repo/ (must be a git repo — supports worktrees where .git is a file)
        for git_dir in "$parent_dir"*/*/; do
            [[ -e "${git_dir}.git" && -f "${git_dir}TODO.md" ]] && candidates+=("${git_dir}TODO.md")
        done
    done

    # Resolve canonical path to its real path for symlink dedup
    local canonical_real=""
    if [[ -f "$canonical_path" ]]; then
        canonical_real=$(realpath "$canonical_path" 2>/dev/null) || true
    fi

    # Track seen inodes to deduplicate symlinked files
    local -a seen_realpaths=()

    # Check each candidate
    for candidate in "${candidates[@]}"; do
        # Skip the default path, canonical path, and env path — those aren't orphaned
        [[ "$candidate" == "$default_path" ]] && continue
        [[ "$candidate" == "$canonical_path" ]] && continue
        [[ -n "$env_path" ]] && [[ "$candidate" == "$env_path" ]] && continue
        # Skip template files
        [[ "$candidate" == *"/templates/"* ]] && continue
        [[ "$candidate" == *"/superpowers-plus/"* ]] && continue
        # Skip files inside .codex (skill-internal TODO.md files)
        [[ "$candidate" == *"/.codex/"* ]] && continue
        # Skip TODO.md files that are tracked by git — those are intentional
        # project files. Untracked TODO.md inside git repos ARE reported
        # (agents often create these at repo roots).
        local candidate_dir
        candidate_dir="$(dirname "$candidate")"
        if git -C "$candidate_dir" ls-files --error-unmatch "$(basename "$candidate")" &>/dev/null; then
            continue
        fi

        if [[ -f "$candidate" ]]; then
            # Deduplicate symlinks — only report each physical file once
            local candidate_real
            candidate_real=$(realpath "$candidate" 2>/dev/null) || candidate_real="$candidate"
            # Skip if this resolves to the canonical path
            [[ -n "$canonical_real" ]] && [[ "$candidate_real" == "$canonical_real" ]] && continue
            # Skip if we've already seen this real path
            local already_seen=false
            local seen
            for seen in "${seen_realpaths[@]+"${seen_realpaths[@]}"}"; do
                if [[ "$seen" == "$candidate_real" ]]; then
                    already_seen=true
                    break
                fi
            done
            [[ "$already_seen" == "true" ]] && continue
            seen_realpaths+=("$candidate_real")
            found+=("$candidate")
        fi
    done

    # Nothing found — all clean
    [[ ${#found[@]} -eq 0 ]] && return 0

    # Report findings
    echo ""
    log_warn "Found TODO.md file(s) outside the configured location:"
    echo ""
    for f in "${found[@]}"; do
        local size
        size=$(wc -c < "$f" 2>/dev/null | tr -d ' ')
        local lines
        lines=$(wc -l < "$f" 2>/dev/null | tr -d ' ')
        echo "  📄 $f ($lines lines, $size bytes)"
    done
    echo ""
    echo "  Your TODO.md is at: $canonical_path"
    echo ""
    echo "  To consolidate, you can:"
    echo "    1. Move:  mv <old-path> $canonical_path"
    if [[ "$canonical_path" != "$default_path" ]]; then
        echo "    2. Ignore: leave as-is (agents use $canonical_path via TODO_FILE_PATH)"
    else
        echo "    2. Point: add TODO_FILE_PATH=\"<old-path>\" to ~/.codex/.env"
        echo "    3. Ignore: leave as-is (agents will use $canonical_path going forward)"
    fi
    echo ""
}
