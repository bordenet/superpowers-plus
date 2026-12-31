#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# Script: uninstall.sh
# PURPOSE: Remove superpowers-plus skills, tools, templates, CLI,
#          and source registration. Leaves runtime data intact unless --purge.
# USAGE:   ./uninstall.sh [--dry-run] [--yes] [--purge] [--verbose]
# VERSION: 1.0.0
# PLATFORM: macOS, Linux, WSL
# NOTE:    Pragmatic shell uninstaller. NOT transactional — re-run to resume.
# -----------------------------------------------------------------------------
set -euo pipefail

VERSION="1.0.0"

# --- Shell & Bash Version Guard ---
if [ -z "${BASH_VERSION:-}" ]; then
    echo "ERROR: This script requires bash." >&2
    echo "  Fix: bash uninstall.sh $*" >&2
    exit 1
fi
if [ "${BASH_VERSINFO[0]}" -lt 4 ]; then
    echo "ERROR: bash ${BASH_VERSION} is too old — need bash 4+." >&2
    if [[ "$OSTYPE" == "darwin"* ]]; then
        echo "  macOS fix: brew install bash && /opt/homebrew/bin/bash uninstall.sh" >&2
    else
        echo "  Linux fix: sudo apt install bash" >&2
    fi
    exit 1
fi

# --- Configuration and CRLF repair ---
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -f "$SCRIPT_DIR/lib/install/repair-crlf.py" ]] && command -v python3 >/dev/null 2>&1; then
    _crlf_repairs="$(cd "$SCRIPT_DIR" && python3 lib/install/repair-crlf.py --top-level)"
    if [[ "$_crlf_repairs" != 0 ]]; then
        export _SPP_CRLF_RESTART=1
        exec "$BASH" "$SCRIPT_DIR/uninstall.sh" "$@"
    fi
fi
unset _crlf_repairs _SPP_CRLF_RESTART

CODEX_DIR="${HOME}/.codex"
ENV_FILE="${CODEX_DIR}/.env"
SKILLS_DIR="${CODEX_DIR}/skills"
CLAUDE_SKILLS_DIR="${HOME}/.claude/skills"
AGENT_SKILLS_DIR="${HOME}/.agents/skills"
CLAUDE_DESKTOP_ZIP_DIR="${HOME}/superpowers-plus-claude-desktop"
INSTALL_STATE_DIR="${CODEX_DIR}/superpowers-plus/install-state"
MANAGED_DIR="${CODEX_DIR}/superpowers-plus"
CLI_DIR="${CODEX_DIR}/superpowers-cli"
OBRA_DIR="${CODEX_DIR}/superpowers"
TEMPLATES_DIR="${CODEX_DIR}/templates"
SOURCE_VAR="SPP_SOURCE_DIR"

# --- Options ---
DRY_RUN=false
YES=false
PURGE=false
VERBOSE=false

# --- Colors ---
if [[ -t 1 ]]; then
    RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[0;33m'
    BLUE='\033[0;34m'; NC='\033[0m'
else
    RED='' GREEN='' YELLOW='' BLUE='' NC=''
fi

log_info()    { printf '%b\n' "${BLUE}[INFO]${NC} $*"; }
log_success() { printf '%b\n' "${GREEN}[OK]${NC}   $*"; }
log_warn()    { printf '%b\n' "${YELLOW}[WARN]${NC} $*"; }
log_error()   { printf '%b\n' "${RED}[ERR]${NC}  $*" >&2; }
log_verbose() { [[ "$VERBOSE" == "true" ]] && printf '%b\n' "${BLUE}[DEBUG]${NC} $*" || true; }
error_exit()  { log_error "$*"; exit 1; }

# --- Strict basename validation (allowlist: alnum, hyphen, underscore, dot) ---
is_safe_name() {
    local name="$1"
    [[ -n "$name" ]] && [[ "$name" =~ ^[a-zA-Z0-9._-]+$ ]]
}

# --- Dry-run wrapper ---
run_rm() {
    local target="$1"
    if [[ "$DRY_RUN" == "true" ]]; then
        log_info "[DRY-RUN] Would remove: $target"
    else
        rm -rf -- "${target:?}" 2>/dev/null || log_warn "Failed to remove: $target"
        log_verbose "Removed: $target"
    fi
}

# --- Claude Code integration (hooks, settings.json entries, mirrored commands) ---
# Added 2026-09-21: an end-to-end sandbox test showed these all survived even
# --purge, so "uninstalled" sessions kept running every superpowers hook.
CLAUDE_HOOKS_DIR="${HOME}/.claude/hooks"
CLAUDE_COMMANDS_DIR="${HOME}/.claude/commands"
CLAUDE_SETTINGS="${HOME}/.claude/settings.json"

# Names of the hooks this repo ships. Only these are ever removed, so a user's
# own hooks in the same directory are left alone.
shipped_hook_names() {
    local src="$SCRIPT_DIR/tools/claude-hooks" f
    [[ -d "$src" ]] || return 0
    for f in "$src"/*.sh; do
        # `|| continue`, not `[[ ]] && ...`: with no matches the glob stays
        # literal, the test is false, and as the loop's last command it would
        # make this function return 1 -- aborting uninstall.sh under `set -e`
        # halfway through (after skills are gone, before hooks are).
        [[ -f "$f" ]] || continue
        # The paired strategy adapter unregisters by ownership and preserves
        # customized copies through its own installer below.
        [[ "${f##*/}" == pre-tool-use-review-strategy.sh ]] && continue
        basename "$f"
    done
    return 0
}

