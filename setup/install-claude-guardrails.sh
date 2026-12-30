#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# Script: setup/install-claude-guardrails.sh
# PURPOSE: Install Claude Code lifecycle hooks (items 1-10) and merge the
#          hooks block into ~/.claude/settings.json. Standalone installer —
#          not sourced. Invoked by install.sh main() after install_skills.
#
# USAGE:
#   bash setup/install-claude-guardrails.sh           # install
#   bash setup/install-claude-guardrails.sh --check   # dry-run / verify only
#   bash setup/install-claude-guardrails.sh --help
#
# KILL SWITCH: Set SUPERPOWERS_CLAUDE_GUARDRAILS=0 to exit without writing
#   anything to ~/.claude/. Default is 1 (install) since 2026-09-21: with the
#   old default of 0, a skipped install looked like a completed one and hooks
#   silently went ~4 weeks stale (see lib/install/hook-parity.sh).
#
# EXIT: 0 = success or kill-switch; 1 = hard error
# -----------------------------------------------------------------------------
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd -P 2>/dev/null)" || REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
HOOKS_SRC="$REPO_ROOT/tools/claude-hooks"
# Outside tools/: that tree is frozen by the Full-install oracle.
FERRY_HOOK="$REPO_ROOT/claude-config/context-ferry-first.py"
CLAUDE_HOOKS_DIR="$HOME/.claude/hooks"
CLAUDE_CONFIG_DIR="$HOME/.config/claude-hooks"
SETTINGS_JSON="$HOME/.claude/settings.json"
SPEC_JSON="$REPO_ROOT/claude-config/settings-hooks-spec.json"
# Augment copies this allow-list only. Add a basename here to install it.
AUGMENT_HOOK_ALLOWLIST=(
  pre-tool-use-review-cap.sh
)
AUGMENT_HOOKS_DIR="$HOME/.augment/hooks"
AUGMENT_SETTINGS_JSON="$HOME/.augment/settings.json"
AUGMENT_SPEC_JSON="$REPO_ROOT/claude-config/augment-hooks-spec.json"
LOG_PREFIX="[install-claude-guardrails]"
CHECK_ONLY=0

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
log_info()  { echo "$LOG_PREFIX $*"; }
log_warn()  { echo "$LOG_PREFIX WARN: $*" >&2; }
log_error() { echo "$LOG_PREFIX ERROR: $*" >&2; }

# ---------------------------------------------------------------------------
# --help / --check
# ---------------------------------------------------------------------------
for arg in "$@"; do
  case "$arg" in
    --help|-h)
      cat <<'HELP'
install-claude-guardrails.sh — install Claude Code hooks from superpowers-plus

USAGE
  bash setup/install-claude-guardrails.sh          # install/upgrade
  bash setup/install-claude-guardrails.sh --check  # verify installed state only
  bash setup/install-claude-guardrails.sh --help   # this help

KILL SWITCH
  SUPERPOWERS_CLAUDE_GUARDRAILS=0 bash setup/install-claude-guardrails.sh
    → exits 0 without writing anything (opt-out; default is to install)

ENV VARS (all optional)
  SUPERPOWERS_CLAUDE_GUARDRAILS  1=install (default), 0=skip
  CLAUDE_HOOKS_BYPASS            1=skip all hooks for one invocation (runtime)
HELP
      exit 0
      ;;
    --check) CHECK_ONLY=1 ;;
  esac
done

# ---------------------------------------------------------------------------
# P3 kill switch (default 1 = install; 0 opts out)
# ---------------------------------------------------------------------------
_kill_switch_check() {
  if [[ "${SUPERPOWERS_CLAUDE_GUARDRAILS:-1}" == "0" ]]; then
    log_info "Kill switch ON (SUPERPOWERS_CLAUDE_GUARDRAILS=0). Skipping install."
    log_info "To enable: SUPERPOWERS_CLAUDE_GUARDRAILS=1 bash $0"
    exit 0
  fi
}

