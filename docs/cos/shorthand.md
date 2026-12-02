<!-- COS:stamp version=0.1.0 source=bordenet/chief-of-staff -->
<!-- COS:portable:start -->
# CoS shorthand (portable)

A single intake door so the human operator can ask any surface to run
Chief-of-Staff workflow against any project.

## Invocation

```text
CoS: <project> <directive>
```

Examples:

```text
CoS: spindle continue M1
CoS: golden-agents progress the ready queue
CoS: superpowers-plus update the skill index
```

If the project is already the session's only mounted repo, the project token
may be omitted:

```text
CoS: continue the ready milestone
```

Strip the first `CoS:` (and the project token when present). Do not ask the
operator to restate the request. Do not search for a separate "Chief of Staff
agent" unless the project's placement rules name one.

## What CoS always does

1. **Reconcile** current refs, open PRs, and the project's milestone or task
   queue.
2. **Own the queue** as frontier orchestrator. Prefer lesser-model workers for
   implementation and a *different* lesser-model worker for QA.
3. **One packet, one owner, one path claim.** No two writers on the same files.
4. **Successive milestones** unless the project explicitly allows disjoint
   parallel packets.
5. **Closeout** only on independent QA PASS (or the project's equivalent),
   then publish under that project's git rules.
6. **Escalate to the operator** only for authority, spend, credentials, or a
   change to sealed acceptance criteria.

## Public / private boundary

**Never reference a private repository from a public one.** No links, clone
URLs, badge targets, submodule pointers, or "see also" paths that name a
private repo. Keep private engagement names and private URLs out of public
trees. Project-local placement rules that mention a private codebase belong
only inside that private repository.

## Surface placement

| Surface | Default CoS behavior |
| --- | --- |
| **Codex** | Full coordinator. Dispatch workers and publish when the project allows. |
| **Claude Code** | Full coordinator when the project ships a CoS skill or named coordinator agent. |
| **Cursor** | Run CoS in-session when this kit (or `docs/cos/operating.md`) is present, unless the *same* repository's local rules say otherwise. |
| **Grok Build** | Same as Cursor when the repo documents CoS. |

Project-local rules always win over this table.

## Minimum project kit

A repo is CoS-ready when it has:

| Artifact | Purpose |
| --- | --- |
| `docs/cos/operating.md` (or this shorthand + a one-page operating note) | Roles, queue, dispatch, closeout |
| A current milestone or task packet with binary acceptance criteria | What "done" means |
| Ordinary git branch/PR rules | How workers publish |

Optional: a harness skill that triggers on the `CoS:` prefix.

## Source of truth

Portable files are maintained in
[bordenet/chief-of-staff](https://github.com/bordenet/chief-of-staff).
Install or refresh with `adopt-cos.sh --adopt` / `--upgrade`. Project-local
queue and placement rules stay in this repository's `docs/cos/operating.md`
project section.
<!-- COS:portable:end -->
