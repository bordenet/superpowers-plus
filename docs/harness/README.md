# The AI-Harness

Skill listings and SessionStart output consume context before a skill activates.
A skill's body adds to the context when the agent loads it. The harness measures
these costs separately and compares them with budgets during test runs.

## The three stages

### 1. Sensor -- measure

[`tools/skill-size-audit.sh`](../../tools/skill-size-audit.sh) scans every
`skills/**/skill.md`, ranks them by byte count, and flags any that exceed the
fleet-wide threshold (default 10,240 bytes / 10 KB). It exits non-zero when one
or more skills are over budget, so bloat becomes a visible signal instead of a
silent accumulation.

```bash
bash tools/skill-size-audit.sh                 # human-readable table
bash tools/skill-size-audit.sh --top 10        # 10 largest only
bash tools/skill-size-audit.sh --json          # machine-readable
```

### 2. Actuator -- shrink

The [`kernel-split`](../../skills/engineering/kernel-split/skill.md)
skill (applied via [`tools/skill-partitioner`](../../tools/skill-partitioner))
splits a monolithic skill into a small activation-time **kernel** -- loaded
when the skill is selected -- plus an on-demand **reference** (a
`reference.md` companion) that loads only when a specific lookup is needed.

The kernel/reference boundary is drawn by keyword scoring on each section:
`auth`, `gate`, `verify`, `secret`, `never`, `must`, and similar signals push
sections into the kernel; `example`, `walkthrough`, `troubleshoot`, `catalog`
push them to the reference. Ambiguous sections land in a third file for human
review before `apply`.

> **Safety floor (non-negotiable) -- a RULE FOR THE SPLIT AUTHOR, not a
> property of the actuator.** Hard gates, "never" rules, and run-every-time
> decision inputs must stay in the kernel. A split that moves a gate out of the
> kernel is wrong, even if it scores a larger reduction.
>
> **The partitioner does NOT enforce this, and you must not rely on it to.**
> `tools/skill-partitioner` scans the full section body for hard-gate keywords
> only inside a heading matching `failure mode`. Every other section is scored
> on `heading + a 200-character preview`, so a `## Examples and edge cases`
> section scores -2 and goes to the reference no matter how many NEVER rules
> sit past character 200. `apply` adds no safety assertion. Verify the floor by
> reading the proposed kernel, every time.
>
> This was learned the hard way: progressive-harsh-review shipped a split that
> demoted its anti-rubber-stamping rules (the <=7 score-inflation cap, the
> REGRESSION flag, Operational-Risk veto eligibility) to the reference, where
> they loaded only on a path a rubber-stamping review never takes. They were
> moved back resident. See `reduction-history.md`.

### Test-suite machinery (added 2026-09-18)

With Bats installed, [`tools/test-all.sh`](../../tools/test-all.sh) selects suites
by run mode. The [pre-push test gate](../../tools/pre-push-test-gate.sh) uses `--fast`.

| Run | Bats coverage | Budget checks |
|---|---|---|
| Local `--fast` | `test/*.bats` except files in `test/.slow-bats`, plus all Bats files under `tests/engineering/` | Includes kernel size and reduction ledger checks. Skips `tests/harness/artifact-budgets.bats`. |
| Full local | `test/` and recursively discovered `tests/` files | Includes both suites. Artifact comparisons default to strict. |
| CI | [Discovery](../../tools/ci-bats-discovery.sh) applies [suite policy](../../tests/ci-bats-policy.txt) | Runs both suites. Artifact comparisons are advisory. Host-only measurements are skipped. |

The full local runner uses `find` to enumerate nested Bats files. With GNU
parallel it runs independent files concurrently, then runs `commit-gate-test.bats`
separately. Without GNU parallel it runs serially. Use `bats -r tests/` for a
recursive standalone run.

`tools/test-tree-guard.sh` sweeps paths declared in `test/.test-artifacts`
before a run and checks for undeclared changes. Declare any necessary in-tree
test output there. The pre-push timeout in `tools/pre-push-test-gate.sh`
requires `timeout` or `gtimeout` and accepts `PRE_PUSH_TEST_TIMEOUT`.

### 3. Regulator -- guard

The [artifact budget suite](../../tests/harness/artifact-budgets.bats) compares
measured values with a [committed manifest](../../tests/harness/artifact-baselines.json).
In comparison mode, `BUDGET_MODE=strict` fails on breaches and `advisory` reports
them. Required metric acquisition errors fail in either mode.
See [artifact budgets](artifact-budgets.md) for the rebaseline procedure.

The context-budget bats suite
([`tests/engineering/kernel-split-context.bats`](../../tests/engineering/kernel-split-context.bats))
checks the kernel byte limits for the skills listed in the suite.
Add a new row when you split another skill; do not remove or bump a row
without recording the reason in the test comment above it.

## Reduction ledger

[`reduction-history.md`](reduction-history.md) is the single source of truth
for measured reductions. Record the before and after byte counts and the percentage reduction for each split.

The ledger contains the aggregate pre-simplification baseline and the `Applied`
split table. Append a row per split; do not reorder. Report **Retained**
(kernel + reference, recoverable at runtime) separately from **Deleted** (gone
from the skill entirely) -- conflating them once hid a real regression.

## Config precedence resolver (harness sibling)

[`tools/resolve-config.sh`](../../tools/resolve-config.sh) is a small
four-tier config resolver that lives beside the harness. Any script that
previously encoded its own env-var / dotfile / global-install fallback can
call `resolve-config get <kind> <key>` instead:

1. `SP_CONFIG_<KIND>_<KEY>` environment variable
2. `<nearest .git parent>/.codex-config/<kind>/<key>` (project-local)
3. Repos listed in `~/.codex/repos.txt` (repo-source)
4. `~/.codex/config/<kind>/<key>` (global install)

Valid kinds: `mcp`, `env`, `allowlist`, `hook`, `template`. Coverage:
`tests/tools/config-precedence.bats`.

## The savings have a ceiling, and we measure it honestly

Not every large skill is a good split candidate:

- Skills whose bulk is one monolithic section score near zero on the partitioner
  and cannot be auto-split without restructuring first.
- Skills whose "reference-looking" content is actually a run-every-time decision
  input must stay in the activation-time kernel even if the raw partitioner
  score suggests otherwise. The safety floor overrides the score.

Do not chase percentages past the safety floor. When the split does not clear
the 40% target after safety-correct curation, record the reason in the
reduction ledger's `Deferred` table under `Reason` and defer.

## Related docs

| Doc | What's in it |
|---|---|
| [`reduction-history.md`](reduction-history.md) | Per-split ledger and cumulative savings |
| [`artifact-budgets.md`](artifact-budgets.md) | Regulator: budget regression tests and rebaseline workflow |
| [`ip-audit-evidence.md`](ip-audit-evidence.md) | Scan call sites, aggregate block evidence, and the no-weakening decision |
