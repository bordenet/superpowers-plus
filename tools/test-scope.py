#!/usr/bin/env python3
"""Deterministic blast-radius planner. Full suites run only by exception.

Usage:
  tools/test-scope.py --plan [--base REF] [--files PATH ...] [--full] [--root DIR]
  tools/test-scope.py --execute --job local|node|shell|quality [--base REF] [--full]
  tools/test-scope.py --github-output PATH [--base REF] [--job NAME]

Modes:
  none    documentation-only change; IP scan, no Node or Shell suites
  scoped  mapped code change; run only the tests that name those files
  full    harness, workflow, unmapped code, missing base, or --full
"""
from __future__ import annotations

import argparse
import json
import os
import runpy
import subprocess
import sys
from pathlib import Path

DOC_NAMES = frozenset({"CHANGELOG.md", "README.md", "LICENSE", "LICENSE.md"})
FULL_FILES = frozenset({
    "tools/test-all.sh",
    "tools/test-scope.py",
    "tools/ci-bats-discovery.sh",
    "tools/validation-receipt.py",
    "tools/validation-strategy.py",
    "tools/validation-inputs.py",
    "tools/validation-toolchain.py",
    "tools/ci-validation-reuse.js",
    "tools/pre-commit",
    "tools/pre-push",
    "tools/commit-msg",
    "test/setup_suite.bash",
    "tests/ci-bats-policy.txt",
    "config/validation-inputs.json",
    "config/validation-checks.json",
    "install.sh",
    "uninstall.sh",
})
FULL_PREFIXES = (
    ".github/workflows/",
    "tools/validation-",
    "tools/lib/validation-",
    "tools/lib/ci-validation-",
    "config/validation-",
)
CODE_SUFFIXES = frozenset({
    ".sh", ".bash", ".js", ".py", ".bats", ".json", ".yml", ".yaml",
})
SKILL_COMPANIONS = (
    "test/skill-router.test.js",
    "test/skill-discovery.test.js",
    "test/skill-dag-coverage.test.js",
    "test/skill-dag-order.test.js",
    "test/frontmatter.test.js",
    "test/skill-count-consistency.bats",
    "test/skill-invocation-smoke.test.js",
)
TEST_GLOBS = (
    "test/*.bats",
    "test/*.test.js",
    "test/*.test.sh",
    "tests/**/*.bats",
    "skills/**/tests/**/*.bats",
    "skills/**/tests/**/*.sh",
    "tools/tests/**/*.sh",
    "tools/tests/**/*.py",
)


def is_docs(path: str) -> bool:
    if path in DOC_NAMES:
        return True
    if path.startswith("docs/") and path.endswith(".md"):
        return True
    if path.startswith("exercises/") and path.endswith(".md"):
        return True
    return False


def is_full_path(path: str) -> bool:
    if path in FULL_FILES:
        return True
    return any(path.startswith(prefix) for prefix in FULL_PREFIXES)


def is_code(path: str) -> bool:
    suffix = Path(path).suffix
    if suffix in CODE_SUFFIXES:
        return True
    return path.startswith("tools/") and suffix == ""


def git(root: Path, *args: str) -> subprocess.CompletedProcess[str]:
    env = os.environ.copy()
    for name in ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_PREFIX"):
        env.pop(name, None)
    return subprocess.run(
        ["git", "-C", str(root), *args],
        check=False,
        capture_output=True,
        text=True,
        env=env,
    )


def changed_files(root: Path, base: str | None, explicit: list[str]) -> tuple[list[str], str | None]:
    if explicit:
        return sorted(set(explicit)), None
    if not base:
        for candidate in ("origin/dev", "origin/main"):
            probe = git(root, "rev-parse", "--verify", candidate)
            if probe.returncode == 0:
                base = candidate
                break
    if not base:
        return [], "missing-base"
    verified = git(root, "rev-parse", "--verify", base)
    if verified.returncode != 0:
        return [], "missing-base"
    names: set[str] = set()
    ranged = git(root, "diff", "--name-only", f"{base}...HEAD")
    if ranged.returncode != 0:
        ranged = git(root, "diff", "--name-only", base)
    if ranged.returncode != 0:
        return [], "diff-failed"
    names.update(line for line in ranged.stdout.splitlines() if line)
    worktree = git(root, "diff", "--name-only", "HEAD")
    if worktree.returncode == 0:
        names.update(line for line in worktree.stdout.splitlines() if line)
    staged = git(root, "diff", "--name-only", "--cached")
    if staged.returncode == 0:
        names.update(line for line in staged.stdout.splitlines() if line)
    untracked = git(root, "ls-files", "--others", "--exclude-standard")
    if untracked.returncode == 0:
        names.update(line for line in untracked.stdout.splitlines() if line)
    return sorted(names), None


