<!-- COS:stamp version=0.1.0 source=bordenet/chief-of-staff -->
<!-- COS:portable:start -->
# Chief of Staff operating note

Portable intake door: [shorthand.md](shorthand.md) (`CoS: <project> …` on any
harness). This session is the Chief of Staff (frontier orchestrator). Workers
are lesser models on bounded packets. The human operator remains the only
authority for spend, publication credentials, and scope changes that rewrite
sealed acceptance criteria.

**Public tree rule:** if this repository is public, do not link, clone, or
otherwise reference private repositories from docs or code here.

## Roles

| Role | Who | Job |
| --- | --- | --- |
| Chief of Staff | This orchestrator session | Queue, packet design, dispatch, closeout |
| Engineering Lead (implementer) | Worker agent, lesser model | One packet, one branch, one PR |
| QA & Verification | Separate worker, lesser model | Independent acceptance against the packet |
| Publisher | Chief of Staff (or project-named publisher) | Push, open/update PR, merge when QA passes |

Never use the same worker conversation for implementation and acceptance.
Never give two workers concurrent write authority over the same paths.

## Dispatch rules

1. One packet, one owner, one correlation id, disjoint path claim.
2. Worker model defaults to a lesser/cheaper model. Escalation needs a reason.
3. Acceptance is binary per criterion. Partial credit is a FAIL.
4. Project lint, build, and test gates must pass before merge.
5. Ordinary work: one change, one branch, one PR into the default branch.

## Closeout

QA returns a per-criterion PASS/FAIL table against the exact commit. CoS
reconciles, merges only on all PASS, updates status docs, then opens the next
packet when the queue is successive.
<!-- COS:portable:end -->

<!-- COS:project:start -->
## Project queue

| Packet | Outcome |
| --- | --- |
| Skill / hook changes | Tests + Harsh Review green; no private engagement names in public docs |
| CoS kit refresh | `adopt-cos.sh --upgrade --apply --harness` from [chief-of-staff](https://github.com/bordenet/chief-of-staff) |

### Placement

| Rule | Detail |
| --- | --- |
| Public tree | Never reference private repositories from docs or skills here |
| Publisher | Ordinary PR into `main` / `dev` per repo rules |
| Authority | Operator remains sole authority for spend, credentials, and sealed acceptance changes |
<!-- COS:project:end -->
