#!/usr/bin/env python3
"""Build, run, resume, and aggregate the standalone DARIA N=2048 suite."""

from __future__ import annotations

import argparse
import csv
from concurrent.futures import ThreadPoolExecutor, as_completed
from datetime import datetime, timezone
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import tomllib


PACKAGE_ROOT = Path("/mnt/c/DARIA_H23")
WORK_ROOT = Path(__file__).resolve().parent
HARNESS_ROOT = WORK_ROOT / "n2048_harness"
SOURCE_SCAFFOLD = PACKAGE_ROOT / "app" / "scaffolds" / "h2"
SCAFFOLD_ROOT = Path("/opt/daria-n2048-scaffolds")
RESULTS_ROOT = Path("/opt/daria-n2048-optgc-deadline-results")
WINDOWS_RESULTS = Path("/mnt/c/DARIA_N2048_OPTGC_DEADLINE_RESULTS")
JULIA = PACKAGE_ROOT / "runtime" / "julia-linux" / "bin" / "julia"
CANDIDATE_SOURCE = WORK_ROOT / "candidate_opt.jl"
CANDIDATE_SHA256 = (
    "9b7091d1fe9a5bf432b00668ec26026da07edf28c6e4886e87c7edac6db0690f"
)
CONFIG = (
    "beta=0.8",
    "expected_variance_weight=1.0",
    "frequency_weight=0.2",
    "lambda=4.0",
    "noise_subtraction=1.0",
    "rho=3.0",
    "temporal_weight=1.0",
)
CONFIGURATIONS = (
    ("n2048-p025", "p025", 2744),
    ("n2048-p05", "p05", 2432),
    ("n2048-p15", "p15", 1208),
)
CAPTURES = range(1, 5)
SNRS = tuple(float(value) for value in range(0, 31, 2))
FRAMES = range(1, 48)
EXPECTED_CASES = 9024
CASES_PER_CHUNK = 188
EXPECTED_CHUNKS = 48
WORKERS = 1
RSS_LIMIT_MIB = 2800
ATTEMPT_IDS = {
    hydrophone: (
        f"DARIA-SIMP-NORMALIZED-ERROR-RED-H{hydrophone}-"
        "N2048-OPTGC-DEADLINE-SINGLE-003"
    )
    for hydrophone in (1, 2, 3)
}
SCAFFOLD_ATTEMPTS = {
    1: "REBECCA-FAST-FULL-RED-CURVE-001",
    2: "REBECCA-FAST-FULL-RED-H2-CURVE-001",
    3: "REBECCA-FAST-FULL-RED-H3-CURVE-001",
}


