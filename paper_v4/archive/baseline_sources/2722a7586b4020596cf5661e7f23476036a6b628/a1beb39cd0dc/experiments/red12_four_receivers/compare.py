#!/usr/bin/env python3
"""Validate and compare complete N=1024 and N=2048 campaigns without pooling configurations."""

from __future__ import annotations

import argparse
import csv
import json
from pathlib import Path
import statistics

from validate import RECEIVERS, close, digest, require, rows, validate


def check_comparison(first: dict, second: dict) -> None:
    require(first["scope"] == second["scope"] == "full", "comparison requires two full campaigns")
    require([m["configuration"]["modem"]["nc"] for m in (first, second)] == [1024, 2048],
            "comparison requires N=1024 then N=2048")
    require(first["matrix"] == second["matrix"], "campaign coverage differs")
    first_modem, second_modem = (item["configuration"]["modem"] for item in (first, second))
    close(first_modem["ldpc_k"] / first_modem["ldpc_n"],
          second_modem["ldpc_k"] / second_modem["ldpc_n"], "comparison code rate")
    for section, excluded, label in (
        ("modem", {"nc", "ldpc_k", "ldpc_n"}, "shared modem"),
        ("campaign", {"payload_bits"}, "campaign"),
        ("receivers", set(), "receiver settings"),
    ):
        selected = [{k: v for k, v in m["configuration"].get(section, {}).items() if k not in excluded}
                    for m in (first, second)]
        require(selected[0] == selected[1], f"{label} settings differ")
    sources = [{entry["archive"]: entry["sha256"] for entry in m["source"]["files"]}
               for m in (first, second)]
    require(sources[0] == sources[1], "comparison source identities differ")
    inputs = [{entry["capture"]: entry["sha256"] for entry in m["inputs"]} for m in (first, second)]
    require(inputs[0] == inputs[1], "comparison input identities differ")
    environments = []
    for manifest in (first, second):
        environment = manifest.get("environment", {})
        environments.append(dict(julia=environment.get("julia"), machine=environment.get("machine"),
            threads=environment.get("threads"),
            files={entry["archive"]: entry["sha256"] for entry in environment.get("files", [])}))
    require(environments[0] == environments[1], "comparison runtime environment identities differ")


def pool_rows(records: list[dict]) -> dict:
    total = sum(int(row["payload_bits"]) for row in records)
    decoded = sum(int(row["decoded_bits"]) for row in records)
    errors = sum(int(row["bit_errors"] or 0) for row in records)
    successful = [row for row in records if row["frame_success"] == "true"]
    delivered = sum(int(row["payload_bits"]) for row in successful)
    duration = sum(float(row["transmit_seconds"]) for row in records)
    timing = [float(row["decode_seconds"]) for row in records]
    return dict(frames=len(records), decoded_frames=sum(row["status"] == "decoded" for row in records),
        decode_errors=sum(row["status"] == "decode_error" for row in records), total_bits=total,
        decoded_bits=decoded, bit_errors=errors, decoded_ber=errors / decoded if decoded else None,
        ber_lower=errors / total, ber_upper=(errors + total - decoded) / total,
        exact_frames=len(successful), psr=len(successful) / len(records), delivered_bits=delivered,
        transmit_seconds=duration, configured_rate_bps=total / duration,
        payload_goodput_bps=delivered / duration, decode_seconds_mean=statistics.mean(timing),
        decode_seconds_median=statistics.median(timing), decode_seconds_max=max(timing))


