"""Check, refresh, or uninstall managed Codex hooks. Preserve custom policy."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import shlex
import stat
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
RED = "pre-tool-use-red-autonomy.sh"
# Original Desktop copy deployed before the provenance matrix was checked into tools/codex-hooks.
LEGACY_DESKTOP = "2fcce8ad3569b187f7377773d78f9106f664e35c2aa35abd8347a9eebd1c85d6"
PREVIOUS = "6437acd9edf5968713614abd31113a1279ef7f95bee15bafb17afb173efbb6da"
SCOPED_PUSH = "8973e46d3fe77f7e50652eea3e4dcf854c653b47a50b880b0316753b228a8ef0"


# Reviewed releases and the intermediate Desktop builds deployed on Dec 30.
MANAGED_RED = {
    LEGACY_DESKTOP, PREVIOUS, SCOPED_PUSH,
    "0579560663fe65bf18aa9927b2b25672460b1f53d5d5400b1b98464530e2c4a5",  # 5.4.0
    "3d7b715d3c721f5555338f5df7259d54dfd48d1d76cef6b22aeffe7b95be69ff",  # 1e589c1
    "b7e81a68cee0fd7a5af9355402748731923ca5caa48e73c0547e9604a9ae1eca",  # 606e18b
    "0255ec7ed2cc20de6a4df8953498f3f570f094654d2ea3f6e34fec9e1e3927ee",  # 113e698
    "fb0f78594172bee1c6acf8e51af2619cf59e115c2d9138da8163839bb36fb53a",  # e3b58a9
    "6f805fe0b6fc1c22eceee20d0f0dc28c417e8f93a04892beb07c0c52361f181c",  # 2507f77
    "e10cf1eac416cc9ec8a6ceb6eaa765a4d28c0fd69a331dfe41766a3c312ff3a0",  # 585cf6d
    "f52a02b9c46a49ad1bd27cd2d816f78116d90785f18c14834de55689542716a2",  # 99a1a70
}


def executable(rule):
    if rule.get("type") != "command" or not isinstance(rule.get("command"), str):
        return None
    try:
        words = shlex.split(rule["command"])
    except ValueError:
        return None
    if words[:1] in (["/usr/bin/env"], ["env"]):
        words = words[1:]
    if len(words) == 2 and words[0] in ("bash", "/bin/bash", "/usr/bin/bash", "/usr/local/bin/bash", "/opt/homebrew/bin/bash"):
        words = words[1:]
    if len(words) == 1:
        return Path(os.path.expandvars(os.path.expanduser(words[0])))
    return None


def check(home, apply=False):
    config = home / ".codex/hooks.json"
    if not config.is_file():
        return 0
    target = home / ".codex/hooks" / RED
    source = ROOT / "tools/codex-hooks" / RED
    groups = json.loads(config.read_text(encoding="utf-8"))["hooks"]
    for group in groups.get("PreToolUse", []):
        for rule in group.get("hooks", []):
            if executable(rule) == target:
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
    if current != incoming and current is not None and hashlib.sha256(current).hexdigest() not in MANAGED_RED:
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


def uninstall(home, dry_run):
    base = home / ".codex"
    config = base / "hooks.json"
    folder = base / "hooks"
    if any(path.is_symlink() for path in (base, config, folder)):
        sys.exit("Refusing linked Codex hook path")
    original = config.read_bytes() if config.exists() else None
    data = json.loads(original) if original is not None else {}
    groups = data.get("hooks", {})
    # The review-strategy registrar owns its paired shell and Python adapters.
    owned = set()
    scripts = {}
    for host in ("claude-hooks", "codex-hooks"):
        for source in (ROOT / "tools" / host).glob("*.sh"):
            if source.name == "pre-tool-use-review-strategy.sh":
                continue
            target = folder / source.name
            if target.is_symlink():
                continue
            if not target.exists():
                # A dangling registration would recreate the hook on upgrade.
                owned.add(target)
                continue
            if not target.is_file():
                continue
            current = target.read_bytes()
            shipped = source.read_bytes()
            if current == shipped or (
                source.name == RED and hashlib.sha256(current).hexdigest() in MANAGED_RED
            ):
                owned.add(target)
                scripts[target] = current
            elif current.splitlines()[:2] == shipped.splitlines()[:2]:
                # Older variants carry the same script header. Keep local edits.
                owned.add(target)

    removed = 0
    retained = set()
    preserved = set()
    for event, blocks in list(groups.items()):
        kept = []
        for block in blocks:
            rules = block.get("hooks", [])
            remaining = [rule for rule in rules if executable(rule) not in owned]
            for rule in remaining:
                path = executable(rule)
                if path and path.parent == folder and path.name.endswith(".sh"):
                    preserved.add(path)
                command = rule.get("command")
                if not isinstance(command, str):
                    continue
                # Keep a script used by an unrecognized wrapper.
                if not command.lstrip().startswith(("echo ", "printf ")):
                    retained.update(path for path in scripts if path.name in command)
            removed += len(rules) - len(remaining)
            if len(remaining) == len(rules):
                kept.append(block)
            elif remaining:
                kept.append(dict(block, hooks=remaining))
        if kept:
            groups[event] = kept
        elif blocks:
            del groups[event]

    for target in sorted(preserved):
        print("Kept custom Codex registration:", target.name)
    for target in retained:
        del scripts[target]
        print("Preserved Codex script referenced by a custom command:", target.name)
    if not scripts and not removed:
        return
    print(f"Codex cleanup: {removed} registrations, {len(scripts)} managed scripts"
          + (" (dry run)" if dry_run else ""))
    if dry_run:
        return
    if removed:
        mode = stat.S_IMODE(config.stat().st_mode)
        with tempfile.TemporaryDirectory(dir=base) as tmp:
            pending = Path(tmp) / config.name
            pending.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")
            pending.chmod(mode)
            if config.read_bytes() != original:
                sys.exit("Codex hook configuration changed during uninstall")
            with tempfile.NamedTemporaryFile(dir=base, prefix="hooks.json.pre-uninstall.", delete=False) as backup:
                backup.write(original)
            pending.replace(config)
    for target, previous in scripts.items():
        if target.is_symlink() or target.read_bytes() != previous:
            sys.exit("Codex hook changed during uninstall: " + target.name)
        target.unlink()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--remove", action="store_true")
    parser.add_argument("--dry-run", action="store_true")
    mode.add_argument("--apply", action="store_true", help="Refresh registered, managed copies")
    args = parser.parse_args()
    try:
        if args.remove:
            sys.exit(uninstall(Path.home(), args.dry_run))
        sys.exit(check(Path.home(), args.apply and not args.dry_run))
    except (ValueError, OSError, KeyError, AttributeError, TypeError, subprocess.SubprocessError) as exc:
        sys.exit(f"Codex guardrail verification failed: {type(exc).__name__}")
