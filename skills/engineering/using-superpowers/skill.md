---
name: using-superpowers
source: superpowers-plus
triggers: ["session start", "using superpowers"]
anti_triggers: []
description: Use when starting any conversation - establishes how to find and use skills, requiring Skill tool invocation before ANY response including clarifying questions
summary: "Use when: starting any conversation. Establishes skill invocation protocol."
coordination:
  group: meta
  order: 0
  requires: []
  enables: []
  escalates_to: []
  internal: false
composition:
  consumes: [user-request]
  produces: [skill-invocation-decision]
  capabilities: [skill-routing, session-initialization, protocol-enforcement]
  priority: 10
---

<SUBAGENT-STOP>
If you were dispatched as a subagent to execute a specific task, skip this skill.
</SUBAGENT-STOP>

<EXTREMELY-IMPORTANT>
If you think there is even a 1% chance a skill might apply to what you are doing, you ABSOLUTELY MUST invoke the skill.

IF A SKILL APPLIES TO YOUR TASK, YOU DO NOT HAVE A CHOICE. YOU MUST USE IT.

This is not negotiable. This is not optional. You cannot rationalize your way out of this.
</EXTREMELY-IMPORTANT>

## When to Use

- At the very start of every conversation — establishes which skills are available and how to invoke them
- When you need to choose between skills for the current task
- When a user asks how to invoke or configure superpowers

**NOT when:** already mid-task with skills loaded — the session protocol fires once at start, not repeatedly.

## Instruction Priority

Use skills within the runtime's system and developer instructions. Follow
explicit user direction and applicable repository policy when applying a
skill. After context compaction, recover valid scoped approval from the
current conversation when the runtime and repository policy permit carrying
it forward. Ask only when the required approval is missing or no longer valid.

## Session defaults

- Use the skill ecosystem installed for this runtime. Reviewing a source
  checkout does not authorize a bootstrap, installation or ecosystem switch.
- Search named files and likely owner directories first. After a timeout,
  cancel the search you started, narrow it and state the coverage obtained.
- Match account settings changes to the requested scope. Confirm account-wide
  intent before broadening the change.
- Keep one-time login codes in the provider UI or original terminal. Omit
  them from chat, durable notes, PRs and logs.

## How to Access Skills

**In Augment Code:** A compact skill index (name, description, triggers) is injected at session bootstrap — the same index-then-dispatch flow used on other non-native platforms (see the AI-Native Trigger Matching diagram in `docs/DESIGN.md`). When a trigger matches, load the full skill via this repo's bootstrap CLI's `use-skill` command rather than reading the file directly. Once loaded, native platform tools are available directly, without the MCP-style naming prefix some other platforms use.

**In Claude Code:** Use the `Skill` tool. When you invoke a skill, its content is loaded and presented to you—follow it directly. Never use the Read tool on skill files, with one exception: a skill another skill requires that the `Skill` tool cannot load (user-only or not listed) — see `references/claude-code-tools.md`.

**In Copilot CLI:** Use the `skill` tool. Skills are auto-discovered from installed plugins. The `skill` tool works the same as Claude Code's `Skill` tool.

**In Gemini CLI:** Skills activate via the `activate_skill` tool. Gemini loads skill metadata at session start and activates the full content on demand.

**In other environments:** Check your platform's documentation for how skills are loaded.

## Platform Adaptation

Skills use Claude Code tool names by default, including MCP-server tool names in Claude Code's own naming convention. On platforms with different tool-naming conventions — including Augment Code, where native tools are called directly without that MCP-style prefix — substitute the equivalent native tool for any Claude-Code-specific tool name a skill references. For Claude Code: see `references/claude-code-tools.md`. For Copilot CLI: see `references/copilot-tools.md`. For Codex: see `references/codex-tools.md`. For Gemini CLI: see `references/gemini-tools.md`.

# Using Skills

## The Rule

**Invoke relevant or requested skills BEFORE any response or action.** Even a 1% chance a skill might apply means that you should invoke the skill to check. If an invoked skill turns out to be wrong for the situation, you don't need to use it.

```dot
digraph skill_flow {
    "User message received" [shape=doublecircle];
    "About to EnterPlanMode?" [shape=doublecircle];
    "Already brainstormed?" [shape=diamond];
    "Invoke brainstorming skill" [shape=box];
    "Might any skill apply?" [shape=diamond];
    "Invoke Skill tool" [shape=box];
    "Announce: 'Using [skill] to [purpose]'" [shape=box];
    "Has checklist?" [shape=diamond];
    "Create TodoWrite todo per item" [shape=box];
    "Follow skill exactly" [shape=box];
    "Respond (including clarifications)" [shape=doublecircle];

    "About to EnterPlanMode?" -> "Already brainstormed?";
    "Already brainstormed?" -> "Invoke brainstorming skill" [label="no"];
    "Already brainstormed?" -> "Might any skill apply?" [label="yes"];
    "Invoke brainstorming skill" -> "Might any skill apply?";

    "User message received" -> "Might any skill apply?";
    "Might any skill apply?" -> "Invoke Skill tool" [label="yes, even 1%"];
    "Might any skill apply?" -> "Respond (including clarifications)" [label="definitely not"];
    "Invoke Skill tool" -> "Announce: 'Using [skill] to [purpose]'";
    "Announce: 'Using [skill] to [purpose]'" -> "Has checklist?";
    "Has checklist?" -> "Create TodoWrite todo per item" [label="yes"];
    "Has checklist?" -> "Follow skill exactly" [label="no"];
    "Create TodoWrite todo per item" -> "Follow skill exactly";
}
```

## Red Flags

These thoughts mean STOP—you're rationalizing:

| Thought | Reality |
|---------|---------|
| "This is just a simple question" | Questions are tasks. Check for skills. |
| "I need more context first" | Skill check comes BEFORE clarifying questions. |
| "Let me explore the codebase first" | Skills tell you HOW to explore. Check first. |
| "I can check git/files quickly" | Files lack conversation context. Check for skills. |
| "Let me gather information first" | Skills tell you HOW to gather information. |
| "This doesn't need a formal skill" | If a skill exists, use it. |
| "I remember this skill" | Skills evolve. Read current version. |
| "This doesn't count as a task" | Action = task. Check for skills. |
| "The skill is overkill" | Simple things become complex. Use it. |
| "I'll just do this one thing first" | Check BEFORE doing anything. |
| "This feels productive" | Undisciplined action wastes time. Skills prevent this. |
| "I know what that means" | Knowing the concept ≠ using the skill. Invoke it. |

## Skill Priority

When multiple skills could apply, use this order:

1. **Process skills first** (brainstorming, debugging) - these determine HOW to approach the task
2. **Implementation skills second** (frontend-design, mcp-builder) - these guide execution

"Let's build X" → brainstorming first, then implementation skills.
"Fix this bug" → debugging first, then domain-specific skills.

## Skill Types

**Rigid** (TDD, debugging): Follow exactly. Don't adapt away discipline.

**Flexible** (patterns): Adapt principles to context.

The skill itself tells you which.

## User Instructions

Instructions say WHAT, not HOW. "Add X" or "Fix Y" doesn't mean skip workflows.
