#!/usr/bin/env -S python3 -I
"""Run context-ferry BEFORE auto-compaction. Local to this Mac; not part of superpowers-plus.

  context-ferry-first.py warn   UserPromptSubmit and PostToolUse: tells the model to run the skill
  context-ferry-first.py gate   PreCompact (matcher "auto"): blocks until a completed ferry exists

Completed ferry = ~/context-ferry-*.md that contains "Session: <session_id>", has no unfilled
"_TODO: Claude" line, and was modified after this session's last compaction.
A blocked compaction makes the next warn call ask for the ferry at any context size.
Safety valve: the gate allows compaction near the model's limit, after an API error, when usage is
unknown, or when the model was asked after a block and still did not ferry.
Any internal error allows compaction. CLAUDE_HOOKS_BYPASS=1 disables both modes.
"""
import datetime, glob, json, os, re, sys, time

HOME = os.path.expanduser("~")
STATE_DIR = os.path.join(HOME, ".claude", "context-ferry-first")
TAIL = 2_000_000
MAX_STRIKES = 12  # blocks after an ask; a ferry takes several tool calls, so keep this generous


def limits(model, tokens):
    """(warn at, always allow at, growth allowed after a block, repeat interval)"""
    if tokens > 200_000 or re.search(r"(opus|sonnet|fable)-5", model or ""):
        return 250_000, 800_000, 40_000, 15_000
    return 130_000, 180_000, 10_000, 8_000


def epoch(s):
    return datetime.datetime.fromisoformat(s.replace("Z", "+00:00")).timestamp()


def records(path, tail=None):
    with open(path, "rb") as f:
        if tail:
            size = f.seek(0, 2)
            f.seek(max(0, size - tail))
        for line in f:
            if b'"usage"' in line or b"compact_boundary" in line or b"isApiErrorMessage" in line:
                try:
                    yield json.loads(line)
                except ValueError:
                    pass


def scan(path, tail=None):
    """Returns (tokens or None, model, last compaction epoch, API error since last usage)."""
    boundary, usage, error = 0.0, None, 0.0
    for r in records(path, tail):
        if not isinstance(r, dict) or r.get("isSidechain") or not r.get("timestamp"):
            continue
        ts = epoch(r["timestamp"])
        if r.get("type") == "system" and r.get("subtype") == "compact_boundary":
            boundary = max(boundary, ts)
        elif r.get("type") == "assistant":
            if r.get("isApiErrorMessage"):
                error = ts
                continue
            m = r.get("message") or {}
            u = m.get("usage") or {}
            n = sum(u.get(k) or 0 for k in
                    ("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens", "output_tokens"))
            if n and (usage is None or ts >= usage[0]):
                usage = (ts, n, m.get("model"))
    if usage is None or usage[0] <= boundary:
        return None, None, boundary, error > boundary
    return usage[1], usage[2], boundary, error > usage[0]


def ferried(sid, since):
    for p in glob.glob(os.path.join(HOME, "context-ferry-*.md")):
        try:
            if os.path.getmtime(p) <= since:
                continue
            with open(p, errors="replace") as f:
                text = f.read()
        except OSError:
            continue
        if f"Session: {sid}" in text and "_TODO: Claude" not in text:
            return True
    return False


def load(sid, boundary):
    try:
        with open(os.path.join(STATE_DIR, sid + ".json")) as f:
            s = json.load(f)
        if s.get("boundary") == boundary:
            return s
    except (OSError, ValueError):
        pass
    return {"boundary": boundary, "pending": False, "noticed_at": None, "block_tokens": None, "strikes": 0,
            "asked": False}


def save(sid, s):
    os.makedirs(STATE_DIR, exist_ok=True)
    tmp = os.path.join(STATE_DIR, f"{sid}.{os.getpid()}.tmp")
    with open(tmp, "w") as f:
        json.dump(s, f)
    os.replace(tmp, os.path.join(STATE_DIR, sid + ".json"))


