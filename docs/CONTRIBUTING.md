# Contributing

How to add new skills to superpowers-plus. For upstream fork governance and the PR-wide gates (commit gate, using-superpowers change gate), see [CONTRIBUTING.md](../CONTRIBUTING.md) at the repo root.

## Adding a Skill

### 1. Create the Directory

```bash
mkdir -p skills/{domain}/{skill-name}
```

Use an existing domain or create a new one. Current domains:

- `writing/` — text quality, AI slop detection
- `engineering/` — code review, pre-commit gates
- `issue-tracking/` — issue management
- `wiki/` — documentation
- `observability/` — auditing and tracking
- `productivity/` — workflow automation
- `research/` — external research
- `security/` — vulnerability scanning
- `experimental/` — unstable skills

### 2. Create Skill Directory Structure

```bash
mkdir -p skills/{domain}/{skill-name}
touch skills/{domain}/{skill-name}/skill.md
```

**Multi-file skills (for skills >200 lines):**

```markdown
skills/{domain}/{skill-name}/
├── skill.md        # REQUIRED: Core skill with YAML frontmatter
├── examples.md     # OPTIONAL: Extended examples (loaded on demand)
└── reference.md    # OPTIONAL: Detailed reference material
```

The `skill.md` file MUST contain all trigger conditions. Auxiliary files are loaded when the skill references them with `See also:` links.

### 3. Write the Skill

Use this template:

```markdown
---
name: skill-name
source: superpowers-plus
triggers: ["trigger phrase 1", "trigger phrase 2", "another trigger"]
description: One sentence describing what it does.
---

# Skill Name

## When to Invoke

Invoke when:
- [Condition 1]
- [Condition 2]

Do NOT invoke when:
- [Exception 1]

## Procedure

1. [Step 1]
2. [Step 2]
3. [Step 3]

## Output Format

[Describe expected outputs, tables, or artifacts]

## Failure Modes

| Failure | Detection | Recovery |
|---------|-----------|----------|
| [Failure type] | [How to detect] | [How to recover] |
```

### Frontmatter Requirements

| Field | Required | Example |
|-------|----------|---------|
| `name` | ✅ | `link-verification` |
| `source` | ✅ | `superpowers-plus` |
| `triggers` | ⚡ | `["verify links", "check URL"]` (see below) |
| `description` | ✅ | One sentence, no "Triggers on" — triggers are in the array |

### Superpowers vs Explicit Skills

**Choose the right type for your skill:**

| Type | Triggers Field | When to Use |
|------|----------------|-------------|
| **Superpower** | `triggers: ["phrase1", "phrase2"]` | Skill should auto-fire when user says certain phrases |
| **Explicit Skill** | `triggers: []` or omit | Skill should only run when explicitly requested |

**Use superpowers (with triggers) when:**

- The skill applies to a common workflow pattern (e.g., "fix this bug")
- Auto-firing prevents mistakes (e.g., pre-commit checks)
- The skill is part of a dependency chain (e.g., wiki-orchestrator triggers link-verification)

**Use explicit skills (no triggers) when:**

- The skill is a meta-tool (help, observability, metrics)
- Running it has side effects the user should consciously choose (e.g., security-upgrade)
- It's experimental or heavyweight
- It requires context that can't be detected from phrases alone

**Note:** The `triggers` array enables automated auditing via `./tools/skill-trigger-validator.sh`. Skills without triggers should be listed in `EXPLICIT_SKILLS` in the validator to avoid false warnings.

### 4. Validate Triggers

Before committing, run the trigger validator:

```bash
./tools/skill-trigger-validator.sh audit
```

This checks for:

- Missing `triggers` arrays
- Unexpected overlaps with other skills
- Registry completeness

### 5. Install and Verify

```bash
./install.sh
node ~/.codex/superpowers-augment/superpowers-augment.js find-skills | grep skill-name
```

## Skill Writing Guidelines

**Do:**

- Start with "When to Invoke" — AI needs to know when to use it
- Include concrete examples
- Define failure modes
- Keep procedures to 5-10 steps

**Don't:**

