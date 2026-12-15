#!/usr/bin/env python3.11
"""Read-only validation of newly registered H3 final-752 physical inputs.

SHA256 identity tests are exact. The 64-epsilon allowance below applies only
to independently recomputed floating-point reductions and normalization, never
to byte identity, input hashes, received addition, or archived equivalence.
"""
from __future__ import annotations

import argparse
from array import array
from datetime import datetime, timezone
import hashlib
import json
import math
from pathlib import Path
import re
import sys
import tomllib

FIRST, LAST, COUNT = 8273, 9024, 752
FIVE = ('payload', 'transmitted', 'replayed', 'noise', 'received')
GRAPH = 'a49e36c5a206667dc92b1a920eacdd04ad28789aa831b40d4a3467f5b7b20a34'
REFERENCE_CONFIG = '47a8d49aefa7978815014058500a8d39d1692c65d6e5ea85522dd11b9db98960'
RUNTIME_CONFIG = '0b94f5c585e73d564ca778f154c177a3fa490e35732d8a00e984c0c0a029cea2'
SOURCE = 'e3a994d5dcfdb78ba5eba14876b0e65b17f80735'
RUNNER = '5e211e78631f2fd1c1e5a1f675643f69951d680eb6b2d5177de155ec86553611'
OLD_PROVENANCE = 'abfc5e2055ae96f854be5af72eeb777692c167d05bdc599c6ca11639bfcb3084'
CAPTURE = '115ac3d1ae8b067858192f32a3fcfd073ee0220b3e2d0f5a6dc1dc7460bd27aa'
CLASSIFICATION = 'new receiver-independent physical inputs; no archived-equivalence claim'
EPSILON_ALLOWANCE = 64 * sys.float_info.epsilon
OVERLAP_IDS = tuple(f'{p}-snr{s:02d}-red{c}-h3-f{f:02d}'
                    for p, c in (('p05', 4), ('p15', 3))
                    for s in (0, 30) for f in (1, 47))


class ValidationError(RuntimeError):
    pass


def need(condition, message):
    if not condition:
        raise ValidationError(message)


def regular(path):
    path = Path(path)
    need(path.is_file() and not path.is_symlink(), f'Missing/unsafe file: {path}')
    return path


def sha(path):
    with regular(path).open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def pinned(path, expected):
    need(re.fullmatch(r'[0-9a-f]{64}', expected or '') is not None, 'Missing external SHA256 pin')
    actual = sha(path)
    need(actual == expected, f'External SHA256 mismatch: {path}')
    return actual


def load(path):
    path = regular(path)
    if path.suffix == '.json':
        return json.loads(path.read_text())
    with path.open('rb') as stream:
        return tomllib.load(stream)


def child(root, relative):
    rel = Path(relative)
    need(not rel.is_absolute() and '..' not in rel.parts, 'Unsafe relative path')
    path = root / rel
    need(path.resolve().is_relative_to(root.resolve()), 'Path escapes bundle')
    for part in (path, *path.parents):
        if part == root.parent:
            break
        need(not part.is_symlink(), f'Symlink in bundle path: {part}')
    return regular(path)


def population():
    return [f'p15-snr{s:02d}-red4-h3-f{f:02d}' for s in range(0, 31, 2) for f in range(1, 48)]


def identity_keys():
    return tuple(name + '_sha256' for name in FIVE)


def compare_identity(actual, expected, keys, where):
    for key in keys:
        need(key in actual and key in expected and actual[key] == expected[key],
             f'{where}: independent identity mismatch at {key}')


def close_number(actual, expected, where, *, scale_floor=0.0):
    need(math.isfinite(actual) and math.isfinite(expected), f'{where}: nonfinite number')
    tolerance = EPSILON_ALLOWANCE * max(scale_floor, abs(actual), abs(expected))
    need(abs(actual - expected) <= tolerance, f'{where}: numerical construction mismatch')


