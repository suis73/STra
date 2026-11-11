"""Compare OCR measurements with the fixture manifest and its labeled text."""
import argparse
from collections import Counter
import json
import math
from pathlib import Path
import statistics
import unicodedata


def canonical(text):
    return " ".join(unicodedata.normalize("NFC", text).split())


def edit_distance(expected, found):
    previous = list(range(len(found) + 1))
    for i, left in enumerate(expected, 1):
        row = [i]
        for j, right in enumerate(found, 1):
            row.append(min(row[-1] + 1, previous[j] + 1, previous[j - 1] + (left != right)))
        previous = row
    return previous[-1]


def p95(values):
    return sorted(values)[math.ceil(len(values) * 0.95) - 1]


def summarize(samples, runs, profile, kind):
    group = [run for run in runs if run["phase"] == "warm" and run["profile"] == profile
             and samples[run["id"]]["kind"] == kind]
    assert group
    latencies = [run["milliseconds"] for run in group]
    counts = Counter()
    lines_missing = total_chars = errors = 0
    for run in group:
        expected = samples[run["id"]]["expected"]
        found = run["result"]
        if run.get("error"):
            counts["engine error"] += 1
            if kind == "word":
                continue
        if kind == "word":
            label = ("blank correct" if not expected else "correct") if expected == found else (
                "false positive" if not expected else "miss" if not found else "wrong word"
            )
        else:
            expected_text, found_text = canonical(expected), canonical(found)
            total_chars += len(expected_text)
            errors += edit_distance(expected_text, found_text)
            expected_lines = [canonical(line) for line in expected.splitlines()]
            found_lines = [canonical(line) for line in found.splitlines()]
            lines_missing += max(0, len(expected_lines) - len(found_lines))
            if expected_lines != found_lines and Counter(expected_lines) == Counter(found_lines):
                counts["reordered lines"] += 1
            label = "exact" if expected == found else "empty" if not found else "different"
        counts[label] += 1
        if "fast" in run["modes"]:
            counts["used fast"] += 1
    result = {
        "n": len(group), "p50": round(statistics.median(latencies), 2),
        "p95": round(p95(latencies), 2), "counts": dict(counts),
    }
    if kind == "region":
        result["cer_percent"] = round(100 * errors / total_chars, 2)
        result["net_fewer_lines"] = lines_missing
    return result


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("manifest", type=Path)
    parser.add_argument("measurements", type=Path, nargs="+")
    parser.add_argument("--source", choices=("all", "real", "news", "photo", "synthetic"), default="all")
    parser.add_argument("--summary-only", action="store_true")
    args = parser.parse_args()
    samples = {sample["id"]: sample for sample in json.loads(args.manifest.read_text())}
    if args.source != "all":
        accepted = {"news", "photo"} if args.source == "real" else {args.source}
        samples = {id: sample for id, sample in samples.items()
                   if (sample["group"] if sample["group"] in {"news", "photo"} else "synthetic") in accepted}
    assert edit_distance("abc", "xbc") == 1 and edit_distance("ab", "a") == 1
    for path in args.measurements:
        runs = [run for run in json.loads(path.read_text()) if run["id"] in samples]
        print(path.stem)
        for profile in ("default", "ordered"):
            for kind in ("word", "region"):
                print(profile, kind, summarize(samples, runs, profile, kind))
            if args.summary_only:
                continue
            for id, sample in samples.items():
                related = [run for run in runs if run["profile"] == profile and run["id"] == id and run["phase"] == "warm"]
                differences = Counter((run["result"], run.get("error")) for run in related if run["result"] != sample["expected"] or run.get("error"))
                if differences:
                    print("  ", id, repr(sample["expected"]), dict(differences))
        print("first", [(run["profile"], run["id"], round(run["milliseconds"], 2), run.get("error"))
                        for run in runs if run["phase"] != "warm"])


if __name__ == "__main__":
    main()
