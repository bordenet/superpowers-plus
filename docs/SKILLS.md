# Skill Reference

Complete list of skills in superpowers-plus. Auto-trigger skills fire based on context; explicit skills are invoked manually.

<!-- SKILL-COUNT: 126 -->
<!-- Generated from skills/ directory. Update when adding or removing skills. -->

## Engineering (56)

| Skill | Description |
|-------|-------------|
| `blast-radius-check` | Search for ALL usages before modifying existing code. Prevents breaking unrelated consumers. |
| `brainstorming` | Explores user intent, requirements, and design before implementation. Fires before creative work. |
| `branch-flow-gate` | Trusted-advisor gate for branch and PR hygiene. Advises on base alignment, retry-suffix branches, back-sync naming, and PR hygiene. Always exits 0 — advisory only. |
| `branch-sync-gate` | Pull gate — MANDATORY before any work on an existing shared branch. git fetch + status check before touching code, running tests, or making changes. |
| `code-review-battery` | Dispatches up to 7 parallel specialist reviewers instead of one shallow pass. Slash command: `/sp-cr-battery [min-score]` (optional 1.0–10.0 quality threshold, default 7.0). |
| `codebase-recon` | Investigates a feature area, RCA, or cross-repo audit through 8 structured lenses (security, auth, data flow, error handling, config/secrets, test coverage, API surface, cross-repo consistency). Produces a findings table with evidence. |
| `codeowners-drift-audit` | Audits CODEOWNERS for unowned files, dead rules, and invalid owner references. Works with GitHub and GitLab; degrades to advisory-only when neither CLI is authenticated. |
| `cognitive-complexity-refactoring` | Refactors functions flagged by Biome for excessive cognitive complexity. |
| `debug-conductor` | PREVIEW. Conductor-led bounded investigation for complex distributed incidents. |
| `debate` | Generates 3+ decision options, builds comparison matrix, red-teams the winner. |
| `dispatching-parallel-agents` | Use when facing 2+ independent tasks that can be worked on without shared state or sequential dependencies. |
| `domain-build` | Builds, deploys, and documents skills from a completed domain-design output. Walking skeleton -> remaining P0s -> cookbook -> handoff cycle. |
| `evidence-adjudicator` | Synthesizes evidence from investigator branches into a root cause verdict. |
| `executing-plans` | Use when you have a written implementation plan to execute in a separate session with review checkpoints. |
| `external-cli-audit` | Audits wrapper scripts invoking external CLIs. Enumerates defaults via `--help` before declaring correct. Catches silent scope/identity defaults bash can't see. |
| `feature-development` | Full lifecycle orchestrator: brainstorm, debate, plan, TDD, review, verify. |
| `field-rename-verification` | Traces READ, STORE, PASS paths when renaming fields or changing API contracts. |
| `finishing-a-development-branch` | Guides completion of development work when implementation is done: mandates code review, presents merge/PR/cleanup options. |
| `git-branch-conventions` | Enforces semantic prefix naming on branch creation. |
| `gitlab-cli` | Full reference card for GitLab operations via `glab`: MRs, CI/CD, variables, issues, raw API. Includes macOS/Windows install and auth walkthrough. |
| `hotfix-charter` | Gates `hotfix/*` and `fix/<TICKET-ID>-*` branches on a HOTFIX-CHARTER.md. Prevents scope creep on emergency fixes. |
| `implementation-tracker` | Maintains a living progress document across multi-session implementations. |
| `incident-revert-review` | Reviews a proposed incident revert for the protection it removes, the failure it may restore, and an adjacent path to check before the change decision. |
| `infra-config-investigator` | Diagnoses infrastructure, configuration, and deployment failures. |
| `investigation-state` | Persists debugging context (hypotheses, evidence) across sessions. |
| `llm-behavior-investigator` | Diagnoses LLM/prompt behavior issues: tool selection, prompt regressions, parsing failures. |
| `llm-skill-review` | Primary reviewer for skill.md files and skill-adjacent tooling — LLM-execution safety plus prose/design quality (absorbed from progressive-harsh-review) in one pass. Wired into `tools/pre-push` as Gate 6; supersedes both PHR and code-review-battery for `skills/*.md`. |
| `merge-authorization-gate` | Hard stop before `gh pr merge` / `glab mr merge` / forge REST merge — these bypass git hooks and every pre-push gate. Requires a distinct human merge utterance in the current conversation. |
| `micro-harsh-review` | Per-batch adversarial review for code changes. 3 personas, 5 dimensions. Score <8 = reject. |
| `output-verification` | Hard gate before describing generated output. Prevents confabulation. |
| `pre-commit-gate` | Gate 1 of the commit chain: lint, typecheck, test. Deep-dive skill; invoke via `/sp-precommit` or through `unified-commit-gate`. |
| `pr-triage-gate` | Semantic redundancy gate — before debugging CI or fixing any pull request, verify the PR's stated goals are not already on the target branch. |
| `progressive-code-review-gate` | Mandatory progressive review loop via sub-agent before commit/push. |
| `progressive-harsh-review` | Multi-persona adversarial review for non-code deliverables. Score <7 = reject. |
| `providing-code-review` | Engineering rigor gate for reviewing PRs. |
| `push-authorization-gate` | Hard stop before `git push` — requires an explicit human approval utterance in the current conversation. The discipline layer atop `pre-tool-use-red-autonomy.sh`; adds sub-agent rules and the what-does-NOT-count table. |
| `receiving-code-review` | Technical rigor when receiving feedback. No performative agreement. |
| `reproduction-experiment-investigator` | Tests hypotheses through controlled reproduction attempts. |
| `requesting-code-review` | Dispatches the code-review-battery before presenting code changes to a human. Skips if valid sentinel exists. |
| `requirements-validation` | Tests requirements for falsifiability, measurability, and independence. |
| `requirements-validation-pm` | Validates product / PM requirements: customer-grounded, stakeholder-owned, business-measurable. USE INSTEAD OF requirements-validation when author is a PM. |
| `scope-tripwire` | Pre-push advisory gate comparing branch diff to ticket estimate. Warns when LOC exceeds 2x estimate (200 LOC/point default). Advisory only. |
| `session-handoff` | Cold-start advisory: surfaces remote commits from the last 24h not on any local branch. Catches the stale-context pattern before you edit blind. Read-only. |
| `skills-hierarchy-tuning` | Rebalances skill domains: diagnoses oversized domains, trigger mismatches, orphan skills, and loading failures. Applies moves, splits, and trigger fixes. |
| `sp-bughunt` | Proactive adversarial bug hunt. Candidates flow through 5 named gates. Outputs ranked Confirmed bugs plus risk lists. Not for debugging a known failure. |
| `kernel-split` | Partition a large skill.md into a resident safety kernel and an on-demand reference. Proposes via keyword scoring, applies on confirmation, installs a context-budget regression test. |
| `state-consistency-investigator` | Diagnoses state consistency failures: replication lag, cache staleness, event ordering. |
| `subagent-driven-development` | Executes implementation plans with independent parallel tasks. |
| `systematic-debugging` | Root-cause-first investigation: reproduce, hypothesize, isolate, fix. |
| `test-driven-development` | Write tests before implementation code. |
| `timeline-trace-investigator` | Reconstructs incident timelines from traces, logs, deployments, and metrics. |
| `token-estimation` | Translates any effort question into token-range estimates with confidence bands. Bans day/week/sprint output. Calibration table + overlap tiebreakers included. |
| `unified-commit-gate` | Entry point for the full commit gate chain (`/sp-commit`). Runs all 5 gates in sequence; escalates to individual gate skills for deep-dive. |
| `using-git-worktrees` | Use when starting feature work that needs isolation from current workspace or before executing implementation plans. |
| `using-superpowers` | Use when starting any conversation — establishes how to find and use skills. |
| `verification-before-completion` | Evidence before assertions. Runs verification commands before claiming done. |