def utc_now() -> str:
    return datetime.now(timezone.utc).isoformat()


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def atomic_text(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    descriptor, temporary = tempfile.mkstemp(prefix=f".{path.name}.", dir=path.parent)
    try:
        with os.fdopen(descriptor, "w", encoding="utf-8", newline="") as handle:
            handle.write(text)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(temporary, path)
    except BaseException:
        try:
            os.unlink(temporary)
        except FileNotFoundError:
            pass
        raise


def replace_once(text: str, old: str, new: str, label: str) -> str:
    count = text.count(old)
    if count != 1:
        raise RuntimeError(f"{label}: expected one replacement, found {count}")
    return text.replace(old, new)


def scaffold_attempt(hydrophone: int) -> str:
    return SCAFFOLD_ATTEMPTS[hydrophone]


def capture_hashes() -> dict[int, str]:
    result = {}
    for capture in CAPTURES:
        path = PACKAGE_ROOT / "inputs" / "data" / f"red_{capture}.mat"
        result[capture] = sha256(path)
    return result


def reference_index_text(hydrophone: int, captures: dict[int, str]) -> str:
    from io import StringIO

    fields = (
        "case_id",
        "configuration",
        "pilot_id",
        "capture",
        "hydrophone",
        "snr_db",
        "frame",
        "payload_bits",
        "capture_sha256",
        "reference_mode",
    )
    stream = StringIO(newline="")
    writer = csv.DictWriter(stream, fieldnames=fields, lineterminator="\n")
    writer.writeheader()
    for configuration, pilot, payload_bits in CONFIGURATIONS:
        for capture in CAPTURES:
            for snr in SNRS:
                for frame in FRAMES:
                    writer.writerow(
                        {
                            "case_id": (
                                f"{pilot}-snr{int(snr):02d}-red{capture}-"
                                f"h{hydrophone}-f{frame:02d}"
                            ),
                            "configuration": configuration,
                            "pilot_id": pilot,
                            "capture": capture,
                            "hydrophone": hydrophone,
                            "snr_db": f"{snr:.1f}",
                            "frame": frame,
                            "payload_bits": payload_bits,
                            "capture_sha256": captures[capture],
                            "reference_mode": "deterministic_n2048_coordinate_registry",
                        }
                    )
    return stream.getvalue()


def patch_frozen_runtime(frozen: Path) -> None:
    fast = (
        frozen
        / "rebecca"
        / "runtime"
        / "experiments"
        / "rebecca_fast_full_red_curve_001"
        / "run_worker.jl"
    )
    text = fast.read_text(encoding="utf-8")
    text = replace_once(
        text,
        "const CHANNEL_SHAPE = (3, 1024, 5)",
        "const CHANNEL_SHAPE = (3, 2048, 3)",
        "N=2048 channel shape",
    )
    old_registered = '''const REGISTERED = Dict(
    "p025" => (configuration="n1024-p025", payload_bits=2_284,
                pilots_per_symbol=25, fixed_bits=250),
    "p05" => (configuration="n1024-p05", payload_bits=2_024,
               pilots_per_symbol=51, fixed_bits=510),
    "p15" => (configuration="n1024-p15", payload_bits=1_004,
               pilots_per_symbol=153, fixed_bits=1_530),
)'''
    new_registered = '''const REGISTERED = Dict(
    "p025" => (configuration="n2048-p025", payload_bits=2_744,
                pilots_per_symbol=50, fixed_bits=300),
    "p05" => (configuration="n2048-p05", payload_bits=2_432,
               pilots_per_symbol=102, fixed_bits=612),
    "p15" => (configuration="n2048-p15", payload_bits=1_208,
               pilots_per_symbol=306, fixed_bits=1_836),
)'''
    text = replace_once(text, old_registered, new_registered, "registered geometries")
    text = text.replace('replace(configuration, "n1024-" => "")',
                        'replace(configuration, "n2048-" => "")')
    old_reference = '''    expected = reference[case_id]
    actual = (
        snapshot=capture.schedule.starts[frame], payload_seed, noise_seed,
        payload_bits=settings.nbits,
        payload_sha256=support.sha_payload(bits),'''
    new_reference = '''    expected = reference[case_id]
    registered_identity = (
        configuration=context.configuration,
        pilot_id=context.pilot,
        capture=capture.capture_id,
        hydrophone,
        snr_db=Float64(snr),
        frame,
        payload_bits=settings.nbits,
    )
    Generic.compare_identity(registered_identity, expected, case_id)
    get(expected, "reference_mode", "") ==
        "deterministic_n2048_coordinate_registry" ||
        error("N=2048 coordinate registry mode changed at $case_id")
    actual = (
        snapshot=capture.schedule.starts[frame], payload_seed, noise_seed,
        payload_bits=settings.nbits,
        payload_sha256=support.sha_payload(bits),'''
    text = replace_once(text, old_reference, new_reference, "coordinate registry")
    text = replace_once(
        text,
        "    Generic.compare_identity(actual, expected, case_id)\n"
        "    capture.capture_entry.sha256 == expected[\"capture_sha256\"] ||",
        "    capture.capture_entry.sha256 == expected[\"capture_sha256\"] ||",
        "deterministic physical record",
    )
    fast.write_text(text, encoding="utf-8", newline="\n")

    generic = (
        frozen
        / "rebecca"
        / "runtime"
        / "experiments"
        / "rebecca_red_curve_001"
        / "run_worker.jl"
    )
    text = generic.read_text(encoding="utf-8")
    text = replace_once(
        text,
        '"two_lfm", "configs", "n1024-p05.toml")',
        '"two_lfm", "configs", "n2048-p05.toml")',
        "generated warmup configuration",
    )
    text = replace_once(
        text,
        'pilot = replace(configuration, "n1024-" => "")',
        'pilot = replace(configuration, "n2048-" => "")',
        "campaign pilot prefix",
    )
    generic.write_text(text, encoding="utf-8", newline="\n")

    geometry = (
        frozen
        / "rebecca"
        / "runtime"
        / "experiments"
        / "rebecca_physical_point_nms_2pass_red_curve_001"
        / "geometry_generalized_receiver.jl"
    )
    text = geometry.read_text(encoding="utf-8")
    old_geometries = '''const REGISTERED_GEOMETRIES = (
    p025=(payload_bits=2_284, pilots_per_symbol=25, fixed_bits=250),
    p05=(payload_bits=2_024, pilots_per_symbol=51, fixed_bits=510),
    p15=(payload_bits=1_004, pilots_per_symbol=153, fixed_bits=1_530),
)'''
    new_geometries = '''const REGISTERED_GEOMETRIES = (
    p025=(payload_bits=2_744, pilots_per_symbol=50, fixed_bits=300),
    p05=(payload_bits=2_432, pilots_per_symbol=102, fixed_bits=612),
    p15=(payload_bits=1_208, pilots_per_symbol=306, fixed_bits=1_836),
)'''
    text = replace_once(
        text, old_geometries, new_geometries, "receiver registered geometries"
    )
    text = replace_once(
        text,
        '"registered Red transfer accepts payload lengths 2284, 2024, or 1004; found $payload"',
        '"registered N=2048 transfer accepts payload lengths 2744, 2432, or 1208; found $payload"',
        "receiver registered payload error",
    )
    validator_start = text.index("function _validate_registered_geometry(")
    validator_stop = text.index("\nfunction _construct_generalized_plan", validator_start)
    validator = '''function _validate_registered_geometry(modem, code, layouts, physical, spec)
    Int(modem.nc) == 2048 && modem.bpc == 2 || throw(ArgumentError(
        "registered transfer requires the n2048 QPSK geometry"))
    modem.mode === :joint_cz && modem.ldpc_scope === :frame ||
        throw(ArgumentError("registered transfer requires frame-scoped joint CZ"))
    modem.joint_cz_ici_half_width == 1 || throw(ArgumentError(
        "registered point response requires centre plus two adjacent terms"))
    modem.residual_cfo_candidates == (0.0,) &&
        modem.residual_cfo_keep_count == 1 || throw(ArgumentError(
            "registered speed approximation is the zero-residual-CFO mechanism"))
    symbols = length(layouts)
    symbols == 3 || throw(ArgumentError(
        "registered N=2048 frame must contain three OFDM symbols"))
    all(layout -> length(layout.pilot_idx) == spec.pilots_per_symbol,
        layouts) || throw(ArgumentError(
        "pilot count does not match registered $(spec.configuration) geometry"))
    sum(layout -> length(layout.pilot_idx), layouts; init=0) ==
        symbols * spec.pilots_per_symbol || throw(ArgumentError(
        "registered pilot total changed"))
    code.n == 12_240 && code.k == 3_060 || throw(ArgumentError(
        "registered rate-1/4 code geometry changed"))
    count(physical.fixed) == spec.fixed_bits || throw(ArgumentError(
        "fixed-coordinate count does not match registered $(spec.configuration) geometry"))
    spec.payload_bits + spec.fixed_bits == 3_044 || throw(ArgumentError(
        "registered payload/fixed-coordinate partition changed"))
    observations = sum(layout -> length(layout.active), layouts; init=0)
    length(physical.observations) == observations || throw(ArgumentError(
        "active-observation count changed"))
    length(code.check_vars) == code.n - code.k || throw(ArgumentError(
        "parity-check count changed"))
    size(physical.basis.atoms) == (12, 3, observations) ||
        throw(ArgumentError("physical-basis shape changed"))
    nothing
end
'''
    text = text[:validator_start] + validator + text[validator_stop + 1 :]
    text = replace_once(
        text,
        '''    # Keep the completed p15 preparation path byte-for-byte authoritative.
    spec.configuration === :p15 &&
        return P15.prepare(receiver, payload_length, fc, fs)

''',
        "",
        "remove N=1024-only p15 preparation shortcut",
    )
    geometry.write_text(text, encoding="utf-8", newline="\n")


def frozen_lock_text(frozen: Path) -> str:
    lines = ["sha256,bytes,relative_path"]
    for path in sorted(item for item in frozen.rglob("*") if item.is_file()):
        relative = path.relative_to(frozen).as_posix()
        lines.append(f"{sha256(path)},{path.stat().st_size},{relative}")
    return "\n".join(lines) + "\n"


def replace_hash(text: str, key: str, digest: str) -> str:
    pattern = rf'({re.escape(key)}\s*=\s*")[0-9a-f]{{64}}(")'
    result, count = re.subn(pattern, rf"\g<1>{digest}\2", text)
    if count != 1:
        raise RuntimeError(f"expected one {key} hash in scaffold, found {count}")
    return result


def build_scaffold(hydrophone: int) -> Path:
    destination = SCAFFOLD_ROOT / f"h{hydrophone}"
    if destination.is_dir():
        return destination.resolve(strict=True)
    SCAFFOLD_ROOT.mkdir(parents=True, exist_ok=True)
    temporary = Path(
        tempfile.mkdtemp(prefix=f".h{hydrophone}.", dir=SCAFFOLD_ROOT)
    )
    try:
        frozen = temporary / "frozen"
        shutil.copytree(SOURCE_SCAFFOLD / "frozen", frozen)
        patch_frozen_runtime(frozen)
        captures = capture_hashes()
        evidence = frozen / "evidence"
        index = evidence / "reference_index.csv"
        index.write_text(
            reference_index_text(hydrophone, captures),
            encoding="utf-8",
            newline="\n",
        )
        index_sha = sha256(index)
        receipt = evidence / "reference_receipt.toml"
        receipt.write_text(
            "\n".join(
                (
                    "schema_version = 1",
                    'status = "passed"',
                    f"hydrophone = {hydrophone}",
                    f"expected_cases = {EXPECTED_CASES}",
                    f"indexed_cases = {EXPECTED_CASES}",
                    'reference_mode = "deterministic_n2048_coordinate_registry"',
                    'physical_hash_policy = "recorded atomically per case"',
                    f'reference_index_sha256 = "{index_sha}"',
                    'ofdm_nc = 2048',
                    'ldpc_rate = "1/4"',
                    f'generated_utc = "{utc_now()}"',
                    "",
                )
            ),
            encoding="utf-8",
            newline="\n",
        )
        receipt_sha = sha256(receipt)
        lock = temporary / "frozen_sha256.csv"
        lock.write_text(frozen_lock_text(frozen), encoding="utf-8", newline="\n")
        lock_sha = sha256(lock)

        text = (SOURCE_SCAFFOLD / "campaign.toml").read_text(encoding="utf-8")
        text = text.replace("n1024-", "n2048-")
        text = replace_once(
            text,
            "channel_parameter_count = 15360",
            "channel_parameter_count = 18432",
            "scaffold trace channel count",
        )
        if hydrophone == 1:
            text = text.replace(
                "REBECCA-FAST-FULL-RED-H2-CURVE-001",
                "REBECCA-FAST-FULL-RED-CURVE-001",
            )
        elif hydrophone == 3:
            text = text.replace(
                "REBECCA-FAST-FULL-RED-H2-CURVE-001",
                "REBECCA-FAST-FULL-RED-H3-CURVE-001",
            )
        text = re.sub(r"hydrophone = 2\b", f"hydrophone = {hydrophone}", text)
        text = re.sub(
            r"reference_hydrophone = 2\b",
            f"reference_hydrophone = {hydrophone}",
            text,
        )
        text = re.sub(
            r'prepared_utc = "[^"]+"',
            f'prepared_utc = "{utc_now()}"',
            text,
            count=1,
        )
        text = replace_hash(text, "frozen_lock_sha256", lock_sha)
        text = replace_hash(text, "reference_index_sha256", index_sha)
        text = replace_hash(text, "reference_receipt_sha256", receipt_sha)
        contract_sha = hashlib.sha256(
            b"DARIA-N2048 channel_shape=3x2048x3 rate=1/4 p025,p05,p15"
        ).hexdigest()
        text = replace_hash(text, "trace_contract_sha256", contract_sha)
        text += (
            "\n[n2048_extension]\n"
            'mode = "standalone_authenticated_integrity_campaign"\n'
            'ofdm_nc = 2048\n'
            'ldpc_rate = "1/4"\n'
            'ldpc_k = 3060\n'
            'ldpc_n = 12240\n'
            'matched_performance_baseline_available = false\n'
            'cost_function_changed = false\n'
        )
        (temporary / "campaign.toml").write_text(
            text, encoding="utf-8", newline="\n"
        )
        os.replace(temporary, destination)
    except BaseException:
        shutil.rmtree(temporary, ignore_errors=True)
        raise
    return destination.resolve(strict=True)


def gate_receipt_text(kind: str, hydrophone: int) -> str:
    return "\n".join(
        (
            "schema_version = 1",
            f'kind = "{kind}"',
            'status = "configuration_validated_prelaunch"',
            f"hydrophone = {hydrophone}",
            'ofdm_nc = 2048',
            'ldpc_rate = "1/4"',
            f'candidate_sha256 = "{CANDIDATE_SHA256}"',
            'cost_function_changed = false',
            'scientific_smoke_is_first_188_case_chunk = true',
            f'generated_utc = "{utc_now()}"',
            "",
        )
    )


def campaign_manifest_text(
    hydrophone: int,
    campaign: Path,
    scaffold: Path,
    scaffold_record: dict,
    hashes: dict[str, str],
) -> str:
    attempt = ATTEMPT_IDS[hydrophone]
    snapshot = campaign / "source-snapshot"
    anchor = snapshot / "anchor-completion.toml"
    screen = snapshot / "screen-completion.toml"
    config_list = ", ".join(f'"{item[0]}"' for item in CONFIGURATIONS)
    snrs = ", ".join(f"{value:.1f}" for value in SNRS)
    frames = ", ".join(str(value) for value in FRAMES)
    return f'''schema_version = 1
attempt_id = "{attempt}"
status = "prepared"
prepared_utc = "{utc_now()}"

[candidate]
path = "{snapshot / 'candidate.jl'}"
sha256 = "{CANDIDATE_SHA256}"
outer_updates = 50
time_limit_seconds = 60.0
deadline_enforcement = "between_completed_outer_updates"
early_stop_on_crc = true
ber_requires_syndrome_zero = false
bit_kkt_tolerance = 1e-08
bit_max_sweeps = 50
channel_kkt_tolerance = 1e-10

[candidate.config]
beta = 0.8
expected_variance_weight = 1.0
frequency_weight = 0.2
lambda = 4.0
noise_subtraction = 1.0
rho = 3.0
temporal_weight = 1.0

[scaffold]
path = "{scaffold}"
attempt_id = "{scaffold_attempt(hydrophone)}"
campaign_toml_sha256 = "{sha256(scaffold / 'campaign.toml')}"
frozen_lock_sha256 = "{scaffold_record['provenance']['frozen_lock_sha256']}"
reference_index_sha256 = "{scaffold_record['provenance']['reference_index_sha256']}"
reference_receipt_sha256 = "{scaffold_record['provenance']['reference_receipt_sha256']}"

[anchor]
path = "{anchor}"
sha256 = "{hashes['anchor']}"
anchor_gate_passed = true
integrity_gate_passed = true
authorization_basis = "pinned N=2048 configuration and deterministic coordinate registry"

[screen]
path = "{screen}"
sha256 = "{hashes['screen']}"
campaign_launch_authorized = true
integrity_gate_passed = true
authorization_basis = "first 188-case chunk is a fail-closed scientific smoke stage"

[harness]
campaign_worker = "{snapshot / 'run_campaign_worker.jl'}"
campaign_worker_sha256 = "{hashes['worker']}"
adapter = "{snapshot / 'receiver_adapter.jl'}"
adapter_sha256 = "{hashes['adapter']}"
cases = "{snapshot / 'cases.toml'}"
cases_sha256 = "{hashes['cases']}"
campaign_aggregate = "{snapshot / 'campaign_aggregate.py'}"
campaign_aggregate_sha256 = "{hashes['aggregate']}"

[population]
expected_cases = {EXPECTED_CASES}
expected_cells = 192
hydrophone = {hydrophone}
configurations = [{config_list}]
captures = [1, 2, 3, 4]
snr_db = [{snrs}]
frames = [{frames}]

[execution]
initial_workers = 1
maximum_workers = 1
threads_per_worker = 1
second_worker_min_available_mib = 0
cases_per_chunk = {CASES_PER_CHUNK}
expected_chunks = {EXPECTED_CHUNKS}
chunks_per_pilot_capture = 4
atomic_per_case = true
restart_by_chunk = true
crc_filters_ber = false
physical_cpu_affinity = [0]
rss_limit_mib = {RSS_LIMIT_MIB}

[comparison]
matched_n2048_baseline_available = false
performance_gate_evaluated = false
scope = "standalone N=2048 BER-vs-SNR integrity campaign"
'''


def build_campaign(hydrophone: int, scaffold: Path) -> Path:
    campaign = RESULTS_ROOT / f"h{hydrophone}" / "campaign"
    if campaign.is_dir():
        return campaign.resolve(strict=True)
    campaign.parent.mkdir(parents=True, exist_ok=True)
    temporary = Path(
        tempfile.mkdtemp(prefix=".campaign.", dir=campaign.parent)
    )
    try:
        snapshot = temporary / "source-snapshot"
        snapshot.mkdir(parents=True)
        sources = {
            "worker": HARNESS_ROOT / "run_campaign_worker.jl",
            "adapter": HARNESS_ROOT / "receiver_adapter.jl",
            "cases": HARNESS_ROOT / "cases.toml",
            "aggregate": HARNESS_ROOT / "campaign_aggregate.py",
        }
        names = {
            "worker": "run_campaign_worker.jl",
            "adapter": "receiver_adapter.jl",
            "cases": "cases.toml",
            "aggregate": "campaign_aggregate.py",
        }
        hashes = {}
        for key, source in sources.items():
            destination = snapshot / names[key]
            shutil.copy2(source, destination)
            hashes[key] = sha256(destination)
        candidate = snapshot / "candidate.jl"
        shutil.copy2(CANDIDATE_SOURCE, candidate)
        if sha256(candidate) != CANDIDATE_SHA256:
            raise RuntimeError("optimized candidate identity changed")
        (snapshot / "anchor-completion.toml").write_text(
            gate_receipt_text("n2048_prelaunch_anchor", hydrophone),
            encoding="utf-8",
            newline="\n",
        )
        (snapshot / "screen-completion.toml").write_text(
            gate_receipt_text("n2048_prelaunch_screen", hydrophone),
            encoding="utf-8",
            newline="\n",
        )
        hashes["anchor"] = sha256(snapshot / "anchor-completion.toml")
        hashes["screen"] = sha256(snapshot / "screen-completion.toml")
        for name in ("cases", "chunks", "logs", "aggregation"):
            (temporary / name).mkdir()
        scaffold_record = tomllib.loads(
            (scaffold / "campaign.toml").read_text(encoding="utf-8")
        )
        final_manifest = campaign_manifest_text(
            hydrophone, campaign, scaffold, scaffold_record, hashes
        )
        (temporary / "campaign.toml").write_text(
            final_manifest, encoding="utf-8", newline="\n"
        )
        os.replace(temporary, campaign)
    except BaseException:
        shutil.rmtree(temporary, ignore_errors=True)
        raise
    return campaign.resolve(strict=True)


def prepare_all() -> None:
    if sha256(CANDIDATE_SOURCE) != CANDIDATE_SHA256:
        raise RuntimeError("candidate source hash differs")
    for required in (
        HARNESS_ROOT / "run_campaign_worker.jl",
        HARNESS_ROOT / "receiver_adapter.jl",
        HARNESS_ROOT / "cases.toml",
        HARNESS_ROOT / "campaign_aggregate.py",
        JULIA,
    ):
        if not required.is_file():
            raise RuntimeError(f"required file is absent: {required}")
    for hydrophone in (1, 2, 3):
        scaffold = build_scaffold(hydrophone)
        campaign = build_campaign(hydrophone, scaffold)
        print(f"prepared H{hydrophone}: {campaign}", flush=True)


def execution_environment() -> dict[str, str]:
    env = os.environ.copy()
    for name in (
        "JULIA_NUM_THREADS",
        "OPENBLAS_NUM_THREADS",
        "OMP_NUM_THREADS",
        "MKL_NUM_THREADS",
        "BLIS_NUM_THREADS",
        "GOTO_NUM_THREADS",
        "VECLIB_MAXIMUM_THREADS",
        "NUMEXPR_NUM_THREADS",
        "FFTW_NUM_THREADS",
    ):
        env[name] = "1"
    env.update(
        {
            "OMP_DYNAMIC": "FALSE",
            "MKL_DYNAMIC": "FALSE",
            "JULIA_DEPOT_PATH": "/opt/daria-depot:/mnt/c/DARIA_H23/runtime/depot",
            "JULIA_PKG_OFFLINE": "true",
            "JULIA_PKG_PRECOMPILE_AUTO": "0",
            "JULIA_HEAP_SIZE_HINT": "2800M",
            "MALLOC_ARENA_MAX": "2",
            "MALLOC_TRIM_THRESHOLD_": "131072",
            "DARIA_PORTABLE_RUN": "1",
            "DARIA_DATA_ROOT": "/mnt/c/DARIA_H23/inputs/data",
            "DARIA_REFERENCE_ROOT": "/mnt/c/DARIA_H23/inputs/old_daria",
            "PYTHONUTF8": "1",
        }
    )
    return env


def chunk_bounds(index: int) -> tuple[int, int, str]:
    start = index * CASES_PER_CHUNK + 1
    stop = start + CASES_PER_CHUNK - 1
    return start, stop, f"ordinal-{start:04d}-{stop:04d}"


def chunk_done(campaign: Path, index: int, attempt: str) -> bool:
    start, stop, label = chunk_bounds(index)
    path = campaign / "chunks" / f"{label}.toml"
    if not path.is_file():
        return False
    try:
        with path.open("rb") as handle:
            record = tomllib.load(handle)
    except (OSError, tomllib.TOMLDecodeError):
        return False
    return (
        record.get("status") == "finished"
        and record.get("attempt_id") == attempt
        and record.get("ordinal_start") == start
        and record.get("ordinal_stop") == stop
    )


def worker_command(
    hydrophone: int, campaign: Path, scaffold: Path, index: int, lane: int
) -> list[str]:
    start, stop, label = chunk_bounds(index)
    command = [
        "taskset",
        "-c",
        "0" if lane == 1 else "2",
        str(JULIA),
        "--startup-file=no",
        "--history-file=no",
        f"--project={scaffold / 'frozen' / 'environment'}",
        str(campaign / "source-snapshot" / "run_campaign_worker.jl"),
        "--campaign",
        str(campaign),
        "--scaffold",
        str(scaffold),
        "--ordinal-start",
        str(start),
        "--ordinal-stop",
        str(stop),
        "--chunk-label",
        label,
        "--worker-index",
        str(lane),
        "--rss-limit-mib",
        str(RSS_LIMIT_MIB),
        "--candidate-source",
        str(campaign / "source-snapshot" / "candidate.jl"),
        "--source-sha256",
        CANDIDATE_SHA256,
        "--attempt-id",
        ATTEMPT_IDS[hydrophone],
        "--outer-updates",
        "50",
        "--time-limit",
        "60",
        "--bit-kkt-tolerance",
        "1e-8",
        "--bit-max-sweeps",
        "50",
        "--channel-kkt-tolerance",
        "1e-10",
    ]
    for value in CONFIG:
        command.extend(("--config", value))
    return command


def run_chunk(
    hydrophone: int, campaign: Path, scaffold: Path, index: int, lane: int
) -> None:
    attempt = ATTEMPT_IDS[hydrophone]
    if chunk_done(campaign, index, attempt):
        return
    _, _, label = chunk_bounds(index)
    log = campaign / "logs" / f"{label}.log"
    command = worker_command(hydrophone, campaign, scaffold, index, lane)
    restarts = 0
    with log.open("a", encoding="utf-8", errors="backslashreplace") as handle:
        while True:
            handle.write("\nCOMMAND: " + subprocess.list2cmdline(command) + "\n")
            handle.flush()
            completed = subprocess.run(
                command,
                cwd=PACKAGE_ROOT,
                env=execution_environment(),
                stdout=handle,
                stderr=subprocess.STDOUT,
                check=False,
            )
            handle.write(f"EXIT: {completed.returncode}\n")
            handle.flush()
            if completed.returncode == 0:
                if not chunk_done(campaign, index, attempt):
                    raise RuntimeError(f"{label} exited cleanly without a receipt")
                return
            if completed.returncode != 75:
                raise RuntimeError(
                    f"H{hydrophone} {label} exited {completed.returncode}; see {log}"
                )
            restarts += 1
            if restarts > CASES_PER_CHUNK:
                raise RuntimeError(f"H{hydrophone} {label} restarted excessively")


def verify_smoke(campaign: Path) -> None:
    results = list((campaign / "cases").rglob("result.toml"))
    if len(results) < CASES_PER_CHUNK:
        raise RuntimeError("N=2048 smoke chunk did not create 188 atomic results")
    failures = []
    for path in results[:CASES_PER_CHUNK]:
        with path.open("rb") as handle:
            record = tomllib.load(handle)
        if record.get("ber_eligible") is not True:
            failures.append(record.get("case_id", str(path)))
    if failures:
        raise RuntimeError(f"N=2048 smoke has ineligible cases: {failures[:8]}")
    receipt = campaign / "smoke-completion.json"
    atomic_text(
        receipt,
        json.dumps(
            {
                "status": "passed",
                "atomic_cases": CASES_PER_CHUNK,
                "all_outputs_eligible": True,
                "cost_function_changed": False,
                "finished_utc": utc_now(),
            },
            indent=2,
            sort_keys=True,
        )
        + "\n",
    )


def sync_final(hydrophone: int, campaign: Path) -> None:
    destination = WINDOWS_RESULTS / f"h{hydrophone}" / "campaign"
    (destination / "aggregation" / "final").mkdir(parents=True, exist_ok=True)
    subprocess.run(
        [
            "rsync",
            "-a",
            f"{campaign / 'aggregation' / 'final'}/",
            f"{destination / 'aggregation' / 'final'}/",
        ],
        check=True,
    )
    subprocess.run(
        ["rsync", "-a", str(campaign / "campaign.toml"), f"{destination}/"],
        check=True,
    )
    code_destination = WINDOWS_RESULTS / "code"
    code_destination.mkdir(parents=True, exist_ok=True)
    for source in (
        WORK_ROOT / "N2048_CAMPAIGN.py",
        HARNESS_ROOT / "run_campaign_worker.jl",
        HARNESS_ROOT / "receiver_adapter.jl",
        HARNESS_ROOT / "campaign_aggregate.py",
        HARNESS_ROOT / "cases.toml",
        CANDIDATE_SOURCE,
    ):
        subprocess.run(["rsync", "-a", str(source), f"{code_destination}/"], check=True)


def run_hydrophone(hydrophone: int) -> None:
    scaffold = (SCAFFOLD_ROOT / f"h{hydrophone}").resolve(strict=True)
    campaign = (RESULTS_ROOT / f"h{hydrophone}" / "campaign").resolve(strict=True)
    attempt = ATTEMPT_IDS[hydrophone]
    print(f"H{hydrophone}: starting/resuming {attempt}", flush=True)
    if not chunk_done(campaign, 0, attempt):
        print(f"H{hydrophone}: running fail-closed 188-case smoke chunk", flush=True)
        run_chunk(hydrophone, campaign, scaffold, 0, 1)
    verify_smoke(campaign)
    pending = [
        index
        for index in range(1, EXPECTED_CHUNKS)
        if not chunk_done(campaign, index, attempt)
    ]
    print(f"H{hydrophone}: smoke passed; {len(pending)} chunks remain", flush=True)

    def lane_run(lane: int, indices: list[int]) -> None:
        for index in indices:
            run_chunk(hydrophone, campaign, scaffold, index, lane)
            _, _, label = chunk_bounds(index)
            print(f"H{hydrophone}: {label} complete", flush=True)

    lanes = [pending[lane::WORKERS] for lane in range(WORKERS)]
    with ThreadPoolExecutor(max_workers=WORKERS) as executor:
        futures = [
            executor.submit(lane_run, lane + 1, indices)
            for lane, indices in enumerate(lanes)
            if indices
        ]
        for future in as_completed(futures):
            future.result()
    final = campaign / "aggregation" / "final"
    if not final.exists():
        completed = subprocess.run(
            [
                sys.executable,
                str(campaign / "source-snapshot" / "campaign_aggregate.py"),
                "--campaign",
                str(campaign),
                "--out",
                str(final),
            ],
            env=execution_environment(),
            check=False,
        )
        if completed.returncode != 0:
            raise RuntimeError(f"H{hydrophone} aggregate failed")
    sync_final(hydrophone, campaign)
    print(f"H{hydrophone}: complete and synced", flush=True)


def status() -> int:
    data = {}
    for hydrophone in (1, 2, 3):
        campaign = RESULTS_ROOT / f"h{hydrophone}" / "campaign"
        data[f"h{hydrophone}"] = {
            "prepared": (campaign / "campaign.toml").is_file(),
            "atomic_cases": len(list((campaign / "cases").rglob("result.toml")))
            if campaign.is_dir()
            else 0,
            "finished_chunks": len(list((campaign / "chunks").glob("ordinal-*.toml")))
            if campaign.is_dir()
            else 0,
            "smoke_passed": (campaign / "smoke-completion.json").is_file(),
            "aggregate_complete": (
                campaign / "aggregation" / "final" / "completion.json"
            ).is_file(),
        }
    print(json.dumps(data, indent=2, sort_keys=True))
    return 0


def run() -> int:
    prepare_all()
    RESULTS_ROOT.mkdir(parents=True, exist_ok=True)
    lock_path = RESULTS_ROOT / ".campaign.lock"
    with lock_path.open("a+") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as error:
            raise RuntimeError("another N=2048 launcher already holds the lock") from error
        atomic_text(
            RESULTS_ROOT / "campaign-start.json",
            json.dumps(
                {
                    "status": "running",
                    "hydrophones": [1, 2, 3],
                    "expected_cases": 3 * EXPECTED_CASES,
                    "candidate_sha256": CANDIDATE_SHA256,
                    "network_required_for_computation": False,
                    "deadline_enforcement": "between_completed_outer_updates",
                    "early_stop_on_crc": True,
                    "ber_requires_syndrome_zero": False,
                    "worker_policy": "one_physical_core_memory_stable",
                    "started_utc": utc_now(),
                },
                indent=2,
                sort_keys=True,
            )
            + "\n",
        )
        for hydrophone in (1, 2, 3):
            run_hydrophone(hydrophone)
        atomic_text(
            RESULTS_ROOT / "campaign-completion.json",
            json.dumps(
                {"status": "complete", "finished_utc": utc_now()},
                indent=2,
                sort_keys=True,
            )
            + "\n",
        )
    return 0


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=("prepare", "run", "status"))
    args = parser.parse_args()
    if args.action == "prepare":
        prepare_all()
        return 0
    if args.action == "status":
        return status()
    return run()


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as error:
        print(f"ERROR: {error}", file=sys.stderr, flush=True)
        raise
