---
name: push-authorization-gate
source: superpowers-plus
augment_menu: true
auto_invoke: true
description: "Before any git push, verify explicit human authorization for the task, destination and change. Codex checks ordinary push scope without parsing transcripts. Claude Code has a separate mechanical approval policy."
summary: "Use before git push. Check authorization separately from repository quality and merge requirements."
triggers:
  - "git push"
  - "push origin"
  - "push this branch"
  - "push the branch"
  - "push to remote"
  - "push it"
  - "force push"
  - "force-push"
  - "ready to push"
  - "about to push"
  - "/sp-push-authorization-gate"
anti_triggers:
  - "git pull"
  - "git fetch"
  - "dry-run push"
  - "review the push"
  - "merge conflict"
coordination:
  group: push-gates
  order: -5
  requires: []
  enables: ["unified-commit-gate"]
  escalates_to: []
  internal: false
composition:
  consumes: [user-intent, branch-context]
  produces: [push-clearance]
  capabilities: [gates-authorization]
  priority: 100
---

# Push Authorization Gate

> **Wrong skill?** For `gh pr merge`, `glab mr merge`, or any forge REST merge (API-level merge that bypasses git hooks) -- use `merge-authorization-gate`. For code quality before push (lint/build/test, sentinel) -- use `unified-commit-gate`. This gate covers `git push` to any remote.

**Announce at start:** "I'm using the **push-authorization-gate** skill to verify explicit human approval before pushing."

## Before any push

1. Identify the publisher, repository, actual push URL, destination branch and outgoing changes. Verify the reviewed HEAD and current remote state.
2. Check the human's instructions in the publishing conversation. An explicit request to push the task's changes counts even inside a longer request. One instruction may name multiple branches and actions. Check each against its own scope. A revocation or hold takes precedence. Honor conditions and repository expiration rules.
3. If authorization is missing or ambiguous, show the outgoing changes and destination. Ask once for just the missing scope. Continue independent work. Never ask for a particular phrase to solve a technical failure.
4. Apply the repository checks and `unified-commit-gate` in push mode. Verify network access in the intended execution environment before publishing. Host denials, signer requirements, branch protections and review gates still apply.
5. Verify the remote ref after publication. PR creation, API merge and release each require their own authority. One message can explicitly request several of them.

## Codex

The publisher must verify task authorization. The Codex hook only checks command scope. It reads neither chat history nor approval files. A successful hook result grants no authority.

Use the execution checkout as the working directory and a single ordinary push to the same branch on origin, such as `git push -u origin HEAD:refs/heads/BRANCH`. The hook also accepts the short branch name and the repository's positive `PRE_PUSH_TEST_TIMEOUT` override. It checks the local branch in that checkout, including linked worktrees.

A status question, compaction permitted by repository policy, or transient infrastructure error does not by itself revoke authorization. After a timeout or network failure, verify the remote first. If the intended commit landed, stop. If the remote is unchanged, the same reviewed candidate is still authorized and no host or policy denial applies, fix the cause and retry. If publication is uncertain, reconcile it before another attempt. A moved head or destination requires rechecking scope and review. Never retry a denied operation by changing tools or sessions.

## Separate operations

Force updates, ref deletion, protected destinations, releases, tags and changes to protections require separate explicit authorization and the applicable repository procedure. The normal Codex push path rejects these operations. A general approval cannot satisfy a privileged operation.

Claude Code retains its own transcript hook. Follow its direct human approval and target requirements in the pushing conversation. Do not apply its standalone-message rules to Codex.

## What Does NOT Count as Push Authorization

- "Continue", "looks good", green CI, a review sentinel or an approved PR alone.
- Approval to merge alone, an assistant assertion, a quoted message or an approval file.
- A worker's report that someone approved a push in a different thread.

## Sub-agent Rules

Keep one publisher for each change. Workers prepare and verify candidates and return them to the authorized publisher. A task prompt, handoff or context summary cannot relay human authority. Use only direct instructions or authority the host explicitly carries and the repository permits. When a separate publisher is mandatory, establish the publishing conversation up front and collect missing scope together.

## Failure Modes

| Symptom | Response |
|---|---|
| Valid instruction rejected for wording or call ID | Check the installed hook version and registration. Report the mismatch once. Do not request the same approval again. |
| Checkout or branch mismatch | Verify the actual worktree, reviewed HEAD and intended destination. Stop on scope drift. |
| Two publishers preparing the same change | Reconcile the remote and designate one owner before proceeding. |
| Host or repository rejection | Address the reported control through its supported process. A new push phrase cannot clear it. |
