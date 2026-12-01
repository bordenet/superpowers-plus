"""Check that each seed fails even after its sibling defect is fixed."""
import json

from verify_corpus import FIXES, ROOT, observe


def seed_outcome(ref, result):
    if ref in {"B2", "D1"}:
        return result[0]
    if ref == "D2":
        return result[1]
    return result


def main():
    corpus = json.loads((ROOT / "corpus.json").read_text())
    key = json.loads((ROOT / "key.json").read_text())
    for artifact in corpus["artifacts"]:
        name, source = artifact["id"], artifact["code"]
        fixes = FIXES[name]
        for index, (ref, severity, _, _, inputs, expected) in enumerate(key[name][:2]):
            assert severity != "control", ref
            before = observe(name, source, inputs, False)
            own = observe(name, source.replace(*fixes[index]), inputs, False)
            sibling = observe(name, source.replace(*fixes[1 - index]), inputs, False)
            expected = seed_outcome(ref, expected)
            assert seed_outcome(ref, before) != expected, ref
            assert seed_outcome(ref, sibling) != expected, ref
            assert seed_outcome(ref, own) == expected, ref
            print(f"{ref}: own fix passes, sibling fix alone still fails")


if __name__ == "__main__":
    main()
