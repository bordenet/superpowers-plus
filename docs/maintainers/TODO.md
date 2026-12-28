# Maintainer handoff

## After the December sync · 2026-12-28 UTC

Promotion [#1480](https://github.com/bordenet/superpowers-plus/pull/1480) put `main` at `2d0752b7`.
The sync back to `dev` in [#1481](https://github.com/bordenet/superpowers-plus/pull/1481)
put `dev` at `8f7a8233`. Both commits have the same tree (`e0b65340`).

Before #1482 opened, GitHub CLI reported zero open PRs, zero open issues and zero open
Dependabot alerts. [Issue #1187](https://github.com/bordenet/superpowers-plus/issues/1187)
is closed (20260817-04). The `@hono/node-server` alert follow-up (20260817-05)
can also leave the queue.

## Next checks

- [ ] **Plan context.** Confirm that a worker receiving only the last task sees
  the plan’s global constraints and stops before plan-wide checks. See the
  [7.1.0 comparison](../upstream/2026-12-28-obra-7.1.0.md) for a test plan.

- [ ] **20260920-01 · Cursor discovery.** After a fresh install, confirm Cursor lists
  `sp-llm-review` and opens its `reference.md` from outside the checkout. The loader
  read the reference from the shared `.agents/skills` directory in a shell test.
  The test did not exercise Cursor’s skill discovery.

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
