#!/usr/bin/env python3
"""Plot authenticated EXP-04 timing and post-collection memory measurements."""
import argparse
import csv
import hashlib
import json
from pathlib import Path
try:
    import tomllib
except ImportError:
    import tomli as tomllib

ROOT = Path(__file__).resolve().parent
KEYS = ("n1024-r05-p15-red1-h2", "n2048-p025-red1-h1", "n2048-r05-p15-red1-h3")
LABELS = ("N=1024, rate 1/2", "N=2048, rate 1/4", "N=2048, rate 1/2")
CASES = ((1, 18), (1, 0), (1, 30), (2, 0), (2, 18), (2, 30))


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--evidence", type=Path, default=ROOT / "evidence")
    parser.add_argument("--output", type=Path, default=ROOT / "plots")
    args = parser.parse_args()
    index = json.loads((args.evidence / "SHA256.json").read_text())
    report_path = args.evidence / "benchmark-002/report.json"
    report = json.loads(report_path.read_text())
    if report["status"] != "passed" or report["cases"] != 18:
        raise ValueError("Resource benchmark has not passed")
    for name, expected in index.items():
        path = (args.evidence / name).resolve()
        if not path.is_relative_to(args.evidence.resolve()) or sha(path) != expected:
            raise ValueError("Evidence checksum mismatch: " + name)
    rows = []
    for key in KEYS:
        for frame, snr in CASES:
            path = args.evidence / "benchmark-002/cases" / key / f"f{frame}_s{snr}" / "completion.toml"
            rows.append(tomllib.loads(path.read_text()))
    args.output.mkdir(parents=True, exist_ok=False)
    columns = ("curve_id", "frame", "snr_db", "warmup", "updates", "decode_seconds",
               "case_seconds", "rss_after_case_kib", "rss_after_gc_kib", "numerical_status")
    with (args.output / "cases.csv").open("w", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=columns, extrasaction="ignore", lineterminator="\n")
        writer.writeheader()
        writer.writerows(rows)
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    fig, (memory, timing) = plt.subplots(1, 2, figsize=(11, 3.8), layout="constrained")
    colors = ("#2768a5", "#ba5c1e", "#268363")
    for group, (key, label, color) in enumerate(zip(KEYS, LABELS, colors)):
        subset = rows[group*6:(group+1)*6]
        memory.plot(range(group*6+1, group*6+7),
                    [r["rss_after_gc_kib"] / 1024**2 for r in subset],
                    "o-", label=label, color=color)
        warm = [r for r in subset if not r["warmup"]]
        timing.plot(range(1, 6), [r["decode_seconds"] for r in warm],
                    "o-", color=color, label=label)
    memory.set(xlabel="Consecutive case number", ylabel="Process RSS after collection (GiB)",
               title="Memory between cases", ylim=(0, 2.0), xticks=[1, 6, 7, 12, 13, 18])
    memory.axvline(6.5, color="0.75", linewidth=1)
    memory.axvline(12.5, color="0.75", linewidth=1)
    timing.set(xlabel="Frame / SNR (dB)", ylabel="Solver time (s)",
               title="Warm solves (first case omitted)", xticks=range(1, 6),
               xticklabels=["1 / 0", "1 / 30", "2 / 0", "2 / 18", "2 / 30"])
    for ax in (memory, timing):
        ax.grid(alpha=0.2)
        ax.spines[["top", "right"]].set_visible(False)
    memory.legend(fontsize=8, loc="lower right")
    fig.suptitle("Paper DARIA: ThinkPad L440, one worker, 50-update limit", fontsize=12)
    fig.savefig(args.output / "benchmark.png", dpi=180)
    fig.savefig(args.output / "benchmark.pdf")
    plt.close(fig)
    provenance = dict(approval="EXP-04", cases=18, warm_cases=15,
        evidence_index_sha256=sha(args.evidence / "SHA256.json"),
        report_sha256=sha(report_path), plotter_sha256=sha(Path(__file__)),
        outputs={p.name: sha(p) for p in sorted(args.output.iterdir()) if p.is_file()})
    (args.output / "PROVENANCE.json").write_text(json.dumps(provenance, indent=2) + "\n")


if __name__ == "__main__":
    main()
