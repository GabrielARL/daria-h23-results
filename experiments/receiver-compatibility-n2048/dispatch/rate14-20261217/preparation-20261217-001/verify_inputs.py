"""Independent R14 physical-input verification; never invokes a receiver or Julia."""
import hashlib
import json
import os
from pathlib import Path
try:
    import tomllib
except ImportError:
    import tomli as tomllib

REVISION = 'd6f9d89390480658a077822fb8cd6b2b34f8322c'
RUNTIME_MANIFEST_SHA = 'efe5c8dddea48f625c9a36188f98ae6b31388f3b3331883c47e60f2066510e01'
GRAPH = '49e4096f9b26e40f9510a9f72c3fa1c988c457f8001c28765cbc6f9f33672997'
PAYLOAD = {'p025': 2744, 'p05': 2432, 'p15': 1208}
CONFIG = {'p025': '4ed84a63c68184d71bc52432477829f230b21200dcaf6d012602f3eab500b7f6',
          'p05': 'c8e56dfab2d8fd0e13456542731c069e27ca4695d79e9f554bc9a50facf7e258',
          'p15': '55c7f0ae0e532af2b78f12f5465c76f220405ffdcb3b5229151141f1925a4566'}
CAPTURE = ['09556b49e453a351f72b5c71435aab0048f68a80ab3b926ca4353dab47e89c45',
           '0e42027cd51137e0c4519c7a9c109568ab513a5eece1abfc60b0073fe605f6eb',
           'e3e4e53e96ec361e3df492616ae3f024727f039b5e5b1405dd709c8265798179',
           '115ac3d1ae8b067858192f32a3fcfd073ee0220b3e2d0f5a6dc1dc7460bd27aa']
FIVE = ('payload', 'transmitted', 'replayed', 'noise', 'received')
OWNERS = {1: 'DESKTOP-BIIAJA2', 2: 'DESKTOP-BIIAJA2', 3: 'DESKTOP-S3CP09N'}


def require(ok, message):
    if not ok:
        raise ValueError(message)


def sha(path):
    path = Path(path)
    before = signature(path)
    h = hashlib.sha256()
    with path.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            h.update(chunk)
    require(signature(path) == before, 'File changed while hashing: ' + str(path))
    return h.hexdigest()


def signature(path):
    info = Path(path).stat()
    return (info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns, info.st_ctime_ns)


def read_toml(path):
    return tomllib.loads(Path(path).read_text(encoding='utf-8'))


def safe_file(path):
    path = Path(path)
    require(path.is_file() and not any(p.is_symlink() or getattr(p.stat(), 'st_file_attributes', 0) & 1024
            for p in (path, *path.parents)), 'Missing file, symlink or reparse component: ' + str(path))
    return path


def inventory_sha(sources):
    return hashlib.sha256(json.dumps(sources, sort_keys=True, separators=(',', ':')).encode()).hexdigest()


def single_thread_environment():
    for key in ('OPENBLAS_NUM_THREADS', 'OMP_NUM_THREADS', 'MKL_NUM_THREADS', 'FFTW_NUM_THREADS', 'NUMEXPR_NUM_THREADS'):
        os.environ[key] = '1'


def population(h):
    require(type(h) is int and h in OWNERS, 'Foreign hydrophone')
    return [(f'{p}-snr{s:02d}-red{c}-h{h}-f{f:02d}', p, c, s, f)
            for p in PAYLOAD for c in range(1, 5) for s in range(0, 31, 2) for f in range(1, 48)]


def selection(mode):
    require(mode in ('sample', 'full'), 'Unknown input mode')
    if mode == 'full':
        return list(range(1, 9025))
    return [1 + p * 3008 + c * 752 + snr_offset
            for p in range(3) for c in range(4) for snr_offset in (0, 705)]


