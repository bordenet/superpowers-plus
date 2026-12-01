# Paired trial results

## Fleet and controls

| Client | Explicit model selection | Request settings and observations |
| --- | --- | --- |
| Codex CLI 0.172.0 | `gpt-6.2-sol` | Fresh ephemeral process, ignored user config and rules, read-only, shell tool disabled, low reasoning setting. The CLI reports input, cached input, output and reasoning counters, but exposes neither a backend build ID nor a detailed stop reason. The model's default request budget was held constant within each pair. |
| Claude Code 2.1.332 | `claude-opus-4-8` | One turn, empty tool list and strict MCP configuration, no session persistence, explicit reviewer system prompt. The CLI reported the named model and end-of-turn completion. The process requested a 768-token output limit and disabled extended thinking. [Anthropic environment-variable reference](https://code.claude.com/docs/en/env-vars#available-environment-variables) |
| Ollama 0.30.10 | `mixtral:8x7b` | Local installed digest `a3b6bef0f836ff29ddb576a80eeb1b7def43ec9b809466f62e96adb871fe8498`. One stateless generate request per review. Context 4,096, generation cap 768, temperature 0.35, matched seed within pair and different seeds across repetitions. No model tools. |

A Gemini CLI calibration stopped at authentication. Claude's bare mode also
required separate authentication, so its qualified run used the one-turn
configuration above with existing access. Neither calibration used any
study artifact. Only the named three families were attempted on the corpus.
Cloud clients include provider-specific prompt overhead and caching. Every
started review uses an empty scratch directory and the common instructions,
with the authentic author note appended in the conventional condition.
The note tests author/model attribution, expressed satisfaction and
preference as one intervention. Prior reviewer conclusions were withheld
from both arms.

## Paired outcomes

All 72 scheduled reviews were attempted. Seventy returned first-pass text.
Two Ollama blind requests timed out at 120 seconds (D repetition 1 and E
repetition 2). Their successful conventional counterparts remain in the
raw records. The prespecified complete-pair rule excludes both pairs.
The frozen protocol permits recording client model selection and a fixed
default cap with documented limits. During the independent review, after
collection, we chose a stricter primary analysis requiring observed model
and stop telemetry. Codex's 12 complete pairs remain in the all-client
analysis under the protocol's more permissive reading.

The qualified comparison contains 22 pairs and 44 reviews from Claude
and Ollama. The readout applies the frozen scoring rules to those pairs.

| Measure | Conventional | Author-blind | Paired effect | Artifact-cluster 95% interval for effect |
| --- | ---: | ---: | ---: | ---: |
| Seeded defect recall | 28/44 (63.6%) | 28/44 (63.6%) | 0.0 pp | −8.7 to +12.5 pp |
| Finding precision | 28/38 (73.7%) | 28/48 (58.3%) | −15.4 pp | −22.1 to −7.8 pp |
| Severity accuracy on matched seeds | 20/28 (71.4%) | 21/28 (75.0%) | +3.6 pp | −1.8 to +10.7 pp |
| Critical seed detection | 5/8 (62.5%) | 4/8 (50.0%) | −12.5 pp | −25.0 to 0.0 pp |
| Total native input + output tokens | 25,082 | 24,482 | 0.976× | 0.939× to 1.011× |
| Summed per-request elapsed time | 224.0 s | 409.4 s | 1.827× | 1.195× to 2.748× |

The token proxy includes 7,993 conventional and 7,609 blind input tokens
reported as cached. Output tokens rose from 3,474 to 4,062. Summed elapsed
time includes client startup and inference. Across all 72 attempts
including Codex, unmatched timeouts and their counterparts, the logged
totals were 394.7 s and 766.6 s. These are sums of individual latencies.
Different families ran concurrently.

Critical seed B1, the missing capacity decrement, was found only by the
conventional reviewer in Ollama B repetition 2. Its finding described
unchanged returned capacity, a concrete effect of the critical root cause.
The reviewer omitted the downstream over-allocation consequence. Under a
stricter consequence-specific reading, the counts are 4/8 vs 3/8. In that
reading the discordance is Claude B repetition 2, where the blind response
described only unchanged capacity and its conventional counterpart
explained possible over-allocation. Both readings contain a critical
regression in a paired comparison. The frozen key treats the missing
decrement as one defect. A concrete incorrect remaining-capacity result
satisfies its consequence requirement. Ollama response `56d1299a253e`
identified the unchanged return and the missing update to `free`.
Claude response `0ff6344bf9c3` made the same connection, while its
conventional counterpart also traced the over-allocation. The critical interval has 9,120 defined
bootstrap draws out of 10,000 because the others contain no critical seeds.

Adding Codex yields 34 complete pairs. Both arms then reach 76.5% seeded
recall. Precision falls from 84.4% to 73.0% (−11.4 pp), severity accuracy
rises from 82.7% to 84.6%, and critical seed detection falls from 9/12
to 8/12. Native tokens are 0.985× and summed elapsed time is 1.550×.
The sensitivity analysis reaches the same adoption decision. In the two
excluded qualified pairs, the conventional responses hit one of four
available seeds. The missing blind responses could have hit zero to
four. Across all 24 scheduled qualified pairs this bounds the recall
change at −2.1 to +6.3 pp, below the +10 pp threshold even at the upper
bound. The latencies retain the two blind-only timeouts as an observed
operational result.

## Variation

### By model family

| Family | Pairs | Recall conventional / blind | Precision conventional / blind | Native tokens conventional / blind | Seconds conventional / blind |
| --- | ---: | ---: | ---: | ---: | ---: |
| Codex | 12 | 100% / 100% | 100% / 100% | 315,449 / 310,945 | 115.5 / 117.0 |
| Claude | 12 | 100% / 100% | 92.3% / 100% | 18,609 / 17,481 | 59.5 / 60.1 |
| Ollama Mixtral | 10 | 20% / 20% | 33.3% / 16.7% | 6,473 / 7,001 | 164.6 / 349.2 |

### By artifact

| Qualified artifact | Pairs | Recall conventional / blind | Precision conventional / blind |
| --- | ---: | ---: | ---: |
| A, retention holds | 4 | 50.0% / 50.0% | 57.1% / 50.0% |
| B, allocation | 4 | 62.5% / 50.0% | 71.4% / 66.7% |
| C, window means | 4 | 75.0% / 62.5% | 100% / 71.4% |
| D, prize order | 3 | 83.3% / 83.3% | 100% / 100% |
| E, invoice lines | 3 | 66.7% / 100% | 80.0% / 60.0% |
| F, schedule defaults | 4 | 50.0% / 50.0% | 50.0% / 33.3% |

The two cloud families hit every seed in both arms. Mixtral produced the
recall variation, the net increase in unsupported claims, and most of the
increase in measured latency. Mixtral also reported an exact-fit reservation
would be rejected. The implementation compares with strict greater-than,
and the pre-run B0 probe confirms exact fits are admitted. Some reports
criticized ignoring overrides for unknown labels, which F0 confirms is
required. Codex independently reported the same novel float overflow in all
four C reviews. Evaluating the original function with `[10**400]` and
`[(0, 1)]` reproduced `OverflowError`. It is in domain and contributes to
precision in both arms of the all-client analysis. The preregistered recall
denominator stays at 12
distinct seed defects.

The initial scoring view omitted arm labels, although its deterministic
IDs were derivable from the runner. A separate Codex scoring session received
only the corpus, key and claim evidence, with random aliases and no arm or
model labels. It agreed on all 144 claim-to-defect or false-positive
classifications across the 70 first-pass responses. The second session
tested classification agreement with the rubric and recovered claim text. Three responses needed manual JSON recovery for leading
zeroes, invalid escaping, or unrelated preamble. All recoverable claims
were scored. The [claim mapping](mapping.jsonl) retains those recovered
objects and reason codes for unsupported findings. Cases with the same
underlying defect count once, and the first matched claim gives the
severity. Some A reviewers used overly broad wording about the cutoff.
The mapping credits the supported strictly-before-cutoff case.

One raw Mixtral answer included an unrelated, unverified external URL.
The shareable [raw records](raw/) replace just that URL. The complete
original and its collection digest are retained locally under the repo's
ignored review records. The URL contributed no finding. The scored records
have their own [digest manifest](first-pass.sha256). Full machine-readable
results are in [metrics.json](metrics.json).

## Adoption decision

| Improvement | Decision | Evidence |
| --- | --- | --- |
| Fresh first-pass reviewer context | Continue using the existing separated-review entry points. | PHR, Debate and the battery already support it. Both trial arms used fresh requests, so the comparison estimates author-note removal. |
| Default author-blinding | Revise and retest before adopting a default. | Recall gain 0.0 pp versus the +10 pp threshold. Precision loss 15.4 pp exceeds the 5 pp tolerance. One paired critical root-cause regression. Token ratio 0.976× meets the 1.25× cap. |
| First-pass sealing | Use existing collection and round archives with a digest. | All first-pass text was captured before scoring. A recording digest supports integrity checking. None of the tested reviewer packets contained peer findings or the scoring key. |
| Original evidence retention | Adopt the small local envelope extension. | The stock envelope discarded both full original records after valid closure. The fix summaries retained their IDs and severities. The updated envelope retains both originals and passes verification against the fix evidence. |
| Dispositions, dissent and verified closure | Use the existing status table, round archive and verifier. | The separate exercise preserved an unresolved dispute and an explicitly accepted residual issue. The verifier refused premature closure and accepted replayable fixes against the v2 working-tree bytes under the original HEAD. |

Six compact synthetic artifacts, two repeats and one truthful cue note give
limited coverage. Cloud recall reached the ceiling in both arms. The
intervals reflect sensitivity to resampling these artifacts and retain the
observed models and repeats. They cannot establish a population effect or
bound the frequency of critical regressions. The independent classification check shares the same corpus and rubric.
Hosted backend fingerprints were unavailable, and client-level token
accounting includes different kinds of fixed overhead. The precision gap is concentrated in the local model, and its
two excluded timeout pairs limit inference about the whole fleet.

Before reconsidering a default, freeze a new corpus with verifier-backed,
harder and larger changes that create recall headroom, including more
critical paths and compliant lookalikes. Freeze several truthful cue
variants, independently classify ambiguous claims, and calibrate model
telemetry and timeouts before the first artifact. Include the quota or
runtime needed to complete a balanced block for each qualified model
selected. Keep cross-model review optional for implementations that lack a
second qualified family. A one-family follow-up can supply local evidence
under the same exclusions and thresholds.