## Productivity (27)

| Skill | Description |
|-------|-------------|
| `adversarial-search` | Forces search for the WRONG thing to prevent confirmation bias. |
| `autonomous-chain-controller` | Auto-detects required skill chain and executes with quality gates between steps. |
| `code-review-respond` | Acts as the reviewer agent for file protocol handoff. |
| `context-ferry` | Generates a self-contained resume prompt before context compaction. Fires via PreCompact hook in Claude Code; invoke manually with `/context-ferry` anywhere. |
| `domain-design` | Designs new skill families from scratch: research, brainstorm, review, prioritize, document. |
| `durable-correction` | Redirects human-reported recurrence into immediate repair, a durable control at the failure point, and negative-plus-positive validation. |
| `enforce-style-guide` | Checks shebang, error handling, help flags, line limits, ShellCheck compliance. |
| `fallback-planning` | Generates machine-agnostic fallback TODOs for top risks in an implementation plan. |
| `golden-agents` | Initializes or upgrades AI guidance (AGENTS.md) for git repos. |
| `innovation` | Produces a single high-conviction innovation answer for the project. |
| `inter-agent-review-protocol` | Sends work to a separate reviewer agent via the `request.md` → `response.md` file protocol. |
| `knowledge-capture` | Captures SME expertise via structured interview (proactive) or formalizes existing conversations into wiki docs (reactive). Bottom-line-up-front articles with provenance. |
| `model-selector` | Recommends the most cost-effective AI model for a task. Enforces the codebase-retrieval filter before considering external models. |
| `no-empty-promises` | Manual legacy tool that intercepts empty behavioral promises. Automatic recurrence routing is owned by `durable-correction`. |
| `plan-and-execute` | Challenge, plan, stress-test, phased execution with retrospectives between phases. |
| `quantitative-decision-gate` | Forces decision matrix evaluation before escalating questions to the user. |
| `screenshot` | Visual input bridge. Grabs N most recent screenshots and dispatches to fix, explain, compare, spec, do-this, or free-form intent. `/sp-ss [N] [intent]`. |
| `session-status` | Reports where the current session stands: work in flight, remaining items, unanswered questions, blockers, suggested title. |
| `skill-authoring` | Creates new skills from descriptions, patterns, or codebase analysis. |
| `superpowers-help` | Dynamically enumerates all installed skills at runtime. |
| `think-twice` | Detects stuck loops, dispatches fresh sub-agent with zero shared context. |
| `thinking-orchestrator` | Routes to correct thinking skill by context. |
| `todo-archive` | Low-level archive engine for completed TODO.md tasks. |
| `todo-guardian` | Auto-extracts TODOs from outputs, detects stale items, blocks completion if open TODOs exist. |
| `todo-management` | Task capture, tracking, triage, history queries, multi-step plan execution. |
| `update-superpowers` | Updates superpowers-plus to latest, reruns install cascade, verifies with doctor. |
| `we-done-yet` | Manual session closeout. Finishes and verifies pending work, preserves resumable state, and asks blocking questions one at a time. |