def validate_metadata(done, provenance):
    require(done.get('status') == 'complete' and type(done.get('production_receiver_solves')) is int and
            done['production_receiver_solves'] == 0, 'Incomplete or receiver-derived inputs')
    require(done['julia_version'] == '1.12.6', 'Julia version differs')
    meta = done['metadata']
    require(all(type(meta.get(key)) is int for key in ('N', 'code_n', 'code_k', 'frame_ofdm_symbols', 'hydrophone', 'population_cases', 'cases')),
            'Geometry/population fields require integers, not booleans')
    require((meta['N'], meta['rate'], meta['code_n'], meta['code_k'], meta['frame_ofdm_symbols']) ==
            (2048, '1/4', 12240, 3060, 3), 'Foreign input geometry')
    mode = provenance['mode']
    expected = selection(mode)
    h = meta['hydrophone']
    require(type(h) is int and h in OWNERS and type(provenance['hydrophone']) is int and provenance['hydrophone'] == h, 'Foreign hydrophone')
    require(type(provenance['N']) is int and provenance['N'] == 2048 and provenance['rate'] == '1/4', 'Provenance geometry differs')
    require(provenance['producer_hostname'].upper() == OWNERS[h], 'Unassigned producer host')
    require(provenance['runtime_revision'] == REVISION and provenance['runtime_source_manifest_sha256'] == RUNTIME_MANIFEST_SHA,
            'Frozen runtime binding differs')
    require(provenance['graph_sha256'] == GRAPH and provenance['configs'] == CONFIG and provenance['captures'] == CAPTURE,
            'Source/configuration/graph/capture identity differs')
    require(type(provenance['receiver_solves']) is int and provenance['receiver_solves'] == 0 and provenance['offline'] is True, 'Input-only/offline policy differs')
    commit = provenance['source_commit']
    require(isinstance(commit, str) and len(commit) == 40 and all(c in '0123456789abcdef' for c in commit) and
            provenance['producer_commit'] == commit, 'Producer/source commit aliases differ')
    execution = provenance['execution']
    require(all(type(execution[k]) is int and execution[k] == 1 for k in
                ('threads', 'julia_threads', 'gc_threads', 'blas_threads', 'fftw_threads')) and
            execution['compiled_modules'] is False, 'Single-thread/offline runtime settings differ')
    require(type(execution['reserve_bytes']) is int and execution['reserve_bytes'] == 10 * 1024**3 and
            type(execution['temporary_reserve_bytes']) is int and execution['temporary_reserve_bytes'] == 512 * 1024**2,
            'Storage reserve policy differs')
    require(isinstance(meta['case_indices'], list) and isinstance(provenance['case_indices'], list) and
            all(type(i) is int for i in meta['case_indices'] + provenance['case_indices']) and
            meta['case_indices'] == provenance['case_indices'] == expected, 'Global selection differs')
    require(meta['population_cases'] == 9024 and meta['cases'] == len(expected), 'Population size differs')
    require(type(meta['population_complete']) is bool and meta['population_complete'] == (mode == 'full'), 'False full-population claim')
    canonical = population(h)
    require(meta['case_ids'] == [canonical[i - 1][0] for i in expected] and
            set(done['cases']) == set(meta['case_ids']), 'Input coverage differs')
    return meta