- Use vague language ("consider", "might want to")
- Include conditional logic without defaults
- Omit the "Do NOT invoke" section
- Write procedures longer than one screen

## Testing Your Skill

1. Start a new conversation with your AI assistant
2. Run bootstrap: `node ~/.codex/superpowers-augment/superpowers-augment.js bootstrap`
3. Create a scenario that should trigger your skill
4. Verify the skill fires and produces expected output
5. Test edge cases and failure modes

## Submitting Changes

### Running installer and hook tests

Use a full Git checkout. The installer checkpoint compares tracked inputs with
a pinned commit. The Codex lifecycle tests load earlier shipped scripts from
commits `90794d4` and `dfab583` to exercise upgrades and removal. In a shallow
clone, fetch the missing history with `git fetch --unshallow origin` first.

### Selecting ShellCheck

Full, fast and scoped validation use the ShellCheck version in
`config/validation-toolchain.json`. Check the exact selection with
`python3 tools/validation-toolchain.py --check fast`. When the system version
differs, provision the verified release once in a dedicated empty directory.

```bash
python3 tools/validation-toolchain.py --provision-shellcheck "$HOME/.local/share/superpowers-plus-shellcheck-0.11.0"
```

The runner selects that directory for validation only. Keep it limited to
the ShellCheck executable. The direct Bats setup also selects that copy.
There is no need to unlink Homebrew tools or edit shell startup files.
See the [December incident report](incidents/2026-12-30-codex-approval-failures.md)
for the failure and replay evidence.

### Before Committing

**Install the pre-commit hook** (recommended):

```bash
./tools/install-hooks.sh
```

This will automatically block commits that violate quality standards.

**Or manually run the harsh review:**

```bash
./tools/harsh-review.sh
```

### Quality Requirements (Enforced by CI)

All PRs must pass these checks:

| Check | Requirement |
|-------|-------------|
| File endings | Exactly one newline at EOF (`0a`) |
| Shell scripts | `#!/usr/bin/env bash` shebang |
| Shell scripts | Pass `bash -n` and `shellcheck` |
| JSON files | Valid syntax |
| Required files | README.md, AGENTS.md, etc. must exist |

**CI will block merge if any check fails.**

### Skill-Optimization Baselines

This repo runs four optimization-safety detectors in CI on every PR:

| Detector | Catches |
|----------|---------|
| `test/ei-move-detector.test.js` | `<EXTREMELY_IMPORTANT>` / Hallucination Prevention / Incident Log / References / Failure Modes blocks moved out of `skill.md` |
| `test/operative-move-detector.test.js` | Drops in `## Step N` / `⛔` / HARD-GATE table rows / fenced code blocks |
| `test/hub-anchor-validator.test.js` | Cross-skill `Step N` references whose target anchor disappeared |
| `test/skill-invocation-smoke.test.js` | `use-skill` body missing per-skill expected substrings, or trigger phrases that no longer rank in top-3 |

The `hub-anchor-validator` auto-discovers hub skills — skills that orchestrate others by cross-referencing their `Step N` / `Stage N` anchors. To register a skill as a hub and enable this validation, declare the skills it references in frontmatter:

```yaml
---
name: my-hub-skill
composition:
  uses: [target-skill-a, target-skill-b]
---
```

Any `Step N` / `Stage N` reference inside that skill will then be verified against the target skill's headings on every PR.

Each detector compares the current skill state against a baseline manifest committed to the repo:

- `test/ei-baseline.json`
- `test/operative-baseline.json`
- `test/skill-invocation-fixtures.json`

**If your PR fails one of these detectors AND the change is intentional**, regenerate the affected baseline:

```bash
# Update EI / protected-section baseline
node test/ei-move-detector.test.js --update

# Update operative-pattern baseline
node test/operative-move-detector.test.js --update

# Re-emit goldens for skills you touched
node test/compress.test.js --update

# Add/refresh fixture entry for the smoke test (required for new skills)
node tools/seed-invocation-fixtures.js
```

Auto-seeded fixture entries (those whose triggers are "too generic to assert top-3") should have their `triggers` array filled in manually after seeding — see the fixture file's `verified_by` field.

