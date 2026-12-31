# shellcheck shell=bash
# doctor-modules/trigger-checks.sh — sourced by doctor-checks.sh
# All global state (CRITICAL, ERRORS, WARNINGS, FIXED, SKILL_*, FIX_MODE, etc.)
# is inherited from the parent script.

_doctor_trigger_checks() {
# --- Check 10: Missing Triggers ---
VALIDATOR="$SP_PLUS_DIR/tools/skill-trigger-validator.sh"
EXPLICIT_LIST=""
# Parse EXPLICIT_SKILLS array from validator using awk (portable, no line-count limit)
# Match only the closing ')' on its own line (not ')' inside comments like "(upgrades packages)")
[[ -f "$VALIDATOR" ]] && EXPLICIT_LIST=$(awk '/^EXPLICIT_SKILLS=/{found=1; next} found && /^[[:space:]]*\)/{exit} found{gsub(/#.*/, ""); gsub(/[[:space:]"]+/, ""); if ($0 != "") print}' "$VALIDATOR" 2>/dev/null || echo "")
# Load overlay-specific explicit skill lists (one skill name per line, # for comments).
# Private overlays use this to suppress warnings for intentionally dormant skills
# without leaking internal skill names into this public repo.
for _overlay_dir in "${SOURCE_DIRS[@]}"; do
  [[ "$_overlay_dir" == "$SP_PLUS_DIR" ]] && continue
  _es_file="${_overlay_dir}/tools/doctor-explicit-skills.txt"
  if [[ -f "$_es_file" ]]; then
    while IFS= read -r _es_skill; do
      [[ -z "$_es_skill" || "$_es_skill" =~ ^# ]] && continue
      EXPLICIT_LIST="${EXPLICIT_LIST}"$'\n'"${_es_skill}"
    done < "$_es_file"
  fi
done
# Build O(1) set from EXPLICIT_LIST (avoids one echo|grep fork per skill)
declare -A _explicit_set=()
while IFS= read -r _es; do
  [[ -n "$_es" ]] && _explicit_set["$_es"]=1
done <<< "$EXPLICIT_LIST"
for skill in "${!SKILL_PATH[@]}"; do
  if [[ -z "${SKILL_HAS_TRIGGERS[$skill]:-}" && -z "${_explicit_set[$skill]:-}" ]]; then
    echo "🟡 WARNING: $skill — no triggers and not in EXPLICIT_SKILLS"; ((WARNINGS++))
  fi
done

# --- Check 11: Trigger Overlap ---
# Known collision groups: skills that intentionally share triggers.
# Collisions within a group are expected and suppressed.
#
# NOTE FOR OVERLAY/PRIVATE REPO OPERATORS:
# This list covers only PUBLIC superpowers-plus skills. If your private
# overlay installs additional skills (e.g., org-specific guardrails,
# API wrappers) that share triggers with public skills, you will see
# trigger-sharing warnings from this doctor. Those are NOT public repo
# bugs. Silence them from the overlay repo, not here: list collision groups
# in <overlay>/tools/doctor-known-collision-groups.txt and dormant skills in
# <overlay>/tools/doctor-explicit-skills.txt, and register the overlay as
# <PREFIX>_SOURCE_DIR in ~/.codex/.env.
KNOWN_COLLISION_GROUPS=(
  # Authorization, review and branch selection are separate steps of the same operation.
  "push-authorization-gate sp-commit"
  "branch-flow-gate sp-finish"
  "branch-flow-gate git-branch-conventions"
  # Hub→child: thinking-orchestrator delegates to specialized skills.
  # Names are INSTALLED dir names (from ~/.codex/skills/), not source dir names:
  #   think-twice → sp-rethink, progressive-harsh-review → sp-phr,
  #   verification-before-completion → sp-verify, providing-code-review → sp-review
  "thinking-orchestrator adversarial-search sp-rethink completeness-check sp-verify exhaustive-audit-validation sp-review sp-phr"
  # Detect→Fix: complementary slop detection and elimination
  "detecting-ai-slop eliminating-ai-slop"
  # Pre-commit chain: unified-commit-gate (→sp-commit) is the hub; delegate skills share
  # commit/push triggers. enforce-style-guide → sp-style after renaming.
  "sp-commit sp-style progressive-code-review-gate professional-language-audit public-repo-ip-audit"
  # Security: vulnerability scanning vs repo secret scanning
  "security-upgrade repo-security-scan"
  # Skill creation: authoring workflow vs writing conventions
  "skill-authoring writing-skills"
  # Completion-gate chain: intentional multi-skill coverage for completion/merge phrases.
  # "implementation complete" fires both implementation-tracker (archive prompt) and
  # sp-finish / finishing-a-development-branch (branch wrap-up). "ready to merge" fires both
  # sp-verify (safety gate) and sp-finish (branch options).
  # finishing-a-development-branch is the source name; sp-finish is the installed name.
  "sp-finish sp-verify implementation-tracker"
  # Review-sync chain: "review this PR" intentionally fires both sp-review (code review)
  # and sp-sync (branch-sync-gate) — pull first, then review.
  "sp-review sp-sync"
  # F9: sp-* short names alias the full installed skill names — same skill, two trigger sets.
  "sp-update update-superpowers"
  "sp-doctor superpowers-doctor"
)

# Load overlay collision groups from all overlay source dirs
for _overlay_dir in "${SOURCE_DIRS[@]}"; do
  [[ "$_overlay_dir" == "$SP_PLUS_DIR" ]] && continue  # base, not overlay
  _cg_file="${_overlay_dir}/tools/doctor-known-collision-groups.txt"
  if [[ -f "$_cg_file" ]]; then
    while IFS= read -r group; do
      [[ -z "$group" || "$group" =~ ^# ]] && continue
      KNOWN_COLLISION_GROUPS+=("$group")
    done < "$_cg_file"
  fi
done

# Build a lookup: for each skill, which group index it belongs to
declare -A skill_group
for i in "${!KNOWN_COLLISION_GROUPS[@]}"; do
  for s in ${KNOWN_COLLISION_GROUPS[$i]}; do
    skill_group[$s]="${skill_group[$s]:-}${skill_group[$s]:+ }$i"
  done
done

# Check if two skills share a collision group
in_same_group() {
  local a="$1" b="$2"
  for ga in ${skill_group[$a]:-}; do
    for gb in ${skill_group[$b]:-}; do
      [[ "$ga" == "$gb" ]] && return 0
    done
  done
  return 1
}

declare -A trigger_map
for skill in "${!SKILL_TRIGGERS_RAW[@]}"; do
  triggers_raw="${SKILL_TRIGGERS_RAW[$skill]}"
  [[ -z "$triggers_raw" ]] && continue
  # Parse trigger strings from raw value using awk (1 fork vs 4-6 prev).
  # Multi-line: lines starting with "  - "; inline: triggers: ["foo","bar"]
  triggers=$(awk '
    /^[[:space:]]*-/ {
      gsub(/^[[:space:]]*-[[:space:]]*/, ""); gsub(/^["'"'"']|["'"'"']$/, ""); if ($0) print; next
    }
    /^triggers:/ {
      gsub(/^triggers:[[:space:]]*\[|\]/, "")
      n = split($0, a, /[,]+/)
      for (i=1; i<=n; i++) { gsub(/^[[:space:]"'"'"']+|[[:space:]"'"'"']+$/, "", a[i]); if (a[i]) print a[i] }
    }
  ' <<< "$triggers_raw")
  while IFS= read -r trigger; do
    [[ -z "$trigger" ]] && continue
    lt="${trigger,,}"  # bash lowercase — 0 forks (bash 4.0+)
    if [[ -n "${trigger_map[$lt]:-}" ]]; then
      existing="${trigger_map[$lt]}"
      # Skip if this skill is already recorded for this trigger
      [[ ", $existing," == *", ${skill},"* ]] && continue
      # Check if all colliding skills are in the same known group
      all_known=true
      IFS=', ' read -ra _prev_skills <<< "$existing"
      for prev_skill in "${_prev_skills[@]}"; do
        [[ -z "$prev_skill" ]] && continue
        # Suppress collision when two installs share the same canonical name: field.
        # This is the expected dual-install pattern: one repo installs under the sp-*
        # trigger alias (e.g. sp-execute) while another installs under the skill's
        # canonical name (e.g. plan-and-execute). They are the same logical skill.
        if [[ -n "${SKILL_YAML_NAME[$prev_skill]:-}" && \
              "${SKILL_YAML_NAME[$prev_skill]}" == "${SKILL_YAML_NAME[$skill]:-}" ]]; then
          continue
        fi
        if ! in_same_group "$prev_skill" "$skill"; then
          all_known=false; break
        fi
      done
      if [[ "$all_known" == "false" ]]; then
        echo "🟡 WARNING: trigger '$trigger' shared by: $existing AND $skill"; ((WARNINGS++))
      fi
    fi
    trigger_map["$lt"]="${trigger_map[$lt]:-}${trigger_map[$lt]:+, }$skill"
  done <<< "$triggers"
done

# --- Check 12: Deprecated But Active ---
# Only flag skills where deprecation is structural (frontmatter or prominent body marker),
# not incidental mentions of the word "deprecated" in unrelated content.
for skill in "${!SKILL_PATH[@]}"; do
  f="${SKILL_PATH[$skill]}"
  yaml_lc="${SKILL_YAML[$skill],,}"  # lowercase once — 0 forks
  # Check frontmatter for deprecated: (case-insensitive, bash string op)
  is_deprecated=false
  [[ "$yaml_lc" == *$'\n'deprecated:* || "$yaml_lc" == deprecated:* ]] && is_deprecated=true
  # Check first 10 lines after frontmatter for prominent deprecation markers
  if [[ "$is_deprecated" == "false" ]]; then
    body_start="${SKILL_BODY_START[$skill]:-}"
    [[ -n "$body_start" ]] && head -n $((body_start + 10)) "$f" | tail -n 10 | grep -qiE '^[[:space:]]*>.*deprecated|^#.*deprecated|replaced by|superseded by' && is_deprecated=true
  fi
  if [[ "$is_deprecated" == "true" ]]; then
    has_triggers="${SKILL_HAS_TRIGGERS[$skill]:-}"
    if [[ -n "$has_triggers" ]]; then
      echo "🟡 WARNING: $skill — deprecated but has triggers"; ((WARNINGS++))
      if can_fix moderate; then
        backup_skill "$(dirname "$f")" || continue
        sed_inplace 's/^triggers:.*/triggers: []/' "$f"
        echo "  ✅ FIXED: cleared triggers on deprecated $skill"; ((FIXED++))
      fi
    fi
  fi
done

}
