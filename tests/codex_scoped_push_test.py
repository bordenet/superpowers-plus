"""Replay Codex hook events in an empty test home. No tool command is executed."""

import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

from codex_notice_matrix import record

ROOT = Path(__file__).resolve().parents[1]
HOOK = Path(os.environ.get("CODEX_RED_HOOK", ROOT / "tools/codex-hooks/pre-tool-use-red-autonomy.sh"))
BRANCH = "codex/unit-media-evidence"
TARGET = ["git", "push", "--set-upstream", "origin", "HEAD:refs/heads/" + BRANCH]


class ScopedPush(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.home = Path(temporary.name)
        self.env = dict(os.environ, HOME=str(self.home),
                        CLAUDE_HOOKS_PATTERNS_FILE_OVERRIDE=str(ROOT / "claude-config/red-autonomy-patterns.txt"))
        for key in ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_PREFIX"):
            self.env.pop(key, None)
        self.git("init", "-q", "-b", BRANCH)
        self.git("commit", "-q", "--allow-empty", "-m", "first")
        self.head = self.git("rev-parse", "HEAD")
        self.scoped = "approve push for " + BRANCH + " at " + self.head[:7]

    def git(self, *args):
        return subprocess.check_output(
            ["git", "-c", "user.name=Reviewer", "-c", "user.email=qa@example.test", *args],
            cwd=self.home, env=self.env, text=True
        ).strip()

    def check(self, note, expected, tokens=TARGET, followup=None, speaker="user", cwd="."):
        path = self.home / "synthetic.jsonl"
        rows = [record([(speaker, "user.text", note)])]
        if followup is not None:
            rows.append(record([("user", "user.text", followup)]))
        path.write_text("".join(json.dumps(row) + "\n" for row in rows))
        payload = {"tool_name": "Bash", "tool_input": {"command": " ".join(tokens)},
                   "session_id": "scope", "transcript_path": str(path), "cwd": str(self.home)}
        if cwd is None:
            payload.pop("cwd")
        elif cwd != ".":
            payload["cwd"] = cwd
        result = subprocess.run(["bash", str(HOOK.resolve())], input=json.dumps(payload), env=self.env,
                                capture_output=True, cwd=self.home, text=True, timeout=12)
        self.assertEqual(result.returncode, expected, result.stderr)
        audit = (self.home / ".claude/hooks/hook-audit.log").read_text().rstrip()
        self.assertTrue(audit.endswith(" reason=" + ("approved-push(transcript)" if expected == 0 else "no-approval")), audit[-95:])

    def test_direct_approval_and_direct_command_list(self):
        self.check("Approve push", 0)
        self.check("Approve push, approve pr, approve merge; continue", 0)
        self.check(self.scoped, 0)
        self.check("Approve push for " + BRANCH + " at " + self.head, 0)

    def test_scope_cannot_be_reused(self):
        self.check(self.scoped, 2, cwd=None)
        self.check(self.scoped, 2, cwd=str(self.home.parent))
        for note in ("approve pr, approve merge", "hold; approve push", "No! approve push",
                     self.scoped + "; approve push", "approve push for other at 1234567; approve push"):
            self.check(note, 2)
        for note in (self.scoped.replace("codex/", "Codex/"), self.scoped + " if ready",
                     self.scoped + " or main", self.scoped + "; hold", "They said " + self.scoped,
                     "“" + self.scoped + "”", "not " + self.scoped, self.scoped[:-2]):
            with self.subTest(note=note):
                self.check(note, 2)
        self.check(self.scoped, 2, followup="Stop. Revoke approval.")
        self.check(self.scoped, 2, speaker="harness")
        for tokens in (TARGET[:-1]+["HEAD:refs/heads/other"], TARGET+["refs/heads/extra"],
                       TARGET[:-2]+["mirror", TARGET[-1]], TARGET+["--force"],
                       TARGET[:-1]+[":refs/heads/"+BRANCH], TARGET+["&&", "false"]):
            with self.subTest(tokens=tokens):
                self.check(self.scoped, 2, tokens=tokens)
        self.git("commit", "-q", "--allow-empty", "-m", "changed")
        self.check(self.scoped, 2)
