from __future__ import annotations

import hashlib
import json
import re
import zipfile
from pathlib import Path

import tomllib


RUN = Path(r"C:\Users\Admin\Documents\Codex\2026-12-08\do-x20\outputs\payload-pilot-fill-3hosts-acer-20261224-001")
REPO = Path(r"C:\Users\Admin\.codex\worktrees\queue-acer-20261224\daria-h23-results")
CAPSULE = REPO / "experiments/payload-pilot-fill-3hosts-20261224-001/source_capsule.zip"
ROOT = RUN / "canonical-diagnostic-004"
PROD_REG = RUN / "registration.toml"


def sha(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def replace_line(text: str, key: str, value: str, *, quoted: bool = True) -> str:
    pattern = rf"(?m)^{re.escape(key)}\s*=.*$"
    rendered = f'"{value.replace(chr(92), chr(92) * 2)}"' if quoted else value
    replacement = f'{key} = {rendered}'
    text, count = re.subn(pattern, lambda _: replacement, text, count=1)
    if count != 1:
        raise RuntimeError(f"missing registration key: {key}")
    return text


def build_registration(base: str, cases: list[dict], output: Path, mode: str) -> bytes:
    text = base
    run_id = f"PAYLOAD-PILOT-FILL-3HOSTS-20261224-001-acer-canonical-{mode}"
    case_plan = ROOT / "canonical-cases.toml"
    config_names = []
    for case in cases:
        if case["configuration"] not in config_names:
            config_names.append(case["configuration"])
    config_blocks = []
    for name in config_names:
        case = next(x for x in cases if x["configuration"] == name)
        cfg = RUN / "frozen/configs" / f"{name}.toml"
        config_blocks.append(
            "\n".join(
                [
                    "[[configurations]]",
                    f'configuration = "{name}"',
                    f'N = {case["N"]}',
                    f'rate = "{case["rate"]}"',
                    f'pilot = "{case["pilot"]}"',
                    f'payload_bits = {case["payload_bits"]}',
                    f'configuration_sha256 = "{sha(cfg.read_bytes())}"',
                    "",
                ]
            )
        )
    start = text.index("[[configurations]]")
    end = text.index("[[source_files]]")
    text = text[:start] + "\n".join(config_blocks) + text[end:]
    text = replace_line(text, "run_id", run_id)
    text = replace_line(text, "input_cases", str(len(cases)), quoted=False)
    text = replace_line(text, "receiver_decodes", str(len(cases) * 2), quoted=False)
    text = replace_line(text, "held_receiver_decodes", "0", quoted=False)
    text = replace_line(text, "case_plan_path", str(case_plan.resolve()))
    text = replace_line(text, "case_plan_sha256", sha(case_plan.read_bytes()))
    text = replace_line(text, "output_root", str(output.resolve()))
    text = replace_line(text, "lock_path", str((output / "numerical.lock").resolve()))
    text = replace_line(text, "lock_owner_file", str((output / "numerical.lock.owner").resolve()))
    text = replace_line(text, "lock_token", f"acer-canonical-{mode}-20261224")
    marker = "automatic_retry = false\n"
    extra = (
        "diagnostic_post_production = true\n"
        "production_run_id = \"PAYLOAD-PILOT-FILL-3HOSTS-20261224-001-acer\"\n"
        "diagnostic_case_source = \"source_capsule:witness/gate/cases.toml\"\n"
    )
    if mode == "speed01":
        extra += (
            'acquisition_mode = "speed01"\n'
            f'acquisition_file = "{(RUN / "frozen/implementation/speed01_acquisition.jl").resolve()}"\n'
            f'acquisition_sha256 = "{sha((RUN / "frozen/implementation/speed01_acquisition.jl").read_bytes())}"\n'
        )
    text = text.replace(marker, marker + extra, 1)
    return text.encode()


def main() -> None:
    if ROOT.exists():
        raise RuntimeError(f"diagnostic root already exists: {ROOT}")
    ROOT.mkdir(parents=True)
    with zipfile.ZipFile(CAPSULE) as z:
        cases_bytes = z.read("witness/gate/cases.toml")
        (ROOT / "canonical-cases.toml").write_bytes(cases_bytes)
        for name in z.namelist():
            if name.startswith("witness/gate/") or name.startswith("witness/cases/"):
                target = ROOT / "canonical-reference" / name
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(z.read(name))
    cases = tomllib.loads((ROOT / "canonical-cases.toml").read_text())["cases"]
    for mode in ("native", "speed01"):
        output = ROOT / mode
        output.mkdir()
        (output / "registration.toml").write_bytes(build_registration(PROD_REG.read_text(), cases, output, mode))
    prep = {
        "schema_version": 1,
        "status": "prepared_post_production_diagnostic",
        "case_count": len(cases),
        "receiver_evaluations_per_mode": len(cases) * 2,
        "modes": ["native", "speed01"],
        "total_mode_receiver_evaluations": len(cases) * 4,
        "case_plan_sha256": sha(cases_bytes),
        "source_capsule_sha256": sha(CAPSULE.read_bytes()),
        "canonical_gate_result_sha256": "698f6b3316ab71ab57b910ecac26b7822ba73e96d719e9190670822c7cb582ce",
        "production_registration_sha256": sha(PROD_REG.read_bytes()),
        "controller_sha256": sha((RUN / "acer_controller.py").read_bytes()),
        "windows_worker_sha256": sha((RUN / "frozen/implementation/baseline_worker_windows.jl").read_bytes()),
        "post_production": True,
        "production_plan_unchanged": True,
    }
    (ROOT / "preparation.json").write_text(json.dumps(prep, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    print(json.dumps(prep, indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
