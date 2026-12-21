#!/usr/bin/env bash
# pre-tool-use-review-cap.sh
#
# Block reviewer sub-agent launches once a branch has used its cap.
# Exit 0 allows. Exit 2 blocks. Any internal error exits 0 (fail open).
#
# A launch is counted at PreToolUse, before the host asks the user to
# approve the tool. A launch the user then denies still uses one slot.
# CLAUDE_HOOKS_BYPASS=1 and SUPERPOWERS_REVIEW_CAP=off skip the gate and
# do not count the launch.
#
# State directory, first match wins:
#   SUPERPOWERS_REVIEW_CAP_DIR
#   $SUPERPOWERS_GOVERNOR_DIR/review-cap
#   $HOME/.superpowers-plus/review-cap
# No repository class is exempt. main, master, and develop are exempt
# because they are integration tips, not a change under review. dev is
# capped. A detached HEAD fails open.
#
# Design-doc size checks read only paths under:
#   docs/superpowers/specs/
#   docs/superpowers/plans/
#   docs/plans/
#   docs/skill-designs/
# Classification never reads the prompt body. It reads description and
# subagent_type only. cwd is taken from .cwd, then .tool_input.cwd, then
# $PWD. When this process is already inside a repository, tool_input.cwd
# is used only if it names that same repository.

set -u

LOCKDIR=""
LOCKINODE=""

cleanup() {
  rc=$?
  if [[ -n "${LOCKDIR:-}" && -n "${LOCKINODE:-}" ]]; then
    if [[ "$(lock_inode "$LOCKDIR")" == "$LOCKINODE" ]]; then
      rmdir "$LOCKDIR" 2>/dev/null || true
    fi
    LOCKDIR=""
    LOCKINODE=""
  fi
  if [[ "$rc" -eq 2 ]]; then
    exit 2
  fi
  exit 0
}
trap cleanup EXIT

state_dir() {
  if [[ -n "${SUPERPOWERS_REVIEW_CAP_DIR:-}" ]]; then
    printf '%s' "$SUPERPOWERS_REVIEW_CAP_DIR"
    return 0
  fi
  if [[ -n "${SUPERPOWERS_GOVERNOR_DIR:-}" ]]; then
    printf '%s' "$SUPERPOWERS_GOVERNOR_DIR/review-cap"
    return 0
  fi
  printf '%s' "$HOME/.superpowers-plus/review-cap"
}

sha16() {
  local sum
  if command -v sha256sum >/dev/null 2>&1; then
    sum="$(printf '%s' "$1" | sha256sum | awk '{print $1}')"
  else
    sum="$(printf '%s' "$1" | shasum -a 256 | awk '{print $1}')"
  fi
  [[ "$sum" =~ ^[0-9a-fA-F]{16} ]] || return 1
  printf '%s' "${sum:0:16}"
}

is_review_text() {
  local lower
  [[ -n "${1:-}" ]] || return 1
  lower="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
  [[ "$lower" =~ (^|[^[:alnum:]])(reviewers|reviewer|reviewing|reviews|review|critics|critic|red-team|redteam|adversarial|harsh|phr|cr-battery)([^[:alnum:]]|$) ]]
}

lock_age() {
  local ts now
  ts="$(stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null || true)"
  [[ "$ts" =~ ^[0-9]+$ ]] || return 1
  now="$(date +%s)"
  printf '%s' "$((now - ts))"
}

lock_inode() {
  local inode
  inode="$(stat -c %i "$1" 2>/dev/null || stat -f %i "$1" 2>/dev/null || true)"
  [[ "$inode" =~ ^[0-9]+$ ]] || return 1
  printf '%s' "$inode"
}

file_bytes() {
  local bytes
  bytes="$(stat -c %s "$1" 2>/dev/null || stat -f %z "$1" 2>/dev/null || true)"
  [[ "$bytes" =~ ^[0-9]+$ ]] || return 1
  printf '%s' "$bytes"
}

own_lock() {
  local inode
  [[ -n "${LOCKDIR:-}" && -n "${LOCKINODE:-}" ]] || return 1
  inode="$(lock_inode "$LOCKDIR" 2>/dev/null || true)"
  [[ "$inode" == "$LOCKINODE" ]]
}

