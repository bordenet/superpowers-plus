# ADR-002 — Publish shared Agent Skills

The installer reads `agent_skill: true` from skill frontmatter. It uses the
first supported slash alias or the source directory name as the installed
name. It writes an uppercase `SKILL.md` with a matching name under
`~/.agents/skills/`. Supporting files travel with the skill.

Codex, Grok Build CLI and Antigravity can read this location. Use one
destination for a given skill across all three clients. Keep the full
Claude Code and local CLI catalogs separate. Repository checks and host
permissions continue to apply independently.

The [installer tests](../../tests/agent-skills-test.bats) exercise export
selection. The [manifest validator](../../scripts/validate-lite-manifest.js)
rejects conflicting aliases and collisions on the shared root.