def discover_tests(root: Path) -> list[str]:
    found: list[str] = []
    for pattern in TEST_GLOBS:
        for path in root.glob(pattern):
            if path.is_file():
                found.append(path.relative_to(root).as_posix())
    return sorted(set(found))


def read_text(path: Path) -> str:
    try:
        return path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return ""


def needles_for(path: str) -> list[str]:
    name = Path(path).name
    values = [path, name]
    # Skill bodies live under skills/<domain>/<skill-name>/; the directory
    # name is the identifier tests actually mention.
    parts = Path(path).parts
    if len(parts) >= 3 and parts[0] == "skills" and name in {"skill.md", "SKILL.md"}:
        values.append(parts[2])
        values.append("/".join(parts[:3]) + "/")
    return [value for value in values if len(value) >= 4]


def tests_for_file(root: Path, path: str, tests: list[str], bodies: dict[str, str]) -> list[str]:
    selected: list[str] = []
    if path in tests:
        selected.append(path)
    needles = needles_for(path)
    stem = Path(path).stem
    for test in tests:
        test_name = Path(test).name
        test_stem = Path(test).stem.replace(".test", "")
        # Filename identity is exact. A bare stem inside another test body is
        # too common ("ship" appears in comments) and would recreate a full run.
        if len(stem) >= 4 and (test_stem == stem or test_name.startswith(stem + ".")):
            selected.append(test)
            continue
        body = bodies[test]
        if any(needle in body or needle in test for needle in needles):
            selected.append(test)
    if path.startswith("skills/") and path.endswith(".md"):
        for companion in SKILL_COMPANIONS:
            if (root / companion).is_file():
                selected.append(companion)
    return selected


def empty_run() -> dict:
    return {
        "full": False,
        "ip_scan": True,
        "harsh": "none",
        "shellcheck": [],
        "bats": [],
        "node": [],
        "shell": [],
    }


def plan(root: Path, files: list[str], force_full: bool, fault: str | None) -> dict:
    run = empty_run()
    if force_full:
        run["full"] = True
        run["harsh"] = "full"
        return result("full", "explicit --full", files, run)
    if fault:
        run["full"] = True
        run["harsh"] = "full"
        return result("full", fault, files, run)
    if not files:
        return result("none", "no changed files", files, run)
    if all(is_docs(path) for path in files):
        run["harsh"] = "changed"
        return result("none", "documentation-only", files, run)
    if any(is_full_path(path) for path in files):
        run["full"] = True
        run["harsh"] = "full"
        hit = next(path for path in files if is_full_path(path))
        return result("full", f"harness or workflow change: {hit}", files, run)

    tests = discover_tests(root)
    bodies = {test: read_text(root / test) for test in tests}
    selected: set[str] = set()
    unmapped: list[str] = []
    shellcheck: list[str] = []
    for path in files:
        if is_docs(path):
            continue
        if path.endswith(".sh") or path in ("tools/pre-commit", "tools/pre-push", "tools/commit-msg"):
            shellcheck.append(path)
        matched = tests_for_file(root, path, tests, bodies)
        if matched:
            selected.update(matched)
        elif is_code(path) or path.startswith("skills/"):
            unmapped.append(path)
    if unmapped:
        run["full"] = True
        run["harsh"] = "full"
        return result("full", "unmapped code change: " + ", ".join(unmapped), files, run)

    bats = sorted(item for item in selected if item.endswith(".bats"))
    node = sorted(item for item in selected if item.endswith(".js"))
    shell = sorted(item for item in selected if item.endswith(".sh") or item.endswith(".py"))
    run.update({
        "harsh": "changed",
        "shellcheck": sorted(set(shellcheck)),
        "bats": bats,
        "node": node,
        "shell": shell,
    })
    return result("scoped", "mapped code change", files, run)


def result(mode: str, reason: str, files: list[str], run: dict) -> dict:
    return {
        "schema": 1,
        "mode": mode,
        "reason": reason,
        "changed": files,
        "run": run,
    }


