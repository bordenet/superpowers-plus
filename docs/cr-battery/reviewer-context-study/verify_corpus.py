"""Reproduce seed failures and compliant lookalikes on the frozen inputs."""
import copy
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parent
FIXES = {
    "A": [("row['hold'] and row['closed_day'] > cutoff", "row['hold']"),
          ("row['closed_day'] < cutoff", "row['closed_day'] <= cutoff")],
    "B": [("        labels.append(label)", "        labels.append(label)\n        free -= size"),
          ("            break", "            continue")],
    "C": [("sorted(windows)", "windows"), ("out.append(0.0)", "out.append(None)")],
    "D": [("(entry[1], entry[0])", "entry[1]"),
          ("entries.sort(", "entries = sorted(entries, ")],
    "E": [("= quantity * price", "= charges.get(code, 0) + quantity * price"),
          ("charges[code] -= rebate", "charges[code] = max(0, charges[code] - rebate)")],
    "F": [("starts.setdefault(label, time)", "starts[label] = time"),
          ("overrides.get(label) or starts[label]", "overrides.get(label, starts[label])")],
}


def observe(artifact, source, inputs, control):
    namespace = {}
    exec(source, namespace)
    fn = next(value for name, value in namespace.items() if not name.startswith("__"))
    inputs = copy.deepcopy(inputs)
    value = fn(*inputs)
    if artifact == "D":
        value = [value, inputs[0]]
    if artifact == "B" and control:
        value = "fit" in value[0]
    return json.loads(json.dumps(value))


def main():
    corpus = json.loads((ROOT / "corpus.json").read_text())
    key = json.loads((ROOT / "key.json").read_text())
    for artifact in corpus["artifacts"]:
        name, original = artifact["id"], artifact["code"]
        corrected = original
        for old, new in FIXES[name]:
            assert corrected.count(old) == 1, (name, old)
            corrected = corrected.replace(old, new)
        for ref, severity, _, line, inputs, expected in key[name]:
            control = severity == "control"
            before = observe(name, original, inputs, control)
            after = observe(name, corrected, inputs, control)
            assert 1 <= line <= len(original.splitlines()), ref
            assert (before == expected) == control, (ref, before, expected)
            assert after == expected, (ref, after, expected)
            print(f"{ref} {severity}: before={before!r} expected={expected!r} corrected={after!r}")


if __name__ == "__main__":
    main()
