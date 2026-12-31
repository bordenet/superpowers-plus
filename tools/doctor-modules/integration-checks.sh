# shellcheck shell=bash
# doctor-modules/integration-checks.sh — sourced by doctor-checks.sh
# All global state (CRITICAL, ERRORS, WARNINGS, FIXED, SKILL_*, FIX_MODE, etc.)
# is inherited from the parent script.

_doctor_integration_checks() {
# --- Check 26: Stale Workflow State ---
# Detects abandoned workflow states older than 24 hours.
# Auto-fix: archives stale state to ~/.codex/.workflow-state-archive/
  local state_file="$HOME/.codex/.workflow-state.json"
  [[ -f "$state_file" ]] || return 0

  if ! command -v node &>/dev/null; then
    echo "🟡 WARNING: workflow-state — node not available, cannot check state age"
    WARNINGS=$((WARNINGS + 1))
    return 0
  fi

  # Compute age and staleness in a single node call.
  # Returns "age_hours:is_stale:workflow" or "corrupt" on any parse/math failure.
  # NaN, Infinity, and negative ages are all treated as corrupt.
  local state_info
  state_info=$(node -e "
    try {
      const s = JSON.parse(require('fs').readFileSync('$state_file', 'utf8'));
      const age = (Date.now() - new Date(s.created_at).getTime()) / 3600000;
      if (!Number.isFinite(age) || age < 0) { console.log('corrupt'); process.exit(0); }
      const rounded = Math.round(age * 10) / 10;
      console.log(rounded + ':' + (age > 24 ? 1 : 0) + ':' + (s.workflow || 'unknown'));
    } catch(_) { console.log('corrupt'); }
  " 2>/dev/null)

  if [[ -z "$state_info" || "$state_info" == "corrupt" ]]; then
    echo "🟡 WARNING: workflow-state — corrupt or unparseable state file at $state_file"
    WARNINGS=$((WARNINGS + 1))
    if can_fix moderate; then
      local archive_dir="$HOME/.codex/.workflow-state-archive"
      mkdir -p "$archive_dir"
      local ts
      ts=$(date +%Y-%m-%dT%H-%M-%S)
      if mv "$state_file" "$archive_dir/workflow-corrupt-${ts}.json" 2>/dev/null; then
        echo "  ✅ FIXED: archived corrupt state file"
        FIXED=$((FIXED + 1))
      else
        echo "  ⚠️  Could not archive corrupt state file"
      fi
    fi
    return 0
  fi

  # Parse the colon-delimited result
  local age_hours is_stale workflow
  age_hours="${state_info%%:*}"
  is_stale="${state_info#*:}"; is_stale="${is_stale%%:*}"
  workflow="${state_info##*:}"

  if [[ "$is_stale" == "1" ]]; then
    echo "🟡 WARNING: workflow-state — stale '${workflow}' workflow (${age_hours}h old, limit: 24h)"
    WARNINGS=$((WARNINGS + 1))
    if can_fix moderate; then
      if node -e "require('$REPO_ROOT/lib/workflow-state').archiveState(
        JSON.parse(require('fs').readFileSync('$state_file','utf8'))
      )" 2>/dev/null; then
        echo "  ✅ FIXED: archived stale workflow state"
        FIXED=$((FIXED + 1))
      else
        echo "  ⚠️  Could not archive stale workflow state"
      fi
    fi
  fi
}
