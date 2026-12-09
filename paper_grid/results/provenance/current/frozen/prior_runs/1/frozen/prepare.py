#!/usr/bin/env python3
"""Materialize the approved 108-curve plan and nine hash-pinned configurations."""
import argparse
import itertools
from pathlib import Path
import shutil

from benchmark import SOURCE_COMMIT, digest, write_json

CONFIGURATIONS = {
    "n1024-r05-p025": (1024, "1/2", 2.5, "9ca314e47d95a706076dfe0bfbd2a45442e62e338d9f7414eeab3edd3eb50b42"),
    "n1024-r05-p05": (1024, "1/2", 5., "1c27ca27f97da080493c9c6667d28b5a1ddb8c6b18f598d1ed03f6dc93802dc3"),
    "n1024-r05-p15": (1024, "1/2", 15., "47a8d49aefa7978815014058500a8d39d1692c65d6e5ea85522dd11b9db98960"),
    "n2048-p025": (2048, "1/4", 2.5, "995474f5badf50819151ee7fde13c561ffb31871c350db34b94e5083ef198335"),
    "n2048-p05": (2048, "1/4", 5., "137b4f523242f85a97010ac27f3bc2821bbc7111c38df5111f28fa8ca26201a4"),
    "n2048-p15": (2048, "1/4", 15., "78e2cf4523bace2636c25029000f2f9e92da489914836b2032a1c3c8701f9c38"),
    "n2048-r05-p025": (2048, "1/2", 2.5, "b78f55e6c52405f5753ad8ec81f9504dc4a9356d73d6e486582fb443b6105569"),
    "n2048-r05-p05": (2048, "1/2", 5., "0cf2a3f051025fb150ce0120478f5727aff0f377466e13e614c7e7ede160ed35"),
    "n2048-r05-p15": (2048, "1/2", 15., "2acedd8615fd184f5925cc157b57081d34771a6f95f281af167a90c9514e3e39"),
}


def jobs():
    return [dict(curve_id=f"{key}-red{capture}-h{hydrophone}", configuration=key,
                 fft_length=n, code_rate=rate, pilot_percent=pilot,
                 configuration_sha256=sha, capture=capture, hydrophone=hydrophone,
                 frames=list(range(1, 48)), snr_db=list(range(0, 31, 2)), cases=752,
                 maximum_updates=50)
            for key, (n, rate, pilot, sha) in CONFIGURATIONS.items()
            for capture, hydrophone in itertools.product(range(1, 5), range(1, 4))]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config-root", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    for key, (_, _, _, sha) in CONFIGURATIONS.items():
        if digest(args.config_root / (key + ".toml")) != sha:
            raise ValueError("Configuration changed: " + key)
    args.output.mkdir(parents=True, exist_ok=False)
    (args.output / "configs").mkdir()
    for key in CONFIGURATIONS:
        shutil.copyfile(args.config_root / (key + ".toml"), args.output / "configs" / (key + ".toml"))
    rows = jobs()
    write_json(args.output / "manifest.json", dict(approval="EXP-04", status="prepared_not_launched",
        source_commit=SOURCE_COMMIT, curves=len(rows), total_cases=sum(r["cases"] for r in rows),
        authenticated_reuse_cases=0, reuse_audit_status="pending", jobs=rows))


if __name__ == "__main__":
    main()
