"""Immutable deployment evidence and case provenance across EXP-04 continuations."""
import json
from pathlib import Path
import shutil

from benchmark import SOURCE_COMMIT, digest, write_json
from grid_common import case_name, read_case


def verify_source_bundle(bundle):
    manifest = json.loads((bundle / "deployment.json").read_text())
    if manifest["source_commit"] != SOURCE_COMMIT:
        raise ValueError("Continuation receiver source differs")
    for name, sha in manifest["files"].items():
        path = (bundle / "frozen" / name).resolve()
        if not path.is_relative_to((bundle / "frozen").resolve()) or digest(path) != sha:
            raise ValueError("Continuation deployed source changed: " + name)
    return manifest


def bundle_worker(bundle):
    manifest = verify_source_bundle(bundle)
    worker = manifest["files"]["grid_worker.jl"]
    overlay = manifest["files"].get("memory_overlay.jl", "")
    gate = json.loads((bundle / "gate.json").read_text())
    if (gate["status"] != "passed" or gate["worker_sha256"] != worker or gate["cases"] != 18 or
            gate.get("memory_overlay_sha256", "") != overlay):
        raise ValueError("Continuation worker validation gate differs")
    return worker, overlay


def merge_cases(destination, incoming):
    overlap = destination.keys() & incoming.keys()
    if overlap:
        raise ValueError("Duplicate cases across executions: " + str(next(iter(overlap))))
    destination.update(incoming)


def freeze_prior(prior, destination):
    """Copy source evidence and pin committed cases; leave all old case files untouched."""
    prior = prior.resolve()
    worker, overlay = bundle_worker(prior)
    destination.mkdir(parents=True, exist_ok=False)
    shutil.copytree(prior / "frozen", destination / "frozen")
    for name in ("deployment.json", "gate.json"):
        shutil.copyfile(prior / name, destination / name)
    inventory = {}
    for receipt in sorted((prior / "cases").glob("*/*/completion.*")):
        if receipt.name not in ("completion.toml", "completion.json"):
            continue
        directory = receipt.parent
        row = read_case(directory, worker, {worker: overlay})
        if row["origin"] != "new":
            raise ValueError("Prior execution contains a historical import")
        relative = str(directory.relative_to(prior / "cases"))
        expected = row["curve_id"] + "/" + case_name(row["frame"], row["snr_db"])
        if relative != expected or relative in inventory:
            raise ValueError("Duplicate or misplaced prior case")
        inventory[relative] = dict(receipt_name=receipt.name, receipt_sha256=digest(receipt),
                                   trace_sha256=row["trace_sha256"])
    write_json(destination / "case_inventory.json", inventory)
    write_json(destination / "run_record.json", dict(root=str(prior), cases=len(inventory),
        deployment_sha256=digest(prior / "deployment.json"), gate_sha256=digest(prior / "gate.json"),
        inventory_sha256=digest(destination / "case_inventory.json"),
        worker_sha256=worker, memory_overlay_sha256=overlay))
    # Recheck copied evidence to detect a concurrent modification during the freeze.
    bundle_worker(destination)


def prior_specs(root, config):
    for item in config.get("prior_runs", []):
        evidence = (root / "frozen" / item["evidence"]).resolve()
        if not evidence.is_relative_to((root / "frozen/prior_runs").resolve()):
            raise ValueError("Prior evidence path leaves deployment")
        record = json.loads((evidence / "run_record.json").read_text())
        if record["root"] != item["root"]:
            raise ValueError("Prior root differs from frozen record")
        yield Path(item["root"]), evidence, record


def load_prior_cases(root, config):
    found = {}
    for prior, evidence, record in prior_specs(root, config):
        worker, overlay = bundle_worker(evidence)
        if (worker, overlay) != (record["worker_sha256"], record["memory_overlay_sha256"]):
            raise ValueError("Prior worker registry differs")
        if (digest(prior / "deployment.json") != record["deployment_sha256"] or
                digest(prior / "gate.json") != record["gate_sha256"] or
                digest(evidence / "case_inventory.json") != record["inventory_sha256"]):
            raise ValueError("Prior provenance changed")
        verify_source_bundle(prior)
        inventory = json.loads((evidence / "case_inventory.json").read_text())
        actual = {str(p.parent.relative_to(prior / "cases")) for p in
                  (prior / "cases").glob("*/*/completion.*") if p.name in ("completion.toml", "completion.json")}
        if actual != inventory.keys() or record["cases"] != len(inventory):
            raise ValueError("Prior committed-case population changed")
        for relative, expected in inventory.items():
            directory = (prior / "cases" / relative).resolve()
            if not directory.is_relative_to((prior / "cases").resolve()):
                raise ValueError("Prior case path leaves its root")
            receipt = directory / expected["receipt_name"]
            if digest(receipt) != expected["receipt_sha256"]:
                raise ValueError("Prior receipt changed")
            row = read_case(directory, worker, {worker: overlay})
            if row["trace_sha256"] != expected["trace_sha256"]:
                raise ValueError("Prior trace inventory differs")
            key = (row["curve_id"], row["frame"], int(row["snr_db"]))
            if relative != key[0] + "/" + case_name(key[1], key[2]):
                raise ValueError("Prior case identity differs")
            merge_cases(found, {key: row})
    return found


