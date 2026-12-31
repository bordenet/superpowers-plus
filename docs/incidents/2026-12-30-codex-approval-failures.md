# Code Red — December 30, 2026 Codex publication incident

**Severity.** The maintainer declared Code Red. Four workstreams lost a reliable publication path, the repair used that same path, and normal uninstall left the affected control active. The measured impact is limited to the observed installations. The shared distribution exposed other installations to the same code.

**Decision.** The publisher verifies explicit task authorization. The Codex hook checks the operation. Git, the host and the forge enforce their own controls. An ordinary retry must never depend on reproducing a particular sentence, matching nested tool IDs or recovering a consumed chat token.

## Impact and evidence

On December 30 four workstreams shared a failing publication path. Work on the pilot, registration, auction changes and the approval repair itself stalled. New sessions inherited the work without necessarily inheriting authority. Even the repair branch could not publish reliably. Removing the package through the regular uninstaller left active Codex hooks. Work on a blocked candidate resumed after manual cleanup, renewed direct authorization and a network-capable invocation.

### What we counted

The observation window starts December 23 at 00:00 Pacific and ends December 30 at 20:21 Pacific. The publishing Mac retained parent session logs from December 26 onward. December 23–25 are missing observations. Counts include archived sessions and exclude children. The date of the event determines its row, including for sessions that crossed midnight.

| Pacific date | Parent threads with a turn | User messages containing “approve push” | Of those, phrase alone | RED tool refusals |
|---|---:|---:|---:|---:|
| Dec 26 | 3 | 19 | 10 | 13 |
| Dec 27 | 5 | 20 | 5 | 13 |
| Dec 28 | 5 | 25 | 3 | 14 |
| Dec 29 | 1 | 11 | 1 | 5 |
| Dec 30 through 20:21 | 6 | 58 | 14 | 47 |

The last partial day alone had more refusals than the preceding four observed days combined (47 versus 45). The phrase appeared in 133 user messages over five days. Thirty-three consisted of the phrase alone. Some requests covered several actions, some discussed approval, and some refusals involved diagnostics. There is no reliable denominator for a false-rejection rate or a count of unique pushes lost.

| December 30 parent session, by function | Phrase | Alone | Refusals |
|---|---:|---:|---:|
| Pilot and approval coordination | 20 | 6 | 12 |
| Registration and auction publisher | 25 | 8 | 22 |
| Repair release worker | 4 | 0 | 6 |
| Desktop coordination and removal | 3 | 0 | 3 |
| Runtime testing | 3 | 0 | 3 |
| Auction and planning closeout | 3 | 0 | 1 |

**Independent cross-check.** Three retained audit segments cover 09:37:02–20:10:47. Excluding commands classified as ordinary non-RED traffic, there were 16 allows and 40 blocks. Of those blocks, 32 (80%) had no detail beyond `no-approval`, five reported `unmatched-instruction`, two reported a call-ID mismatch and one reported a prior push. The 40 overlap the session results. An allow means the command could start. It says nothing about the eventual remote state.

**Recount method.** Read the session and archived JSONL records locally. Exclude session metadata with a child source object. Count a thread once per date with a task start. Join only message parts marked both `user.text` and user provenance. Count each matching user message once, case-insensitively, with word boundaries around the phrase. For the narrower column trim whitespace and compare the entire message. Count tool output parts starting with the PreToolUse block message, optionally prefixed by the script error label, and containing the RED action diagnostic. Exclude assistant narration, nested log quotations and generated summaries. Count audit records by timestamp, exit and detail. Do not publish the raw transcripts. These totals describe one publishing machine. Four additional coordinator threads on a second machine were useful for chronology but excluded from the counts.

## How the failures accumulated

