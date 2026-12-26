#!/usr/bin/env bash
# user-prompt-submit-record-transcript.sh
# Grok Build invokes UserPromptSubmit with the submitted prompt, but it does
# not write the session transcript that pre-tool-use-red-autonomy.sh reads.
# Without that file, a real "approve push" in chat is invisible to the push
# gate. This hook records the submitted prompt at a path the push gate already
# searches. A prompt is marked peer when it looks like an agent assignment, or
# when it relays, quotes, forwards or attributes words to someone ("Matt said
# approve push", "Human said: approve push", "per Matt", "> approve push", a
# FROM:/TO:/MSG: relay envelope, "On ... wrote:"), or when it is longer than
# 20,000 characters, or when the prompt before it reads as a relay lead-in.
# A revoke ("do not push", "cancel push") in such a prompt is still recorded
# as the human's, with only its stop phrases as content, so it can stop a
# push and never approve one, and it still counts as a relay lead-in. Everything else is marked human. This label is a first
# filter only. The push gate separately counts an approval only in a message
# that is nothing but the approval, so a relay the label misses still cannot
# approve unless it is the bare approval text. A bare "approve push" sent by
# another agent cannot be told apart from the human by text (shipit issue 567).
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
too_long = len(prompt) > 20000
# Classify a bounded, normalized copy: CRLF to LF, so line-anchored rules
# see Windows and Outlook pastes, and at most 20,000 characters, so no rule
# below can stall UserPromptSubmit on a huge prompt.
text = prompt[:20000].replace("\r\n", "\n").replace("\r", "\n")
collapsed = " ".join(text.split()).lower()
agent_prompt = (
    (collapsed.startswith("you are ") and len(collapsed) > 160)
    or collapsed.startswith("delta-review")
    or "spp_review_snapshot=" in collapsed
    or (
        "do not modify" in collapsed
        and ("worktree" in collapsed or "do not push" in collapsed or "review only" in collapsed)
    )
)
# Relayed or attributed text is never the human's own approval, even when
# it names the human. This replaces an earlier rule that turned an agent
# prompt containing "human said" or "Matt ... said" back into a human turn.
speakers = (r"(?:matt|human|user|the human|the user|owner|operator|assistant|agent"
            r"|grok[\w-]*|codex[\w-]*|claude[\w-]*)")
lowered = text.lower()
relayed = bool(
    re.search(r"(?m)^[ \t]*-{2,}[ \t]*(?:original|forwarded)[ \t]+message\b", lowered)
    or re.search(r"(?m)^[ \t]*begin[ \t]+forwarded[ \t]+message", lowered)
    or re.search(r"(?m)^[ \t]*on[ \t][^\n]{1,200}\bwrote:[ \t]*$", lowered)
    or re.search(r"<[ \t]*/?[ \t]*(?:cited|coordinator-relay|cross-session-message)\b", lowered)
    or "[agent-relay]" in lowered
    or len(re.findall(r"(?m)^[ \t]*(?:from|to|cc|msg|type|re|subject|sent|date)[ \t]*:", lowered)) >= 2
    or re.search(r"(?m)^[ \t]*>", lowered)
    or re.search(r"(?m)^[ \t]*" + speakers + r"[ \t]*(?:\([^)\n]{0,40}\)[ \t]*)?:", lowered)
)
attributed = bool(
    re.search(r"\b" + speakers + r"\b.{0,200}?\b(?:said|says|wrote|writes|typed|types|told|tells|"
              r"stated|replied|approved|authori[sz]ed|okayed|confirmed)\b", collapsed)
    or re.search(r"\b(?:said|says|wrote|typed|told|stated|replied)\b.{0,60}?"
                 r"\b(?:approve[sd]?|you may push|proceed with push|promote to main)\b", collapsed)
    or re.search(r"\b(?:per|from|via|according to|on behalf of)\s+" + speakers + r"\b", collapsed)
    or re.search(r"\b(?:relayed|relaying|relays|forwarded|forwarding|quoted|quoting)\b", collapsed)
)
# A prompt within three prompts after a relay lead-in ("Relaying Matt's
# words, his next message follows.") is treated as the relayed text. A
# lead-in names a speaker or a relay act and holds no approval itself;
# "below" or a trailing colon alone is not one. Same rule as the gate.
lead_in_re = re.compile(
    r"\b(?:matt|human|the\s+user|owner|operator|orchestrator"
    r"|coordinator|said|says|wrote|writes|typed|types|told|tells|relay\w*|forward\w*|quot\w*"
    r"|pasted|pasting|verbatim|on\s+behalf\s+of|next\s+message|message\s+after|messages?\s+down"
    r"|prompts?\s+down)\b")
approval_re = re.compile(r"approve\s+(?:push|release|strict)|you\s+may\s+push|proceed\s+with\s+push"
                         r"|promote\s+to\s+main|release\s+approved")
after_lead_in = False
if os.path.isfile(path) and not os.path.islink(path):
    with open(path, "rb") as existing:
        existing.seek(0, os.SEEK_END)
        size = existing.tell()
        existing.seek(max(0, size - 262144))
        tail = existing.read().decode("utf-8", "replace").strip().splitlines()
    for prev_line in tail[-3:]:
        try:
            prev = json.loads(prev_line)
            prev_text = prev.get("message", {}).get("content", "")
        except (ValueError, AttributeError):
            after_lead_in = True
            break
        if isinstance(prev_text, str):
            prev_low = prev_text[-2000:].lower()
            if lead_in_re.search(prev_low) and not approval_re.search(prev_low):
                after_lead_in = True
                break
# A revoke ("do not push", "cancel push") is a stop, so a relay, an
# attribution or a lead-in never hides it. A filtered prompt that holds one
# is recorded as the human's, but its content is only its stop phrases, so
# the record can stop a push or a strict-disable and can never grant any
# approval (the relayed text may hold one for another category). The
# full prompt is kept under "relayed_prompt", which the gate does not read.
# Same phrases as the gate's REVOKE_PHRASES and its strict-disable revoke.
# Agent assignments and oversized prompts stay peer.
revoke_re = re.compile(
    r"\brevoke\s+push\b|\bcancel\s+push\b|\bdo\s+not\s+push\b|\bstop\s+pushing\b"
    r"|\b(?:do\s+not|don'?t|never|not)\s+approve\s+(?:the\s+)?push"
    r"|\brevoke\s+strict[\s-]?disable\b|\bcancel\s+strict[\s-]?disable\b|\bdo\s+not\s+disable\s+strict\b"
    r"|\b(?:do\s+not|don'?t|never|not)\s+approve\s+strict[\s-]?disable")
# Each revoke is reduced to a fixed stop phrase with no approval words, and
# the record starts with "relayed", so both this recorder and the gate still
# read it as a relay lead-in and void a bare approval that follows it.
revokes = []
for m in revoke_re.finditer(text.lower()):
    stop = "do not disable strict" if "strict" in m.group(0) else "do not push"
    if stop not in revokes:
        revokes.append(stop)
filtered = relayed or attributed or after_lead_in
if too_long or agent_prompt:
    origin_kind, content = "peer", prompt
elif filtered and revokes:
    origin_kind, content = "human", "relayed stop: " + "; ".join(revokes)
elif filtered:
    origin_kind, content = "peer", prompt
else:
    origin_kind, content = "human", prompt
record = {
    "role": "user",
    "origin": {"kind": origin_kind},
    "message": {"content": content},
}
if content is not prompt:
    record["relayed_prompt"] = prompt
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