# Drop settings.json hook entries that point at a shipped hook; keep everything
# else (the user's own hooks, model, permissions...). Backs the file up first.
unregister_claude_hooks() {
    [[ -f "$CLAUDE_SETTINGS" ]] || return 0
    local names
    names="$(shipped_hook_names | tr '\n' ' ')"
    [[ -n "$names" ]] || { log_warn "Shipped hook list unavailable -- leaving $CLAUDE_SETTINGS untouched"; return 0; }
    if ! command -v python3 >/dev/null 2>&1; then
        log_warn "python3 not found -- remove superpowers hook entries from $CLAUDE_SETTINGS by hand"
        return 0
    fi
    local count
    count="$(SP_NAMES="$names" SP_SETTINGS="$CLAUDE_SETTINGS" SP_WRITE="$([[ "$DRY_RUN" == "true" ]] && echo 0 || echo 1)" python3 - <<'PYEOF'
import json, os, re, shutil, time
path = os.environ["SP_SETTINGS"]
names = set(os.environ["SP_NAMES"].split())
# An entry is ours only if the program it INVOKES is a shipped hook: parse the
# command like a shell (quotes, arguments), skip a leading interpreter, and
# require the invoked path to end exactly in .claude/hooks/<shipped name>.
# Matching the path anywhere in the command deleted user hooks that merely
# mentioned one (e.g. in a --note= argument). Unparseable commands are kept.
import shlex
INTERPRETERS = {"bash", "sh", "zsh", "dash", "env", "/bin/bash", "/bin/sh",
                "/usr/bin/env", "/bin/zsh", "/usr/bin/bash"}
def ours(cmd):
    try:
        tokens = shlex.split(cmd or "")
    except ValueError:
        return False
    while tokens and (tokens[0] in INTERPRETERS or os.path.basename(tokens[0]) in INTERPRETERS
                      or tokens[0].startswith("-")):
        tokens = tokens[1:]
    if not tokens:
        return False
    path = tokens[0]
    parts = path.replace("\\", "/").split("/")
    return len(parts) >= 3 and parts[-3] == ".claude" and parts[-2] == "hooks" and parts[-1] in names
try:
    data = json.load(open(path))
except Exception:
    print("-1"); raise SystemExit(0)
removed = 0
hooks = data.get("hooks")
if isinstance(hooks, dict):
    for event in list(hooks):
        groups = hooks[event] if isinstance(hooks[event], list) else []
        kept_groups = []
        for g in groups:
            entries = g.get("hooks", []) if isinstance(g, dict) else []
            kept = [h for h in entries if not ours(h.get("command", ""))]
            removed += len(entries) - len(kept)
            if kept:
                g["hooks"] = kept
                kept_groups.append(g)
        if kept_groups:
            hooks[event] = kept_groups
        else:
            del hooks[event]
    if not hooks:
        del data["hooks"]
if removed and os.environ["SP_WRITE"] == "1":
    shutil.copy2(path, f"{path}.pre-uninstall.{time.strftime('%Y%m%dT%H%M%S')}")
    with open(path, "w") as fh:
        json.dump(data, fh, indent=2)
        fh.write("\n")
print(removed)
PYEOF
)"
    if [[ "$count" == "-1" ]]; then
        log_warn "Could not parse $CLAUDE_SETTINGS -- left untouched"
    elif [[ "$DRY_RUN" == "true" ]]; then
        log_info "[DRY-RUN] Would unregister $count superpowers hook entr(y/ies) from $CLAUDE_SETTINGS"
    else
        log_success "Unregistered $count superpowers hook entr(y/ies) from settings.json (backup kept beside it)"
    fi
}