Stage the regenerated baseline alongside your skill change in the same commit and explain in the PR body why the change is intentional.

**For shrinkage that exceeds the 30% length-floor on a protected block**, add a waiver string to your **PR body** (not the commit message — CI reads the PR body via the `EI_WAIVERS`/`OP_WAIVERS` environment variables):

```
EI-WAIVER: skills/<domain>/<skill> -42% — split block into clearer sub-sections
```

(Equivalently for operative-move-detector: `OP-WAIVER: <skill> <pattern> -<n> — <reason>`.)

**For a skill deletion or archival**, run `--update` to remove the skill from the baseline rather than using a waiver. Archived skills are no longer loaded at runtime — their protected content is effectively deleted from the agent's context.

If you don't know whether the failure is intentional, don't run `--update` — open the PR with the failure visible and ask in review.

### Measurement Tools

The following tools are used by the optimization program and are not part of the normal skill-authoring workflow. They are checked in for reproducibility.

| Tool | Purpose | When to re-run |
|------|---------|----------------|
| `node tools/tokenize-skills.js <repo-root>` | Counts tiktoken tokens per skill, writes TSV to stdout | After bulk skill changes to update token inventory |
| `node tools/measure-comp-headroom.js` | Estimates filler-trim headroom per skill | After drafting new skills or major rewrites |
| `bash tools/test-archive-skip.sh <repo-root>` | Verifies `_*` directories are excluded from loader | After adding or removing `_archive/` directories |
| `node tools/classify-skill-blocks.js` | Classifies EI / operative / declarative blocks per skill | Before optimization triage decisions |

Output files committed under `tools/optimization-baseline/` are point-in-time snapshots. Regenerate them only when the baseline measurement needs to change; include the regenerated file in the PR.

### Auto-Fix Available

```bash
./tools/harsh-review.sh --fix
```

This will automatically fix file endings.

### Pull Request Process

1. Fork the repository
2. Create a feature branch
3. Add your skill
4. Run `./tools/harsh-review.sh` (must pass)
5. Submit a pull request with:
   - Skill name and purpose
   - Example trigger scenario
   - Example output
6. Complete the PR checklist (auto-populated from template)

---

## Versioning

superpowers-plus uses [Semantic Versioning](https://semver.org/):

| Change Type | Version Bump | Example |
|-------------|--------------|---------|
| Bug fixes, minor updates | PATCH | 1.0.0 → 1.0.1 |
| New skills, features | MINOR | 1.0.0 → 1.1.0 |
| Breaking changes | MAJOR | 1.0.0 → 2.0.0 |

### Creating a Release

Releases map 1:1 with git tags. Each release is created by pushing an annotated tag.

#### Step 1: Prepare the Release

1. **Update version in `install.sh`:**

   ```bash
   VERSION="X.Y.Z"
   ```

2. **Update CHANGELOG.md:**
   - Move `[Unreleased]` items to new version section
   - Add date: `## [X.Y.Z] - YYYY-MM-DD`
   - Add compare link at bottom: `[X.Y.Z]: https://github.com/bordenet/superpowers-plus/compare/vPREVIOUS...vX.Y.Z`

3. **Create PR and merge to main:**

   ```bash
   git checkout -b chore/release-X.Y.Z
   git add -A
   git commit -m "chore: release vX.Y.Z"
   git push origin chore/release-X.Y.Z
   # Create PR, wait for CI, merge
   ```

#### Step 2: Create and Push Tag (Manual)

After the PR is merged to main:

```bash
git checkout main
git pull origin main
git tag -a vX.Y.Z -m "Release vX.Y.Z"
git push origin vX.Y.Z
```

> **Why manual?** Branch protection requires PRs for all pushes to `main`. PATs cannot bypass this without disabling protection entirely. The 5-second manual tag step preserves branch security.

#### Step 3: Automation Takes Over

Once the tag is pushed, `release.yml` creates the GitHub Release with changelog notes extracted from CHANGELOG.md.

### Version Check

Users can verify their installed version:

```bash
./install.sh --version
```
