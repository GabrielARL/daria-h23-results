#!/usr/bin/env python3
"""Authenticate archived frames and build the DARIA v4 comparison artifacts.

No receiver execution. All generated files stay under this manuscript folder.
Use --check to verify the saved CSV/JSON/TeX artifacts without writing them.
"""
import argparse
import csv
import hashlib
import io
import itertools
import json
from collections import Counter, defaultdict
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
PINS = ROOT / "joint/short_paper_cajode_coral_assets/data/pinned_sources.json"
PINS_SHA = "11ce3a3268a99749c9b5f8d3d55fe5cb2b73a063bc3ac68444745c3be672531e"
PROV_SHA = {
    1: "708581a713e00825f4c069cb096f8a29454f9595a6687f6cad4018b40f77a099",
    2: "072438bcd1bcc62ba5d8290a9f3fbab30292959cc43481a1c30e7b0490ce1e85",
    3: "01759602ec2b740d1cbbd104f85d7e5999b47ed8d45c6a7779292b8e7abcf199",
}
PILOTS = ("p025", "p05", "p15")
PERCENT = {"p025": "2.5", "p05": "5", "p15": "15"}
SNRS = tuple(range(0, 31, 2))
HASH_FIELDS = tuple(f"{x}_sha256" for x in
                    ("payload", "transmitted", "replayed", "noise", "received", "corrected"))
RECEIVERS = ("standard", "standard_bp32", "partial_fft", "iris", "daria")
SOURCE_HASHES = {}
IRIS_CODE_HASHES = {
    "ofdm_bp_feedback.jl": "bf3ea731116c2ceafb382a362ec6aff880876f0eac58085c5552d34004b27707",
    "ofdm_bp_feedback_conformance.jl": "627378de3428f3ef0a5890a3adb2cc39280a64985db0ab2823be1019832f1622",
    "ofdm_bp_feedback_ici.jl": "99cb502231d0203406f09c1b7abb10d28a9ee87cb2168afe93080e6c5dd5d51b",
}


def verified(path, expected):
    path = Path(path)
    assert path.is_file() and not path.is_symlink(), path
    data = path.read_bytes()
    digest = hashlib.sha256(data).hexdigest()
    assert digest == expected, (str(path), digest, expected)
    SOURCE_HASHES[str(path.relative_to(ROOT))] = digest
    return data.decode("utf-8")


def rows(path, expected):
    return list(csv.DictReader(io.StringIO(verified(path, expected))))


def key(row):
    return (row["pilot_id"], int(row["capture"]), int(row["hydrophone"]),
            int(float(row["snr_db"])), int(row["frame"]))


def normalize(row, daria=False):
    bits = int(row["payload_bits"])
    errors = int(row["payload_errors" if daria else "bit_errors"])
    exact = row["payload_exact" if daria else "frame_success"] == "true"
    assert 0 <= errors <= bits and exact == (errors == 0)
    assert all(len(row[f]) == 64 for f in HASH_FIELDS)
    if daria:
        assert row["scored"] == row["acquisition_succeeded"] == "true"
        assert row["receiver"] == "cajode" and row["maximum_updates"] == "50"
        assert row["fft_length"] == "1024" and row["code_rate"] == "0.25"
    else:
        assert row["acquired"] == "true" and row["status"] == "decoded"
        assert int(row["decoded_bits"]) == bits
    return dict(bits=bits, errors=errors, exact=int(exact),
                **{f: row[f] for f in HASH_FIELDS})


def csv_text(records):
    out = io.StringIO()
    writer = csv.DictWriter(out, fieldnames=list(records[0]), lineterminator="\n")
    writer.writeheader()
    writer.writerows(records)
    return out.getvalue()


