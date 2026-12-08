#!/usr/bin/env python3
"""Validate frozen sources and every present atomic REBECCA case receipt."""

from __future__ import annotations

import argparse
from pathlib import Path

from campaign_io import EXPECTED_CASES, audit_campaign


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("campaign", type=Path)
    parser.add_argument("--require-complete", action="store_true")
    args = parser.parse_args()
    audit = audit_campaign(args.campaign)
    print(f"campaign: {audit['root']}")
    print(f"valid atomic cases: {len(audit['complete'])}/{EXPECTED_CASES}")
    print(f"missing cases: {len(audit['missing'])}")
    print(f"corrupt findings: {len(audit['corrupt'])}")
    print(f"stale/in-progress staging directories: {len(audit['staging'])}")
    print(f"frozen-source findings: {len(audit['frozen_errors'])}")
    print(f"registered-data findings: {len(audit['data_errors'])}")
    for label in ("frozen_errors", "data_errors", "corrupt"):
        for item in audit[label][:20]:
            print(f"{label}: {item}")
    for item in audit["staging"][:20]:
        print(f"staging: {item}")
    integrity_ok = (
        not audit["frozen_errors"]
        and not audit["data_errors"]
        and not audit["corrupt"]
    )
    complete_ok = len(audit["complete"]) == EXPECTED_CASES
    if not integrity_ok:
        return 2
    if args.require_complete and not complete_ok:
        return 3
    print("integrity: passed" + ("; execution complete" if complete_ok else "; resumable"))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

