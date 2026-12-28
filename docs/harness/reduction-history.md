# Reduction history

Rolling log of before/after sizes for every `kernel-split` application in
this repo. This file is the single source of truth for the harness README
ledger; any diagram or dashboard is downstream of the numbers here.

## Pre-simplification resident baseline

The aggregate baseline captured before any simplification work is committed at
`tools/optimization-baseline/resident-baseline-20260917.json`. Its key costs are
60,725 installed-listing bytes (about 15,181 tokens), 4,049 bytes of injected
SessionStart context (about 1,012 tokens), 136 duplicate installed entries, and
122 projected automatic repo skills.

`tools/resident-cost-report.py --repo` supplies the CI-safe budget metrics.
`--host` supplies the local installed-state comparison. The listing is
always-on cost. A `skill.md` body is activation-time cost and is not resident
until that skill loads. Record both surfaces rather than calling them both
"resident."

## Aggregate phase ledger

Append one row at each phase gate. `Body bytes` is the sum of repository
`skill.md` files; it is activation inventory, not always-on context.

| Phase | Date | Commit | Listing bytes | Auto skills | Body bytes | Host listing bytes | SessionStart bytes | Host duplicate entries | Note |
|---|---|---|---:|---:|---:|---:|---:|---:|---|
| Pre-simplification | 2026-09-17 | `0216a9ab` | 32,840 | 122 | 1,019,947 | 60,725 | 4,049 | 136 | rollback tag `pre-simplification` |

## How to add a row

1. Record the pre-split byte count: `wc -c skills/<domain>/<skill>/skill.md`
2. Apply the split: `bash tools/skill-partitioner apply ...`
3. Record the post-split kernel byte count: `wc -c skills/<domain>/<skill>/skill.md`
4. Reduction percentage: `(before - after) * 100 / before`
5. Add a row below in `Applied` (append, do not reorder).
6. If the split legitimately failed the 40% target, put it under `Deferred` with
   the reason.

Percentages are the net reduction of the activation-time kernel vs the
pre-split `skill.md`. Bytes moved to `reference.md` do not count toward the
activated skill body.

A split does two different things, and this ledger reports them separately
because conflating them hid a real regression once already. **Moved** bytes
leave the kernel but stay in the skill unit, reachable through the section
loader. **Deleted** bytes leave the skill entirely -- prose compressed,
examples dropped, tables condensed. Only `Retained` is recoverable at runtime;
`Deleted` is a permanent content decision and needs its own justification.
Earlier revisions of this table described all three splits as content that
"moved to `reference.md`", which was false for roughly half of PHR.

## Applied

| Skill | Before | Kernel after | Reference | Retained | Deleted | Reduction | Note |
|---|---|---|---|---|---|---|---|
| progressive-harsh-review | 18018 | 8493 | 1602 | 10095 | 7923 (43%) | 52% | Persona weights, vetoes, verdicts, convergence, anti-recursion, the sentinel rule, AND the verbatim `## Failure Modes` table stay resident; project-floor detail and the report format load from `reference.md` through trusted managed tooling. The Failure Modes table was moved BACK into the kernel on review: loading it on demand put the anti-rubber-stamping rules (the <=7 score-inflation cap, the REGRESSION flag, Operational-Risk veto eligibility) behind the exact condition they exist to prevent. Deleted: the three long-form `### Persona N` lens definitions and `## Artifact-Aware Persona Mapping`, condensed into one persona dimension table per the approved Phase 2A plan. 2026-09-20: llm-skill-review found the kernel-split loader's installed-path precedence was reversed (`.agents`->`.codex`->`.claude` instead of the canonical `.claude`->`.codex`->`.agents`) and bound the wrong loader to a source-checkout fallback -- both fixed by replacing the block with the exact canonical template debate/context-ferry already use (also removes an unguarded `cmp` dependency that hard-failed on the sanctioned `--skip-augment` staleness state). Also fixed a stale "detailed failure recovery" phrase in the Reference loading prose that resolved to no real heading. 2026-09-21: persona count made explicit (all three only for irreversible artifacts, else SeniorArchCritic alone; unsure -> three) and re-review continues the same reviewer on the delta. Kept under the 8,500 budget by removing two Failure Modes rows that restated Step 8 and the REJECT verdict row, and by replacing the now-false "sentinel binds to HEAD" line with the content-scoped rule from `tools/lib/sentinel-scope.sh`. |
| context-ferry | 10688 | 7122 | 3116 | 10238 | 450 (4%) | 33% | Full/PreCompact routing, durable-state priority, safety invariants, origin-bound reference loading, AND the verbatim `## Failure Modes` table remain resident; the output scaffold, output path, and fidelity/privacy detail live in `reference.md`. Failure Modes moved back resident for the same reason as PHR. Deleted: prose compression of step narration. 2026-09-20: llm-skill-review found (S0) the kernel-split had silently replaced Step 1's explicit checkbox-toggle/`BLOCKED:`-comment/write-back-to-disk mechanics with the unoperationalized verb "track" -- restored. Also added `Output path` to the routing table (was orphaned, unreachable via the documented loader) and a sensitive-content-scan trigger to the PreCompact abbreviated path, which previously never loaded that check at all. |
| debate | 13660 | 7703 | 5136 | 12839 | 821 (6%) | 43% | Mandatory routing and origin-bound installed/source reference loading remain resident; detailed protocols and examples moved to `reference.md`. Deleted: worked example prose and duplicated persona text now sourced from PHR. 2026-09-18: `## Rationalizations to reject` moved back resident from reference.md (matches PHR/context-ferry precedent -- anti-rubber-stamping content must not live behind the on-demand-load condition it prevents). 2026-09-20: llm-skill-review found the kernel-split had silently DELETED (not relocated) the REQUIRED `adversarial-search` invocation, and the hostile-review dispatch step named no concrete tool -- both restored. Added a resident `## Failure Modes` table (debate had none, unlike its two Phase-2A siblings). Renumbered reference.md's `### Step N` subheadings, which had drifted onto the pre-split 5-step scheme while a body sentence already used the current 6-step scheme ("Step 3 of 6") in the same section. 2026-09-21: kernel unchanged (7,703). The continued-reviewer rule went into reference.md's Step 6 hard gate rather than the kernel, keeping the kernel byte-identical. |

### September 2026 integration notes

The Phase 2A splits landed on `dev`. Work on the operative-move detector made
it reference-aware. The separate P1h test-pruning commit `ced54426` proposed
removing the PHR compression golden. If integrating that work, retain Debate's
`expected_substrings`, `verified_by`, `verified_at`, and `merge_requirement`
fields alongside fixture validation and trigger refresh. The
[Debate safety test](../../tests/engineering/debate-safety.bats) checks those fields.

## Deferred (score under 40% after safety-correct curation)

| Skill | Reason | Follow-up |
|---|---|---|
| _none yet_ | | |

## Regenerate totals

```bash
python3 - <<'PY'
import re, pathlib
p = pathlib.Path("docs/harness/reduction-history.md").read_text()
rows = re.findall(r"^\| [^|_]+\s*\|\s*(\d+)\s*\|\s*(\d+)\s*\|", p, re.M)
before = sum(int(b) for b, _ in rows)
after  = sum(int(a) for _, a in rows)
if before:
    print(f"Applied splits: {len(rows)}")
    print(f"Cumulative: {before} B -> {after} B = {before - after} B saved ({(before - after) * 100 // before}%)")
else:
    print("No applied splits recorded.")
PY
```
