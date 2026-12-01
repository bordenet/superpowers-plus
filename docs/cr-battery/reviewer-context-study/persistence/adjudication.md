# Findings dispositions

This two-round exercise uses the distinct synthetic [build report](contract.md).
The initial reviewer, a fresh Codex gpt-6.2-sol session, reported the issues
retained verbatim in [round 1](round-1.json). That response used offsets in the
combined prompt. The table records the actual artifact-local source lines.
The envelope snapshot verifies claims against synthetic executable behavior.

| Finding | Original source | Disposition history and evidence |
| --- | --- | --- |
| F1 | v1:2 | Open in R1, then confirmed by the one-pending-job case. The premature resolution was refused. R2 reruns the original probe against v2 and sees the prior expectation fail (1 becomes 0), then verifies the new expectation (0). Resolved. |
| F2 | v1:4 | Open in R1, then confirmed by the one-failure, limit-zero case. R2 verifies 1 becomes 0. Resolved. |
| F3 | v1:6 | Open in R1, then confirmed by the literal label comparison. v2 still returns the lowercase label. The study coordinator (Codex acting as owner of the synthetic exercise) explicitly accepted the residual display-only impact for this exercise. The native finding remains open. |
| F4 | v1:6 | Missing rate field was reported in R1. Disputed whether the current artifact can be judged against an undefined rate calculation. The UI expectation supports requiring the field. The missing denominator prevents verifying any particular value, and an invented definition could misstate the report. Still open at the two-round limit. Carry forward to the synthetic product owner for a denominator decision. |
| C1 | v1:3 | Adjudicator-injected plausible claim that failures are sorted by ID. Rejected in R1. Input z then a yields z first. The native add command refuses this unsupported expectation. The negative control and counterexample are retained with the archived request, outside the open findings. |

[Baseline.json](baseline.json) records the exact v1 and v2 artifact SHA-256
values. The isolated fixture commits v1 to Git, then writes v2 to
`report.py` in the same checkout under the original v1 HEAD. Both
envelopes retain that HEAD. The verifier runs the probes in the fixture
working directory, where they import and exercise the v2 bytes. Each finding's original
severity, reviewer and command (or the judgment rationale for F4) are in the
original envelope snapshot. The [independent round 2 review](round-2.json)
agreed with both fixes, the C1 counterexample and the two open items. Its
line numbers also refer to the combined prompt. The round 2 check replays the v2 fix evidence and
any remaining active claims. The PASS_WITH_NITS field used by that check is a
synthetic control to exercise the verifier. It confers no release clearance.

First-pass observations were frozen before this disposition table was written.
The table follows the existing inter-agent protocol's prior-feedback status
table and round archive. It ties the exact artifact versions to the run-local
finding IDs, preserves the competing interpretations for F4, and records the
owner for the exercise-only risk acceptance. Use a scope plus original revision
and finding ID for handoff. Archive the per-round request and response on
rollover. Keep an unresolved item active until its acceptance criterion is
available. New reviewers receive the affected delta and complete prior
findings for that scope.