## Writing (10)

| Skill | Description |
|-------|-------------|
| `detecting-ai-slop` | Scores text 0-100 for machine-generated patterns across 4 dimensions. |
| `eliminating-ai-slop` | Rewrites prose to remove AI patterns. Interactive or automatic mode. |
| `explain-like-im-five` | Explains a concept, error, or artifact in plain language while preserving nuance. `/eli5 [subject]` — explicit or context-derived. |
| `human-comms-hygiene` | Leads commits, PRs, issues, comments, and team messages with the action or material change; preserves evidence and required disclosures. |
| `markdown-table-discipline` | Best practices for table construction. Prevents noise, redundancy, accessibility issues. |
| `plan-quality-gates` | Prevents fabricated timelines, ensures dependency ordering, requires exit criteria. |
| `professional-language-audit` | Hard gate scanning for profanity before publishing documentation. |
| `readme-authoring` | Enforces README best practices, slop detection, quickstart-first structure. |
| `writing-plans` | Use when you have a spec or requirements for a multi-step task, before touching code. |
| `writing-skills` | Reviews skill files for prose quality and markdown formatting. |

## Wiki (9)

| Skill | Description |
|-------|-------------|
| `link-verification` | Verifies all links before writing. Hard gate in wiki-orchestrator pipeline. |
| `wiki-content-coherence` | Detects duplicated sections, obsolete content, structural defects. |
| `wiki-debunker` | Verifies factual claims against git history, tickets, transcripts, and PRs. |
| `wiki-markdown-structure-gate` | Blocks malformed wiki markdown structures before publish: tables, fences, callouts, heading hierarchy, escaped link artifacts, missing TOC. |
| `wiki-orchestrator` | Orchestrates bulk documentation projects with quality pipeline. |
| `wiki-prune-audit` | Read-mostly triage scanner: ranks the least-useful wiki pages under a root (duplication, obsolescence, low signal, orphans, structural defects, link-rot), verifies the worst, and applies only safe mechanical fixes. Never deletes, merges, or archives. |
| `wiki-refactor` | 7-phase pipeline for full wiki refactoring with scope caps and drift detection. |
| `wiki-secret-audit` | Scans wiki pages for exposed secrets, API keys, and tokens. |
| `wiki-verify` | Verifies codebase claims in wiki pages and updates stale content. |

