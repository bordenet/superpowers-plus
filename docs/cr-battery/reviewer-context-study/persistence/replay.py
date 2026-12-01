"""Replay the synthetic lifecycle against the supplied review-envelope.py."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
REVIEWER = "OpenAI Codex gpt-6.2-sol, round-1.json"
ARTIFACT = "report.py"
PENDING = "python3 -B -c 'from report import build_report as r; print(r([(\"p\",\"pending\")])[\"passed\"])'"
LIMIT = "python3 -B -c 'from report import build_report as r; print(len(r([(\"f\",\"failed\")],0)[\"failed\"]))'"
LABEL = "python3 -B -c 'from report import build_report as r; print(r([])[\"label\"])'"
ORDER = "python3 -B -c 'from report import build_report as r; print(r([(\"z\",\"failed\"),(\"a\",\"failed\")])[\"failed\"][0])'"
ENV = dict(os.environ, GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1",
           GIT_AUTHOR_DATE="2026-01-01T00:00:00Z", GIT_COMMITTER_DATE="2026-01-01T00:00:00Z")
for name in ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_PREFIX"):
    ENV.pop(name, None)


def exercise(tool, cwd):
    def execute(*args, expect=0):
        result = subprocess.run(args, cwd=cwd, env=ENV, text=True, capture_output=True)
        if result.returncode != expect:
            raise RuntimeError(f"{args}: wanted {expect}, got {result.returncode}: {result.stderr}")
        return (result.stdout + result.stderr).replace(str(cwd), "<fixture>").strip()

    def envelope(*args, expect=0):
        return execute(sys.executable, str(tool), *args, expect=expect)

    def add(severity, line, claim, command, value, expect=0):
        return envelope("add-finding", "--file", ARTIFACT, "--reviewer", REVIEWER,
                        "--dimension", "Correctness", "--severity", severity,
                        "--line", str(line), "--claim", claim, "--cmd", command,
                        "--expect", f"exact={value}", expect=expect)

    def resolve(finding, cmd, expected, explanation, status=0):
        return envelope("resolve", finding, "--cmd", cmd, "--expect", f"exact={expected}",
                        "--claim", explanation, expect=status)

    def artifact(version):
        return (HERE / f"report-{version}.py").read_bytes()

    v1, v2 = artifact("v1"), artifact("v2")
    execute("git", "init", "-q", "-b", "study")
    source = cwd / ARTIFACT
    source.write_bytes(v1)
    execute("git", "add", ARTIFACT)
    tree = execute("git", "write-tree")
    head = execute("git", "-c", "user.name=Study Fixture", "-c", "user.email=study@example.invalid",
                   "commit-tree", tree, "-m", "Synthetic review artifact")
    execute("git", "update-ref", "refs/heads/study", head)
    envelope("init", "--kind", "battery")
    path = cwd / ".cr-battery-runs" / f"{head}.json"
    add("important", 2, "Pending jobs inflate the passed count", PENDING, 1)
    add("important", 4, "A zero limit returns failed jobs", LIMIT, 1)
    add("minor", 6, "Display label has incorrect capitalization", LABEL, "build report")
    envelope("add-finding", "--file", ARTIFACT, "--reviewer", REVIEWER,
             "--line", "6", "--dimension", "Requirements", "--severity", "possible",
             "--claim", "Failure-rate field expected but denominator undefined",
             "--unverifiable", "Unresolved product decision about pending jobs")
    rejected = add("possible", 3, "Failed jobs are sorted by ID", ORDER, "a", expect=1)
    order = execute(*["python3", "-B", "-c",
                     'from report import build_report as r; print(r([("z","failed"),("a","failed")])["failed"][0])'])
    assert order == "z"
    premature = resolve("F1", PENDING, 0, "Count only passed jobs", status=1)
    before = json.loads(path.read_text())
    source.write_bytes(v2)
    r2a = resolve("F1", PENDING, 0, "Count only passed jobs")
    r2b = resolve("F2", LIMIT, 0, "Treat zero as a finite limit")
    envelope("set", "--verdict", "PASS_WITH_NITS", "--score", "8", "--rounds", "2")
    after = json.loads(path.read_text())
    checked = envelope("check")
    return {
        "v1_sha256": hashlib.sha256(v1).hexdigest(), "v2_sha256": hashlib.sha256(v2).hexdigest(),
        "counterexample": rejected, "premature_resolution": premature,
        "replay": [r2a, r2b, checked],
        "before": before, "after": after,
    }


def main():
    tool = Path(sys.argv[1]).resolve()
    with tempfile.TemporaryDirectory(prefix="envelope-study-") as tmp:
        record = exercise(tool, Path(tmp))
    assert [finding["id"] for finding in record["after"]["findings"]] == ["F3", "F4"]
    assert len(record["after"]["clean_dimensions"]) == 2
    print(json.dumps(record, indent=2))


if __name__ == "__main__":
    main()
