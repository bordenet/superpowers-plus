"""Replay Desktop event shapes in a private home. Only the local bare-repository integration test executes Git pushes."""

import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
HOOK = Path(os.environ.get("CODEX_RED_HOOK", ROOT / "tools/codex-hooks/pre-tool-use-red-autonomy.sh"))
BRANCH = "fix/publish"
PUSH = f"git push -u origin HEAD:refs/heads/{BRANCH}"


class PushPolicy(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(prefix="codex policy ")
        self.addCleanup(directory.cleanup)
        self.home = Path(directory.name).resolve()
        self.env = {k: v for k, v in os.environ.items()
                    if not k.startswith("GIT_") and k != "CLAUDE_HOOKS_BYPASS"}
        self.env.update(HOME=str(self.home), CLAUDE_HOOKS_PATTERNS_FILE_OVERRIDE=str(
            ROOT / "claude-config/red-autonomy-patterns.txt"))
        self.workspace = self.home / "workspace"
        self.checkout = self.home / "linked checkout"
        self.git("init", "-q", "-b", "main", str(self.workspace))
        self.git("-C", str(self.workspace), "commit", "-q", "--allow-empty", "-m", "candidate")
        self.git("-C", str(self.workspace), "worktree", "add", "-q", "-b", BRANCH, str(self.checkout))

    def git(self, *args):
        subprocess.run(["git", "-c", "user.name=Reviewer", "-c", "user.email=qa@example.test", *args],
                       check=True, cwd=self.home, env=self.env)

    def check(self, command, expected, **fields):
        event = dict(tool_name="Bash", hook_event_name="PreToolUse", cwd=str(self.checkout),
                     tool_input={"command": command}, session_id="test")
        event.update(fields)
        result = subprocess.run(["bash", str(HOOK.resolve())], input=json.dumps(event), text=True,
                                env=self.env, cwd=self.workspace, capture_output=True, timeout=8)
        self.assertEqual(result.returncode, expected, (command, result.stderr))
        if expected:
            self.assertIn("BLOCKED", result.stderr)
            self.assertNotIn("approve push", result.stderr.lower())
        else:
            self.assertFalse((self.home / ".claude/consumed").exists())

    def test_stock_desktop_nested_call_and_followup(self):
        transcript = self.home / "events.jsonl"
        transcript.write_text(json.dumps({"type": "response_item", "payload": {
            "type": "custom_tool_call", "name": "exec", "call_id": "parent",
            "input": 'await tools.exec_command({cmd:"' + PUSH + '"})'}}) + "\n")
        self.check(PUSH, 0, tool_use_id="child", transcript_path=str(transcript))
        self.check(PUSH, 0, tool_use_id="retry", transcript_path=str(transcript))

    def test_no_transcript_session_or_parent_metadata_needed(self):
        for cmd in (PUSH, f"git push origin {BRANCH}", f"git push --set-upstream origin {BRANCH}",
                    "PRE_PUSH_TEST_TIMEOUT=1800 " + PUSH):
            with self.subTest(cmd=cmd):
                self.check(cmd, 0, session_id=None)

    def test_cwd_is_the_execution_checkout_even_outside_workspace(self):
        self.check(PUSH, 0, workspace_cwd=str(self.home))
        for cwd in (None, ".", str(self.workspace), str(self.home / "absent")):
            with self.subTest(cwd=cwd):
                self.check(PUSH, 2, cwd=cwd)
        self.git("-C", str(self.checkout), "switch", "-q", "--detach")
        self.check(PUSH, 2)

    def test_wrong_executor_or_conflicting_path(self):
        self.check(PUSH, 2, tool_target_is_remote=True)
        self.check(PUSH, 2, review_only=True)
        self.check(PUSH, 2, tool_input={"command": PUSH, "workdir": str(self.workspace)})

    def test_high_risk_and_unsupported_actions_stay_separate(self):
        legacy = self.home / ".claude/session-env/test.push-approval"
        legacy.parent.mkdir(parents=True)
        legacy.write_text("push")
        for cmd in ("git push --force origin fix/publish", PUSH + " --force-with-lease",
                    "git push origin --delete fix/publish", "git push origin :fix/publish",
                    "git push origin +HEAD:refs/heads/fix/publish", "git push --mirror origin",
                    "git push origin --tags", "git push origin HEAD:refs/tags/v1",
                    "git push origin other", PUSH + " other", PUSH.replace("origin", "mirror"),
                    "git push origin HEAD:refs/heads/main", "git push --no-verify origin fix/publish",
                    "git branch -D other", PUSH + " && false", "PRE_PUSH_TEST_TIMEOUT=0 " + PUSH):
            with self.subTest(cmd=cmd):
                self.check(cmd, 2)

    def test_integration_branch_checked_out(self):
        for branch in ("main", "master", "dev", "release/v1"):
            self.git("-C", str(self.workspace), "branch", "-M", branch)
            self.check("git push origin " + branch, 2, cwd=str(self.workspace))

    def test_read_only_commands(self):
        self.check("git status --short", 0)
        self.check("git log -1", 0)

    def test_git_configuration_cannot_expand_the_push(self):
        self.git("-C", str(self.checkout), "config", "remote.origin.push", "refs/heads/*:refs/heads/other/*")
        self.check(f"git push origin {BRANCH}", 2)
        self.check(PUSH, 0)
        self.git("-C", str(self.checkout), "config", "push.followTags", "true")
        self.check(PUSH, 2)

    def test_literal_diagnostics(self):
        self.check("printf '%s\\n' 'git push origin fix/publish'", 0)
        self.check("printf '%s\\n' 'note' && git push --force origin fix/publish", 2)

    def test_literal_policy_fixtures(self):
        fixture = "cat > tests/example.py <<'PY'\nexample = 'git push origin fix/publish'\nPY"
        self.check(fixture, 0)
        self.check(fixture + "\ngit push --force origin fix/publish\nPY", 2)
        self.check(fixture.replace("<<'PY'", "<<PY"), 2)
        self.check('rg -n "git push -u" tests/example.py', 0)
        self.check('rg -n "git push -u" tests/example.py && ' + PUSH, 2)

    def test_staged_hook_preserves_git_pre_push_and_retry(self):
        remote = self.home / "local.git"
        self.env["GIT_ALLOW_PROTOCOL"] = "file"
        self.git("init", "-q", "--bare", str(remote))
        self.git("-C", str(self.checkout), "remote", "add", "origin", str(remote))
        pre_push = self.workspace / ".git/hooks/pre-push"
        pre_push.write_text('#!/bin/sh\necho repository-check >&2\ntest -f "$HOME/passed"\n')
        pre_push.chmod(0o755)
        self.check(PUSH, 0)
        denied = subprocess.run(["git", *PUSH.split()[1:]], cwd=self.checkout, env=self.env,
                                capture_output=True, text=True, timeout=10)
        self.assertNotEqual(denied.returncode, 0)
        self.assertIn("repository-check", denied.stderr)
        self.assertEqual(subprocess.check_output(["git", "ls-remote", "origin"], cwd=self.checkout,
                                                  env=self.env), b"")
        (self.home / "passed").touch()
        self.check("PRE_PUSH_TEST_TIMEOUT=1800 " + PUSH, 0)
        self.env["PRE_PUSH_TEST_TIMEOUT"] = "1800"
        self.git("-C", str(self.checkout), *PUSH.split()[1:])
        self.git("-C", str(remote), "show-ref", "--verify", "--quiet", "refs/heads/" + BRANCH)