## Observability (10)

| Skill | Description |
|-------|-------------|
| `completeness-check` | Detects incomplete work from crashes, context exhaustion, or distractions. |
| `evolution-loop` | Scans failures for recurring patterns, generates skill updates, tracks metrics. |
| `exhaustive-audit-validation` | Enforces exhaustive scope enumeration and item-by-item tracking for bulk edits. |
| `failure-autopsy` | Post-mortem analyzer: 5-Why root cause, pattern detection, preventive actions. |
| `holistic-repo-verification` | Verifies ALL repository health aspects: CI, Pages, custom workflows. |
| `measurement-integrity` | Forces cross-validation and confidence qualification before reporting metrics. |
| `skill-health-check` | Structural lint for skill files: validates YAML, line counts, coordination metadata. |
| `skill-trigger-audit` | Dynamic, behavioral audit of whether a skill wins, loses, or wrongly wins the skill-router hook's routing decision -- runs real prompts through the real scorer, not a static lint. |
| `substrate-claim-audit` | Hard gate before naming artifacts or quoting thresholds in output. Requires grep-verified evidence for every named symbol. Prevents confabulated-substrate AI slop. |
| `superpowers-doctor` | 29-check diagnostic across all installed skills. Modeled after `brew doctor`. |

## Issue Tracking (5)

| Skill | Description |
|-------|-------------|
| `issue-authoring` | Enforces formatting standards, required fields, label validation, duplicate checking. |
| `issue-comment-debunker` | Prevents fabricated investigation summaries in ticket comments. |
| `issue-editing` | Fetch-before-edit workflow to prevent stale updates and concurrent modifications. |
| `issue-link-verification` | Verifies all URLs before posting to issue descriptions or comments. |
| `issue-verify` | Verifies issue identifiers exist and validates cross-references. |

## Security (5)

| Skill | Description |
|-------|-------------|
| `devsec-audit` | Full-repo DevSec audit: CVE scan, 6 specialist sub-agents, egress allowlist tracing. Quarterly or pre-release cadence. |
| `public-repo-ip-audit` | Audits public repos for proprietary IP before commit/push. |
| `repo-security-scan` | Scans for secrets, dependency vulnerabilities, and security posture. |
| `security-upgrade` | Scans dependencies for CVEs, upgrades, validates, commits. |
| `wiki-instruction-guard` | Blocks destructive operations extracted from wiki pages. |

## Research (3)

| Skill | Description |
|-------|-------------|
| `expert-interviewer` | Structured interviewing to produce written artifacts from domain knowledge. |
| `incorporating-research` | Merges external research into documents. Strips artifacts, preserves voice. |
| `perplexity-research` | Escalates to Perplexity MCP when stuck after 2+ failed attempts. |

## Experimental (1)

| Skill | Description |
|-------|-------------|
| `experimental-self-prompting` | PREVIEW. Context-free prompts before code analysis. Not production-ready. |
