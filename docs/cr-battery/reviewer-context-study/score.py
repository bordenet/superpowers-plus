"""Reproduce study metrics from sealed first-pass reviews and their claim mapping."""
import argparse
from collections import Counter, defaultdict
import hashlib
import json
from pathlib import Path
import random
import statistics

from run import MODELS, digest, prompt, trial_plan

ROOT = Path(__file__).resolve().parent
ARMS = ("conventional", "blind")
SEVERITIES = {"critical", "important", "minor"}
QUALIFIED_STOPS = {"claude": "end_turn", "ollama": "stop"}


def read_digests(manifest):
    hashes = {}
    for line in manifest.read_text().splitlines():
        checksum, filename = line.split(maxsplit=1)
        path = (manifest.parent / filename).resolve()
        if path in hashes:
            raise ValueError(f"Duplicate digest path: {filename}")
        hashes[path] = checksum
    return hashes


def checked_rows(path, checksum):
    content = path.read_bytes()
    if hashlib.sha256(content).hexdigest() != checksum:
        raise ValueError(f"Digest mismatch: {path.name}")
    return [json.loads(line) for line in content.splitlines()]


def attempts(raw, manifest=ROOT / "first-pass.sha256"):
    files = sorted(raw.resolve().glob("*.jsonl"))
    hashes = read_digests(manifest)
    if set(files) != hashes.keys():
        raise ValueError("Raw log paths do not match the digest manifest")
    return [row for path in files for row in checked_rows(path, hashes[path])]


def validate_plan(rows, families):
    corpus = json.loads((ROOT / "corpus.json").read_text())
    if {row["family"] for row in rows} != set(families):
        raise ValueError("Attempted models do not match the declared fleet")
    expected = {trial: (family, artifact["id"], repeat, arm, seed,
                        digest(prompt(corpus, artifact, arm)))
                for family in families
                for artifact, repeat, arm, seed, trial in trial_plan(family, corpus["artifacts"])}
    observed = {}
    keys = ("family", "artifact", "repetition", "condition", "seed", "prompt_sha256")
    for row in rows:
        trial = row["trial"]
        if trial in observed:
            raise ValueError(f"Duplicate trial: {trial}")
        observed[trial] = tuple(row[key] for key in keys)
        if "answer" in row:
            family = row["family"]
            if row.get("model") != MODELS[family]:
                raise ValueError(f"Unexpected model selection: {trial}")
            if family in QUALIFIED_STOPS and row.get("stop") != QUALIFIED_STOPS[family]:
                raise ValueError(f"Unexpected stop reason: {trial}")
    if observed != expected:
        raise ValueError("Trial records do not match the complete frozen plan")


def extract(answer):
    start, end = answer.find("["), answer.rfind("]")
    if start < 0 or end < start:
        return None
    try:
        claims = json.loads(answer[start:end + 1])
    except ValueError:
        return None
    if not all(isinstance(c, dict) and isinstance(c.get("claim"), str) for c in claims):
        return None
    return claims


def per_review(row, labels, key):
    claims = extract(row["answer"])
    if claims is None:
        claims = labels["recovered"]
    codes = labels["codes"]
    if len(claims) != len(codes):
        raise ValueError(f"Claim count mismatch for {row['trial']}")
    seen = {}
    for claim, codes_for_claim in zip(claims, codes):
        severity = str(claim.get("severity", "")).lower()
        for code in codes_for_claim.split("+"):
            if code not in key and not code.startswith(("FP:", "NEW:")):
                raise ValueError(f"Unknown code {code} for {row['trial']}")
            seen.setdefault(code, severity)
    seeded = set(seen) & key.keys()
    critical = {code for code in seeded if key[code] == "critical"}
    usage = row["usage"]
    return Counter(
        reviews=1, hits=len(seeded), opportunities=len(key),
        supported=sum(not code.startswith("FP:") for code in seen), claims=len(seen),
        novel=sum(code.startswith("NEW:") for code in seen),
        severity_correct=sum(seen[code] == key[code] for code in seeded),
        critical=len(critical), critical_opportunities=sum(sev == "critical" for sev in key.values()),
        tokens=usage["input_tokens"] + usage["output_tokens"], output_tokens=usage["output_tokens"],
        cached_input_tokens=usage.get("cached_input_tokens", 0), seconds=row["seconds"],
    ), critical