remove_claude_integration() {
    log_info "Removing Claude Code hooks, hook registrations and mirrored commands..."
    unregister_claude_hooks
    local name hook_count=0
    while IFS= read -r name; do
        [[ -n "$name" ]] || continue
        is_safe_name "${name%.sh}" || continue
        if [[ -f "${CLAUDE_HOOKS_DIR}/${name}" ]]; then
            run_rm "${CLAUDE_HOOKS_DIR}/${name}"
            hook_count=$((hook_count + 1))
        fi
    done < <(shipped_hook_names)
    log_success "Removed $hook_count Claude hook script(s)"
    # Commands mirrored by tools/claude-commands-mirror.sh carry this exact
    # frontmatter line; anything without it belongs to the user or another tool.
    local cmd cmd_count=0
    if [[ -d "$CLAUDE_COMMANDS_DIR" ]]; then
        for cmd in "$CLAUDE_COMMANDS_DIR"/*.md; do
            [[ -f "$cmd" ]] || continue
            if grep -q '^source: "claude-commands-mirror"' "$cmd" 2>/dev/null; then
                run_rm "$cmd"
                cmd_count=$((cmd_count + 1))
            fi
        done
    fi
    log_success "Removed $cmd_count mirrored Claude command(s)"
    # An `if`, not `[[ ]] && ...`: as a function's last command, a false test
    # would make the function return 1 and abort the caller under `set -e`.
    if [[ -d "${HOME}/.config/claude-hooks" ]]; then
        log_info "Kept ~/.config/claude-hooks/ (your pattern lists; delete by hand if unwanted)"
    fi
}

# sp-* CLI links point into the managed checkout; --purge deletes that
# checkout, so remove only links that resolve into it (never anyone else's).
remove_cli_links() {
    local dir link target removed=0
    # Wrappers single-quote the path, writing an embedded ' as '\''.
    local sq="'"
    local quoted_managed="${MANAGED_DIR//$sq/$sq\\$sq$sq}"
    for dir in /usr/local/bin "$HOME/.local/bin" "$HOME/bin"; do
        [[ -d "$dir" ]] || continue
        for link in "$dir"/sp-*; do
            # Git Bash installs write wrapper scripts instead of symlinks.
            if [[ -f "$link" && ! -L "$link" ]] \
                && grep -qF "# superpowers-plus sp-* wrapper" "$link" 2>/dev/null \
                && grep -qF "exec bash '$quoted_managed/" "$link" 2>/dev/null; then
                run_rm "$link"
                removed=$((removed + 1))
                continue
            fi
            [[ -L "$link" ]] || continue
            target="$(readlink "$link")"
            # Resolve relative targets against the link's own directory,
            # lexically -- by the time this runs the checkout may be gone, so
            # nothing can be cd'd into.
            if [[ "$target" != /* ]]; then
                target="$(python3 -c 'import os,sys;print(os.path.normpath(os.path.join(os.path.dirname(sys.argv[1]),sys.argv[2])))' "$link" "$target" 2>/dev/null || echo "$target")"
            fi
            if [[ "$target" == "$MANAGED_DIR/"* ]]; then
                run_rm "$link"
                removed=$((removed + 1))
            fi
        done
    done
    log_success "Removed $removed sp-* command link(s)"
}

# NOTE: We intentionally do NOT modify ~/.codex/.env during uninstall.
# That file contains MCP server credentials, API keys, and secrets that
# must never be rewritten by an uninstaller. Stale *_SOURCE_DIR entries
# are harmless and will be overwritten on next install.

# --- Check if another overlay provides a shared artifact ---
other_repo_provides() {
    local artifact_type="$1"
    local artifact_name="$2"
    [[ -f "$ENV_FILE" ]] || return 1
    while IFS='=' read -r varname varval; do
        [[ "$varname" == "$SOURCE_VAR" ]] && continue
        [[ "$varname" =~ _SOURCE_DIR$ ]] || continue
        local dir="${varval//\"/}"
        dir="${dir//\'/}"
        [[ -z "$dir" || ! -d "$dir" ]] && continue
        # Derive overlay name from the source dir variable.
        # Convention: *_SOURCE_DIR → the directory basename is the overlay name.
        local overlay_name=""
        overlay_name=$(basename "${dir}" 2>/dev/null) || continue
        [[ -z "$overlay_name" || "$overlay_name" == "." ]] && continue
        local overlay_manifest="${CODEX_DIR}/${overlay_name}/install-state/${artifact_type}.manifest"
        if [[ -f "$overlay_manifest" ]] && grep -qxF "$artifact_name" "$overlay_manifest" 2>/dev/null; then
            return 0
        fi
    done < <(grep '_SOURCE_DIR=' "$ENV_FILE" 2>/dev/null || true)
    return 1
}

# --- Read manifest or fall back to source scan ---
read_manifest() {
    local manifest="$1"
    local fallback_dir="${2:-}"
    local scan_pattern="${3:-skill.md}"
    if [[ -f "$manifest" ]]; then
        while IFS= read -r entry; do
            [[ -z "$entry" ]] && continue
            if is_safe_name "$entry"; then echo "$entry"; else log_warn "Skipping unsafe manifest entry: $entry"; fi
        done < "$manifest"
    elif [[ -n "$fallback_dir" && -d "$fallback_dir" ]]; then
        log_warn "No manifest at $manifest — using source-scan fallback (best-effort)"
        while IFS= read -r found_file; do
            local found_name
            if [[ "$scan_pattern" == "skill.md" ]]; then
                # Skills: parent dir name is the skill name
                found_name="$(basename "$(dirname "$found_file")")"
            else
                # Flat files (rules, tools, templates, modules): filename is the artifact name
                found_name="$(basename "$found_file")"
            fi
            is_safe_name "$found_name" && echo "$found_name"
        done < <(find "$fallback_dir" -name "$scan_pattern" \
            -not -path '*/_archive/*' -not -path '*/.git/*' 2>/dev/null)
    fi
}

# --- Check for remaining overlays ---
check_overlays() {
    local -a remaining=()
    if [[ -f "$ENV_FILE" ]]; then
        while IFS='=' read -r varname _; do
            [[ "$varname" == "$SOURCE_VAR" ]] && continue
            [[ "$varname" =~ _SOURCE_DIR$ ]] || continue
            remaining+=("$varname")
        done < <(grep '_SOURCE_DIR=' "$ENV_FILE" 2>/dev/null || true)
    fi
    if [[ ${#remaining[@]} -gt 0 ]]; then
        echo ""
        log_warn "Other superpowers overlays are still registered:"
        for var in "${remaining[@]}"; do
            log_warn "  $var"
        done
        log_warn "Their skills depend on superpowers-plus. They will stop working."
        log_warn "Uninstall those overlays first, or reinstall superpowers-plus later."
        echo ""
    fi
}

# --- Help ---
show_help() {
    cat << 'EOF'
NAME
    uninstall.sh - Remove superpowers-plus skills, tools, templates, and CLI

SYNOPSIS
    uninstall.sh [OPTIONS]

DESCRIPTION
    Removes all artifacts installed by superpowers-plus. Shared support files
    are preserved if another overlay still provides them.
    Runtime data is NOT removed unless --purge is specified.

OPTIONS
    --dry-run       Show what would be removed without removing anything
    --yes, -y       Skip confirmation prompt
    --purge         Also remove managed checkout, legacy obra clone (if present),
                    and runtime data (doctor-backups, review dirs, session)
    --verbose, -v   Show detailed progress
    --version       Show version
    -h, --help      Show this help

EXAMPLES
    ./uninstall.sh --dry-run           # Preview removal
    ./uninstall.sh --yes               # Remove without confirmation
    ./uninstall.sh --purge --yes       # Full cleanup including runtime data
EOF
    exit 0
}

# --- Argument Parsing ---
while [[ $# -gt 0 ]]; do
    case $1 in
        --dry-run) DRY_RUN=true; shift ;;
        -y|--yes) YES=true; shift ;;
        --purge) PURGE=true; shift ;;
        -v|--verbose) VERBOSE=true; shift ;;
        --version) echo "uninstall.sh version $VERSION"; exit 0 ;;
        -h|--help) show_help ;;
        *) error_exit "Unknown option: $1 (use --help)" ;;
    esac
done

# Non-interactive stdin requires explicit --yes (fail closed; dry-run is exempt)
if [[ ! -t 0 && "$YES" != "true" && "$DRY_RUN" != "true" ]]; then
    echo "Error: stdin is not a terminal. Use --yes for non-interactive uninstall." >&2
    exit 1
fi

# ============================================================================
# Main
# ============================================================================
# True when ZIP has the shape tools/package-for-claude.sh writes, including the
# marker note it puts in every packaged SKILL.md. Must equal PACKAGED_MARKER in
# tools/package-for-claude.sh; test/package-for-claude.bats checks that.
_is_packaged_skill_zip() {
    command -v unzip >/dev/null 2>&1 || return 1
    local base listing line has_skill=0
    base="$(basename "$1" .zip)"
    listing="$(unzip -Z1 "$1" 2>/dev/null)" || return 1
    while IFS= read -r line; do
        [[ "$line" == "$base/"* ]] || return 1
        [[ "$line" == "$base/SKILL.md" ]] && has_skill=1
    done <<< "$listing"
    [[ $has_skill -eq 1 ]] || return 1
    local body
    body="$(unzip -p "$1" "$base/SKILL.md" 2>/dev/null)" || return 1
    [[ "$body" == *"Packaged for Claude Desktop Chat and Cowork"* ]]
}

main() {
    echo ""
    log_info "superpowers-plus uninstaller v${VERSION}"
    echo ""

    # Pre-flight: check if anything is installed
    if [[ ! -d "$INSTALL_STATE_DIR" && ! -d "$MANAGED_DIR" && ! -d "$CLI_DIR" ]]; then
        if [[ ! -d "$SCRIPT_DIR/skills" ]]; then
            log_info "superpowers-plus does not appear to be installed. Nothing to do."
            exit 0
        fi
    fi

    check_overlays

    # Collect what to remove
    local -a skills=() tools=() templates=()
    while IFS= read -r s; do [[ -n "$s" ]] && skills+=("$s"); done < <(
        read_manifest "${INSTALL_STATE_DIR}/skills.manifest" "$SCRIPT_DIR/skills")
    while IFS= read -r t; do [[ -n "$t" ]] && tools+=("$t"); done < <(
        read_manifest "${INSTALL_STATE_DIR}/tools.manifest" "$SCRIPT_DIR/tools" "*")
    while IFS= read -r t; do [[ -n "$t" ]] && templates+=("$t"); done < <(
        read_manifest "${INSTALL_STATE_DIR}/templates.manifest" "$SCRIPT_DIR/templates" "*")

    # Summary
    echo "Will remove:"
    echo "  ${#skills[@]} skill(s) from ~/.codex/skills/, ~/.claude/skills/, and ~/.agents/skills/"
    echo "  ${#tools[@]} tool(s) from ~/.codex/superpowers-plus/tools/"
    echo "  ${#templates[@]} template(s) from ~/.codex/templates/"
    echo "  Skill CLI: ~/.codex/superpowers-cli/"
    if [[ "$PURGE" == "true" ]]; then
        echo "  [PURGE] Managed checkout: ~/.codex/superpowers-plus/"
        [[ -d "$HOME/.codex/superpowers" ]] && echo "  [PURGE] Legacy obra clone (if present): ~/.codex/superpowers/"
        echo "  [PURGE] Runtime: doctor-backups, review dirs, session markers"
        echo "  [PURGE] Claude Desktop ZIPs: ~/superpowers-plus-claude-desktop/"
    fi
    echo ""

    # Confirmation
    if [[ "$YES" != "true" && "$DRY_RUN" != "true" ]]; then
        read -r -p "Proceed with uninstall? [y/N] " answer
        if [[ ! "$answer" =~ ^[Yy] ]]; then
            log_info "Aborted."
            exit 0
        fi
    fi

    # Unregister mandatory adapters before removing any shared runtime.
    # Failure leaves the rest of the installation intact for repair/retry.
    local strategy_installer="$SCRIPT_DIR/setup/install-review-strategy-hooks.py"
    if [[ -f "$strategy_installer" ]]; then
        if command -v python3 >/dev/null 2>&1; then
            if [[ "$DRY_RUN" == "true" ]]; then
                python3 "$strategy_installer" --home "$HOME" --refresh-existing --remove --check
            else
                python3 "$strategy_installer" --home "$HOME" --refresh-existing --remove
            fi
        elif [[ -f "$HOME/.codex/hooks/pre-tool-use-review-strategy.sh" ||
                -f "$HOME/.claude/hooks/pre-tool-use-review-strategy.sh" ]]; then
            error_exit "Python3 is required to unregister native review hooks before uninstall."
        fi
    fi

    # Codex can have registered copies independent of Claude settings.
    local registrar="$SCRIPT_DIR/setup/registered-codex-guardrails.py"
    if [[ -f "$CODEX_DIR/hooks.json" || -d "$CODEX_DIR/hooks" ]]; then
        [[ -f "$registrar" ]] || error_exit "Missing Codex hook registrar. Run uninstall from the full checkout."
        local -a remove_args=(--remove)
        if [[ "$DRY_RUN" == "true" ]]; then remove_args+=(--dry-run); fi
        python3 -I "$registrar" "${remove_args[@]}" || error_exit "Codex hook cleanup failed."
    fi

    # Use the installer's exact, CRLF-aware frontmatter ownership check.
    # A standalone copy without the helper cannot prove skill ownership.
    if [[ -f "$SCRIPT_DIR/lib/install/deploy.sh" ]]; then
        # shellcheck source=lib/install/deploy.sh
        source "$SCRIPT_DIR/lib/install/deploy.sh"
    else
        log_warn "Skill ownership helper unavailable. Leaving skills untouched."
        _agent_skill_owned_by() { return 1; }
    fi

    # Step 1: Remove skills
    log_info "Removing skills..."
    local skill_count=0
    for skill_name in "${skills[@]}"; do
        for target_dir in "$SKILLS_DIR" "$CLAUDE_SKILLS_DIR"; do
            if _agent_skill_owned_by "$target_dir/$skill_name" superpowers-plus; then
                run_rm "$target_dir/$skill_name"
                skill_count=$((skill_count + 1))
            fi
        done
    done
    # _shared/ is deployed separately by install_skills (a support directory
    # skills reference, not a skill), so it is not in the skills list above.
    if other_repo_provides "skills" "_shared"; then
        log_verbose "Keeping _shared/ -- still provided by another overlay"
    else
        for target_dir in "$SKILLS_DIR" "$CLAUDE_SKILLS_DIR"; do
            [[ -d "${target_dir}/_shared" ]] && run_rm "${target_dir}/_shared"
        done
    fi
    log_success "Removed $skill_count skill(s)"

    # Step 1b: Remove shared Agent Skills (~/.agents/skills/)
    # Only removes skills tagged 'source: superpowers-plus' to avoid touching
    # skills installed by overlays or the user directly.
    log_info "Removing shared Agent Skills..."
    local agent_count=0
    if [[ -d "$AGENT_SKILLS_DIR" ]]; then
        for skill_dir in "$AGENT_SKILLS_DIR"/*/; do
            [[ -d "$skill_dir" ]] || continue
            local skill_dir_name
            skill_dir_name="$(basename "$skill_dir")"
            is_safe_name "$skill_dir_name" || continue
            if _agent_skill_owned_by "$skill_dir" superpowers-plus; then
                run_rm "${skill_dir%/}"
                agent_count=$((agent_count + 1))
            fi
        done
    fi
    log_success "Removed $agent_count shared Agent Skills"

    # Older installs may still have a retired CLI and hook registration.
    if [[ -f "$SCRIPT_DIR/lib/install/retire-legacy.py" ]] && command -v python3 >/dev/null; then
        local -a legacy_args=("$HOME")
        if [[ "$DRY_RUN" == "true" ]]; then legacy_args+=(--dry-run); fi
        python3 -I "$SCRIPT_DIR/lib/install/retire-legacy.py" "${legacy_args[@]}"
    fi

    # Step 3: Skip tool removal — tools live in-tree inside the git checkout.
    # They are only removed if --purge is used (which removes the entire checkout).
    # Removing individual tools from a git working tree is destructive and breaks
    # subsequent reinstalls.
    log_info "Skipping tools (in-tree; removed only with --purge)"

    # Step 4: Remove templates
    log_info "Removing templates..."
    local tmpl_count=0
    for tmpl_name in "${templates[@]}"; do
        [[ -e "${TEMPLATES_DIR}/${tmpl_name}" ]] && run_rm "${TEMPLATES_DIR}/${tmpl_name}"
        tmpl_count=$((tmpl_count + 1))
    done
    log_success "Removed $tmpl_count template(s)"

    # Step 5: Remove only CLI files shipped by this checkout. Keep unrelated files.
    if [[ -d "$CLI_DIR" && ! -L "$CLI_DIR" ]]; then
        local src installed
        for src in "$SCRIPT_DIR"/lib/*.js "$SCRIPT_DIR/superpowers-cli.js"; do
            installed="$CLI_DIR/${src#"$SCRIPT_DIR/"}"
            [[ ! -L "$CLI_DIR/lib" && ! -L "$installed" && -f "$installed" ]] || continue
            if cmp -s "$src" "$installed"; then
                run_rm "$installed"
            else
                log_warn "Kept modified file: $installed"
            fi
        done
        if [[ "$DRY_RUN" != "true" ]]; then
            rmdir "$CLI_DIR/lib" "$CLI_DIR" 2>/dev/null || true
        fi
    fi

    # Step 5b: Claude Code integration
    remove_claude_integration

    # Step 6: .env is intentionally left alone (contains MCP credentials)
    log_verbose "Skipping .env — stale $SOURCE_VAR entry is harmless"

    # Step 7: Purge (optional)
    if [[ "$PURGE" == "true" ]]; then
        log_info "Purging managed checkout and runtime data..."
        [[ -d "$OBRA_DIR" ]] && run_rm "$OBRA_DIR"
        [[ -d "$MANAGED_DIR" ]] && run_rm "$MANAGED_DIR"
        [[ -d "${CODEX_DIR}/doctor-backups" ]] && run_rm "${CODEX_DIR}/doctor-backups"
        [[ -d "${CODEX_DIR}/superpowers-review" ]] && run_rm "${CODEX_DIR}/superpowers-review"
        [[ -f "${CODEX_DIR}/.superpowers-session" ]] && run_rm "${CODEX_DIR}/.superpowers-session"
        remove_cli_links
        # Claude Desktop upload ZIPs built by install.sh. Remove the ZIPs, then
        # the folder only if nothing else is in it.
        if [[ -d "$CLAUDE_DESKTOP_ZIP_DIR" ]]; then
            local _zip
            for _zip in "$CLAUDE_DESKTOP_ZIP_DIR"/*.zip; do
                [[ -f "$_zip" ]] || continue
                # Same ownership rule as tools/package-for-claude.sh: remove
                # only ZIPs shaped like the packager's (everything under
                # <name>/, with <name>/SKILL.md), never a user's own archive.
                _is_packaged_skill_zip "$_zip" && run_rm "$_zip"
            done
            [[ "$DRY_RUN" == "true" ]] || rmdir "$CLAUDE_DESKTOP_ZIP_DIR" 2>/dev/null || true
        fi
        # Ownership marker for ~/.codex; stale once everything is purged, and it
        # would block a later install of a different superpowers ecosystem.
        [[ -f "${CODEX_DIR}/.superpowers-ecosystem" ]] && run_rm "${CODEX_DIR}/.superpowers-ecosystem"
        log_success "Purge complete"
    fi

    # Step 8: Remove install-state (LAST — enables re-run on failure)
    if [[ -d "$INSTALL_STATE_DIR" ]]; then
        run_rm "$INSTALL_STATE_DIR"
        log_verbose "Install state removed"
    fi

    echo ""
    echo "========================================"
    echo "  superpowers-plus Uninstall Complete"
    echo "========================================"
    echo ""
    if [[ "$DRY_RUN" == "true" ]]; then
        echo "This was a dry run. No files were removed."
    else
        echo "Removed managed skills, templates, and the skill CLI."
        if [[ "$PURGE" != "true" ]]; then
            echo ""
            echo "To also remove managed checkout and runtime data:"
            echo "  ./uninstall.sh --purge --yes"
        fi
    fi
    echo ""
}

main "$@"