class ObjectReader:
    def __init__(self, root):
        self.root = root
        self.verified = {}

    def read(self, descriptor, *, payload=False):
        digest = descriptor.get('sha256', '')
        need(re.fullmatch(r'[0-9a-f]{64}', digest) is not None, 'Invalid object digest')
        relative = f'objects/{digest}.bin'
        need(descriptor.get('path') == relative, 'Object is not content addressed')
        path = child(self.root, relative)
        count = descriptor.get('elements')
        need(type(count) is int and count > 0 and descriptor.get('shape') == [count], 'Invalid one-dimensional object shape')
        need(descriptor.get('endianness') == 'little' and descriptor.get('storage_order') == 'column-major', 'Object storage convention differs')
        need(descriptor.get('dtype') == ('UInt8' if payload else 'ComplexF64'), 'Object dtype differs')
        expected_bytes = count * (1 if payload else 16)
        need(descriptor.get('bytes') == path.stat().st_size == expected_bytes, 'Object byte/element count differs')
        data = path.read_bytes()
        need(len(data) == expected_bytes and hashlib.sha256(data).hexdigest() == digest,
             f'Object byte hash mismatch: {relative}')
        if digest in self.verified:
            need(self.verified[digest] == expected_bytes, 'Object descriptor aliases another byte size')
        self.verified[digest] = expected_bytes
        if payload:
            need(count == 3554 and all(value in (0, 1) for value in data), 'Invalid binary payload')
            return data
        doubles = array('d')
        doubles.frombytes(data)
        if sys.byteorder != 'little':
            doubles.byteswap()
        need(all(math.isfinite(value) for value in doubles), 'Nonfinite signal object')
        return doubles


def check_construction(arrays, record, baseline, where):
    replayed, noise, received = (arrays[key] for key in ('replayed', 'noise', 'received'))
    need(len(replayed) == len(noise) == len(received), f'{where}: received/noise lengths differ')
    # The frozen Julia construction performs component-wise Float64 addition.
    # Exact equality is intentional; these bytes must not be approximately y.
    summed = array('d', (x + n for x, n in zip(replayed, noise)))
    need(summed.tobytes() == received.tobytes(), f'{where}: received is not exactly replayed + noise')
    count = len(replayed) // 2
    power = math.fsum(replayed[i] * replayed[i] + replayed[i+1] * replayed[i+1]
                      for i in range(0, len(replayed), 2)) / count
    reference = float(record['reference_power'])
    close_number(reference, power, where + ': reference power')
    need(reference > 0, f'{where}: nonpositive replay power')
    snr = int(record['snr_db'])
    expected_noise_power = reference / 10.0 ** (snr / 10.0)
    noise_power = float(record['noise_power'])
    close_number(noise_power, expected_noise_power, where + ': noise power')
    need(noise_power > 0, f'{where}: nonpositive noise power')
    scale = math.sqrt(noise_power)
    normalized = array('d', (value / scale for value in noise))
    frame = int(record['frame'])
    clean = tuple(record['arrays'][key]['sha256'] for key in ('payload', 'transmitted', 'replayed'))
    if frame not in baseline:
        need(snr == 0, f'{where}: missing SNR-zero normalization baseline')
        baseline[frame] = (clean, normalized)
    else:
        prior_clean, unit = baseline[frame]
        need(prior_clean == clean and len(unit) == len(normalized), f'{where}: clean inputs changed across SNR')
        for actual, expected in zip(normalized, unit):
            close_number(actual, expected, where + ': shared unit noise', scale_floor=1.0)


def check_scope(metadata):
    for key, value in dict(N=1024, rate='1/2', hydrophone=3, case_start=FIRST,
                           case_end=LAST).items():
        need(metadata.get(key) == value, f'Prospective registration geometry differs: {key}')
    # Geometry is also checked against actual externally pinned canonical TOML
    # bytes in check_sources; redundant metadata cannot contradict those bytes.
    for key, value in dict(code_n=10200, code_k=5100, payload_bits=3554).items():
        need(metadata.get(key, value) == value, f'Prospective geometry differs: {key}')
    need(metadata.get('reference_case_count', metadata.get('total_cases')) == COUNT,
         'Prospective reference case count differs')
    need(metadata.get('population_total_cases', 9024) == 9024, 'Full intended population size differs')
    need(metadata.get('newly_registered') is True and metadata.get('historical_reference') is False,
         'New tail must not claim historical input-reference equivalence')


