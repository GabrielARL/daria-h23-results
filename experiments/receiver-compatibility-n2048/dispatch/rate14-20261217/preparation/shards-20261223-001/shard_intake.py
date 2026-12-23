"""On-host full-metadata/assigned-object intake; no generation or receiver solve."""
import argparse
import importlib.util
import json
from pathlib import Path
import socket

import shard_policy as P

HERE = Path(__file__).resolve().parent
DISPATCH = HERE.parent.parent


def verifier():
    path = DISPATCH / "handoff/acer/verify_handoff.py"
    spec = importlib.util.spec_from_file_location("pinned_h1_intake_helpers", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def intake(root, shard, host, actual_host, *, object_scope="subset"):
    assignment = P.binding(DISPATCH, shard, host, actual_host)
    root = Path(root).resolve(strict=True)
    require = P.require
    require(object_scope in ("subset", "full"), "Unknown object scope")
    V = verifier()
    before = {}
    for name, expected in P.INPUT_PINS.items():
        suffix = ".toml" if name in ("completion", "reference") else ".json"
        path = P.regular(root / (name + suffix))
        require(P.sha(path) == expected, "Foreign canonical input pin: " + name)
        before[path] = expected
    done = V.load_toml(root / "completion.toml")
    ref = V.load_toml(root / "reference.toml")
    prov = V.load_json(root / "provenance.json")
    preparation = V.load_json(root / "preparation.json")
    V.check_metadata(done, prov, ref, P.INPUT_PINS["provenance"], P.INPUT_PINS["reference"])
    source_args = (root, done, prov, preparation, P.INPUT_PINS["preparation"],
                   P.INPUT_SOURCE, P.SOURCE_INVENTORY, P.EXPORTER)
    V.check_sources(*source_args)
    entries = list((root / "cases").iterdir())
    require(all(p.is_file() and not p.is_symlink() for p in entries) and
            {p.name for p in entries} == {case + ".toml" for case in done["cases"]},
            "Full 9024-case metadata population required")
    selected = set(assignment["assigned_case_indices"])
    required, all_objects, rows = set(), set(), []
    for index, expected in enumerate(V.population(), 1):
        case = expected[0]
        path = V.regular(root, "cases/" + case + ".toml")
        require(P.sha(path) == done["cases"][case], "Input receipt changed")
        row = V.load_toml(path)
        V.check_receipt(row, expected, index, ref["cases"][case], P.INPUT_PINS["provenance"])
        objects = {row["arrays"][name]["sha256"] for name in V.FIVE}
        all_objects.update(objects)
        if index in selected:
            required.update(objects)
            rows.append(row)
    require(len(rows) == 4512, "Incomplete assigned input population")
    V.check_object_inventory(root, all_objects if object_scope == "full" else required)
    checked, frame_noise, object_bytes = set(), {}, 0
    for row in rows:
        object_bytes += V.check_arrays(root, row, checked, frame_noise)
    V.check_sources(*source_args)
    for path, expected in before.items():
        require(P.sha(path) == expected, "Input pin changed during intake")
    for case, expected in done["cases"].items():
        require(P.sha(V.regular(root, "cases/" + case + ".toml")) == expected,
                "Input receipt changed during intake")
    V.check_object_inventory(root, all_objects if object_scope == "full" else required)
    return dict(assignment, status="passed", scope="shard_intake_not_launch",
                actual_hostname=actual_host.upper(), input_root=str(root), object_scope=object_scope,
                unique_selected_objects=len(checked), selected_object_bytes=object_bytes,
                N=2048, rate="1/4", canonical_input_pins=P.INPUT_PINS,
                input_source_commit=P.INPUT_SOURCE, graph_sha256=P.GRAPH,
                receiver_solves=0, reconstructed_inputs=False)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--inputs", type=Path, required=True)
    parser.add_argument("--shard", type=int, choices=(1, 2), required=True)
    parser.add_argument("--host", choices=tuple(P.OWNERS.values()), required=True)
    parser.add_argument("--object-scope", choices=("subset", "full"), required=True)
    parser.add_argument("--report", type=Path, required=True)
    args = parser.parse_args()
    result = intake(args.inputs, args.shard, args.host, socket.gethostname(), object_scope=args.object_scope)
    with args.report.open("x", encoding="utf-8", newline="\n") as stream:
        json.dump(result, stream, sort_keys=True, indent=2)
        stream.write("\n")
    print(json.dumps(result, sort_keys=True))


if __name__ == "__main__":
    main()
