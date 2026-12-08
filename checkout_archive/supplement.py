#!/usr/bin/env python3
"""Build or verify PUB-03 diagnostic sources, result tables and companion notices."""
import argparse
import csv
import hashlib
import io
import json
from pathlib import Path
import subprocess
import urllib.request

from build_snapshot import SECRET
from snapshot import ROOT, Snapshot, safe_relative

WORK = Path('/home/gabiel/Documents/GitHub')
BASE = 'e295c7d9945532c492ac37807f484197b38d4a4f'
GATE = 'd96fa31e48ccff2ae4ce8ef4ec806a5bfa426540'
DECODER = '6623ab2690356af3f0a3dbfc9ed6bf69ac29769d4b91db66a6aca1f280b801b5'
RUNNER = '48c2657b4fcf16d4716b48fbf184a0087a37459bbd1ac85af93d2e673521bc4a'
MISSING = {'43ea2bce9095a3343c4c3329851b59e25dbab6e86de6095f7823ce43cfb6fa2e',
           'aa58ae2509781213b13320252f2bc4a9bf562acb3c3c21919b75e01215dfd157'}
RECORD = ROOT / 'SUPPLEMENT.json'


def sha(raw):
    return hashlib.sha256(raw).hexdigest()


def require(test, message):
    if not test:
        raise ValueError(message)


def csv_bytes(rows):
    stream = io.StringIO(newline='')
    writer = csv.DictWriter(stream, fieldnames=list(rows[0]), lineterminator='\n')
    writer.writeheader()
    writer.writerows(rows)
    return stream.getvalue().encode()


def diagnostic_tables(snapshot, recovered):
    trials, pins, cases = [], [], set()
    inputs = {}
    for path in sorted(snapshot.by_path):
        if not path.endswith('.json'):
            continue
        raw = snapshot.read(snapshot.by_path[path])
        inputs[path] = sha(raw)
        result = json.loads(raw)
        case = result['input']
        cases.add((case['configuration'], case['capture'], case['hydrophone'], case['frame'], case['snr_db']))
        for key in ('decoder_sha256', 'runner_sha256'):
            digest = result['source'][key]
            require(digest in recovered or digest in MISSING, 'Unexpected source pin')
            pins.append(dict(result=path, field=key, sha256=digest,
                             status='verified' if digest in recovered else 'unrecovered',
                             file=recovered.get(digest, '')))
        for family in ('admm_trials', 'affine_trials'):
            for i, trial in enumerate(result.get(family, []), 1):
                errors, bits = trial['bit_errors'], trial['decoded_bits']
                require(0 <= errors <= bits and bits == 2024, 'Invalid trial bit count')
                require(abs(trial['ber'] - errors / bits) < 1e-14, 'Trial BER mismatch')
                require(trial['frame_success'] == (errors == 0), 'Trial success mismatch')
                trials.append(dict(result=path, family=family, trial=i, capture=case['capture'],
                                   hydrophone=case['hydrophone'], frame=case['frame'], snr_db=case['snr_db'],
                                   decoded_bits=bits, bit_errors=errors, payload_ber=errors / bits,
                                   syndrome=trial['syndrome'], crc_valid=trial['crc_valid'],
                                   frame_success=trial['frame_success']))
    require(len(inputs) == 4 and len(trials) == 21 and len(cases) == 1, 'Diagnostic coverage changed')
    return trials, pins, inputs


