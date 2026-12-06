# Reviewer context and finding persistence

This study evaluates two questions for superpowers-plus. Does omitting
unnecessary author and preference cues improve an independent review? Can a
review record retain a finding through review, adjudication and verification?
The trials and lifecycle exercise use separate synthetic artifacts. See the
[paired measurements and adoption decisions](results.md).

## Source and revision

The audit used [the fetched dev revision](https://github.com/bordenet/superpowers-plus/tree/f4796babe599e2db519a6dffdf892b25f288bc50)
(`f4796babe599e2db519a6dffdf892b25f288bc50`). The fetched
`main` was `e7730b51231c902dcd4dd6a2c655b9e39f701f8d`. Their trees matched
by `git diff --stat origin/main origin/dev` at audit time. Source links below
pin the audited revision. Parenthetical hashes are their most recent
path-touching commits at that revision.

The short URL redirected to the original Allie K. Miller LinkedIn post.
The public text describes separate reviewer personas, repeated and multimodal
review, using multiple providers and passing findings back through a judge.
Miller describes the author-attribution observation as anecdotal. The post
offers no controlled measurement, and its examples change how the work is
described to the reviewer. This study uses truthful provenance and a common
contract in both conditions. Persona-driven multimodal review remains a
separate research question. [Original post](https://www.linkedin.com/posts/alliekmiller_take-your-name-off-your-work-before-you-ask-share-7533259229495771136-0T28/)

## Capability audit

| Proposed capability | Closest existing mechanism | Use and gap |
| --- | --- | --- |
| Fresh first-pass contexts | PHR independent persona inputs; Debate separated hostile review; code-review battery Phase 2 | Use the routed skill's fresh agent entry point and send its persona, exact source/diff and required source context. PHR's fresh-reader check removes prose noise. Debate's role switch fallback shares a session. Battery's low-risk inline exemption shares a session. A fresh session can still carry author cues through its inputs or accessible repository. [PHR, lines 65–88](https://github.com/bordenet/superpowers-plus/blob/f4796babe599e2db519a6dffdf892b25f288bc50/skills/engineering/progressive-harsh-review/skill.md#L65-L88) (`d927b3c0`), [Debate, lines 35–62](https://github.com/bordenet/superpowers-plus/blob/f4796babe599e2db519a6dffdf892b25f288bc50/skills/engineering/debate/reference.md#L35-L62) (`60f5312d`), [Battery dispatch, lines 162–179](https://github.com/bordenet/superpowers-plus/blob/f4796babe599e2db519a6dffdf892b25f288bc50/skills/engineering/code-review-battery/skill.md#L162-L179) (`b07c2362`), [Battery inline exemption, lines 28–38](https://github.com/bordenet/superpowers-plus/blob/f4796babe599e2db519a6dffdf892b25f288bc50/skills/engineering/code-review-battery/reference.md#L28-L38). |
| Deliberate withholding of preference cues | Think Twice's self-contained consultation and raw-symptoms fallback | Useful precedent for a neutral packet. The default consultation carries attempted solutions and outcomes for debugging. It also scores novelty and feasibility, which serve consultation rather than defect detection. For an isolated first pass, include functional and nonfunctional requirements, accepted decisions, constraints, trust boundaries, conventions, acceptance and unresolved requirements. Omit unnecessary author/preference signals when running the controlled workflow. [Think Twice, lines 42–64 and 107–137](https://github.com/bordenet/superpowers-plus/blob/f4796babe599e2db519a6dffdf892b25f288bc50/skills/productivity/think-twice/skill.md#L42-L64) (`ed307fea`), [raw-symptoms fallback](https://github.com/bordenet/superpowers-plus/blob/f4796babe599e2db519a6dffdf892b25f288bc50/skills/productivity/think-twice/skill.md#L107-L137). |
| Sealed first-pass findings | PHR and battery collect before aggregation; file protocol archives requests and responses | Existing sequencing keeps reviewers from seeing peers' first-pass conclusions when the coordinator gives each an independent packet. Freeze the individual returns before synthesis. The existing file archive can retain each round, with scope and round in its path. A digest gives later integrity checking against the recorded receipt. The reviewed skills do not enforce per-reviewer write-once storage or blind the orchestrator. [PHR process](https://github.com/bordenet/superpowers-plus/blob/f4796babe599e2db519a6dffdf892b25f288bc50/skills/engineering/progressive-harsh-review/skill.md#L79-L105), [Battery aggregation](https://github.com/bordenet/superpowers-plus/blob/f4796babe599e2db519a6dffdf892b25f288bc50/skills/engineering/code-review-battery/skill.md#L179-L190), [File protocol archive, lines 95–134](https://github.com/bordenet/superpowers-plus/blob/f4796babe599e2db519a6dffdf892b25f288bc50/skills/productivity/inter-agent-review-protocol/skill.md#L95-L134) (`e1c6b805`). |
| Persistent findings and dispositions | Battery/skill-review evidence envelope; inter-agent request/response archive | The envelope has local IDs, an envelope-level Git revision, locations, dimensions, reviewer labels, claims and reproducible evidence. Battery's Implement/Defer/Reject are action classifications and can differ from evidence dispositions. The file protocol's round status table can carry state, provenance, reasons and evidence. The evidence helper's original resolve operation discarded the full original record. The lifecycle design describes local preservation and defers a shared tagging and metric system. [Envelope, lines 298–423](https://github.com/bordenet/superpowers-plus/blob/f4796babe599e2db519a6dffdf892b25f288bc50/tools/review-envelope.py#L298-L423) (`bd947c4c`), [Lifecycle design, lines 108–126](https://github.com/bordenet/superpowers-plus/blob/f4796babe599e2db519a6dffdf892b25f288bc50/docs/cr-battery/finding-lifecycle-design.md#L108-L126) (`87fddd84`), [File protocol's feedback table, lines 68–91](https://github.com/bordenet/superpowers-plus/blob/f4796babe599e2db519a6dffdf892b25f288bc50/skills/productivity/inter-agent-review-protocol/skill.md#L68-L91). |
| Adjudication and dissent | Receiving Code Review; Evidence Adjudicator; Debate decision record; LLM skill-review waiver | Verify claims against source and behavior before changing code. Carry supporting and disconfirming evidence, competing interpretations and open risks in the round/status archive. Evidence Adjudicator is dispatched for diagnosis and provides useful evidence-weighting principles. The skill-review waiver has independent rules for S0/S1 clearance. A suggested deferral or an accepted risk leaves verification status distinct from fix closure. [Receiving Code Review, lines 52–75 and 114–136](https://github.com/bordenet/superpowers-plus/blob/f4796babe599e2db519a6dffdf892b25f288bc50/skills/engineering/receiving-code-review/skill.md#L52-L75) (`b07c2362`), [Evidence Adjudicator, lines 35–102](https://github.com/bordenet/superpowers-plus/blob/f4796babe599e2db519a6dffdf892b25f288bc50/skills/engineering/evidence-adjudicator/skill.md#L35-L102) (`e1c6b805`), [Debate decision record](https://github.com/bordenet/superpowers-plus/blob/f4796babe599e2db519a6dffdf892b25f288bc50/skills/engineering/debate/reference.md#L54-L66), [ADR 003, lines 24–45](https://github.com/bordenet/superpowers-plus/blob/f4796babe599e2db519a6dffdf892b25f288bc50/docs/adr/003-llm-skill-review-gate-pass-condition.md#L24-L45) (`be8a63b8`). |
| Verified closure and bounded re-review | Envelope replay, PHR, Debate, battery escalation and the subagent targeted re-review template | Verify the fix against the changed artifact and record concrete check evidence. After R1, use the existing reviewer where appropriate or supply the complete prior findings with an affected delta. PHR and Debate cap review at three rounds. Battery groups escalation into one targeted round when activated. The inter-agent file protocol archives even the last passing round and escalates after five. Use the cap for the routed workflow. [Envelope resolve, lines 375–423](https://github.com/bordenet/superpowers-plus/blob/f4796babe599e2db519a6dffdf892b25f288bc50/tools/review-envelope.py#L375-L423), [Battery, lines 195–214](https://github.com/bordenet/superpowers-plus/blob/f4796babe599e2db519a6dffdf892b25f288bc50/skills/engineering/code-review-battery/skill.md#L195-L214), [Targeted re-review, lines 66–99](https://github.com/bordenet/superpowers-plus/blob/f4796babe599e2db519a6dffdf892b25f288bc50/skills/engineering/subagent-driven-development/re-review-prompt.md#L66-L99) (`b97bf312`). |
| Handoff and dispatch provenance | Context Ferry; Session Handoff; review preflight/dispatch guard | Context Ferry preserves disk state for resuming after compaction. Session Handoff reports cold-start Git activity. Keep finding history in the review archive. The native guard binds review dispatch to current required-class review inputs and elects a producer. The context snapshot detects drift. Construct the reviewer packet separately from dispatch admission. [Context Ferry, lines 46–81](https://github.com/bordenet/superpowers-plus/blob/f4796babe599e2db519a6dffdf892b25f288bc50/skills/productivity/context-ferry/skill.md#L46-L81) (`0327a684`), [Session Handoff](https://github.com/bordenet/superpowers-plus/blob/f4796babe599e2db519a6dffdf892b25f288bc50/skills/engineering/session-handoff/skill.md) (`0182df6a`), [Dispatch guard](https://github.com/bordenet/superpowers-plus/blob/f4796babe599e2db519a6dffdf892b25f288bc50/tools/review-dispatch-guard.py#L37-L98) and [context snapshot](https://github.com/bordenet/superpowers-plus/blob/f4796babe599e2db519a6dffdf892b25f288bc50/tools/review-context-snapshot.py#L44-L111) (both `b07c2362`). |

## Applying the existing workflow

1. Route the artifact and resolve review strategy before dispatch. Choose a
   fresh reviewer when the task requires independent judgment. Record a same-
   session role switch or inline exemption when the routed workflow uses one.
2. Give first-pass reviewers the same revision and substantive context. Keep
   peer conclusions with the coordinator until the individual responses are
   collected. Archive each response as returned and hash it with its request
   or prompt digest before synthesis. A locally stored digest detects a later
   change against the recorded receipt.
3. Use the prior-feedback status table to carry stable, run-scoped IDs,
   original claims and counterarguments. Distinguish supporting evidence,
   refutation, open questions and an authorized decision to accept risk.
4. Send the changed slice and complete prior findings to targeted re-review.
   A replayable closure should show the original defect no longer occurs and
   the replacement behavior meets the contract. Apply the routed round cap
   and carry the remaining disputes forward.

## Reproduction

[Protocol](protocol.md), [corpus](corpus.json), [pre-run key](key.json) and
[preregistration digests](preregistration.sha256) fix the inputs and thresholds.
Use Python 3.10 or newer from this directory. The collection harness sends
only its selected artifact, common instructions and the assigned author
note. Keep the key and completed review files outside any reviewer context.

1. Validate the frozen input files with `shasum -a 256 -c preregistration.sha256`.
2. Run `python3 verify_corpus.py` to reproduce the 12 positive and six negative
   cases on the original and minimally corrected controls. Run
   `python3 verify_isolated.py` to check each seed against its own fix and
   the sibling fix separately.
3. With the named models accessible, run `python3 run.py fresh-run codex claude ollama`.
   This makes new inference calls. Use the archived raw outputs for exact
   scoring reproduction.
4. For a new independent scoring pass, give the scorer the key, artifact
   and claim/evidence fields under random aliases. Keep the alias-to-trial
   lookup, condition and model labels with the coordinator. Apply the
   normalization rules before joining labels back to the trial records.
   Run `python3 score.py raw --mapping mapping.jsonl` to verify the raw
   digests and reproduce the report's metrics, counts, clustered intervals
   and paired critical discordance. The default analysis uses the qualified
   fleet and also reports the all-client sensitivity. For a fresh run with
   other log paths, provide a digest file using `--manifest`.
   For an independently scored mapping, supply its digest file with
   `--mapping-manifest`.
5. Run `python3 persistence/replay.py ../../../tools/review-envelope.py` to
   reproduce the lifecycle against the working tool in a new synthetic repo.
   [Baseline replay](persistence/baseline.json), [adopted replay](persistence/adopted.json)
   and [dispositions](persistence/adjudication.md) document the original and
   updated behavior.

## Findings persistence decision

Adopt the narrow change that preserves the original machine-verifiable
finding. When `resolve` succeeds, the existing clean-dimension entry now
retains the complete previous finding as `original_finding`. The same entry carries the fix proof. The archived command
describes the original revision and is history. The active evidence verifier
reads the clean entry's fix proof. The update is part of the same atomic
envelope write. The focused test changes the claim under the same ID
during evidence replay and verifies that resolution refuses the changed
entry. The existing envelope checks also pass with legacy clean entries
that lack the new field. [Envelope conformance tests](../../../tests/tools/review-envelope.bats)

Use the existing round request/response archive and status table for evidence
that the envelope does not encode, including first and latest review rounds,
exact original and changed revision when they differ, competing claims,
rejection and authorized residual risk. Keep IDs scoped to the original run.
The exercise demonstrates why these matter and why building a second findings
store or replacing current waiver rules would expand the change.