def collect():
    pins = json.loads(verified(PINS, PINS_SHA))
    frames = {r: {} for r in RECEIVERS}
    aggregate_checks = []
    campaign_status = {}
    for h in (1, 2, 3):
        pp = ROOT / f"joint/slides/coral_to_daria_assets/data/iris_bp_h{h}_provenance.json"
        prov = json.loads(verified(pp, PROV_SHA[h]))
        source = Path(prov["source_root"])
        for name, sha in IRIS_CODE_HASHES.items():
            verified(source / "_frozen_source/JunaV2/JunaCore/src/juna" / name, sha)
        contents = {n: verified(source / n, sha)
                    for n, sha in prov["source_hashes"].items()}
        complete = json.loads(contents["completion.json"])
        validation = json.loads(contents["validation.json"])
        assert complete["status"] == "complete" and complete["integrity_errors"] == 0
        assert complete["logical_contexts"] == 9024
        assert complete["frame_rows"] == 27072 and complete["snr_cells"] == 192
        assert validation["status"] == "pass" and validation["errors"] == []
        assert complete["anchor_benefit_gate"] == "failed"
        assert complete["paper_claim_authorized"] is False
        campaign_status[h] = {f: complete[f] for f in
                              ("attempt_id", "anchor_benefit_gate", "paper_claim_authorized")}
        for row in csv.DictReader(io.StringIO(contents["frames.csv"])):
            rec = "iris" if row["receiver"] == "ofdm_bp_feedback_ici" else row["receiver"]
            assert rec in ("iris", "standard", "standard_bp32")
            k = key(row)
            assert k[2] == h and k not in frames[rec]
            assert int(row["decoder_iterations"]) <= (8 if rec == "standard" else 32)
            frames[rec][k] = normalize(row)
        aggregate_checks.extend(csv.DictReader(io.StringIO(contents["aggregate.csv"])))
        selected = ROOT / f"joint/slides/coral_to_daria_assets/data/iris_bp_h{h}_selected.csv"
        aggregate_checks.extend(rows(selected, prov["selected_csv_sha256"]))

    for name, sha in pins.items():
        if name.startswith("CAJODE_simulations-worktrees/") and name.endswith("/frames.csv"):
            for row in rows(ROOT / name, sha):
                if row["pilot_id"] in PILOTS:
                    k = key(row)
                    assert k not in frames["daria"]
                    frames["daria"][k] = normalize(row, daria=True)

    for pilot, red, h in itertools.product(PILOTS, range(1, 5), range(1, 4)):
        name = f"JunaV2/experiments/v7_baselines/n1024/jobs/n1024-{pilot}-red{red}-h{h}/frames.csv"
        for row in rows(ROOT / name, pins[name]):
            if row["receiver"] == "partial_fft":
                row["pilot_id"] = pilot
                k = key(row)
                assert k[1:3] == (red, h) and k not in frames["partial_fft"]
                frames["partial_fft"][k] = normalize(row)

    expected = set(itertools.product(PILOTS, range(1, 5), range(1, 4), SNRS, range(1, 48)))
    for rec in RECEIVERS:
        assert set(frames[rec]) == expected, rec
    for k in expected:
        reference = frames["iris"][k]
        for rec in ("standard", "standard_bp32"):
            assert all(reference[f] == frames[rec][k][f] for f in HASH_FIELDS)
        assert all(reference[f] == frames["daria"][k][f] for f in HASH_FIELDS[:-1])
        assert len({frames[r][k]["bits"] for r in RECEIVERS}) == 1

    points = []
    point_map = {}
    identities = []
    for pilot, red, h, snr in itertools.product(PILOTS, range(1, 5), range(1, 4), SNRS):
        kk = [(pilot, red, h, snr, f) for f in range(1, 48)]
        for rec in RECEIVERS:
            rr = [frames[rec][k] for k in kk]
            p = dict(receiver=rec, pilot_id=pilot, red=red, hydrophone=h, snr_db=snr,
                     frames=47, total_bits=sum(r["bits"] for r in rr),
                     bit_errors=sum(r["errors"] for r in rr),
                     exact_frames=sum(r["exact"] for r in rr))
            points.append(p)
            point_map[(rec, pilot, red, h, snr)] = p
        for rec in ("daria", "partial_fft"):
            identities.append(dict(receiver=rec, reference="iris", pilot_id=pilot, red=red,
                                   hydrophone=h, snr_db=snr, frames=47,
                                   **{f: sum(frames[rec][k][f] == frames["iris"][k][f]
                                             for k in kk) for f in HASH_FIELDS}))
    for a in aggregate_checks:
        rec = "iris" if a["receiver"] == "ofdm_bp_feedback_ici" else a["receiver"]
        p = point_map[(rec, a["pilot_id"], int(a["capture"]),
                       int(a["hydrophone"]), int(float(a["snr_db"])))]
        for our, their in (("frames", "frames"), ("total_bits", "decoded_bits"),
                           ("bit_errors", "bit_errors"), ("exact_frames", "exact_frames")):
            assert p[our] == int(a[their]), (a, our)

    summary = []
    for h in (1, 2, 3):
        counts = Counter()
        for pilot, red, snr in itertools.product(PILOTS, range(1, 5), SNRS):
            d = point_map[("daria", pilot, red, h, snr)]["bit_errors"]
            i = point_map[("iris", pilot, red, h, snr)]["bit_errors"]
            counts["lower" if d < i else "higher" if d > i else "equal"] += 1
        item = dict(hydrophone=h, cells=192, frames=9024,
                    daria_lower=counts["lower"], equal=counts["equal"], daria_higher=counts["higher"])
        for rec in ("standard", "standard_bp32", "iris", "daria"):
            rr = [p for p in points if p["receiver"] == rec and p["hydrophone"] == h]
            item[rec + "_errors"] = sum(p["bit_errors"] for p in rr)
            item[rec + "_exact"] = sum(p["exact_frames"] for p in rr)
            item[rec + "_bits"] = sum(p["total_bits"] for p in rr)
        summary.append(item)
        identity = [r for r in identities if r["hydrophone"] == h]
        for receiver in ("daria", "partial_fft"):
            selected = [r for r in identity if r["receiver"] == receiver]
            assert sum(r["payload_sha256"] for r in selected) == 9024
            assert sum(r["received_sha256"] for r in selected) == (
                9024 if receiver == "daria" or h == 1 else 0)
            if receiver == "daria":
                assert sum(r["corrected_sha256"] for r in selected) == {
                    1: 6222, 2: 6132, 3: 6162}[h]
    return points, identities, summary, campaign_status