# ---------------------------------------------------------------------------
# Bypass clause gate — every shipped hook must declare the escape hatch
# ---------------------------------------------------------------------------
_verify_bypass_clause() {
  local h missing=0
  for h in "$HOOKS_SRC"/*.sh "$FERRY_HOOK"; do
    [[ -f "$h" ]] || continue
    if ! grep -q 'CLAUDE_HOOKS_BYPASS' "$h"; then
      log_error "Hook missing bypass clause: $h"
      missing=1
    fi
  done
  [[ $missing -eq 0 ]] || { log_error "Fix hooks above, then re-run."; exit 1; }
}

# ---------------------------------------------------------------------------
# CLI version detect (floor 2.1.116)
# ---------------------------------------------------------------------------
SKIP_SETTINGS_MERGE=0
_check_cli_version() {
  local claude_bin floor ver
  claude_bin="$(command -v claude || true)"
  floor="2.1.116"
  if [[ -z "$claude_bin" ]]; then
    log_warn "claude CLI not found — installing hook scripts only (skipping settings.json merge)"
    SKIP_SETTINGS_MERGE=1; return 0
  fi
  ver="$("$claude_bin" --version 2>/dev/null | grep -oE '[0-9]+([.][0-9]+){2}' | head -1 || true)"
  if [[ -z "$ver" ]]; then
    log_warn "Could not parse claude --version — skipping settings.json merge"
    SKIP_SETTINGS_MERGE=1; return 0
  fi
  if [[ "$(printf '%s\n%s\n' "$floor" "$ver" | sort -V | head -1)" != "$floor" ]]; then
    log_warn "Claude Code CLI v$ver < $floor (hooks unverified) — skipping settings.json merge"
    SKIP_SETTINGS_MERGE=1
  fi
}

# ---------------------------------------------------------------------------
# Copy hook scripts
# ---------------------------------------------------------------------------
_install_hook_scripts() {
  local h count=0
  mkdir -p "$CLAUDE_HOOKS_DIR"
  for h in "$HOOKS_SRC"/*.sh; do
    [[ -f "$h" ]] || continue
    # Paired mandatory adapter files have their own registration/ownership path.
    [[ "${h##*/}" == pre-tool-use-review-strategy.sh ]] && continue
    install -m 0755 "$h" "$CLAUDE_HOOKS_DIR/$(basename "$h")"
    count=$((count + 1))
  done
  if [[ -f "$FERRY_HOOK" ]]; then
    install -m 0755 "$FERRY_HOOK" "$CLAUDE_HOOKS_DIR/context-ferry-first.py"
    count=$((count + 1))
  fi
  log_info "Hooks installed: $count script(s) → $CLAUDE_HOOKS_DIR"
}

# ---------------------------------------------------------------------------
# Augment: copy the allow-list and merge its PreToolUse spec.
# ---------------------------------------------------------------------------
_install_augment_hooks() {
  local name src
  mkdir -p "$AUGMENT_HOOKS_DIR" "$(dirname "$AUGMENT_SETTINGS_JSON")"
  for name in "${AUGMENT_HOOK_ALLOWLIST[@]}"; do
    src="$HOOKS_SRC/$name"
    [[ -f "$src" ]] || { log_error "Augment allow-list hook missing: $name"; return 1; }
    install -m 0755 "$src" "$AUGMENT_HOOKS_DIR/$name"
  done
  [[ -f "$AUGMENT_SPEC_JSON" ]] || { log_error "Augment hook spec missing: $AUGMENT_SPEC_JSON"; return 1; }
  [[ -f "$AUGMENT_SETTINGS_JSON" ]] || printf '%s\n' '{}' > "$AUGMENT_SETTINGS_JSON"
  python3 - "$AUGMENT_SETTINGS_JSON" "$AUGMENT_SPEC_JSON" <<'PY' || { log_error "Augment settings merge failed"; return 1; }
import json, os, sys
target_path, spec_path = sys.argv[1], sys.argv[2]
with open(target_path) as handle:
    target = json.load(handle)
with open(spec_path) as handle:
    spec = json.load(handle)
if not isinstance(target, dict):
    raise SystemExit("augment settings must be a JSON object")
target.setdefault("hooks", {})
for event, want_blocks in spec.get("hooks", {}).items():
    have_blocks = target["hooks"].setdefault(event, [])
    for want in want_blocks:
        match = next((block for block in have_blocks if block.get("matcher") == want.get("matcher")), None)
        if match is None:
            have_blocks.append(want)
            continue
        existing = {hook.get("command") for hook in match.get("hooks", [])}
        for hook in want.get("hooks", []):
            if hook.get("command") not in existing:
                match.setdefault("hooks", []).append(hook)
temporary = target_path + ".tmp"
with open(temporary, "w") as handle:
    json.dump(target, handle, indent=2)
    handle.write("\n")
os.replace(temporary, target_path)
PY
  log_info "Augment hooks installed: ${#AUGMENT_HOOK_ALLOWLIST[@]} script(s) → $AUGMENT_HOOKS_DIR"
}