The release history through [#1517](https://github.com/bordenet/superpowers-plus/pull/1517) contains 22 non-merge commits touching either red-autonomy hook in this window. Nineteen touched the Claude implementation and three touched Codex. Reproduce with `git log 90794d4 --no-merges --since='2026-12-23T00:00:00-08:00' -- tools/claude-hooks/pre-tool-use-red-autonomy.sh tools/codex-hooks/pre-tool-use-red-autonomy.sh`.

- **December 25–26.** Seven Claude changes each day addressed approval phrases, structured replies, aliases, wrappers and relays. [Issue #1472](https://github.com/bordenet/superpowers-plus/issues/1472) tracked lost approvals. On December 26 commit `59d5190` checked in the separate Codex policy and notice matrices. A test-writing command was itself rejected because the fixture contained a push example. The gate interpreted source text as execution.
- **December 27–29.** The publisher repeatedly requested standalone approval after longer instructions. Claude alias changes `a4c7f41` and `47b0fee`, followed by `9287f7e` and `1f98ccf` for approval recognition, did not update the Codex parser. A healthy Claude installation could coexist with a stale registered Desktop script.
- **00:09–01:14 on December 30.** A scoped instruction failed, then a shorter message succeeded. Local diagnosis identified the host split at 00:13. Commit `18475b3` added branch and revision matching and registered-copy refresh. It also required the execution directory to equal the launching directory.
- **09:22–11:41.** Commit `445940c` fixed a separate Claude checkout and quoting issue. Around 10:01 a scoped push failed despite a unique revision. At 10:14 an intervening instruction displaced a previous approval. Commit `1e589c1` handled linked checkouts and preserved a pending grant. It also introduced whole-message matching, prior-call detection and an atomic claim before execution. Commit `73d1126` isolated a fixture from live settings. PRs [#1516](https://github.com/bordenet/superpowers-plus/pull/1516) and #1517 delivered the morning changes.
- **12:28–12:32.** Two branch instructions arrived four seconds apart, followed by PR and verification instructions. Two pushes failed at 12:28:49 and 12:28:51. A two-line instruction produced two more blocks. A bare reply cleared one push. The other was blocked nine seconds later. A single pending grant could not represent a batch.
- **14:15–15:08.** A repair push reached the 600-second pre-push test limit. The documented longer timeout prefixed the command with an environment assignment that the push matcher did not accept. The retry failed at 14:25:42 and again after new approval at 14:31:28. Another publisher's exact scoped approval at 14:24:52 was rejected five seconds later. At 15:07:33 the release worker received an exact instruction and was blocked four seconds later. Generic audit records prevent assigning an exact cause to every early rejection.
- **15:38–20:08.** Later local candidates produced more detailed errors. Desktop recorded an outer call and a different nested command ID. The hook could count the pending operation as a previous attempt. A modified runtime supplied extra metadata in isolation. Stock Desktop still reported ID mismatches at 16:31 and 20:05. Fifty isolated tests passed on a later local candidate, yet live prose still produced `unmatched-instruction`. At 20:07:30 an accepted push ran without working DNS. Fifteen seconds later the network-capable retry hit the prior-attempt rule. These local builds were distinct from the morning release.
- **20:09–20:18.** Normal uninstall reported completion before Codex cleanup. Manual removal detached nine registrations and removed ten scripts while leaving three unrelated registrations. A separate authorized push subsequently reached the remote and merged. Removal did not resolve separate private-transfer approvals, repository checks or host denials.
- **Later verification, outside the count window.** Another test run failed three cases with ShellCheck 0.12.0. Repeating the same 39 tests with the declared 0.11.0 passed. Changing a workstation's global tools to finish repository checks added avoidable machine drift.

### ShellCheck 0.11.0 versus 0.12.0

Commit `b07c236` already specified 0.11.0 in the [toolchain contract](../../config/validation-toolchain.json). Full validation checked it. Fast validation assumed that skipping the top-level lint step removed the dependency. Scoped validation could check for a binary in a login shell and run a different one in the caller. Both paths missed indirect calls from Bats. The failure appeared deep in a test run, where repeating the run or changing the global installation seemed to help.

The publishing machine recorded the three failures at 20:23:28, verified a pinned archive at 20:24:48 and reported the focused pass by 20:26:09. The default still reported 0.12.0 at 20:27:57. At 20:28:52 a workaround unlinked two Homebrew symlinks. Fresh shells then selected 0.11.0 and the same tests passed again. At 20:38 the publisher reported starting a second publication attempt while the release owner was active. By 20:45 the missing fast prerequisite had been identified. A separate failed push record showed 1,503,687 ms elapsed and the first gate banner. That excerpt alone did not identify the failing test. A late change to PATH cannot repair a process that has already selected its tools.

The controlled comparison on the second machine used `bats test/harsh-review-generated-evidence.bats test/wiki-content-check.bats`. With 0.12.0, cases 1, 2 and 5 failed (36/39 passed). The first two tested newline handling and the third directly checked lint. The output included SC2337, a warning about an early reader exit in a pipeline with `pipefail`. With the isolated pin selected ahead of the same system installation, 39/39 passed. This difference explains a reproducibility failure. It does not establish that every flagged pipeline is safe or that lint caused the earlier 600-second timeout.

The fix selects the declared binary before running the work. The [provisioning command](../CONTRIBUTING.md) verifies its download. Tests put an incompatible binary first and count heavyweight invocations, expecting zero before the prerequisite is satisfied. There is no warning suppression or system-wide downgrade.

## Why the tests were green

| Assumption | Evidence that broke it | Control now responsible |
|---|---|---|
| A chat fragment uniquely identifies a grant | Several simultaneous branches, mixed instructions, follow-ups and handoffs | One publisher checks the task, actions and destinations individually. A worker cannot relay permission. |
| Transcript order is an execution ledger | The pending Desktop call appeared in the transcript under a parent ID | The Codex hook ignores transcripts, call IDs, approval files and receipts. |
| Admission means publication | Pre-push timeout and DNS failure both occurred after admission | Verify the remote ref before a retry, retain repository checks and stop on a host denial. |
| A helper's launch directory identifies the task | Linked checkouts and independent project roots differed | Inspect the branch in the resolved execution checkout. Reject conflicting tool paths and remote execution. |
| A passing parser fixture qualifies an installation | The wrong host was checked, intermediate versions diverged, uninstall left registrations | Upgrade a real released copy in a private home and run the behavior suite against the installed bytes. Test removal separately. |
| Fast validation never lints | Two harsh-review fixtures and one wiki check invoked ShellCheck indirectly | Validate the version before fast and scoped execution. Select a locally provisioned pin for the child process only. |

The command classifier still has limits. It is conservative with compound shell text. Single-quoted literal print diagnostics are covered. Put richer command examples in fixture files and run the test by filename. The hook cannot decide human intent, infer every protected ref or prove that the network and forge are available. The publisher must honor holds and revocations, verify the actual remote and reviewed candidate, and apply repository policy. Force updates, deletion, releases and changes to protections remain separate decisions.

## Corrective actions and regression evidence

| Action | Implementation and verification |
|---|---|
| Remove transcript policing from ordinary Codex pushes | [Hook](../../tools/codex-hooks/pre-tool-use-red-autonomy.sh) and [policy tests](../../tests/codex_push_policy_test.py) exercise missing metadata, different call IDs, checkout mismatches, automatic tags and explicit destination limits. |
| Prevent duplicate publication and repeated consent loops | [Publisher instructions](../../skills/engineering/push-authorization-gate/skill.md) assign one owner, separate actions, require a remote readback and distinguish retries from denied operations. The file-only Git test rejects the first push at pre-push, verifies an empty destination, and retries after the check passes. |
| Upgrade and remove managed hooks safely | [Registrar](../../setup/registered-codex-guardrails.py), [uninstaller](../../uninstall.sh) and [lifecycle tests](../../test/codex-hooks-compat.bats) cover prior versions, stale registrations, mixed groups, dry run, repeated purge, custom scripts and invalid JSON. |
| Keep lint selection consistent | [Toolchain](../../tools/validation-toolchain.py), [scoped runner](../../tools/test-scope.py) and [contract tests](../../test/validation-toolchain.test.js) enforce the pin. An incompatible tool without an available pin fails preflight. No global install is required. |
| Preserve the first failure | The [validation runner](../../tools/validation-receipt.py) reports the saved log path on initial failure. The [regression test](../../test/validation-receipt.test.js) checks the same log and exit code on reuse with one execution. |
| Verify actual installed changes | The Full installer comparison against the parent changed exactly three copies of the publisher skill by 2,298 bytes each and one generated command by 131 bytes. File membership, modes and bootstrap output matched. [Installed output](../../test/lite-full-installed.test.js) and [source input](../../test/lite-full-unchanged.test.js) are checked separately. |

**Replay boundary.** The incident replay recovered 32 complete ordinary single-branch command strings (22 unique) from 47 rejected tool results. All 32 passed the upgraded hook with the intended branch checked out in a disposable repository and a different launch directory. The other 15 included wrappers, diagnostics, extra options and incomplete commands. No original commands were executed. This measures classification under known checkout conditions. It cannot demonstrate live Desktop delivery or prove every historical command deserved approval.

## Expanded pressure test at 21:01 Pacific

A second scan covered both machines, active and archived JSONL files, including children. It used the December 30 Pacific calendar day up to scan time. It counted a session with any record in the window, grouped children by structured source metadata and deduplicated refusal records by time, call identifier and text. The original parent-only series above retains its earlier cutoff and denominator.

| Machine | Parent sessions | Child sessions | Archived subset | RED refusals after checking provenance |
|---|---:|---:|---:|---:|
| Publisher | 6 | 205 | 47 | 47 parent and 34 child |
| Coordinator | 5 | 29 | 4 | 0 |

Two coordinator hits were reproductions of the publisher's diagnostic output during this investigation. Counting those as two new refusals would inflate the total. Of the 34 child refusals, 26 lacked a detailed reason, four reported a call-ID mismatch and four rejected the instruction. Child activity explains why looking only at the publisher's own conversation understated the disruption.

For an expanded replay we extracted one simple push literal from the preceding tool call when unambiguous. This produced 67 candidates (29 distinct), including 27 from child sessions. All 67 passed in isolated checkouts with the intended branch and a foreign launcher. This set overlaps the earlier 32. A literal in a tool call is weaker evidence than a recovered executed command. The other 14 events included generated commands, alternate Git configurations, searches and fixture writes. We did not execute historical shell or Python programs.

A quoted fixture containing a push example still reproduced an erroneous refusal. The follow-up admits a literal search and a single quoted test-file write with an exact closing delimiter. The [policy tests](../../tests/codex_push_policy_test.py) require rejection of unquoted bodies and appended commands. For arbitrary programs, put source in files using an editor and run the test by name. The classifier does not interpret arbitrary program text.

The CI policy still excluded the wiki test because of an earlier linter mismatch. Restoring it to discovery closes that gap now that CI and local validation select the same version.

### Later release attempt

At 21:04 the older repair worker recorded three failed Doctor assertions out of 25. It failed to render the review skill, found empty output and failed to render the development skill. These were three assertions about two inputs. The test had relied on the removed installation. A retry pointed discovery at the repository.

The subsequent client migration removes the obsolete reviewer translation. The [CLI regression](../../test/use-skill-cli.test.js) renders both skills from the checkout in an empty home. This preserves coverage of skill loading when the package has been uninstalled. The [installed-client test](../../test/lite-full-installed.test.js) separately checks the shared startup guide, its references, all core destinations and every exported name. A tool that verifies recovery must work before installation as well as after it.

### Validation reports and source checks

A review preflight wrote a report at the same time as repository validation. The source scanner read the empty file before the writer finished and reported two errors, a missing final newline and invalid JSON. The completed report was 60,723 bytes. An earlier disposable installation under the same ignored directory produced three unrelated source errors. Neither file was part of the release.

The scanner now checks Git ignore status for files in `.cache/validation/`. It still scans tracked and staged inputs there. A [two-step regression](../../test/harsh-review-generated-evidence.bats) writes an incomplete report and then stages the identical bytes to verify both outcomes. Keep temporary worktrees and private reports outside the scanned source files.

### Missing review ownership

Release readiness stopped on seven previously unclassified paths even after the individual reviews passed. Three client and exercise guides now get documentation review. Two guidance templates and the shared rule get skill review. The installed TODO notice gets code review alongside its generator. The [routing regression](../../test/review.bats) checks the combined change. Unknown files still stop the readiness check.

## If publication stalls again

1. Identify one publisher, the actual loaded host policy, checked-out branch, reviewed commit and remote state. Stop duplicate publishers.
2. Distinguish a host refusal, a hook scope error, a repository failure and a transport error. Record the layer and exact exit reason without copying private transcripts. Read the local log named by `validation: evidence` before scheduling another run. Check `python3 tools/validation-toolchain.py --check fast` in the execution checkout.
3. Respect explicit holds and authorization boundaries. Resolve technical defects at their source. Reconcile any uncertain remote effect before another attempt.
4. Run `bats test/codex-hooks-compat.bats tests/hook-codex-notice-matrices.bats` and the [toolchain checks](../CONTRIBUTING.md). Check the installed version independently of the source checkout. Never treat an isolated parser pass as live publication evidence.
