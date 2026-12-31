---
name: we-done-yet
disable-model-invocation: true
source: superpowers-plus
agent_skill: true
description: "Explicit session closeout. Finish and verify pending work owned by this session, preserve state that would be lost on archive, and re-ask blocking questions one at a time."
summary: "Use /we-done-yet before ending a session. Finish what can be finished, save what must survive, and ask for the next decision only if needed."
triggers: ["/we-done-yet"]
anti_triggers: []
coordination:
  group: productivity
  order: 3
  requires: []
  enables: []
  escalates_to: []
  internal: false
composition:
  consumes: [user-intent]
  produces: [session-closeout]
  capabilities: [session-closeout]
  priority: 10
  optional: true
---

# we-done-yet

Announce that you are using **we-done-yet** to close out the session. Run only on explicit invocation. Leave session archival to the user. Use `session-status` for a read-only progress check.

## 1. Finish and verify

- Reconcile user requests and assistant commitments from the accessible conversation with the active plan, available task state, and relevant artifacts. Honor cancellations, later corrections, and explicit deferrals. Use workspace and Git state as evidence, never as proof that this session owns a change. Keep the sweep within this session's assignments.
- Complete all authorized, actionable work. Continue independent items around blockers. Preserve approval boundaries and leave interrupted Git operations and changes with unclear ownership alone until ownership and authority are established.
- Apply `verification-before-completion`. Reuse evidence that still applies to the current result and run checks that are missing or invalidated. Reconcile the work again after acting. Record anything still blocked with its dependency and next action.

## 2. Preserve what would be lost

- Check what a fresh session would need to resume without this conversation. Preserve only missing material: decisions and rationale, evidence or artifact locations, partial work or live job identifiers, and each blocker's next action or pending approval.
- Prefer the existing authorized plan or handoff. If essential state has no durable home, add one short resume note at an appropriate durable location. For a larger handoff, use the project's established format under the same scope and privacy rules. Reuse or update the existing closeout record on repeat invocations. If everything needed is already durable, skip the write.
- Exclude secrets and sensitive raw data from the note and report. Read back anything saved. If write or readback fails after a safe retry, report what could not be preserved and give a safe, minimal resume pointer in the reply. If the beginning of the session is unavailable or uncertain, say earlier questions and commitments may be missing.

## 3. Report and ask one question

- Give a brief report covering what finished and its evidence, what was saved and where, and what is still blocked or at risk. If the sweep found nothing outstanding, say what was visible. Name external blockers even when there is no question for the user.
- Reconcile unanswered questions with the latest evidence. Drop answered, superseded, and nonblocking questions. Ask only the highest-impact question that still requires this user's input, quoting the original wording when available and safe. State what it unlocks. List any other live question topics as queued without asking them yet.
- When the user answers the active question, do the work it unblocks, verify the result, update any handoff, and re-evaluate before asking another question. Stop when no human question remains or the user ends closeout.