def check_overlaps(document, h3):
    need(document.get('status') == 'passed' and document.get('production_receiver_solves') == 0,
         'Physical-only overlap evidence is missing or failed')
    rows = document.get('cases', {})
    need(isinstance(rows, dict) and set(rows) == set(OVERLAP_IDS),
         'Need the exact eight independent physical overlap canaries')
    axes = set()
    for caseid, row in rows.items():
        need(caseid in h3['cases'], 'Overlap is absent from independent H3 reference')
        actual = row.get('actual', row)
        expected = h3['cases'][caseid]
        compare_identity(actual, expected, identity_keys() + ('configuration_sha256', 'snapshot', 'payload_seed', 'noise_seed', 'payload_bits'), caseid)
        need(actual.get('graph_sha256') == GRAPH, 'Overlap graph differs')
        need(re.fullmatch(r'[0-9a-f]{64}', actual.get('capture_sha256', '')) is not None, 'Missing overlap capture identity')
        if caseid.startswith('p15-') and '-red3-h3-' in caseid:
            axes.add('p15')
        if caseid.startswith('p05-') and '-red4-h3-' in caseid:
            need(actual['capture_sha256'] == CAPTURE, 'Overlap Red4 capture differs')
            axes.add('red4_h3')
    need(axes == {'p15', 'red4_h3'}, 'Overlap evidence does not cover both configuration and H3 Red4 replay')
    return len(rows)


def check_sources(provenance, pins):
    """Authenticate the prospective plan against the old frozen source closure.

    Source provenance is not the receiver's 6840bb2 commit: physical generation
    uses the original e3a994d construction. The externally supplied new-plan
    and exporter pins identify the newly registered input-only implementation.
    """
    need(provenance.get('source_commit') == SOURCE and
         provenance.get('canonical_runner_sha256') == RUNNER,
         'Canonical physical producer source revision differs')
    plan_path = Path(provenance['frozen_plan_path'])
    plan_sha = pinned(plan_path, pins['plan_sha256'])
    need(provenance.get('frozen_plan_sha256') == plan_sha, 'Prospective input plan binding differs')
    exporter_sha = pinned(provenance['exporter_path'], pins['producer_sha256'])
    need(provenance.get('exporter_sha256') == exporter_sha, 'Input-only exporter binding differs')
    need(provenance.get('old_source_provenance_sha256') == OLD_PROVENANCE,
         'Original physical source provenance differs')
    pinned(provenance['old_source_provenance_path'], OLD_PROVENANCE)
    original = load(provenance['old_source_provenance_path'])
    plan = load(plan_path)
    for key, expected in dict(ofdm_n=1024, rate_numerator=1, rate_denominator=2,
                              hydrophone=3, case_start=FIRST, case_end=LAST,
                              case_count=COUNT, payload_bits=3554, frames=47,
                              pilot='p15', capture=4, source_commit=SOURCE,
                              runner_sha256=RUNNER, graph_sha256=GRAPH,
                              historical_reference=False, production_receiver_solves=0).items():
        need(plan.get(key) == expected, 'Frozen prospective plan differs: ' + key)
    need(plan.get('snr_db') == list(range(0, 31, 2)), 'Input plan SNR grid differs')
    need(plan.get('overlap_case_ids') == list(OVERLAP_IDS), 'Frozen overlap canaries differ')
    need(plan['pins']['old_source_provenance'] == OLD_PROVENANCE and
         plan['pins']['h1_reference'] == pins['h1_reference_sha256'] and
         plan['pins']['h3_reference'] == pins['h3_reference_sha256'], 'Plan/reference external pins differ')
    need(plan['config_sha256']['p15'] == REFERENCE_CONFIG and
         plan['capture_sha256']['red_4'] == CAPTURE, 'Plan config/capture identity differs')
    config_path = Path(plan['paths']['configs']) / 'n1024-r05-p15.toml'
    pinned(config_path, REFERENCE_CONFIG)
    config = load(config_path)
    for key, expected in dict(nc=1024, np=512, ldpc_n=10200, ldpc_k=5100,
                              frame_ofdm_symbols=5).items():
        need(config['modem'].get(key) == expected, 'Pinned physical geometry differs: ' + key)
    need(config['campaign']['payload_bits'] == 3554 and config['campaign']['seed'] == 4,
         'Pinned physical payload/seed differs')
    pinned(Path(plan['paths']['data']) / 'red_4.mat', CAPTURE)
    need(provenance.get('julia_version') == '1.12.6' and provenance.get('endianness') == 'little' and
         all(provenance.get(key) == 1 for key in ('julia_threads', 'blas_threads', 'fftw_threads')),
         'Producer runtime/thread registration differs')
    for key in ('source_files', 'git_roots', 'runtime'):
        need(provenance.get(key) == original.get(key), 'Original frozen source closure changed: ' + key)
    inventory = provenance['source_files']
    need(isinstance(inventory, list) and len(inventory) > 0, 'Frozen physical source inventory is empty')
    paths = set()
    for row in inventory:
        need(row['path'] not in paths, 'Duplicate physical source inventory entry')
        paths.add(row['path'])
        pinned(row['path'], row['sha256'])
    libraries = provenance['runtime']['numerical_libraries']
    need(libraries, 'Frozen numerical library inventory is empty')
    for path, digest in libraries.items():
        pinned(path, digest)
    return dict(plan_sha256=plan_sha, producer_sha256=exporter_sha,
                old_source_provenance_sha256=OLD_PROVENANCE,
                source_files_verified=len(inventory), numerical_libraries_verified=len(libraries))


