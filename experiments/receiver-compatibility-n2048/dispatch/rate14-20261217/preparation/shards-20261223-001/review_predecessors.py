"""Review only the two exact published H2 predecessor packets, without states.

The output is historical publication evidence, NOT a fresh state audit and
NOT a general adapter for another host's progress/status counters.
"""
import argparse
import csv
import io
import json
import math
from pathlib import Path
import tomllib

import shard_policy as P

HERE = Path(__file__).resolve().parent
CATALOG = HERE / "predecessor_packets.json"


def catalog():
    return json.loads(P.regular(CATALOG).read_text())


def review(packet_dir, rate_code, receiver):
    P.require(rate_code in ("R12", "R14") and receiver in ("daria", "iris"), "Unsupported predecessor")
    registered = catalog()
    packet = registered[rate_code]
    root = Path(packet_dir).resolve(strict=True)
    data = {}
    for name, expected in packet["files"].items():
        path = P.regular(root / name)
        P.require(P.sha(path) == expected, "Not the exact published H2 predecessor packet: " + name)
        data[name] = path.read_bytes()
        P.require(__import__("hashlib").sha256(data[name]).hexdigest() == expected, "Packet changed during read")
    parsed = {name: json.loads(value) for name, value in data.items() if name.endswith(".json")}
    progress, summary, registration, ready = [parsed[name + ".json"]
                                            for name in ("progress", "summary", "registration", "readiness")]
    expected_counts = {name: dict(attempted=9024, complete=9024, failed_or_incomplete=0) for name in ("daria", "iris")}
    P.require(progress["status"] == "complete" and progress["completed"] == expected_counts and
              summary["N"] == 2048 and summary["rate"] == packet["rate"] and summary["receivers"] == expected_counts,
              "Published predecessor completion population differs")
    inputs = registration["inputs"]
    P.require(inputs["N"] == 2048 and inputs["rate"] == packet["rate"] and inputs["hydrophone"] == 2 and
              inputs["cases"] == 9024 and inputs["population_complete"] is True and inputs["status"] == "passed",
              "Published predecessor input geometry differs")
    P.require(ready["status"] == "passed" and ready["run_sha256"] == registration["run_sha256"] and
              ready["planned_cases_per_receiver"] == 9024 and
              ready["geometry_receipt_sha256"] == packet["files"]["geometry-iris-equivalence.toml"],
              "Published predecessor source/preflight binding differs")
    if rate_code == "R12":
        P.require(ready["source_commit"] == registration["source_commit"], "Published R12 preflight source differs")
        run = tomllib.loads(data["run.toml"].decode())
        P.require(registration["run_sha256"] == packet["files"]["run.toml"] and run["N"] == 2048 and
                  run["rate"] == "1/2" and run["hydrophone"] == 2 and run["source_commit"] == registration["source_commit"],
                  "Published R12 run binding differs")
        P.require(parsed["status.json"]["results_csv_sha256"] == packet["files"]["results.csv"], "Published result checksum differs")
    else:
        migration = parsed["source-migration.json"]
        P.require(migration["source_commit"] == registration["source_commit"] and
                  migration["parent_run_sha256"] == registration["parent_run_sha256"] == ready["parent_run_sha256"] and
                  ready["source_commit"] == registration["source_migration"]["parent_source_commit"],
                  "Published R14 migration binding differs")
    wanted = {(name, pilot, capture, snr) for name in ("daria", "iris")
              for pilot in ("p025", "p05", "p15") for capture in range(1, 5) for snr in range(0, 31, 2)}
    seen = set()
    for row in csv.DictReader(io.StringIO(data["results.csv"].decode())):
        key = (row["receiver"], row["pilot"], int(row["capture"]), float(row["snr_db"]))
        P.require(key in wanted and key not in seen and int(row["completed_cases"]) == 47, "Published aggregate coverage differs")
        errors, bits = int(row["payload_errors"]), int(row["payload_bits"])
        P.require(0 <= errors <= bits and bits > 0 and math.isclose(float(row["ber"]), errors / bits, rel_tol=1e-12) and
                  math.isfinite(float(row["decode_seconds"])) and float(row["decode_seconds"]) >= 0, "Published aggregate score differs")
        seen.add(key)
    P.require(seen == wanted, "Both published 192-cell predecessor populations required")
    for name, expected in packet["files"].items():
        P.require(P.sha(root / name) == expected, "Packet changed during review")
    return dict(schema_version=1, scope="h2_published_predecessor_packet_review", status="passed_as_historical_publication",
                evidence_mode=registered["evidence_mode"], fresh_state_audit=False,
                packet_dir=str(root), packet_id=rate_code, packet_files_sha256=packet["files"],
                publication_commit=registered["publication_commit"], receiver=receiver,
                job_id=f'{"DARIA-S2LOG" if receiver == "daria" else "IRIS-BP"}-{rate_code}-N2048-H2-001',
                N=2048, rate=packet["rate"], hydrophone=2, completed_cases=9024, failed_or_incomplete=0,
                source_commit=registration["source_commit"], run_sha256=registration["run_sha256"])


def validate_record(record):
    P.require(record.get("scope") == "h2_published_predecessor_packet_review", "Unsupported review scope")
    P.require(record == review(record["packet_dir"], record["packet_id"], record["receiver"]), "Historical packet review record differs")
    return True


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--packet-dir", type=Path, required=True)
    parser.add_argument("--rate-code", choices=("R12", "R14"), required=True)
    parser.add_argument("--receiver", choices=("daria", "iris"), required=True)
    parser.add_argument("--report", type=Path, required=True)
    args = parser.parse_args()
    result = review(args.packet_dir, args.rate_code, args.receiver)
    with args.report.open("x", encoding="utf-8", newline="\n") as stream:
        json.dump(result, stream, indent=2, sort_keys=True)
        stream.write("\n")
    print(json.dumps(result, sort_keys=True))


if __name__ == "__main__":
    main()