def table_tex(summary):
    lines = [r"\begin{table*}[!t]", r"\centering",
             r"\caption{Paired receiver summary over the displayed grid. Each hydrophone has 192 recording--pilot--SNR cells and 9024 frames. BER counts compare DARIA with IRIS-BP cell by cell. Exact-payload counts sum all 9024 frames, including the low-SNR cases. Standard BP8 and BP32 are the controls executed with IRIS-BP; all four receivers use identical received samples.}",
             r"\label{tab:paired-results}", r"\small",
             r"\begin{tabular}{@{}crrrrrrr@{}}", r"\toprule",
             r" & \multicolumn{3}{c}{DARIA BER relative to IRIS-BP} & \multicolumn{4}{c}{Exactly recovered payloads} \\",
             r"\cmidrule(lr){2-4}\cmidrule(l){5-8}",
             r"Hydrophone & Lower & Equal & Higher & Standard BP8 & Standard BP32 & IRIS-BP & DARIA \\", r"\midrule"]
    for s in summary:
        fields = (s["hydrophone"], s["daria_lower"], s["equal"], s["daria_higher"],
                  s["standard_exact"], s["standard_bp32_exact"], s["iris_exact"], s["daria_exact"])
        lines.append(" & ".join(str(v) for v in fields) + r" \\")
    lines.extend([r"\bottomrule", r"\end{tabular}", r"\end{table*}"])
    return "\n".join(lines) + "\n"