def validate(root, pins, *, h1_reference, h3_reference, overlap_path=None, source_pins=()):
    root = Path(root)
    need(root.is_dir() and not root.is_symlink(), 'Missing/unsafe input root')
    root = root.resolve()
    names = dict(completion='completion.toml', provenance='source-provenance.toml',
                 request='canonical-input-request.toml', reference='reference.toml')
    actual_pins = {key + '_sha256': pinned(root / name, pins[key + '_sha256']) for key, name in names.items()}
    h1_sha = pinned(h1_reference, pins['h1_reference_sha256'])
    h3_sha = pinned(h3_reference, pins['h3_reference_sha256'])
    overlap_path = Path(overlap_path) if overlap_path else root / 'overlap-audit.toml'
    overlap_sha = pinned(overlap_path, pins['overlap_sha256'])
    completion, provenance, request, reference = (load(root / names[key]) for key in names)
    h1, h3, overlap = load(h1_reference), load(h3_reference), load(overlap_path)
    metadata = reference['metadata']
    check_scope(metadata)
    need(provenance.get('production_receiver_solves') == 0, 'Producer performed receiver solves')
    need(provenance.get('newly_registered') is True and provenance.get('historical_reference') is False,
         'Producer must label the newly registered tail honestly')
    source_audit = check_sources(provenance, pins)
    for path, expected in source_pins:
        pinned(path, expected)
    overlap_count = check_overlaps(overlap, h3)
    ids = population()
    expected = set(ids)
    need(request.get('case_ids') == metadata.get('case_ids', ids) == completion.get('case_ids') == ids,
         'Prospective case order differs')
    need(set(reference['cases']) == set(request['cases']) == set(completion['cases']) == expected,
         'Manifest/reference/request coverage differs from exact final 752')
    need(completion.get('status') == 'complete' and completion.get('production_receiver_solves') == 0,
         'Input population generation is incomplete')
    need(completion.get('newly_registered') is True and completion.get('historical_reference') is False and
         request.get('historical_reference') is False and request.get('production_receiver_solves') == 0,
         'Input completion/request historical scope differs')
    for key in ('request', 'provenance', 'reference'):
        need(completion.get(key + '_sha256') == actual_pins[key + '_sha256'], 'Completion binding differs: ' + key)
    need(completion.get('overlap_audit_sha256') == overlap_sha and
         request.get('frozen_plan_sha256') == source_audit['plan_sha256'] and
         metadata.get('request_sha256') == actual_pins['request_sha256'], 'Prospective registration cross-binding differs')
    need(set(path.name for path in (root / 'cases').iterdir()) == {caseid + '.toml' for caseid in ids},
         'Missing/extra case metadata or incomplete temporary file')
    reader = ObjectReader(root)
    baseline = {}
    for index, caseid in enumerate(ids, FIRST):
        path = child(root, 'cases/' + caseid + '.toml')
        need(sha(path) == completion['cases'][caseid], 'Case metadata hash differs: ' + caseid)
        record = load(path)
        need(record.get('request_sha256') == actual_pins['request_sha256'], 'Case/request registration differs: ' + caseid)
        match = re.fullmatch(r'p15-snr(\d{2})-red4-h3-f(\d{2})', caseid)
        snr, frame = map(int, match.groups())
        for key, value in dict(case_id=caseid, no_receiver_solve=True, sample_rate_hz=9600.0).items():
            need(record.get(key) == value, f'{caseid}: metadata differs at {key}')
        # Old canonical-bundle metadata omits some redundant case-ID fields.
        # When present they must agree; the external reference/IDs define scope.
        case_coordinates = dict(population_case_index=index, N=1024, rate='1/2',
                                hydrophone=3, capture=4, pilot='p15', snr_db=snr, frame=frame)
        for key, value in case_coordinates.items():
            need(record.get(key, value) == value, f'{caseid}: metadata differs at {key}')
        identity = record['canonical_identity']
        fixed = dict(configuration='n1024-r05-p15', configuration_sha256=REFERENCE_CONFIG, payload_bits=3554,
                     payload_seed=400004 + frame, noise_seed=10403004 + frame)
        need(record.get('configuration_sha256') == REFERENCE_CONFIG and
             record.get('graph_sha256') == GRAPH and record.get('capture_sha256') == CAPTURE,
             'Case configuration/capture/graph differs: ' + caseid)
        for key, value in fixed.items():
            need(identity.get(key) == value, f'{caseid}: identity differs at {key}')
        compare_identity(identity, reference['cases'][caseid], identity_keys() + tuple(fixed) + ('snapshot',), caseid)
        compare_identity(identity, request['cases'][caseid], identity_keys() + tuple(fixed) + ('snapshot',), caseid)
        h1_id = caseid.replace('-h3-', '-h1-')
        need(h1_id in h1['cases'], 'Independent H1 transmit reference is missing')
        compare_identity(identity, h1['cases'][h1_id], ('payload_sha256', 'transmitted_sha256',
                         'payload_seed', 'payload_bits', 'configuration_sha256'), caseid + ': H1 transmit')
        need(type(identity.get('snapshot')) is int and identity['snapshot'] >= 1, 'Invalid capture snapshot')
        need(set(record['arrays']) == set(FIVE), 'Unexpected/missing physical arrays')
        arrays = {}
        for name in FIVE:
            descriptor = record['arrays'][name]
            need(descriptor['sha256'] == identity[name + '_sha256'], f'{caseid}: array/reference hash differs')
            arrays[name] = reader.read(descriptor, payload=name == 'payload')
        need(len(arrays['transmitted']) == 2 * 9600, 'Transmitted frame length differs from frozen N1024 geometry')
        check_construction(arrays, {**record, 'snr_db': snr, 'frame': frame}, baseline, caseid)
    need(len(baseline) == 47, 'Missing frame noise baselines')
    for key, name in names.items():
        pinned(root / name, actual_pins[key + '_sha256'])
    pinned(overlap_path, overlap_sha)
    pinned(h1_reference, h1_sha)
    pinned(h3_reference, h3_sha)
    return dict(schema_version=1, status='passed', N=1024, rate='1/2', hydrophone=3,
                case_start=FIRST, case_end=LAST, cases=COUNT, production_receiver_solves=0,
                newly_registered=True, historical_reference_equivalence_claimed=False,
                all_case_metadata_and_object_hashes_verified=True,
                received_addition_exact=True, h1_payload_transmitted_hashes_verified=True,
                historical_h3_overlap_cases_verified=overlap_count,
                unique_objects_verified=len(reader.verified), overlap_sha256=overlap_sha,
                h1_reference_sha256=h1_sha, h3_reference_sha256=h3_sha,
                validator_sha256=sha(Path(__file__)), source_pins_verified=len(source_pins),
                floating_point_invariant_tolerance=EPSILON_ALLOWANCE,
                hash_identity_tolerance=0, classification=CLASSIFICATION,
                checked_utc=datetime.now(timezone.utc).isoformat(), **actual_pins, **source_audit)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--root', required=True, type=Path)
    parser.add_argument('--h1-reference', required=True, type=Path)
    parser.add_argument('--h3-reference', required=True, type=Path)
    parser.add_argument('--overlap', type=Path)
    parser.add_argument('--source-pin', action='append', default=[], metavar='PATH=SHA256')
    for name in ('completion', 'provenance', 'request', 'reference', 'overlap', 'h1-reference', 'h3-reference', 'plan', 'producer'):
        parser.add_argument('--' + name + '-sha', required=True)
    parser.add_argument('--json', action='store_true', help='Emit only the JSON audit on standard output (no files written)')
    args = parser.parse_args(argv)
    pins = {key.replace('_sha', '_sha256'): value for key, value in vars(args).items() if key.endswith('_sha')}
    try:
        source_pins = [tuple(value.rsplit('=', 1)) for value in args.source_pin]
        result = validate(args.root, pins, h1_reference=args.h1_reference,
                          h3_reference=args.h3_reference, overlap_path=args.overlap,
                          source_pins=source_pins)
        print(json.dumps(result, indent=2, sort_keys=True, allow_nan=False))
        return 0
    except (ValidationError, ValueError, KeyError, OSError, TypeError) as error:
        print(json.dumps(dict(status='failed', error=f'{type(error).__name__}: {error}',
                              files_written=0), sort_keys=True))
        return 2


if __name__ == '__main__':
    raise SystemExit(main())