# ---------------------------------------------------------------------------
# Copy pattern files (union-merge: never drop a template pattern, never lose
# a user-added one)
# ---------------------------------------------------------------------------
# These files are "block if ANY line matches" lists, so the two failure modes
# are NOT symmetric: an extra pattern only over-blocks (visible, recoverable),
# while a MISSING pattern silently unguards an action class. Keeping a stale
# file wholesale because it "differs from template" is therefore a fail-open on
# a security control -- it preserves the user's edits and their exposure.
#
# Incident: an installed red-autonomy-patterns.txt predating the global-option
# hardening left `git -C <dir> push`, `git -c k=v push`, `git --git-dir=... push`,
# `git --work-tree=... push`, `git branch -f -D`, `git branch --delete`, and
# `git branch -d` entirely unclassified. Every upgrade printed "differs from
# template — keeping existing" and moved on, so the gap persisted for weeks
# across repeated installs.
#
# Union-merge is safe precisely because more patterns can only widen coverage:
# append template patterns the destination lacks, keep every line already
# there. Comment-only drift is not a gap, so a file whose ACTIVE patterns are
# already a superset is left byte-identical (no churn, no backup).
_install_patterns() {
  local src dest base
  mkdir -p "$CLAUDE_CONFIG_DIR"
  for src in "$REPO_ROOT/claude-config"/*.txt; do
    [[ -f "$src" ]] || continue
    base="$(basename "$src")"
    dest="$CLAUDE_CONFIG_DIR/$base"

    if [[ ! -f "$dest" ]]; then
      install -m 0644 "$src" "$dest"
      continue
    fi
    if diff -q "$src" "$dest" >/dev/null 2>&1; then
      continue                      # identical: nothing to do
    fi

    # Template patterns absent from dest, compared as whole lines. Comments and
    # blanks are ignored on both sides -- reworded prose is not a coverage gap.
    local missing
    missing="$(grep -vE '^[[:space:]]*#|^[[:space:]]*$' "$src" 2>/dev/null \
      | while IFS= read -r line; do
          [[ -z "$line" ]] && continue
          grep -qxF -- "$line" "$dest" || printf '%s\n' "$line"
        done)"

    if [[ -z "$missing" ]]; then
      log_info "$base: local edits kept (all template patterns already present)"
      continue
    fi

    local backup
    backup="$dest.bak-$(date -u +%Y%m%d-%H%M%S)"
    cp "$dest" "$backup"
    {
      printf '\n# --- added by install-claude-guardrails.sh on %s ---\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
      printf '# Template patterns missing from this file. Existing lines above are\n'
      printf '# untouched. Previous copy: %s\n' "$(basename "$backup")"
      printf '%s\n' "$missing"
    } >> "$dest"

    log_warn "$base: added $(printf '%s\n' "$missing" | grep -c .) missing template pattern(s) — previously unguarded. Backup: $(basename "$backup")"
    printf '%s\n' "$missing" | while IFS= read -r line; do
      [[ -n "$line" ]] && log_warn "  + $line"
    done
  done
}

# ---------------------------------------------------------------------------
# Idempotent merge of hooks block into ~/.claude/settings.json
# ---------------------------------------------------------------------------
_merge_settings() {
  [[ $SKIP_SETTINGS_MERGE -eq 1 ]] && { log_warn "Skipping settings.json merge (see above)."; return 0; }
  [[ -f "$SPEC_JSON" ]] || { log_warn "settings-hooks-spec.json not found — skipping merge"; return 0; }
  mkdir -p "$HOME/.claude/backups"
  [[ -f "$SETTINGS_JSON" ]] || echo '{}' > "$SETTINGS_JSON"
  cp "$SETTINGS_JSON" "$HOME/.claude/backups/settings.json.$(date -u +%Y%m%dT%H%M%SZ)"
  python3 - "$SETTINGS_JSON" "$SPEC_JSON" <<'PY' || { log_error "settings.json merge failed"; return 1; }
import json, sys, os
target_path, spec_path = sys.argv[1], sys.argv[2]
with open(target_path) as f: target = json.load(f)
with open(spec_path)   as f: spec   = json.load(f)
target.setdefault('hooks', {})
for event, want_blocks in spec.get('hooks', {}).items():
    have_blocks = target['hooks'].setdefault(event, [])
    for w in want_blocks:
        match = next((b for b in have_blocks if b.get('matcher') == w.get('matcher')), None)
        if match is None:
            have_blocks.append(w)
            continue
        existing_cmds = {h.get('command') for h in match.get('hooks', [])}
        for h in w.get('hooks', []):
            if h.get('command') not in existing_cmds:
                match.setdefault('hooks', []).append(h)
# Merge non-hooks scalar settings from spec.
# bool guard first (bool is a subclass of int in Python).
# Numeric: take max (never lower a value the user has raised).
# Other types: setdefault (don't overwrite user's existing value).
scalars_written = []
for key, val in spec.items():
    if key.startswith('_') or key == 'hooks':
        continue
    if isinstance(val, bool):
        was_absent = key not in target
        target.setdefault(key, val)
        if was_absent:
            scalars_written.append(f"{key}={val}")
        # when key already exists with a different value, setdefault preserves it — not logged
    elif isinstance(val, (int, float)):
        existing = target.get(key)
        # bool is a subclass of int in Python — guard both spec and existing sides.
        if isinstance(existing, (int, float)) and not isinstance(existing, bool):
            target[key] = max(existing, val)
        else:
            target[key] = val   # missing, wrong type, or bool: install spec floor
        scalars_written.append(f"{key}={target[key]}")
    else:
        if key not in target:
            target[key] = val
            scalars_written.append(f"{key}={val!r}")
tmp = target_path + '.tmp'
with open(tmp, 'w') as f: json.dump(target, f, indent=2)
os.replace(tmp, target_path)
scalars_str = ', '.join(scalars_written) if scalars_written else 'none'
print(f"merged: events={len(target.get('hooks', {}))}, scalars=[{scalars_str}]", flush=True)
PY
  python3 - "$SETTINGS_JSON" <<'VALIDATE' \
    || { log_error "settings.json is invalid JSON after merge"; return 1; }
import json, sys; json.load(open(sys.argv[1]))
VALIDATE
  log_info "settings.json merged (hooks events: $(python3 -c "import json, sys; d=json.load(open(sys.argv[1])); print(len(d.get('hooks', {})))" "$SETTINGS_JSON"))"
}

# ---------------------------------------------------------------------------
# Verify installed state
# ---------------------------------------------------------------------------
_check_state() {
  local ok=0
  log_info "--- Check mode ---"
  if [[ -d "$CLAUDE_HOOKS_DIR" ]]; then log_info "Hooks dir: OK"; else log_warn "Hooks dir missing: $CLAUDE_HOOKS_DIR"; ok=1; fi
  if [[ -d "$CLAUDE_CONFIG_DIR" ]]; then log_info "Config dir: OK"; else log_warn "Config dir missing: $CLAUDE_CONFIG_DIR"; ok=1; fi
  if [[ -f "$SETTINGS_JSON" ]]; then log_info "settings.json: OK"; else log_warn "settings.json missing"; ok=1; fi
  python3 -I "$REPO_ROOT/setup/registered-codex-guardrails.py" || ok=1
  return $ok
}

# Refresh only existing registrations for our two Codex lifecycle copies.
# Do not create registrations, rewrite hooks.json, or take over custom commands.
_refresh_registered_codex_hooks() {
  local config="$HOME/.codex/hooks.json" names name
  [[ -f "$config" ]] || return 0
  names="$(python3 - "$config" "$HOME" <<'CODEX_PY'
import json, os, shlex, sys
config, home = sys.argv[1:]
with open(config, encoding='utf-8') as stream:
    hooks = json.load(stream).get('hooks', {})
for event, name in [('SessionStart', 'session-start-rules-integrity.sh'),
                    ('UserPromptSubmit', 'user-prompt-submit-skill-router.sh')]:
    target = os.path.join(home, '.codex', 'hooks', name)
    for group in hooks.get(event, []):
        for hook in group.get('hooks', []):
            if hook.get('type') != 'command' or not isinstance(hook.get('command'), str):
                continue
            try:
                words = shlex.split(hook['command'])
            except ValueError:
                continue
            if len(words) == 1 and os.path.abspath(os.path.expanduser(
                    os.path.expandvars(words[0]))) == target:
                print(name)
                break
        else:
            continue
        break
CODEX_PY
)" || { log_error "Cannot read Codex hook registrations: $config"; return 1; }
  [[ -n "$names" ]] || return 0
  mkdir -p "$HOME/.codex/hooks"
  while IFS= read -r name; do
    install -m 0755 "$HOOKS_SRC/$name" "$HOME/.codex/hooks/$name"
    log_info "Refreshed registered Codex hook: $name"
  done <<< "$names"
}

# ---------------------------------------------------------------------------
# main
# ---------------------------------------------------------------------------
main() {
  [[ $CHECK_ONLY -eq 1 ]] && { _check_state; exit $?; }
  _kill_switch_check
  _verify_bypass_clause
  _check_cli_version
  _install_hook_scripts
  _install_augment_hooks
  _refresh_registered_codex_hooks
  python3 -I "$REPO_ROOT/setup/registered-codex-guardrails.py" --apply || return 1
  if [[ -f "$REPO_ROOT/setup/install-review-strategy-hooks.py" ]]; then
    python3 "$REPO_ROOT/setup/install-review-strategy-hooks.py" --home "$HOME" --refresh-existing
  fi
  _install_patterns
  _merge_settings
  log_info "Done. Run with --check to verify installed state."
}

main "$@"
