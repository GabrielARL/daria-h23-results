#!/usr/bin/env python3.11
"""Print or execute one stage of a plain normalized-error H2/H3 campaign.

The launcher is dry-run-first: it prints the exact argv and thread environment
unless --execute is supplied.  Each invocation runs at most one stage.  H2/H3
screens require their own completed integrity anchor, and campaign preparation
verifies both fresh hydrophone-specific integrity receipts again.  Old-DARIA
performance recorded in those receipts is diagnostic and cannot stop the full
campaign.
"""

from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import shlex
import subprocess
import sys
import tomllib


PINNED_JULIA = Path(
    "/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia"
)
SCAFFOLDS = {
    2: Path(
        "/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/"
        "rebecca-fast-full-red-h2-curve-001-a1"
    ),
    3: Path(
        "/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/"
        "rebecca-fast-full-red-h3-curve-001-a1"
    ),
}
DEFAULT_ATTEMPTS = {
    2: "DARIA-SIMP-NORMALIZED-ERROR-RED-H2-001",
    3: "DARIA-SIMP-NORMALIZED-ERROR-RED-H3-001",
}
CANDIDATE_SHA256 = (
    "9930455301136f8bd4f6f9125698248f07bb909daaed2b89281ee086629821d2"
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
THREAD_VARIABLES = (
    "JULIA_NUM_THREADS",
    "OPENBLAS_NUM_THREADS",
    "OMP_NUM_THREADS",
    "MKL_NUM_THREADS",
    "BLIS_NUM_THREADS",
    "GOTO_NUM_THREADS",
    "VECLIB_MAXIMUM_THREADS",
    "NUMEXPR_NUM_THREADS",
    "FFTW_NUM_THREADS",
)


def load_toml(path: Path) -> dict:
    with path.open("rb") as handle:
        return tomllib.load(handle)


def integrity_gate_is_fresh_and_passed(
    path: Path, profile: str, attempt_id: str, hydrophone: int
) -> bool:
    if not path.is_file():
        return False
    receipt = load_toml(path)
    expected = {
        "status": "complete_passed",
        "profile": profile,
        "attempt_id": attempt_id,
        "hydrophone": hydrophone,
        "profile_gate_passed": True,
        "performance_diagnostic_only": True,
    }
    return all(receipt.get(key) == value for key, value in expected.items())


def gate_command(
    profile: str,
    hydrophone: int,
    attempt_id: str,
    execution_root: Path,
    harness: Path,
) -> list[str]:
    scaffold = SCAFFOLDS[hydrophone]
    registry = harness.parent / "generated" / f"cases-h{hydrophone}.toml"
    output = execution_root / ("anchor" if profile == "anchor" else "screen5")
    command = [
        str(PINNED_JULIA),
        f"--project={scaffold / 'frozen/environment'}",
        "--startup-file=no",
        str(harness / "run_profile.jl"),
        "--campaign", str(scaffold),
        "--candidate-source", str(harness / "candidate.jl"),
        "--source-sha256", CANDIDATE_SHA256,
        "--attempt-id", attempt_id,
        "--profile", profile,
        "--cases", str(registry),
        "--out", str(output),
        "--time-limit", "60",
        "--outer-updates", "50",
        "--bit-kkt-tolerance", "1e-8",
        "--bit-max-sweeps", "50",
        "--channel-kkt-tolerance", "1e-10",
    ]
    for assignment in CONFIG:
        command.extend(("--config", assignment))
    return command


def prepare_command(
    hydrophone: int,
    attempt_id: str,
    execution_root: Path,
    harness: Path,
) -> list[str]:
    command = [
        sys.executable,
        str(harness / "prepare_campaign.py"),
        "--scaffold", str(SCAFFOLDS[hydrophone]),
        "--hydrophone", str(hydrophone),
        "--cases", str(harness.parent / "generated" / f"cases-h{hydrophone}.toml"),
        "--candidate-source", str(harness / "candidate.jl"),
        "--source-sha256", CANDIDATE_SHA256,
        "--attempt-id", attempt_id,
        "--anchor", str(execution_root / "anchor"),
        "--screen", str(execution_root / "screen5"),
        "--out", str(execution_root / "campaign"),
        "--time-limit", "60",
        "--outer-updates", "50",
        "--bit-kkt-tolerance", "1e-8",
        "--bit-max-sweeps", "50",
        "--channel-kkt-tolerance", "1e-10",
    ]
    for assignment in CONFIG:
        command.extend(("--config", assignment))
    return command


def controller_command(action: str, execution_root: Path) -> list[str]:
    campaign = execution_root / "campaign"
    controller = campaign / "source-snapshot" / "campaign_controller.py"
    command = [sys.executable, str(controller), action, "--campaign", str(campaign)]
    if action in ("run", "resume"):
        command.extend(("--second-worker-min-available-mib", "65536"))
    return command


def aggregate_command(execution_root: Path) -> list[str]:
    campaign = execution_root / "campaign"
    aggregate = campaign / "source-snapshot" / "campaign_aggregate.py"
    return [sys.executable, str(aggregate), "--campaign", str(campaign)]


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "action",
        choices=("anchor", "screen", "prepare", "check", "run", "resume",
                 "status", "stop", "aggregate"),
    )
    parser.add_argument("--hydrophone", required=True, type=int, choices=(2, 3))
    parser.add_argument("--execution-root", required=True, type=Path)
    parser.add_argument("--attempt-id")
    parser.add_argument("--execute", action="store_true")
    args = parser.parse_args()

    harness = Path(__file__).resolve().parent
    root = args.execution_root.absolute()
    attempt_id = args.attempt_id or DEFAULT_ATTEMPTS[args.hydrophone]
    if not attempt_id.strip():
        raise SystemExit("attempt ID must not be empty")

    if args.action in ("anchor", "screen"):
        command = gate_command(
            "anchor" if args.action == "anchor" else "screen5",
            args.hydrophone,
            attempt_id,
            root,
            harness,
        )
    elif args.action == "prepare":
        command = prepare_command(
            args.hydrophone, attempt_id, root, harness
        )
    elif args.action == "aggregate":
        command = aggregate_command(root)
    else:
        command = controller_command(args.action, root)

    environment = {name: "1" for name in THREAD_VARIABLES}
    environment.update({"OMP_DYNAMIC": "FALSE", "MKL_DYNAMIC": "FALSE"})
    print(json.dumps({
        "action": args.action,
        "hydrophone": args.hydrophone,
        "attempt_id": attempt_id,
        "execution_root": str(root),
        "execute": args.execute,
        "argv": command,
        "shell_command": shlex.join(command),
        "thread_environment": environment,
    }, sort_keys=True, indent=2))
    if not args.execute:
        return 0

    if args.action == "screen" and not integrity_gate_is_fresh_and_passed(
        root / "anchor" / "completion.toml",
        "anchor",
        attempt_id,
        args.hydrophone,
    ):
        raise SystemExit(
            "fresh matching integrity anchor has not passed; refusing screen"
        )
    if args.action in ("check", "run", "resume", "status", "stop", "aggregate"):
        if not (root / "campaign" / "campaign.toml").is_file():
            raise SystemExit("prepared campaign is absent")
    root.mkdir(parents=True, exist_ok=True)
    child_environment = os.environ.copy()
    child_environment.update(environment)
    return subprocess.run(command, env=child_environment, check=False).returncode


if __name__ == "__main__":
    raise SystemExit(main())
