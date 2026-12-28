#!/usr/bin/env bash
# pre-tool-use-git-identity.sh — block git commit/push with wrong git identity.
#
# Item 2 of the Claude Code 12-point guardrails plan.
# Identity resolution: walk CWD upward to first AGENTS.md, parse the Email
# column from the identity table, compare against git config user.email.
# Exit codes: 0 = allow, 2 = block (stderr shown to model as reason).
set -euo pipefail
if [[ "${CLAUDE_HOOKS_BYPASS:-0}" == "1" ]]; then exit 0; fi

LOG="$HOME/.claude/hooks/hook-audit.log"; mkdir -p "$(dirname "$LOG")"
AUDIT_SID="-"
AUDIT_TOOL="-"
AUDIT_INPUT_KEYS="-"
AUDIT_UNKNOWN_KEYS="0"
log() {
  local status="$1" reason="$2" class="${3:-}" metadata="${4:-}" line
  line="$(date -u +%FT%TZ) git-identity exit=$status reason=$reason"
  if [[ -n "$class" || "$status" == "2" ]]; then
    line+=" class=${class:-unknown} sid=$AUDIT_SID"
  fi
  [[ -n "$metadata" ]] && line+=" $metadata"
  echo "$line" >> "$LOG"
}

set_audit_metadata() {
  local raw="$1" value sid tool input_keys unknown_keys
  value="$(jq -r '
    def text_or_empty: if type == "string" then . else "" end;
    def recognized_hook_keys: ["conversation_id", "cwd", "session_id", "tool_input", "tool_name", "transcript_path"];
    if type == "object" then
      . as $root
      | recognized_hook_keys as $recognized
      | ($root | keys) as $keys
      |
      [
        (($root.session_id // $root.conversation_id // "") | text_or_empty | gsub("[^A-Za-z0-9_-]"; "") | .[0:128]),
        (($root.tool_name // "") | text_or_empty | gsub("[^A-Za-z0-9_.:-]"; "") | .[0:64]),
        ($keys | map(select(. as $key | $recognized | index($key))) | sort | join(",")),
        ($keys | map(select(. as $key | ($recognized | index($key)) == null)) | length | tostring)
      ] | join("|")
    else "|||0" end
  ' <<<"$raw" 2>/dev/null || true)"
  IFS='|' read -r sid tool input_keys unknown_keys <<<"${value:-|||0}"
  [[ -n "$sid" ]] && AUDIT_SID="$sid"
  [[ -n "$tool" ]] && AUDIT_TOOL="$tool"
  [[ -n "$input_keys" ]] && AUDIT_INPUT_KEYS="$input_keys"
  [[ "$unknown_keys" =~ ^[0-9]+$ ]] && AUDIT_UNKNOWN_KEYS="$unknown_keys"
  return 0
}

read_input_field() {
  local filter="$1" value rc
  set +e
  value="$(jq -r "$filter" <<<"$INPUT")"
  rc=$?
  set -e
  if [[ "$rc" -ne 0 ]]; then
    log "$rc" malformed-input unknown "tool=$AUDIT_TOOL input_keys=$AUDIT_INPUT_KEYS unknown_keys=$AUDIT_UNKNOWN_KEYS"
    exit "$rc"
  fi
  printf '%s' "$value"
}

INPUT="$(cat)"
set_audit_metadata "$INPUT"
TOOL="$(read_input_field '.tool_name // empty')"
[[ "$TOOL" != "Bash" ]] && { log 0 not-bash; exit 0; }
CMD="$(read_input_field '.tool_input.command // empty')"
[[ "$CMD" =~ (^|[^A-Za-z0-9_])git[[:space:]]+(commit|push)([[:space:]]|$) ]] || { log 0 not-commit-or-push; exit 0; }
CWD="$(read_input_field '.cwd // empty')"
# tool_input.cwd is model-authored. git -C "" reads the process repository,
# so a different tool_input.cwd must not choose which identity is checked.
if [[ -z "$CWD" ]]; then
  INPUT_CWD="$(read_input_field '.tool_input.cwd // empty')"
  if [[ -n "$INPUT_CWD" ]]; then
    PROCESS_TOP="$(git rev-parse --show-toplevel 2>/dev/null || true)"
    if [[ -z "$PROCESS_TOP" ]]; then
      CWD="$INPUT_CWD"
    else
      INPUT_TOP="$(git -C "$INPUT_CWD" rev-parse --show-toplevel 2>/dev/null || true)"
      if [[ -n "$INPUT_TOP" && "$INPUT_TOP" == "$PROCESS_TOP" ]]; then
        CWD="$INPUT_CWD"
      else
        echo "BLOCKED: tool_input.cwd is not the repository this command runs in." >&2
        log 2 cwd-mismatch fired
        exit 2
      fi
    fi
  fi
fi
ACTUAL="$(git -C "$CWD" config user.email 2>/dev/null || echo '')"
URL="$(git -C "$CWD" remote get-url origin 2>/dev/null || echo '')"

# resolve_expected_identity: walk CWD upward for AGENTS.md, parse Email column.
# Prints expected email or empty string if resolution fails (allowing the push).
resolve_expected_identity() {
  local cwd="$1" url="$2"
  python3 - "$cwd" "$url" <<'EOF'
import hashlib, os, re, sys

cwd = sys.argv[1]
url = sys.argv[2]
workspace_root = os.path.expanduser("~/git")

# Walk upward from cwd, stop at workspace root.
path = cwd
agents_file = None
while True:
    candidate = os.path.join(path, "AGENTS.md")
    if os.path.isfile(candidate):
        agents_file = candidate
        break
    parent = os.path.dirname(path)
    if parent == path or path == workspace_root:
        # Try workspace root itself
        candidate = os.path.join(workspace_root, "AGENTS.md")
        if os.path.isfile(candidate):
            agents_file = candidate
        break
    path = parent

if not agents_file:
    sys.exit(0)  # No AGENTS.md found: allow

with open(agents_file) as f:
    content = f.read()

# Find first table whose header row contains both "Email" (and "Git" or "Context")
lines = content.splitlines()
header_idx = None
for i, line in enumerate(lines):
    if "|" in line and "email" in line.lower() and ("git" in line.lower() or "context" in line.lower()):
        header_idx = i
        break

if header_idx is None:
    sys.exit(0)  # No identity table found: allow

# Parse rows (skip separator line after header)
rows = []
for line in lines[header_idx + 2:]:
    if not line.strip().startswith("|"):
        break
    cells = [c.strip().strip("`") for c in line.strip().strip("|").split("|")]
    if len(cells) >= 2:
        rows.append(cells)

# Compare the origin host only. A repository path can contain another forge's name.
if "://" in url:
    authority = re.split(r"[/?#]", url.split("://", 1)[1], maxsplit=1)[0]
else:
    authority = re.split(r"[:/]", url, maxsplit=1)[0]
authority = authority.rsplit("@", 1)[-1]
host = authority.partition(":")[0].lower().rstrip(".")

is_github = host == "github.com" or host.endswith(".github.com")
headers = [c.strip().lower() for c in lines[header_idx].strip().strip("|").split("|")]
email_col = next((i for i, h in enumerate(headers) if "email" in h), 1)

# Installed hooks run independently of the source tree. Recognize legacy
# provider-only Context rows using the hosted domain fingerprint from
# public_push_url. New tables can use "glab" or "work" even on custom hosts.
def is_work_label(ctx):
    if "work" in ctx or "azure" in ctx or "glab" in re.findall(r"[a-z0-9-]+", ctx):
        return True
    for label in re.findall(r"[a-z0-9-]+", ctx):
        if hashlib.sha256((label + ".com").encode()).hexdigest() == "20a83b42cd540c2fcdee61e4f14793ede774fa8258835683a7c8e885a8c270c2":
            return True
    return False

fallback = None
for row in rows:
    ctx = row[0].lower()
    if email_col >= len(row) or "@" not in row[email_col]:
        continue
    if is_github:
        if "github.com" in re.findall(r"[a-z0-9.-]+", ctx):
            print(row[email_col])
            sys.exit(0)
        continue
    # Exact host rows outrank the first usable work row.
    if "." in host and host in re.findall(r"[a-z0-9.-]+", ctx):
        print(row[email_col])
        sys.exit(0)
    if fallback is None and is_work_label(ctx):
        fallback = row[email_col]
if fallback:
    print(fallback)

sys.exit(0)  # No matching row: allow
EOF
}

EXPECTED="$(resolve_expected_identity "$CWD" "$URL")"

if [[ -n "$EXPECTED" && "$ACTUAL" != "$EXPECTED" ]]; then
  {
    echo "BLOCKED: git identity mismatch in $CWD"
    echo "  expected: $EXPECTED  (per nearest AGENTS.md, repo URL: $URL)"
    echo "  actual:   $ACTUAL"
    echo "  fix:      git config user.email '$EXPECTED'"
  } >&2
  log 2 mismatch fired
  exit 2
fi
log 0 ok
exit 0
