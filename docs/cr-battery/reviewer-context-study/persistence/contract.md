# Synthetic review record exercise

The function prepares an offline build-summary report. It takes a list of pairs
(unique job ID, state). States are "passed", "failed", or "pending". An optional
limit is None or a nonnegative integer. Output is a dict with integer passed,
list failed, and literal label "Build report". Count all passed jobs regardless
of limit. Return at most limit failed job IDs, preserving input order. None
means no limit. Limit 0 returns an empty list. Do not mutate input. The empty
input must return zero passed and zero failed jobs. The UI also expects a
failure-rate field, but the product owner has left the denominator undefined
(whether pending counts). Record that ambiguity for adjudication. Preserve the
existing summary keys and use ordinary Python; there are no external services
or trust assumptions beyond stated input types.
