"""Materialize only the registered dependency families used by the baselines.

Reuse existing offline assets only after exact manifest-hash verification.
The unrelated DARIA variant/S4 inventory is neither changed nor accepted.
"""
import argparse
import hashlib
import importlib.util
import json
from pathlib import Path
import shutil


FAMILIES = frozenset(("runtime", "rebecca", "decoder", "iris"))


def sha(path):
    result = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            result.update(block)
    return result.hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--asset-root", action="append", type=Path, required=True,
                        help="Existing receiver-compatibility-n1024 source-cache root")
    parser.add_argument("--report", type=Path, required=True)
    args = parser.parse_args()
    project = Path(__file__).resolve().parents[1] / "receiver-compatibility-n1024"
    spec = importlib.util.spec_from_file_location("registered_baseline_assets", project / "prepare_sources.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    selected, omitted = [], []
    for revision, item, target in module.records():
        relative = target.relative_to(project)
        if relative.parts[1] not in FAMILIES:
            omitted.append(str(relative))
            continue
        expected = item["sha256"]
        source = None
        for root in args.asset_root:
            candidate = root.resolve(strict=True) / relative
            if candidate.is_file() and not candidate.is_symlink() and sha(candidate) == expected:
                source = candidate
                break
        if source is None:
            raise ValueError("No exact registered offline asset: " + str(relative))
        if target.exists() and (target.is_symlink() or sha(target) != expected):
            raise ValueError("Existing target differs; preserve for review: " + str(target))
        selected.append((target, source, expected, revision, item["source"]))
    records = []
    for target, source, expected, revision, original in selected:
        target.parent.mkdir(parents=True, exist_ok=True)
        if not target.exists():
            with source.open("rb") as src, target.open("xb") as dst:
                shutil.copyfileobj(src, dst)
        if sha(target) != expected or sha(source) != expected:
            raise ValueError("Asset changed while copied: " + str(target))
        records.append(dict(path=str(target), sha256=expected, asset_source=str(source),
                            revision=revision, original_source=original))
    report = dict(status="passed_baseline_dependency_families_only", verified_assets=len(records),
                  bytes=sum(path.stat().st_size for path, *_ in selected),
                  families=sorted(FAMILIES), records=records,
                  omitted_daria_variant_assets=omitted,
                  unrelated_inventory_failure=dict(
                      source="sources/daria/s4_stack/src/current_routemap/joint_cbz_coordinate_admm.jl",
                      expected_sha256="e557bb426911fd4526ed9886beec815fef1c6674766c00c899c4963ea97d750b",
                      available_git_blob_sha256="23115d0aef0ddb73a231e8428906f14c754e5790d04d1c1efcbd884b16d5ab84",
                      action="preserved_not_loaded_not_repaired"),
                  generic_all_family_preparation_passed=False,
                  physical_inputs_generated=0, receiver_runs=0, network_used=False)
    args.report.parent.mkdir(parents=True, exist_ok=True)
    with args.report.open("x", encoding="utf-8", newline="\n") as stream:
        json.dump(report, stream, indent=2, sort_keys=True)
        stream.write("\n")
    print(json.dumps({key: value for key, value in report.items()
                      if key not in ("records", "omitted_daria_variant_assets")}, sort_keys=True))


if __name__ == "__main__":
    main()
