#!/usr/bin/env python3.11
"""Freeze final receiver pins only after input and synthetic gates have passed.

This helper registers metadata; it never starts a receiver or edits scientific
sources. Existing configurations or registrations are deliberately not replaced.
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


def verify_input_guard(root, pins):
    terminal_path = root / 'input-terminal.json'
    cross_path = root / 'transmitter-crosscheck.json'
    if (root / 'input-failure.json').exists():
        raise RuntimeError('Preserved input generation failure requires review')
    terminal = json.loads(terminal_path.read_text())
    if not (terminal['status'] == 'complete' and terminal['cases'] == 9024 and
            (terminal['N'], terminal['rate'], terminal['hydrophone']) == (2048, '1/2', 1) and
            terminal['receiver_solves'] == 0 and terminal['newly_registered'] is True and
            terminal['historical_reference_equivalence_claimed'] is False and terminal['pins'] == pins):
        raise RuntimeError('Full H1 input guard is not complete or its pins differ')
    if sha(root / 'input-launch.json') != terminal['input_launch_sha256']:
        raise RuntimeError('Input guard launch binding differs')
    cross = json.loads(cross_path.read_text())
    if not (sha(cross_path) == terminal['transmitter_crosscheck_sha256'] and
            cross['status'] == 'passed' and cross['cases'] == 9024 and
            cross['reference_hydrophone'] == 2 and cross['payload_and_transmitted_hashes_exact'] is True and
            cross['replayed_noise_received_comparison_required'] is False and
            cross['h1_reference_sha256'] == pins['reference_sha256'] and
            cross['h2_reference_sha256'] == '0c23dc4aa26158d23b78a1cb8167cf29deb15297afd21a4c7aa899979c7b33ea'):
        raise RuntimeError('Full independently referenced transmitter cross-check did not pass')
    return dict(input_terminal=dict(path=str(terminal_path), sha256=sha(terminal_path)),
                transmitter_crosscheck=dict(path=str(cross_path), sha256=sha(cross_path)))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--root', type=Path, default=Path(__file__).resolve().parent)
    parser.add_argument('--register', action='store_true', help='Also register the frozen source snapshots/run; never decode')
    args = parser.parse_args()
    root = args.root.resolve()
    destination = root / 'receiver-config.json'
    if destination.exists() or (root / 'control/run.toml').exists():
        raise RuntimeError('Existing receiver configuration/registration must be preserved')
    c = json.loads((root / 'receiver-config.template.json').read_text())
    terminal = json.loads((root / 'prerequisites/terminal.json').read_text())
    if terminal['status'] != 'passed' or terminal['production_receiver_solves'] != 0:
        raise RuntimeError('All-pilot synthetic prerequisites are not complete')
    c['prerequisite_receipts'] = terminal['receipts']
    c['input_pins'] = json.loads((root / 'inputs/pins.json').read_text())
    c['input_guard_proofs'] = verify_input_guard(root, c['input_pins'])
    c['source_closure_sha256'] = sha(c['source_closure_path'])
    worker = Path(c['source_root']) / 'experiments/receiver-compatibility-n2048/receiver_worker.jl'
    c['worker_sha256'] = sha(worker)
    c['julia_sha256'] = sha(c['julia_bin'])
    for name in ('controller', 'controller_test', 'wrapper'):
        c[name + '_sha256'] = sha(c[name + '_path'])
    # Import only the reviewed controller and run its read-only gates before
    # writing any final metadata. check() also authenticates all 9024 inputs'
    # independent verifier receipt, source closure and synthetic source hashes.
    spec = importlib.util.spec_from_file_location('receiver_config_gate', c['controller_path'])
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    m.verify_prerequisites(c)
    m.check_inputs(c)
    with destination.open('x') as stream:
        json.dump(c, stream, indent=2, sort_keys=True)
        stream.write('\n')
    digest = sha(destination)
    command = [sys.executable, '-B', c['controller_path'], 'register' if args.register else 'check',
               '--config', str(destination), '--config-sha256', digest]
    subprocess.run(command, check=True)
    print(json.dumps(dict(config_path=str(destination), config_sha256=digest, registered=args.register,
                          receiver_started=False, next_action='publish source registration, then explicit preflight'), sort_keys=True))


if __name__ == '__main__':
    main()
