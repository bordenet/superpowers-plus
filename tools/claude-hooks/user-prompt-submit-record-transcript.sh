#!/usr/bin/env bash
# user-prompt-submit-record-transcript.sh
# Grok Build invokes UserPromptSubmit with the submitted prompt, but it does
# not write the session transcript that pre-tool-use-red-autonomy.sh reads.
# Without that file, a real "approve push" in chat is invisible to the push
# gate. This hook records the submitted prompt at a path the push gate already
# searches. A direct human prompt, and an agent prompt that attributes the
# approval to the human, are marked human. An agent assignment that only
# mentions an approval phrase is marked peer, so it cannot authorize a push.
#
# It never blocks. It does not record tool output, assistant text, or a
# prompt the runtime did not submit. A missing session id or prompt is a
# no-op. The prompt stays on stdin and is never passed as an argument.
set -euo pipefail
if [[ "${CLAUDE_HOOKS_BYPASS:-0}" == "1" ]]; then exit 0; fi

# Keep the hook payload on fd 3. A heredoc would otherwise replace stdin
# and the prompt would never be read. The prompt is not passed as an argument.
exec 3<&0 || exit 0
python3 <<'PY' || true
import json, os, re, sys

raw = os.fdopen(3).read()
try:
    obj = json.loads(raw)
except json.JSONDecodeError:
    raise SystemExit(0)
if not isinstance(obj, dict):
    raise SystemExit(0)

prompt = obj.get("prompt")
if not isinstance(prompt, str) or not prompt.strip():
    raise SystemExit(0)
# Status pings are not the human. Recording them would fill the push
# gate's 10-message lookback and hide a real approval.
if " ".join(prompt.split()).lower() == (
    "briefly inform the user about the task result and perform any follow-up "
    "actions (if needed). if there's no follow-ups needed, don't explicitly say that."
):
    raise SystemExit(0)

sid = obj.get("session_id") or obj.get("conversation_id") or ""
if not isinstance(sid, str):
    raise SystemExit(0)
sid = "".join(ch for ch in sid if ch.isalnum() or ch in "_-")[:128]
if not sid:
    raise SystemExit(0)

home = os.path.expanduser("~")
directory = os.path.join(
    home, ".cursor", "projects", "grok-sessions", "agent-transcripts", sid
)
os.makedirs(directory, mode=0o700, exist_ok=True)
path = os.path.join(directory, sid + ".jsonl")
# A FIFO or symlink here would block or redirect the append. Skip the
# record rather than stall UserPromptSubmit.
if os.path.lexists(path) and (os.path.islink(path) or not os.path.isfile(path)):
    raise SystemExit(0)
collapsed = " ".join(prompt.split()).lower()
agent_prompt = (
    (collapsed.startswith("you are ") and len(collapsed) > 160)
    or collapsed.startswith("delta-review")
    or "spp_review_snapshot=" in collapsed
    or (
        "do not modify" in collapsed
        and ("worktree" in collapsed or "do not push" in collapsed or "review only" in collapsed)
    )
)
attributed = bool(
    re.search(r"\bhuman said\b", collapsed)
    or re.search(r"\bmatt\b.{0,200}\bsaid\b", collapsed)
)
origin_kind = "peer" if agent_prompt and not attributed else "human"
record = {
    "role": "user",
    "origin": {"kind": origin_kind},
    "message": {"content": prompt},
}
line = json.dumps(record, ensure_ascii=False) + "\n"
encoded = line.encode("utf-8")
# The skill router and a settings registration may both see the same
# prompt. Keep one copy so the lookback window is not spent on duplicates.
if os.path.exists(path):
    with open(path, "rb") as existing:
        existing.seek(0, os.SEEK_END)
        size = existing.tell()
        existing.seek(max(0, size - len(encoded)))
        if existing.read() == encoded:
            raise SystemExit(0)
flags = os.O_WRONLY | os.O_CREAT | os.O_APPEND
fd = os.open(path, flags, 0o600)
try:
    os.write(fd, encoded)
finally:
    os.close(fd)
os.chmod(path, 0o600)
PY
exit 0
