"""Check or refresh existing Codex registrations without changing the user's hook configuration."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import shlex
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
RED = "pre-tool-use-red-autonomy.sh"
# Original Desktop copy deployed before the provenance matrix was checked into tools/codex-hooks.
LEGACY_DESKTOP = "2fcce8ad3569b187f7377773d78f9106f664e35c2aa35abd8347a9eebd1c85d6"
PREVIOUS = "6437acd9edf5968713614abd31113a1279ef7f95bee15bafb17afb173efbb6da"
SCOPED_PUSH = "8973e46d3fe77f7e50652eea3e4dcf854c653b47a50b880b0316753b228a8ef0"


def check(home, apply=False):
    config = home / ".codex/hooks.json"
    if not config.is_file():
        return 0
    target = home / ".codex/hooks" / RED
    source = ROOT / "tools/codex-hooks" / RED
    groups = json.loads(config.read_text(encoding="utf-8"))["hooks"]
    for group in groups.get("PreToolUse", []):
        for rule in group.get("hooks", []):
            if rule.get("type") != "command" or not isinstance(rule.get("command"), str):
                continue
            try:
                words = shlex.split(rule["command"])
            except ValueError:
                continue
            if len(words) == 1 and os.path.expandvars(os.path.expanduser(words[0])) == str(target):
                return refresh(source, target, apply)
    return 0


def refresh(source, target, apply):
    if target.is_symlink() or target.parent.is_symlink() or target.parent.parent.is_symlink():
        sys.exit("Refusing linked approval hook path")
    incoming = source.read_bytes()
    current = target.read_bytes() if target.exists() else None
    if incoming == current and os.access(target, os.X_OK):
        return 0
    if not apply:
        sys.exit(f"Registered Codex hook missing or stale: {target.name}")
    if current != incoming and current is not None and hashlib.sha256(current).hexdigest() not in {
        LEGACY_DESKTOP, PREVIOUS, SCOPED_PUSH
    }:
        sys.exit("Unrecognized local Codex approval policy. Review before replacement.")
    target.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=target.parent) as directory:
        pending = Path(directory) / source.name
        pending.write_bytes(incoming)
        subprocess.run(["bash", "-n", str(pending)], check=True)
        pending.chmod(0o755)
        pending.replace(target)
    print(f"Refreshed registered Codex hook: {source.name}")
    return 0


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apply", action="store_true", help="Refresh registered, managed copies")
    args = parser.parse_args()
    try:
        sys.exit(check(Path.home(), args.apply))
    except (ValueError, OSError, KeyError, AttributeError, TypeError, subprocess.SubprocessError) as exc:
        sys.exit(f"Codex guardrail verification failed: {type(exc).__name__}")