def match(rows, mapping, key):
    grouped = defaultdict(dict)
    for row in rows:
        grouped[(row["artifact"], row["family"], row["repetition"])][row["condition"]] = row
    for pair, arms in sorted(grouped.items()):
        if any(arm not in arms or "answer" not in arms[arm] for arm in ARMS):
            continue
        if any(mapping[arms[arm]["trial"]].get("unscorable") for arm in ARMS):
            continue
        scored = {arm: per_review(row, mapping[row["trial"]], key[pair[0]])
                  for arm, row in arms.items()}
        yield pair, {arm: value[0] for arm, value in scored.items()}, {
            "conventional_only": sorted(scored["conventional"][1] - scored["blind"][1]),
            "blind_only": sorted(scored["blind"][1] - scored["conventional"][1]),
        }


def ratio(value, denom):
    return value / denom if denom else None


def summarize(pairs):
    totals = {arm: sum((score[arm] for _, score, _ in pairs), Counter()) for arm in ARMS}
    rates = {}
    for arm, counts in totals.items():
        rates[arm] = {
            "recall": ratio(counts["hits"], counts["opportunities"]),
            "precision": ratio(counts["supported"], counts["claims"]),
            "severity_accuracy": ratio(counts["severity_correct"], counts["hits"]),
            "critical_detection": ratio(counts["critical"], counts["critical_opportunities"]),
        }
    deltas = {metric: rates["blind"][metric] - rates["conventional"][metric]
              for metric in rates["blind"] if all(rates[arm][metric] is not None for arm in ARMS)}
    deltas["token_ratio"] = ratio(totals["blind"]["tokens"], totals["conventional"]["tokens"])
    deltas["time_ratio"] = ratio(totals["blind"]["seconds"], totals["conventional"]["seconds"])
    return {"n_pairs": len(pairs), "counts": totals, "rates": rates, "effects": deltas}


def intervals(pairs):
    groups = defaultdict(list)
    for pair in pairs:
        groups[pair[0][0]].append(pair)
    artifacts = sorted(groups)
    rng = random.Random(9271)
    samples = defaultdict(list)
    for _ in range(10_000):
        draw = [pair for artifact in rng.choices(artifacts, k=len(artifacts)) for pair in groups[artifact]]
        for metric, value in summarize(draw)["effects"].items():
            if value is not None:
                samples[metric].append(value)
    result = {}
    for metric, values in samples.items():
        bounds = values * 2
        if len(values) > 1:
            cuts = statistics.quantiles(values, n=40, method="inclusive")
            bounds = [cuts[0], cuts[38]]
        result[metric] = {"interval": bounds, "defined_draws": len(values)}
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("raw", type=Path)
    parser.add_argument("--mapping", required=True, type=Path)
    parser.add_argument("--manifest", type=Path, default=ROOT / "first-pass.sha256")
    parser.add_argument("--mapping-manifest", type=Path, default=ROOT / "mapping.sha256")
    parser.add_argument("--family", action="append", choices=MODELS,
                        help="declare a different attempted fleet; defaults to all study clients")
    args = parser.parse_args()
    rows = attempts(args.raw, args.manifest)
    validate_plan(rows, args.family or MODELS)
    key = json.loads((ROOT / "key.json").read_text())
    key = {artifact: {row[0]: row[1] for row in recs if row[1] in SEVERITIES}
           for artifact, recs in key.items()}
    labels = args.mapping.resolve()
    mapping_hashes = read_digests(args.mapping_manifest)
    if mapping_hashes.keys() != {labels}:
        raise ValueError("Claim mapping path does not match the digest manifest")
    label_rows = checked_rows(labels, mapping_hashes[labels])
    mapping = {row["trial"]: row for row in label_rows}
    if len(mapping) != len(label_rows) or set(mapping) != {row["trial"] for row in rows if "answer" in row}:
        raise ValueError("Mapping must cover precisely the attempts with an answer")
    all_pairs = list(match(rows, mapping, key))
    excluded = sorted(set(args.family or MODELS) - QUALIFIED_STOPS.keys())
    pairs = [pair for pair in all_pairs if pair[0][1] in QUALIFIED_STOPS]
    print(json.dumps({
        "attempts_by_family": Counter(row["family"] for row in rows),
        "errors": [row for row in rows if "error" in row],
        "unscorable": [row["trial"] for row in mapping.values() if row.get("unscorable")],
        "excluded_families": excluded,
        "all_clients_sensitivity": summarize(all_pairs) if excluded else None,
        "overall": summarize(pairs),
        "by_artifact": {artifact: summarize([pair for pair in pairs if pair[0][0] == artifact])
                        for artifact in key},
        "by_family": {family: summarize([pair for pair in all_pairs if pair[0][1] == family])
                      for family in sorted({row["family"] for row in rows})},
        "intervals": intervals(pairs) if pairs else {},
        "critical_disagreements": [{"pair": pair, **critical} for pair, _, critical in pairs
                                   if any(critical.values())],
    }, indent=2))


if __name__ == "__main__":
    main()