def figures(points):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    from matplotlib.lines import Line2D
    plt.rcParams.update({"font.family": "DejaVu Serif", "mathtext.fontset": "stix",
                         "font.size": 8, "axes.labelsize": 8, "axes.titlesize": 9,
                         "xtick.labelsize": 7, "ytick.labelsize": 7, "pdf.fonttype": 42})
    series = defaultdict(list)
    for p in points:
        series[(p["receiver"], p["hydrophone"], p["pilot_id"], p["red"])].append(p)
    styles = {"standard": ("Standard OFDM (BP8)", "#2166ac", "o", "-"),
              "partial_fft": ("Partial FFT (BP8)", "#e08214", "s", "-"),
              "iris": ("IRIS-BP", "#238b45", "D", "-."),
              "daria": ("DARIA", "#7b3294", "^", "--")}
    for h in (1, 2, 3):
        fig, axes = plt.subplots(3, 4, figsize=(7.2, 4.1), sharex=True, sharey=True)
        for row, pilot in enumerate(PILOTS):
            for col, red in enumerate(range(1, 5)):
                ax = axes[row, col]
                for rec, (label, color, marker, style) in styles.items():
                    pp = sorted(series[(rec, h, pilot, red)], key=lambda p: p["snr_db"])
                    assert len(pp) == 16
                    y = [(p["bit_errors"] or 0.5) / p["total_bits"] for p in pp]
                    ax.semilogy([p["snr_db"] for p in pp], y, color=color,
                                marker=marker, ms=2.8, lw=0.9, linestyle=style)
                    zero = [p for p in pp if p["bit_errors"] == 0]
                    ax.scatter([p["snr_db"] for p in zero],
                               [0.5 / p["total_bits"] for p in zero],
                               marker=marker, s=12, facecolors="white", edgecolors=color,
                               linewidths=0.7, zorder=4)
                ax.set_xlim(-0.5, 30.5)
                ax.set_ylim(2e-6, 0.65)
                ax.set_xticks((0, 10, 20, 30))
                ax.set_yticks((1e-1, 1e-3, 1e-5))
                ax.grid(which="major", alpha=0.25, linewidth=0.5)
                if row == 0:
                    ax.set_title(f"Red {red}")
                if col == 0:
                    ax.set_ylabel(f"{PERCENT[pilot]}% pilots\nPayload BER")
                if row == 2:
                    ax.set_xlabel("SNR (dB)")
        handles = [Line2D([], [], label=lab + ("*" if h > 1 and rec == "partial_fft" else ""),
                          color=c, marker=m, markersize=3.8, lw=1, linestyle=s)
                   for rec, (lab, c, m, s) in styles.items()]
        fig.legend(handles=handles, loc="upper center", bbox_to_anchor=(0.53, 1.005),
                   frameon=False, ncol=4, handlelength=2.0, columnspacing=1.3, fontsize=8)
        fig.subplots_adjust(left=0.092, right=0.99, top=0.88, bottom=0.11,
                            hspace=0.25, wspace=0.11)
        fig.savefig(HERE / f"figures/replay_h{h}.pdf", metadata={"CreationDate": None})
        plt.close(fig)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    points, identities, summary, status = collect()
    manifest = dict(schema_version=1, pairing_key=["pilot_id", "capture", "hydrophone", "snr_db", "frame"],
                    source_hashes=dict(sorted(SOURCE_HASHES.items())), retained_campaign_status=status,
                    comparison="Complete receivers on identical received samples; corrected samples may differ.",
                    partial_fft="Historical curves: same received samples on H1, different on H2 and H3.",
                    standard="BP8 and BP32 from the IRIS campaigns, including H2/H3.",
                    zero_error_display="0.5 / total_bits, open symbol; stored BER remains zero.")
    outputs = {"data/comparison_points.csv": csv_text(points),
               "data/sample_identity.csv": csv_text(identities),
               "data/summary.csv": csv_text(summary),
               "data/provenance.json": json.dumps(manifest, indent=2, sort_keys=True) + "\n",
               "paired_results.tex": table_tex(summary)}
    for name, text in outputs.items():
        path = HERE / name
        if args.check:
            assert path.read_text() == text, name
        else:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text)
    if not args.check:
        (HERE / "figures").mkdir(exist_ok=True)
        figures(points)
    print(f"Verified {len(points)} receiver/cell rows, 47 frames each; {len(SOURCE_HASHES)} authenticated sources.")
    for s in summary:
        print(json.dumps(s, sort_keys=True))


if __name__ == "__main__":
    main()