def verify(out, completion_sha, provenance_sha):
    out = Path(out)
    for name in ('completion.toml', 'provenance.json', 'reference.toml', 'preparation.json'):
        safe_file(out / name)
    require(sha(out / 'completion.toml') == completion_sha and sha(out / 'provenance.json') == provenance_sha,
            'External completion/provenance pin differs')
    provenance = json.loads((out / 'provenance.json').read_text())
    done = read_toml(out / 'completion.toml')
    meta = validate_metadata(done, provenance)
    require(meta['provenance_sha256'] == provenance_sha, 'Provenance binding differs')
    require(sha(out / 'reference.toml') == done['reference_sha256'], 'Reference pin differs')
    reference = read_toml(out / 'reference.toml')
    require(reference['metadata'] == meta and set(reference['cases']) == set(done['cases']), 'Reference coverage differs')
    require(sha(out / 'preparation.json') == provenance['preparation_sha256'], 'Preparation closure pin differs')
    prep = json.loads((out / 'preparation.json').read_text())
    require(prep['source_commit'] == provenance['source_commit'] and prep['sources'] == provenance['sources'] and
            prep['runtime_revision'] == REVISION and prep['runtime_source_manifest_sha256'] == RUNTIME_MANIFEST_SHA and
            prep['configs'] == CONFIG and prep['graph_sha256'] == GRAPH and prep['captures'] == CAPTURE and
            prep['tooling_committed_verified'] is True, 'Preparation/provenance relation differs')
    sources = provenance['sources']
    require(len(sources) >= 200 and prep['source_inventory_sha256'] == provenance['source_inventory_sha256'] == inventory_sha(sources),
            'Incomplete or changed source inventory')
    manifest_key = 'parent/experiments/receiver-compatibility-n1024/sources/runtime/manifest.json'
    require(sources[manifest_key]['sha256'] == RUNTIME_MANIFEST_SHA, 'Frozen runtime manifest pin differs')
    runtime_manifest = json.loads(safe_file(out / 'source_snapshot' / RUNTIME_MANIFEST_SHA).read_text())
    require(runtime_manifest['revision'] == REVISION and len(runtime_manifest['files']) == 196, 'Runtime inventory differs')
    for item in runtime_manifest['files']:
        key = 'runtime/' + Path(item['path']).relative_to('cache').as_posix()
        require(sources[key]['sha256'] == item['sha256'], 'Runtime closure is missing a pinned file')
    for pilot, digest in CONFIG.items():
        key = 'closure/experiments/receiver-compatibility-n2048/configs/n2048-' + pilot + '.toml'
        require(sources[key]['sha256'] == digest, 'Quarter configuration absent from closure')
    require(sources['tool/verify_inputs.py']['sha256'] == sha(__file__), 'Independent verifier source differs')
    for entry in provenance['sources'].values():
        require(sha(safe_file(out / 'source_snapshot' / entry['sha256'])) == entry['sha256'], 'Source snapshot changed')
    exporter_key = 'closure/experiments/receiver-compatibility-n2048/inputs/export_inputs.jl'
    require(done['exporter_sha256'] == provenance['exporter_sha256'] == sources[exporter_key]['sha256'], 'Exporter binding differs')
    single_thread_environment()
    import numpy as np
    checked, object_bytes, frame_noise, signatures = set(), 0, {}, {}
    canonical = population(meta['hydrophone'])
    for index in meta['case_indices']:
        identifier, pilot, capture, snr, frame = canonical[index - 1]
        receipt = safe_file(out / 'cases' / (identifier + '.toml'))
        require(sha(receipt) == done['cases'][identifier], 'Input receipt changed: ' + identifier)
        signatures[receipt] = signature(receipt)
        row = read_toml(receipt)
        identity = row['canonical_identity']
        require(all(type(row.get(k)) is int for k in ('N', 'hydrophone', 'population_case_index', 'capture', 'frame')) and
                type(row.get('snr_db')) in (int, float), 'Receipt coordinates require numeric fields, not booleans')
        require((row['N'], row['rate'], row['hydrophone'], row['population_case_index'], row['case_id']) ==
                (2048, '1/4', meta['hydrophone'], index, identifier), 'Receipt geometry/selection differs')
        require(type(row['sample_rate_hz']) in (int, float) and
                (row['pilot'], row['capture'], row['snr_db'], row['frame'], row['sample_rate_hz']) ==
                (pilot, capture, snr, frame, 9600.0), 'Receipt coordinates or sample rate differ from its ID')
        require(type(row['reference_power']) in (int, float) and type(row['noise_power']) in (int, float),
                'Signal powers must be numeric, not booleans')
        require(row['no_receiver_solve'] is True and identity == reference['cases'][identifier] and
                row['provenance_sha256'] == provenance_sha, 'Receipt/reference binding differs')
        require(identity['case_id'] == identifier and identity['configuration'] == 'n2048-' + pilot and
                identity['configuration_sha256'] == CONFIG[pilot] and identity['graph_sha256'] == GRAPH and
                identity['capture_sha256'] == CAPTURE[capture - 1] and identity['payload_bits'] == PAYLOAD[pilot],
                'Input identity pins differ')
        require(all(type(identity.get(k)) is int for k in ('payload_seed', 'noise_seed', 'payload_bits')) and
                identity['payload_seed'] == 4 + 100000 * capture + frame and
                identity['noise_seed'] == 4 + 10000000 + 100000 * capture + 1000 * meta['hydrophone'] + frame,
                'Canonical seeds differ')
        require(type(identity['snapshot']) is int and identity['snapshot'] >= 1, 'Invalid channel snapshot')
        arrays = {}
        for name in FIVE:
            obj = row['arrays'][name]
            digest = obj['sha256']
            require(isinstance(digest, str) and len(digest) == 64 and all(c in '0123456789abcdef' for c in digest), 'Invalid object digest')
            relative = 'objects/' + digest + '.bin'
            require(obj['path'] == relative, 'Unsafe object path')
            path = safe_file(out / relative)
            itemsize = 1 if name == 'payload' else 16
            require(type(obj['elements']) is int and obj['elements'] > 0 and type(obj['bytes']) is int and
                    isinstance(obj['shape'], list) and all(type(v) is int for v in obj['shape']) and
                    obj['storage_order'] == 'column-major', 'Invalid array elements/shape/storage order')
            require(obj['dtype'] == ('UInt8' if name == 'payload' else 'ComplexF64') and obj['endianness'] == 'little' and
                    obj['shape'] == [obj['elements']] and obj['bytes'] == obj['elements'] * itemsize and
                    path.stat().st_size == obj['bytes'] and identity[name + '_sha256'] == digest, 'Array metadata differs')
            require(name != 'transmitted' or obj['elements'] == 9600, 'Transmitted packet must contain 9600 complex samples')
            if digest not in checked:
                require(sha(path) == digest, 'Physical object changed')
                checked.add(digest)
                object_bytes += obj['bytes']
                signatures[path] = signature(path)
            arrays[name] = np.fromfile(path, dtype='u1' if name == 'payload' else '<c16')
            require(bool(np.isfinite(arrays[name]).all()), 'Nonfinite physical array')
        require(len(arrays['payload']) == PAYLOAD[pilot] and bool((arrays['payload'] <= 1).all()), 'Invalid payload bits')
        require(arrays['replayed'].shape == arrays['noise'].shape == arrays['received'].shape, 'Signal lengths differ')
        require(np.array_equal(arrays['replayed'] + arrays['noise'], arrays['received']), 'Received construction differs')
        power = float(np.mean(np.abs(arrays['replayed']) ** 2))
        require(power > 0 and bool(np.isclose(power, row['reference_power'], rtol=1e-12, atol=0)), 'Replay power differs')
        require(bool(np.isclose(row['noise_power'], power / 10 ** (snr / 10), rtol=1e-12, atol=0)), 'Noise power differs')
        key = (pilot, capture, frame)
        if key in frame_noise:
            first_snr, first_noise = frame_noise[key]
            require(bool(np.allclose(arrays['noise'], first_noise * 10 ** (-(snr - first_snr) / 20),
                                     rtol=1e-12, atol=1e-14)), 'Noise-seed reuse differs')
        else:
            frame_noise[key] = (snr, arrays['noise'].copy())
    require({p.stem for p in (out / 'cases').glob('*.toml')} == set(meta['case_ids']), 'Extra input receipts')
    require(all(signature(safe_file(path)) == expected for path, expected in signatures.items()),
            'Authenticated input file changed during verification')
    require(sha(out / 'completion.toml') == completion_sha and sha(out / 'provenance.json') == provenance_sha and
            sha(out / 'reference.toml') == done['reference_sha256'] and
            sha(out / 'preparation.json') == provenance['preparation_sha256'], 'Root metadata changed during verification')
    for entry in sources.values():
        require(sha(safe_file(out / 'source_snapshot' / entry['sha256'])) == entry['sha256'], 'Source snapshot changed during verification')
    return dict(status='passed', cases=len(meta['case_indices']), population_complete=meta['population_complete'],
                mode=provenance['mode'], N=2048, rate='1/4', hydrophone=meta['hydrophone'],
                unique_objects=len(checked), object_bytes=object_bytes, receiver_solves=0,
                completion_sha256=completion_sha, provenance_sha256=provenance_sha,
                reference_sha256=done['reference_sha256'], preparation_sha256=provenance['preparation_sha256'],
                source_commit=provenance['source_commit'], producer_hostname=provenance['producer_hostname'])