def log(sid, msg):
    os.makedirs(STATE_DIR, exist_ok=True)
    with open(os.path.join(STATE_DIR, "log.txt"), "a") as f:
        f.write(f"{time.strftime('%Y-%m-%dT%H:%M:%S%z')} {sid} {msg}\n")


def warn(d, sid, path):
    if d.get("agent_id"):
        return  # subagents have their own context
    tokens, model, _, _ = scan(path, TAIL)
    if tokens is None:
        return
    warn_at, _, _, repeat = limits(model, tokens)
    has_state = os.path.exists(os.path.join(STATE_DIR, sid + ".json"))
    if tokens < warn_at and not has_state:
        return
    tokens, model, boundary, _ = scan(path)
    if tokens is None:
        return
    s = load(sid, boundary)
    if not s["pending"] and tokens < warn_at:
        return
    # Repeat only after more growth, except for the first ask after a block and for a new user prompt after one.
    recent = s["noticed_at"] is not None and tokens < s["noticed_at"] + repeat
    fresh_block = s["pending"] and (not s["asked"] or d.get("hook_event_name") == "UserPromptSubmit")
    if recent and not fresh_block:
        return
    if ferried(sid, boundary):
        return
    why = "Auto-compaction was just blocked" if s["pending"] else f"Context is at about {tokens:,} tokens"
    s.update(pending=False, noticed_at=tokens, asked=s["block_tokens"] is not None)
    save(sid, s)
    log(sid, f"warn tokens={tokens} {why}")
    text = (f"[context-ferry-first] {why}, and this session has no completed context-ferry since its last "
            "compaction. The user requires context-ferry to finish BEFORE compaction. Invoke the context-ferry "
            "skill now (full sequence), then resume the current task. The saved ~/context-ferry-<timestamp>.md "
            f"must contain the line 'Session: {sid}' and no unfilled TODO sections. If you already wrote a ferry "
            "file since the last compaction, just add that line to it.")
    print(json.dumps({"hookSpecificOutput": {"hookEventName": d.get("hook_event_name"), "additionalContext": text}}))


def gate(d, sid, path):
    if d.get("trigger") != "auto" or d.get("agent_id"):
        return 0
    tokens, model, boundary, error = scan(path)
    if ferried(sid, boundary):
        log(sid, f"allow: ferry complete tokens={tokens}")
        return 0
    if tokens is None or error:
        log(sid, f"allow: valve, usage unknown or API error tokens={tokens}")
        return 0
    _, hard, grow, _ = limits(model, tokens)
    s = load(sid, boundary)
    # One ask counts once. Compaction can retry this hook many times before the model gets a turn.
    if s["asked"]:
        s["strikes"] += 1
        s["asked"] = False
    grew = s["block_tokens"] is not None and tokens >= s["block_tokens"] + grow
    if s["strikes"] and (s["strikes"] >= MAX_STRIKES or grew):
        save(sid, s)
        log(sid, f"allow: valve, asked but not ferried tokens={tokens} strikes={s['strikes']}")
        return 0
    if tokens >= hard:
        log(sid, f"allow: valve, near limit tokens={tokens}")
        return 0
    if s["block_tokens"] is None:
        s["block_tokens"] = tokens
    s["pending"] = True
    save(sid, s)
    log(sid, f"block tokens={tokens}")
    print("[context-ferry-first] Auto-compaction blocked until context-ferry completes for this session.",
          file=sys.stderr)
    return 2


def main():
    if os.environ.get("CLAUDE_HOOKS_BYPASS") == "1":
        return 0
    d = json.load(sys.stdin)
    sid = re.sub(r"[^A-Za-z0-9_-]", "", d.get("session_id") or "")[:128]
    path = d.get("transcript_path") or ""
    if not sid or not os.path.isfile(path):
        return 0
    if sys.argv[1:] == ["gate"]:
        return gate(d, sid, path)
    warn(d, sid, path)
    return 0


if __name__ == "__main__":
    try:
        code = main()
    except Exception as e:  # fail open: never break a session
        print(f"context-ferry-first: {e!r}", file=sys.stderr)
        code = 0
    sys.exit(code)