acquire_lock() {
  local dir="$1" i age
  if mkdir "$dir" 2>/dev/null; then
    LOCKDIR="$dir"
    LOCKINODE="$(lock_inode "$dir")" || { rmdir "$dir" 2>/dev/null || true; LOCKDIR=""; LOCKINODE=""; return 1; }
    return 0
  fi
  age="$(lock_age "$dir" 2>/dev/null || echo 0)"
  if [[ "$age" =~ ^[0-9]+$ ]] && [[ "$age" -gt 30 ]]; then
    rmdir "$dir" 2>/dev/null || true
    if mkdir "$dir" 2>/dev/null; then
      LOCKDIR="$dir"
      LOCKINODE="$(lock_inode "$dir")" || { rmdir "$dir" 2>/dev/null || true; LOCKDIR=""; LOCKINODE=""; return 1; }
      return 0
    fi
  fi
  i=0
  while [[ "$i" -lt 50 ]]; do
    sleep 0.02
    if mkdir "$dir" 2>/dev/null; then
      LOCKDIR="$dir"
      LOCKINODE="$(lock_inode "$dir")" || { rmdir "$dir" 2>/dev/null || true; LOCKDIR=""; LOCKINODE=""; return 1; }
      return 0
    fi
    i=$((i + 1))
  done
  return 1
}

block_review() {
  printf '%s\n' \
    "REVIEW GATE: reviewer launch blocked." \
    "Do not launch the reviewer." \
    "Ask the user what is still open and whether to spend another review." \
    "echo 2 > $1" >&2
  exit 2
}

prune_ledger() {
  local file="$1" cutoff tmp
  [[ -f "$file" ]] || return 0
  own_lock || return 1
  cutoff="$(( $(date +%s) - 1209600 ))"
  tmp="$(mktemp "${file}.XXXXXX")"
  awk -F'|' -v cutoff="$cutoff" '
    $1 == "L" {
      if ($2 ~ /^[0-9]+$/ && ($2 + 0) >= cutoff) print
      next
    }
    { print }
  ' "$file" > "$tmp"
  if own_lock; then
    mv "$tmp" "$file"
  else
    rm -f "$tmp"
    return 1
  fi
}

count_recent() {
  local file="$1" cutoff
  [[ -f "$file" ]] || { printf '0'; return 0; }
  cutoff="$(( $(date +%s) - 1209600 ))"
  awk -F'|' -v cutoff="$cutoff" '
    $1 == "L" && $2 ~ /^[0-9]+$/ && ($2 + 0) >= cutoff { n++ }
    END { print n + 0 }
  ' "$file"
}