def build():
    require(not RECORD.exists(), 'Supplement already exists; use --check')
    outputs, recovered = {}, {}

    def save(name, raw, source):
        path = ROOT / safe_relative(name)
        require(not path.exists(), 'Refusing to overwrite ' + name)
        require(not SECRET.search(raw), 'Credential-like material: ' + name)
        path.parent.mkdir(parents=True, exist_ok=True)
        with path.open('xb') as stream:
            stream.write(raw)
        outputs[name] = dict(sha256=sha(raw), bytes=len(raw), source=source)
        return sha(raw)

    repository = WORK / 'JadeJcade'
    names = subprocess.check_output(['git', '-C', str(repository), 'ls-tree', '-r', '--name-only', BASE,
                                    'src', 'Project.toml', 'experiments/jade_red12/plan.toml',
                                    'experiments/jade_red12/run_paired.jl'], text=True).splitlines()
    for name in names:
        raw = subprocess.check_output(['git', '-C', str(repository), 'show', BASE + ':' + name])
        save('diagnostics/source/JadeJcade-base/' + name, raw, f'git:JadeJcade:{BASE}:{name}')
    for name in ('parity_admm_decoder.jl', 'probe_parity_admm_gate.jl',
                 'affine_codeword_decoder.jl', 'test_parity_admm_decoder.jl'):
        relative = 'experiments/jade_red12/' + name
        raw = subprocess.check_output(['git', '-C', str(repository), 'show', GATE + ':' + relative])
        output = 'diagnostics/source/JadeJcade-gate/' + relative
        digest = save(output, raw, f'git:JadeJcade:{GATE}:{relative}')
        if digest in (DECODER, RUNNER):
            recovered[digest] = output
    require(set(recovered) == {DECODER, RUNNER}, 'Recovered source hash mismatch')
    snapshot = Snapshot(ROOT / 'JadeJcade-results')
    trials, pins, inputs = diagnostic_tables(snapshot, recovered)
    sample = json.loads(snapshot.read(snapshot.by_path[sorted(inputs)[0]]))
    configuration = Path(sample['input']['configuration_path'])
    raw = configuration.read_bytes()
    require(sha(raw) == sample['input']['configuration_sha256'], 'Configuration pin mismatch')
    save('diagnostics/source/n1024-p05.toml', raw, str(configuration))
    save('diagnostics/trials.csv', csv_bytes(trials), 'Four immutable JadeJcade-results JSON reports')
    save('diagnostics/source_recovery.csv', csv_bytes(pins), 'Source hashes recorded in the four reports')

    notices = {
        'LDPC-LGPL': 'https://raw.githubusercontent.com/radfordneal/LDPC-codes/74a8e283be8259dbff7a6bab38ad7e9327825cbf/LGPL',
        'vis-network-LICENSE-MIT': 'https://raw.githubusercontent.com/visjs/vis-network/v9.1.9/LICENSE-MIT',
    }
    for name, url in notices.items():
        with urllib.request.urlopen(url, timeout=30) as response:
            raw = response.read()
        require(b'License' in raw or b'LICENSE' in raw, 'Unexpected upstream notice content')
        save('notices/' + name, raw, url)
    copyright_path = WORK / 'JunaV2-publish-n1024r5-h1/JunaCore/tools/ldpc/src/COPYRIGHT'
    save('notices/LDPC-COPYRIGHT', copyright_path.read_bytes(), str(copyright_path))
    report = dict(approval='PUB-03', date='2026-12-08', files=outputs, diagnostic_inputs=inputs,
                  recovered_pins=recovered, unrecovered_pins=sorted(MISSING),
                  source_search='Compared the published variant and run archives, local named source copies, '
                                'Git history and all 4385 JadeJcade Git blobs of 4000-30000 bytes.',
                  diagnostic_reports=4, diagnostic_trials=21, distinct_test_cases=1)
    RECORD.write_text(json.dumps(report, indent=2, sort_keys=True) + '\n')


def check():
    record = json.loads(RECORD.read_bytes())
    for name, info in record['files'].items():
        path = ROOT / safe_relative(name)
        require(not path.is_symlink() and path.resolve().is_relative_to(ROOT.resolve()), 'Unsafe supplement path')
        raw = path.read_bytes()
        require(sha(raw) == info['sha256'] and len(raw) == info['bytes'], 'Supplement hash mismatch: ' + name)
        require(not SECRET.search(raw), 'Credential-like material: ' + name)
    snapshot = Snapshot(ROOT / 'JadeJcade-results')
    trials, pins, inputs = diagnostic_tables(snapshot, record['recovered_pins'])
    require(inputs == record['diagnostic_inputs'], 'Diagnostic inputs changed')
    for name, rows in (('trials', trials), ('source_recovery', pins)):
        require((ROOT / f'diagnostics/{name}.csv').read_bytes() == csv_bytes(rows), 'Diagnostic table differs')
    for digest, name in record['recovered_pins'].items():
        require(sha((ROOT / name).read_bytes()) == digest, 'Recovered source pin mismatch')
    require(set(record['unrecovered_pins']) == MISSING, 'Source gap record changed')
    print(json.dumps(dict(verified_supplement_files=len(record['files']), diagnostic_reports=4,
                          diagnostic_trials=len(trials), distinct_test_cases=1,
                          exact_unique_source_pins=2, unrecovered_unique_source_pins=2), indent=2))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--build', action='store_true', help='Build from local repositories and upstream notice files')
    parser.add_argument('--check', action='store_true', help='Verify the published package offline (default)')
    args = parser.parse_args()
    if args.build:
        build()
    check()