def check_changed_files(root: Path, files: list[str]) -> int:
    """Check only the files in the plan. Do not rescan the skill corpus."""
    rc = 0
    for relative in files:
        path = root / relative
        if not path.is_file():
            continue
        data = path.read_bytes()
        if data and not data.endswith(b"\n"):
            print(f"FAIL {relative}: missing trailing newline", flush=True)
            rc = 1
        elif data.endswith(b"\n\n"):
            print(f"FAIL {relative}: extra trailing newline", flush=True)
            rc = 1
        if path.suffix == ".json":
            try:
                json.loads(data.decode("utf-8"))
            except (UnicodeDecodeError, json.JSONDecodeError) as error:
                print(f"FAIL {relative}: invalid JSON ({error})", flush=True)
                rc = 1
        if path.suffix == ".sh" or relative in ("tools/pre-commit", "tools/pre-push", "tools/commit-msg"):
            syntax = subprocess.run(["bash", "-n", str(path)], cwd=root)
            if syntax.returncode != 0:
                print(f"FAIL {relative}: bash -n", flush=True)
                rc = 1
    return rc


def run_cmd(root: Path, argv: list[str]) -> int:
    print("+ " + " ".join(argv), flush=True)
    completed = subprocess.run(argv, cwd=root)
    return completed.returncode


def execute(root: Path, decision: dict, job: str) -> int:
    mode = decision["mode"]
    run = decision["run"]
    print(f"test-scope: mode={mode} reason={decision['reason']} job={job}", flush=True)
    if decision["changed"]:
        print("changed: " + ", ".join(decision["changed"]), flush=True)

    if job == "local" and mode == "full":
        return run_cmd(root, ["bash", "tools/test-all.sh", "--fast"])
    if job in ("node", "shell", "quality") and mode == "full":
        print("test-scope: full suite required; caller must run the registered full checks", flush=True)
        return 0

    needs_lint = (job in ("local", "quality", "shell") and run["shellcheck"]
                  or job in ("local", "shell") and run["bats"])
    if needs_lint:
        if not (root / "config/validation-toolchain.json").is_file():
            print("test-scope: missing config/validation-toolchain.json", file=sys.stderr)
            return 1
        try:
            toolchain = runpy.run_path(str(root / "tools/validation-toolchain.py"))
            toolchain["preflight"](root, ["shellcheck"], os.environ)
        except (OSError, ValueError, RuntimeError) as exc:
            print(f"test-scope: {exc}", file=sys.stderr)
            return 1

    rc = 0
    if run["ip_scan"] and (root / "tools/public-repo-ip-check.sh").is_file():
        rc = run_cmd(root, ["bash", "tools/public-repo-ip-check.sh"]) or rc

    if job in ("local", "quality") and run["harsh"] == "changed":
        rc = check_changed_files(root, decision["changed"]) or rc

    if job in ("local", "quality", "shell") and run["shellcheck"]:
        rc = run_cmd(root, ["shellcheck", "-x", *run["shellcheck"]]) or rc

    if job in ("local", "shell"):
        for suite in run["bats"]:
            rc = run_cmd(root, ["bats", suite]) or rc
        for suite in run["shell"]:
            argv = ["python3", suite] if suite.endswith(".py") else ["bash", suite]
            rc = run_cmd(root, argv) or rc

    if job in ("local", "node"):
        for suite in run["node"]:
            rc = run_cmd(root, ["node", suite]) or rc

    if mode == "none" and job in ("node", "shell"):
        print(f"test-scope: {job} suites skipped; documentation-only change", flush=True)
    return rc


def write_github_output(path: Path, decision: dict) -> None:
    with path.open("a", encoding="utf-8") as handle:
        handle.write(f"mode={decision['mode']}\n")
        handle.write(f"reason={decision['reason']}\n")
        handle.write(f"base={decision.get('base') or ''}\n")


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--plan", action="store_true")
    parser.add_argument("--execute", action="store_true")
    parser.add_argument("--job", choices=("local", "node", "shell", "quality"), default="local")
    parser.add_argument("--base")
    parser.add_argument("--files", nargs="+", default=[])
    parser.add_argument("--full", action="store_true")
    parser.add_argument("--root")
    parser.add_argument("--github-output")
    return parser.parse_args(argv)


def main(argv: list[str]) -> int:
    args = parse_args(argv)
    root = Path(args.root).resolve() if args.root else Path(__file__).resolve().parent.parent
    files, fault = changed_files(root, args.base, args.files)
    decision = plan(root, files, args.full, fault)
    decision["base"] = args.base or ""
    if args.github_output:
        write_github_output(Path(args.github_output), decision)
    if args.execute:
        return execute(root, decision, args.job)
    json.dump(decision, sys.stdout, indent=2, sort_keys=True)
    sys.stdout.write("\n")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
