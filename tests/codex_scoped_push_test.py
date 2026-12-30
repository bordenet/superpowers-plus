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

    def check(self, note, expected, tokens=TARGET, followup=None, speaker="user", cwd=...,
              workspace=None, process=None, tool_paths=None, remote=False):
        path = self.home / "synthetic.jsonl"
        rows = [record([(speaker, "user.text", note)])]
        if followup is not None:
            rows.append(record([("user", "user.text", followup)]))
        path.write_text("".join(json.dumps(row) + "\n" for row in rows))
        payload = {"tool_name": "Bash", "tool_input": {"command": " ".join(tokens), **(tool_paths or {})},
                   "session_id": "scope", "transcript_path": str(path), "cwd": str(self.home)}
        if cwd is None:
            payload.pop("cwd")
        elif cwd is not ...:
            payload["cwd"] = cwd
        if remote:
            payload["tool_target_is_remote"] = True
        if workspace is not None:
            payload["workspace_cwd"] = str(workspace)
        result = subprocess.run(["bash", str(HOOK.resolve())], input=json.dumps(payload), env=self.env,
                                capture_output=True, cwd=process or self.home, text=True, timeout=12)
        self.assertEqual(result.returncode, expected, result.stderr)
        audit = (self.home / ".claude/hooks/hook-audit.log").read_text().rstrip()
        self.assertTrue(audit.endswith(" reason=" + ("approved-push(transcript)" if expected == 0 else "no-approval")), audit[-95:])

    def test_direct_approval_and_direct_command_list(self):
        self.check("Approve push", 0)
        self.check("Approve push, approve pr, approve merge; continue", 0)
        self.check(self.scoped, 0)
        self.check("Approve push for " + BRANCH + " at " + self.head, 0)

    def linked_checkout(self, parent=None):
        linked = (parent or self.home) / "linked checkout"
        self.git("branch", "-m", "session-root")
        self.git("worktree", "add", "-q", "-b", BRANCH, str(linked), "HEAD")
        self.git("-C", str(linked), "commit", "-q", "--allow-empty", "-m", "linked")
        head = self.git("-C", str(linked), "rev-parse", "HEAD")
        return str(linked), "approve push for " + BRANCH + " at " + head

    def test_linked_checkout_has_its_own_branch_and_revision(self):
        linked, note = self.linked_checkout()
        self.check(note, 0, cwd=linked)

    def test_workspace_parent_of_a_linked_checkout(self):
        with tempfile.TemporaryDirectory() as workspace:
            linked, note = self.linked_checkout(Path(workspace))
            self.check(note, 0, cwd=linked, process=workspace)

    def test_matching_execution_metadata(self):
        linked, note = self.linked_checkout()
        self.check(note, 0, cwd=linked, workspace=self.home,
                   tool_paths={"cwd": linked, "workdir": linked})

    def test_remote_executor_cannot_use_local_checkout_proof(self):
        self.check(self.scoped, 2, remote=True)

    def test_explicit_session_checkout(self):
        self.check(self.scoped, 0, cwd=str(self.home), workspace=self.home)

    def test_linked_checkout_must_match_both_the_event_and_approval(self):
        linked, note = self.linked_checkout()
        self.check(note, 2)
        self.check(note, 2, cwd=None, workspace=self.home)
        self.check(note, 2, cwd=linked, workspace=linked)
        self.check(self.scoped, 2, cwd=linked, workspace=self.home)
        self.check(note, 2, cwd=linked, workspace=self.home, followup="Stop. Revoke approval.")
        self.git("-C", linked, "switch", "-q", "--detach")
        self.check(note, 2, cwd=linked, workspace=self.home)

    def test_independent_checkout_is_not_a_linked_worktree(self):
        other = self.home / "independent"
        self.git("clone", "-q", "--no-local", str(self.home), str(other))
        self.check(self.scoped, 2, cwd=str(other))
        self.check(self.scoped, 2, cwd=str(other), workspace=self.home)

    def test_invalid_execution_directory_never_defaults_to_the_session(self):
        for invalid in (False, [], {}, "", ".", str(self.home / "missing"),
                        str(self.home / "synthetic.jsonl")):
            with self.subTest(cwd=invalid):
                self.check(self.scoped, 2, cwd=invalid, workspace=self.home)

    def test_tool_input_cannot_retarget_the_runtime_checkout(self):
        linked, note = self.linked_checkout()
        for key in ("workdir", "cwd"):
            with self.subTest(key=key):
                self.check(note, 2, tool_paths={key: linked})
                self.check(self.scoped, 2, tool_paths={key: None})
                self.check(self.scoped, 2, tool_paths={key: "."})
                self.check(note, 2, cwd=linked, workspace=self.home,
                           tool_paths={key: str(self.home)})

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