resolve_doc() {
  local rel="$1" top="$2" candidate dir base
  case "$rel" in
    /*) candidate="$rel" ;;
    *) candidate="$top/$rel" ;;
  esac
  [[ -f "$candidate" && ! -L "$candidate" ]] || return 1
  dir="$(cd "$(dirname "$candidate")" && pwd)" || return 1
  base="$(basename "$candidate")"
  case "$dir/$base" in
    "$top"|"$top"/*) printf '%s' "$dir/$base" ;;
    *) return 1 ;;
  esac
}

# Print a reason on stdout when the launch must be blocked for size.
# "over" means strictly greater than the max, and growth uses
# bytes*10 > prev*11 (more than 10 percent).
size_block_reason() {
  local prompt="$1" top="$2" ledger="$3" max="$4"
  local rel abs bytes prev
  [[ "$max" =~ ^[0-9]+$ ]] || return 0
  while IFS= read -r rel; do
    [[ -n "$rel" ]] || continue
    abs="$(resolve_doc "$rel" "$top")" || continue
    bytes="$(file_bytes "$abs")" || continue
    if [[ "$bytes" -gt "$max" ]]; then
      printf 'oversize'
      return 0
    fi
    prev="$(awk -F'|' -v p="$abs" '$1=="S" && $2==p {v=$3} END {print v}' "$ledger" 2>/dev/null || true)"
    if [[ "$prev" =~ ^[0-9]+$ ]] && [[ $((bytes * 10)) -gt $((prev * 11)) ]]; then
      printf 'growth'
      return 0
    fi
  done <<EOF
$(printf '%s\n' "$prompt" | grep -oE '(docs/superpowers/specs|docs/superpowers/plans|docs/plans|docs/skill-designs)/[A-Za-z0-9._/-]+\.md' || true)
EOF
}

record_sizes() {
  local prompt="$1" top="$2" ledger="$3" rel abs bytes
  while IFS= read -r rel; do
    [[ -n "$rel" ]] || continue
    abs="$(resolve_doc "$rel" "$top")" || continue
    bytes="$(file_bytes "$abs")" || continue
    own_lock || return 1
    printf 'S|%s|%s\n' "$abs" "$bytes" >> "$ledger"
  done <<EOF
$(printf '%s\n' "$prompt" | grep -oE '(docs/superpowers/specs|docs/superpowers/plans|docs/plans|docs/skill-designs)/[A-Za-z0-9._/-]+\.md' || true)
EOF
}

main() {
  local input tool desc sub prompt cwd top branch cap max
  local dir key ledger allow raw skip count reason
  local input_cwd process_top input_top

  if [[ "${CLAUDE_HOOKS_BYPASS:-0}" == "1" ]]; then
    return 0
  fi
  if [[ "${SUPERPOWERS_REVIEW_CAP:-}" == "off" ]]; then
    return 0
  fi
  command -v jq >/dev/null 2>&1 || return 0

  input="$(cat)"
  tool="$(jq -r '.tool_name // empty' <<<"$input" 2>/dev/null)" || return 0
  case "$tool" in
    Agent|agent|Task) ;;
    *) return 0 ;;
  esac

  desc="$(jq -r '.tool_input.description // empty' <<<"$input" 2>/dev/null)" || return 0
  sub="$(jq -r '.tool_input.subagent_type // empty' <<<"$input" 2>/dev/null)" || return 0
  if ! is_review_text "$desc" && ! is_review_text "$sub"; then
    return 0
  fi

  cap="${SUPERPOWERS_REVIEW_CAP:-2}"
  [[ "$cap" =~ ^[0-9]+$ ]] || return 0
  # A bad design max must not also disable the launch cap.
  max="${SUPERPOWERS_DESIGN_MAX:-12000}"
  if [[ ! "$max" =~ ^[0-9]+$ ]]; then
    max=12000
  fi

  cwd="$(jq -r '.cwd // empty' <<<"$input" 2>/dev/null)" || return 0
  # tool_input.cwd is model-authored. When this process is already in a
  # repository, a different path must not pick an exempt branch.
  if [[ -z "$cwd" ]]; then
    input_cwd="$(jq -r '.tool_input.cwd // empty' <<<"$input" 2>/dev/null)" || return 0
    process_top="$(git rev-parse --show-toplevel 2>/dev/null || true)"
    if [[ -n "$process_top" ]]; then
      if [[ -n "$input_cwd" ]]; then
        input_top="$(git -C "$input_cwd" rev-parse --show-toplevel 2>/dev/null || true)"
        if [[ -n "$input_top" && "$input_top" == "$process_top" ]]; then
          cwd="$input_cwd"
        fi
      fi
      [[ -n "$cwd" ]] || cwd="${PWD}"
    elif [[ -n "$input_cwd" ]]; then
      cwd="$input_cwd"
    else
      cwd="${PWD}"
    fi
  fi
  [[ -d "$cwd" ]] || return 0
  git -C "$cwd" rev-parse --is-inside-work-tree >/dev/null 2>&1 || return 0
  git -C "$cwd" symbolic-ref -q HEAD >/dev/null 2>&1 || return 0
  top="$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null)" || return 0
  branch="$(git -C "$cwd" rev-parse --abbrev-ref HEAD 2>/dev/null)" || return 0
  case "$branch" in
    main|master|develop) return 0 ;;
  esac

  prompt="$(jq -r '.tool_input.prompt // empty' <<<"$input" 2>/dev/null)" || return 0
  dir="$(state_dir)"
  mkdir -p "$dir" || return 0
  key="$(sha16 "${top}|${branch}")" || return 0
  ledger="$dir/${key}.ledger"
  allow="$dir/${key}.allow"

  acquire_lock "$dir/${key}.lock" || return 0
  own_lock || return 0
  prune_ledger "$ledger" || return 0

  skip=0
  if [[ -f "$allow" ]]; then
    raw="$(tr -d '[:space:]' < "$allow" 2>/dev/null || true)"
    if [[ "$raw" =~ ^[0-9]+$ ]] && [[ "$raw" -gt 0 ]]; then
      own_lock || return 0
      printf '%s\n' "$((raw - 1))" > "$allow"
      skip=1
    fi
  fi

  if [[ "$skip" -eq 0 ]]; then
    reason="$(size_block_reason "$prompt" "$top" "$ledger" "$max")"
    if [[ -n "$reason" ]]; then
      block_review "$allow"
    fi
    count="$(count_recent "$ledger")"
    if [[ "$count" =~ ^[0-9]+$ ]] && [[ "$count" -ge "$cap" ]]; then
      block_review "$allow"
    fi
  fi

  own_lock || return 0
  printf 'L|%s\n' "$(date +%s)" >> "$ledger"
  own_lock || return 0
  record_sizes "$prompt" "$top" "$ledger"
  return 0
}

main