def current_worker_overlays(root):
    manifest = verify_source_bundle(root)
    return {manifest["files"]["grid_worker.jl"]: manifest["files"].get("memory_overlay.jl", "")}


def case_sources(root, config):
    """Resolve a receipt to exactly one execution without rewriting its native provenance."""
    result = {}
    for prior, evidence, record in prior_specs(root, config):
        worker, overlay = bundle_worker(evidence)
        result.setdefault(worker, []).append((prior, overlay))
    for worker, overlay in current_worker_overlays(root).items():
        result.setdefault(worker, []).append((root, overlay))
    return result


def resolve_case(root, config, row, sources):
    relative = Path("cases") / row["curve_id"] / case_name(row["frame"], row["snr_db"])
    if row["origin"] == "import":
        directory = Path(config["imports"]) / relative
        return directory, read_case(directory)
    candidates = [(base / relative, overlay) for base, overlay in sources.get(row["worker_sha256"], [])
                  if (base / relative / "completion.toml").exists()]
    if len(candidates) != 1:
        raise ValueError("Case lacks a unique authenticated execution")
    directory, overlay = candidates[0]
    return directory, read_case(directory, row["worker_sha256"], {row["worker_sha256"]: overlay})


def publish_provenance(root, config, output):
    destination = output / "provenance"
    destination.mkdir(exist_ok=True)
    registry = {}
    bundles = [("prior-" + str(i + 1), evidence) for i, (_, evidence, _) in enumerate(prior_specs(root, config))]
    bundles.append(("current", root))
    for label, bundle in bundles:
        worker, overlay = bundle_worker(bundle)
        target = destination / label
        target.mkdir(exist_ok=True)
        shutil.copytree(bundle / "frozen", target / "frozen", dirs_exist_ok=True)
        for name in ("deployment.json", "gate.json", "case_inventory.json", "run_record.json"):
            if (bundle / name).exists():
                shutil.copyfile(bundle / name, target / name)
        entry = dict(bundle="provenance/" + label, memory_overlay_sha256=overlay,
                     deployment_sha256=digest(bundle / "deployment.json"), gate_sha256=digest(bundle / "gate.json"))
        if worker in registry and registry[worker]["memory_overlay_sha256"] != overlay:
            raise ValueError("Ambiguous worker overlay provenance")
        registry[worker] = entry
    write_json(output / "worker_provenance.json", registry)


def published_workers(root):
    path = root / "worker_provenance.json"
    if not path.exists():
        manifest = json.loads((root / "deployment.json").read_text())
        return {manifest["files"]["grid_worker.jl"]: manifest["files"].get("memory_overlay.jl", "")}
    registry = json.loads(path.read_text())
    result = {}
    for expected_worker, entry in registry.items():
        bundle = (root / entry["bundle"]).resolve()
        if not bundle.is_relative_to(root.resolve()):
            raise ValueError("Published provenance leaves its root")
        worker, overlay = bundle_worker(bundle)
        if (worker, overlay) != (expected_worker, entry["memory_overlay_sha256"]):
            raise ValueError("Published worker registry differs")
        if (digest(bundle / "deployment.json") != entry["deployment_sha256"] or
                digest(bundle / "gate.json") != entry["gate_sha256"]):
            raise ValueError("Published provenance pin differs")
        result[worker] = overlay
    return result


def published_prior_pins(root):
    pins = {}
    for bundle in sorted((root / "provenance").glob("prior-*")):
        inventory_path = bundle / "case_inventory.json"
        record = json.loads((bundle / "run_record.json").read_text())
        if digest(inventory_path) != record["inventory_sha256"]:
            raise ValueError("Published prior inventory differs")
        inventory = json.loads(inventory_path.read_text())
        if len(inventory) != record["cases"]:
            raise ValueError("Published prior inventory population differs")
        for relative, entry in inventory.items():
            if relative in pins:
                raise ValueError("Published prior executions overlap")
            pins[relative] = entry
    return pins
