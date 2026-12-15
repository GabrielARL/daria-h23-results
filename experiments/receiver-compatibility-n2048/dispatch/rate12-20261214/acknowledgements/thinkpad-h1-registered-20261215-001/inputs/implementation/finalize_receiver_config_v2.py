#!/usr/bin/env python3.11
"""Freeze DARIA admission from the separately reviewed H1 input acceptance.

The original finalizer, failed input guard and its stronger Tx-equality rule
remain unchanged. This revision does not bypass physical-array verification.
"""
import argparse
import hashlib
import importlib.util
import json
from pathlib import Path
import subprocess
import sys


def sha(path):
    with Path(path).open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def module(path, name):
    spec = importlib.util.spec_from_file_location(name, path)
    value = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(value)
    return value


def build(root):
    c = json.loads((root / 'receiver-config.template.json').read_text())
    terminal = json.loads((root / 'prerequisites/terminal.json').read_text())
    if terminal['status'] != 'passed' or terminal['production_receiver_solves'] != 0:
        raise RuntimeError('Original synthetic prerequisites are not complete')
    c['prerequisite_receipts'] = terminal['receipts']
    c['input_pins'] = json.loads((root / 'inputs/pins.json').read_text())
    reviewer = module(root / 'review_input_acceptance.py', 'reviewed_h1_input_acceptance')
    c['input_guard_proofs'] = reviewer.verify_reviewed(root, c['input_pins'])
    c['input_acceptance_policy'] = 'Reviewed new H1 experiment; original additional cross-host Tx gate failed and remains preserved'
    c['source_closure_sha256'] = sha(c['source_closure_path'])
    c['worker_sha256'] = sha(Path(c['source_root']) / 'experiments/receiver-compatibility-n2048/receiver_worker.jl')
    c['julia_sha256'] = sha(c['julia_bin'])
    for name in ('controller', 'controller_test', 'wrapper'):
        c[name + '_sha256'] = sha(c[name + '_path'])
    controller = module(c['controller_path'], 'unchanged_receiver_registration_gate')
    controller.verify_prerequisites(c)
    controller.check_inputs(c)
    return c


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--root', type=Path, default=Path(__file__).resolve().parent)
    parser.add_argument('--register', action='store_true')
    args = parser.parse_args()
    root = args.root.resolve()
    target = root / 'receiver-config.json'
    if target.exists() or (root / 'control/run.toml').exists():
        raise RuntimeError('Existing configuration/registration must not be replaced')
    c = build(root)
    with target.open('x') as stream:
        json.dump(c, stream, indent=2, sort_keys=True)
        stream.write('\n')
    digest = sha(target)
    subprocess.run([sys.executable, '-B', c['controller_path'], 'register' if args.register else 'check',
                    '--config', str(target), '--config-sha256', digest], check=True)
    print(json.dumps(dict(config_path=str(target), config_sha256=digest, registered=args.register,
                         receiver_started=False, reviewed_input_acceptance=True), sort_keys=True))


if __name__ == '__main__':
    main()