def render(datasets: dict[int, list[dict]], output: Path) -> None:
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    frames_per_condition = int(datasets[1024][0]["frames"])
    labels = dict(zip(RECEIVERS, ("Standard OFDM", "Partial FFT", "Receiver 3", "Receiver 4")))
    colors = ("#31688e", "#35b779", "#d95f02", "#984ea3")
    for field, ylabel, filename in (
        ("decoded_ber", "Decoded payload BER", "decoded_ber_comparison"),
        ("psr", "Exact payload success fraction", "payload_success_comparison"),
        ("payload_goodput_bps", "Delivered payload / transmit time (bit/s)", "payload_goodput_comparison"),
    ):
        fig, axes = plt.subplots(4, 3, figsize=(14, 13), sharex=True, constrained_layout=True)
        for capture in range(1, 5):
            for hydrophone in range(1, 4):
                ax = axes[capture - 1, hydrophone - 1]
                for nfft, style in ((1024, "-"), (2048, "--")):
                    for receiver, color in zip(RECEIVERS, colors):
                        selected = sorted((r for r in datasets[nfft] if int(r["capture"]) == capture
                            and int(r["hydrophone"]) == hydrophone and r["receiver"] == receiver),
                            key=lambda r: float(r["snr_db"]))
                        snrs = [float(r["snr_db"]) for r in selected]
                        values = [float(r[field]) if r[field] else float("nan") for r in selected]
                        ax.plot(snrs, values, linestyle=style, marker="o", markersize=2.5, color=color,
                                label=f"{labels[receiver]}, N={nfft}")
                        if field == "decoded_ber" and any(int(r["decode_errors"]) for r in selected):
                            ax.fill_between(snrs, [float(r["ber_lower"]) for r in selected],
                                [float(r["ber_upper"]) for r in selected], color=color, alpha=0.08)
                ax.set_title(f"Red {capture} / hydrophone {hydrophone}")
                ax.grid(alpha=0.25)
                ax.set_xticks(sorted({float(r["snr_db"]) for r in datasets[1024]}))
                ax.set_ylim(bottom=0)
                if field in ("psr", "decoded_ber"):
                    ax.set_ylim(0, 1)
                if capture == 4:
                    ax.set_xlabel("Received-waveform SNR (dB)")
                if hydrophone == 1:
                    ax.set_ylabel(ylabel)
        handles, names = axes[0, 0].get_legend_handles_labels()
        fig.legend(handles, names, loc="outside lower center", ncol=4, fontsize=8)
        fig.suptitle(f"{frames_per_condition} frames per SNR and path for each N; "
                     "complex AWGN; paired receivers within each N")
        for extension in ("pdf", "png"):
            fig.savefig(output / f"{filename}.{extension}", dpi=180)
        plt.close(fig)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--n1024", type=Path, required=True)
    parser.add_argument("--n2048", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    roots = {1024: args.n1024.resolve(), 2048: args.n2048.resolve()}
    manifests, snapshots = {}, {}
    for nfft, root in roots.items():
        snapshots[nfft] = {name: digest(root / name) for name in
            ("manifest.json", "completion.json", "frames.csv", "aggregate.csv", "config.toml")}
        validate(root)
        manifests[nfft] = json.loads((root / "manifest.json").read_text())
    check_comparison(manifests[1024], manifests[2048])
    output = args.output.resolve()
    repository = Path(__file__).resolve().parents[2]
    require(output != repository and repository not in output.parents, "comparison output must be external")
    require(not output.exists(), "comparison output already exists")
    output.mkdir(parents=True)
    pooled, datasets, identities = [], {}, {}
    for nfft, root in roots.items():
        manifest = manifests[nfft]
        config_hash, manifest_hash = manifest["configuration_sha256"], digest(root / "manifest.json")
        identities[nfft] = dict(path=str(root), configuration_sha256=config_hash,
            manifest_sha256=manifest_hash, completion_sha256=digest(root / "completion.json"),
            geometry=manifest["geometry"])
        records = rows(root / "frames.csv")
        datasets[nfft] = rows(root / "aggregate.csv")
        for snr in manifest["matrix"]["snr_db"]:
            for receiver in RECEIVERS:
                selected = [r for r in records if float(r["snr_db"]) == snr and r["receiver"] == receiver]
                pooled.append(dict(nfft=nfft, configuration_sha256=config_hash, manifest_sha256=manifest_hash,
                    snr_db=snr, receiver=receiver, **pool_rows(selected)))
    with (output / "pooled_summary.csv").open("w", newline="", encoding="utf-8") as stream:
        writer = csv.DictWriter(stream, fieldnames=list(pooled[0]))
        writer.writeheader()
        writer.writerows(pooled)
    render(datasets, output)
    (output / "README.md").write_text(
        "# Two FFT sizes\n\nEach source campaign is validated independently. The summary pools twelve "
        "paths within one FFT size, SNR and receiver using actual bit, frame and airtime denominators. "
        "The two FFT sizes retain separate configuration and manifest identities.\n\n"
        "Received samples are identical across receivers within each FFT size. Different FFT sizes have "
        "different packet durations and replay windows; they are not sample-identical paired trials. "
        "Decoded BER conditions on returned payloads; shaded bounds include decode erasures. Exact "
        "payload success and delivered goodput count erasures as failures. Channel windows may overlap, "
        "so the frames are not independent channel realizations.\n", encoding="utf-8")
    for nfft, root in roots.items():
        require(all(digest(root / name) == expected for name, expected in snapshots[nfft].items()),
                "campaign artifacts changed during comparison")
    evidence = dict(schema_version=1, configurations=identities, pooled_rows=len(pooled),
        comparison_source_sha256=digest(Path(__file__)),
        files={path.name: digest(path) for path in sorted(output.iterdir()) if path.is_file()})
    (output / "comparison.json").write_text(json.dumps(evidence, indent=2) + "\n")
    print(json.dumps(dict(output=str(output), pooled_rows=len(pooled), configurations=list(roots))))


if __name__ == "__main__":
    main()
