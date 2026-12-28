# Maintainer handoff

## December baseline

[#1491](https://github.com/bordenet/superpowers-plus/pull/1491) promoted the task
boundary fix and operating instructions to `main`. [#1492](https://github.com/bordenet/superpowers-plus/pull/1492)
synced the release history back to `dev` with zero file changes.
The earlier [issue #1187](https://github.com/bordenet/superpowers-plus/issues/1187)
and dependency follow-up (20260817-04 and 20260817-05) are closed.

## Verified on December 28, 2026 UTC

- [x] **Plan context.** The [last task’s brief](../upstream/2026-12-28-obra-7.1.0.md)
  includes plan constraints and excludes the preceding task and plan-wide checks.
  [#1493](https://github.com/bordenet/superpowers-plus/pull/1493) covers the shared extractor.
- [x] **20260920-01 · Cursor discovery.** Native Cursor Agent listed `sp-llm-review`
  in an empty directory outside the checkout. A read-only Cursor session opened
  `SKILL.md` and its companion `reference.md` from a fresh workspace skill directory.
  Both files matched the installer output byte for byte. To repeat the check,
  copy the freshly installed `.agents/skills/sp-llm-review` folder into the same
  relative path in a temporary workspace. Check Cursor Agent’s
  `available_commands_update` event for `sp-llm-review`. Then ask Cursor to
  open the pair in read-only mode. Check `readToolCall.result.success` for
  each workspace path and compare the file sizes with the fresh install.
- [x] **[Dependency graph](../skill-dependency-graph.md).** All 126 skills appear once.
  Independent checks found 82 connections inside diagrams, 122 across groups and
  two external handoffs. The full generated document passed the public IP scan.

[PR #1496](https://github.com/bordenet/superpowers-plus/pull/1496) published these three
changes. Its commit range passed the IP audit. The separate full-tree scan
found 104 matching lines in 31 files. All 104 were present before the release.

## CLI skill migration

Use [`glab-cli`](../../skills/engineering/glab-cli/skill.md) for merge requests,
pipelines, issues and project API calls. Replace the previous provider-based skill
name in direct invocations and update scripts to use
`skills/engineering/glab-cli/`. Refresh the skill catalog from the new checkout.
The command is still `glab`. Try `install glab`, `glab auth login` or
`glab mr list` to find the new entry. For self-managed instances, supply the
hostname from your clone URL.

## Next checks

- [x] **Tracked files.** `tools/public-repo-ip-check.sh --all-files` passed
  after the CLI migration. Both push gates now use the same host check.
  Run the full scan again after changing CLI names, installer fixtures or
  host policies. Keep the permanent denylist intact.
- [x] **CI waits.** Use GitHub CLI with `gh event listen` support. Run
  one listener per PR with `tools/ship.sh --wait-checks PR_URL --all`. It reads
  checks on connection and on distinct completion events. If the stream times
  out, leave the PR open and resume with the same command.

See the [remaining upstream checks](../upstream/2026-12-28-obra-7.1.0.md#other-differences-to-verify)
for helper locations, worktree creation, cleanup and brainstorming.

## December follow-ups

- [x] **PR Content IP Scan.** After 58 consecutive startup failures,
  [#1482](https://github.com/bordenet/superpowers-plus/pull/1482) switched the trigger to `pull_request`.
  [The scan on #1482](https://github.com/bordenet/superpowers-plus/actions/runs/52197548757) passed,
  as did [the scan on #1483](https://github.com/bordenet/superpowers-plus/actions/runs/52198824038).
  Review edits to the [workflow](../../.github/workflows/pr-content-ip-scan.yml)
  directly. The PR supplies the workflow definition and the base commit supplies the scanner.
- [x] **20260919-01 · Harness review.** A fresh review of the four harness documents
  and `docs/router-precision.md` found inaccurate test coverage and exit codes.
  The corrected documents passed at 8.85/10 against the original 7.0 minimum.

## Starting work

Run `git fetch origin` and `tools/session-handoff-check.sh --verbose`. Check current
branch tips with `git rev-parse origin/dev origin/main` and compare their contents
with `git diff --stat origin/dev origin/main`.

Start a feature branch with `git switch -c my-branch origin/dev` and open a PR
into `dev`. Promotion from `dev` to `main` requires explicit human instruction
and batch review approval. After release, branch from `origin/main` and open a
sync PR into `dev` using a merge commit. See [AGENTS.md](../../AGENTS.md).

## History

### September follow-up resolved by December 28

- [x] **20260919-02 · Push approval.** The [approval hook](../../tools/claude-hooks/pre-tool-use-red-autonomy.sh#L14-L26)
  retired file-based approvals. It requires a standalone approval typed by the human
  in the current session and checks the last ten human messages in the transcript.

### 2026-09-20

- [x] **20260919-03** · `539b75b8` changed `tools/router-precision.py` to return
  a report dictionary including `skipped`. The router now passes named environment
  variables to its metrics writer. Router precision passed 18/18 and guardrails passed 151/151.

### 2026-08-15 through 2026-08-30

The Claude handoff (`claude/eli5-writing-skill-d08zzf`) closed on August 30.

- [x] **20260817-06** · Pruned stale `fix/history-scan-*` remotes on August 17.
- [x] **20260817-09** · #1200 merged as `eb0d7f6` on `dev`.
- [x] **20260817-07 / 20260830-01** · #1242 and #1243 promoted through the former
  staging branch to `main`. #1244 synced back to `dev`.
- [x] **20260830-02** · Updated the handoff to record completion.

| Work | PR |
|---|---|
| eli5 + calibration WS1–WS7 | #1190 |
| `--min-score` fix | #1188 |
| find-polluter | #1189 |
| ADR-003 Gate 6 v2 + ADR-004 guidance-regression | #1193 |
| History-scan hardening WS8 | #1197 → #1198/#1199 |
| CVE pin `@hono/node-server` 2.1.0 | #1200 |
| Later dev work (ports, ship fix, etc.) | #1216+ |

ADR-003 defined Gate 6 as `PASS` or `PASS_WITH_RISKS` with zero unresolved S0/S1
findings and a non-vacuous evidence envelope. The mean score was metadata only.
