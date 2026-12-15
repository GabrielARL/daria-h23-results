"""Shared, receiver-specific result checks; no receiver execution code."""
import csv
import gzip
import hashlib
import io
import json
import math
import re
import tarfile
import tomllib
from pathlib import Path, PurePosixPath

CORE = '4605e5f283b317c1ab4cb9000f0466257a290995'
TAIL_CORE = '047ce5e2afce1acbc4822b0ef711ca55f68e41fb'
FIVE = ('payload_sha256', 'transmitted_sha256', 'replayed_sha256', 'noise_sha256', 'received_sha256')
BITS = {'p025': 4834, 'p05': 4574, 'p15': 3554}
CONFIGS = {'p025': '9ca314e47d95a706076dfe0bfbd2a45442e62e338d9f7414eeab3edd3eb50b42',
           'p05': '1c27ca27f97da080493c9c6667d28b5a1ddb8c6b18f598d1ed03f6dc93802dc3',
           'p15': '47a8d49aefa7978815014058500a8d39d1692c65d6e5ea85522dd11b9db98960'}
GRAPH = 'a49e36c5a206667dc92b1a920eacdd04ad28789aa831b40d4a3467f5b7b20a34'
PARAMETERS = {'anchor_weight': 4., 'bp_iterations': 8, 'channel_damping': .5,
              'channel_step_size': .2, 'channel_steps': 8, 'data_weight_caps': [.25, .5, 1.],
              'feedback_updates': 3, 'folds': 3, 'ici_half_width': 1,
              'maximum_backtracks': 16, 'posterior_clip': 20., 'smoothness_weight': .2}
INTS = ('payload_bits', 'payload_errors', 'decoder_calls', 'iterations_run', 'feedback_updates',
        'selected_round', 'complete_allocated_bytes', 'state_bytes')
BOOLS = ('strict_accepted', 'false_accept')
FLOATS = ('decode_seconds', 'complete_decode_seconds', 'complete_gc_seconds')


def need(ok, message):
    if not ok:
        raise ValueError(message)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def hash_file(path):
    with Path(path).open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def toml(data):
    return tomllib.loads(data.decode())


def load(path):
    return toml(Path(path).read_bytes())


def population():
    return [f'{p}-snr{s:02d}-red{c}-h3-f{f:02d}' for p in BITS
            for c in range(1, 5) for s in range(0, 31, 2) for f in range(1, 48)]


def axis(case):
    match = re.fullmatch(r'(p025|p05|p15)-snr(\d{2})-red([1-4])-h3-f(\d{2})', case)
    need(match is not None, f'Invalid case identifier {case}')
    p, s, c, f = match.groups()
    need(int(s) in range(0, 31, 2) and int(f) in range(1, 48), f'Case outside registered axes {case}')
    return p, int(c), int(s), int(f)


def boolean(value):
    need(value in (True, False, 'True', 'False'), f'Invalid boolean {value!r}')
    return value is True or value == 'True'


def metrics(row):
    result = {k: int(row[k]) for k in INTS}
    result.update({k: boolean(row[k]) for k in BOOLS})
    result.update({k: float(row[k]) for k in FLOATS})
    p = axis(row['case_id'])[0]
    need(result['payload_bits'] == BITS[p] and 0 <= result['payload_errors'] <= BITS[p], 'Payload denominator/count')
    need(1 <= result['decoder_calls'] <= 4 and 0 <= result['iterations_run'] <= 8*result['decoder_calls'],
         'Native decoder work outside bounds')
    need(result['feedback_updates'] == result['decoder_calls'] - 1 and
         0 <= result['selected_round'] < result['decoder_calls'], 'Native round counts')
    need(result['false_accept'] == (result['strict_accepted'] and result['payload_errors'] > 0), 'False acceptance flag')
    need(all(math.isfinite(result[k]) and result[k] >= 0 for k in FLOATS), 'Invalid timing')
    return result


def totals(rows):
    return dict(cases=len(rows), payload_bits=sum(r['payload_bits'] for r in rows),
                payload_errors=sum(r['payload_errors'] for r in rows),
                strict_successes=sum(r['strict_accepted'] for r in rows),
                false_accepts=sum(r['false_accept'] for r in rows),
                exact_payloads=sum(r['payload_errors'] == 0 for r in rows))


def verify_receipt(case, receipt, marker, run_sha, source_commit, reference):
    rec, mark = toml(receipt), toml(marker)
    need(rec['case_id'] == mark['case_id'] == case and rec['status'] == 'complete'
         and rec['numerical_status'] == 'passed' and rec['receiver'] == 'IRIS-BP', f'Receipt identity {case}')
    need(rec['source_commit'] == source_commit and rec['run_sha256'] == mark['run_sha256'] == run_sha,
         f'Run binding {case}')
    need(sha(receipt) == mark['receipt_sha256'] and rec['state_sha256'] == mark['state_sha256'], f'Checkpoint binding {case}')
    need(rec['state_persisted_before_payload_scoring'] is True and rec['state_lossless_readback_verified'] is True,
         f'Pre-score full-state proof {case}')
    need(rec['canonical_five_hashes_agree'] is True, f'Canonical identity proof {case}')
    cfg = rec['configuration']
    need(cfg['receiver'] == 'IRIS-BP' and cfg['N'] == 1024 and cfg['rate'] == '1/2'
         and cfg['code_n'] == 10200 and cfg['code_k'] == 5100 and cfg['optimized'] is True
         and cfg['baseline_likelihood'] == 'legacy' and cfg['native_strict_early_stopping'] is True
         and cfg['native_parameters'] == PARAMETERS, f'Scientific profile {case}')
    p, c, s, f = axis(case)
    identity = rec['input_identity']
    need(identity['case_id'] == case and identity['pilot_id'] == p and identity['capture'] == c
         and identity['snr_db'] == s and identity['frame'] == f and identity['hydrophone'] == 3
         and identity['graph_sha256'] == GRAPH and identity['configuration_sha256'] == CONFIGS[p], f'Input geometry {case}')
    for key in FIVE + ('snapshot', 'payload_seed', 'noise_seed', 'payload_bits', 'configuration_sha256'):
        need(identity[key] == reference[key] == rec['reference_identity'][key], f'Canonical {key} {case}')
    result = metrics(rec)
    return rec, result


def csv_rows(data):
    return list(csv.DictReader(io.StringIO(data.decode())))


def write_csv(path, rows):
    with path.open('w', newline='') as stream:
        writer = csv.DictWriter(stream, fieldnames=list(rows[0]))
        writer.writeheader()
        writer.writerows(rows)


def write_json(path, document):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(document, indent=2, sort_keys=True) + '\n')


def archive_bytes(data):
    result = {}
    with tarfile.open(fileobj=io.BytesIO(data), mode='r:*') as archive:
        for member in archive:
            path = PurePosixPath(member.name)
            need(not path.is_absolute() and '..' not in path.parts, 'Unsafe archive path')
            if member.isdir():
                continue
            need(member.isfile() and member.name not in result, 'Unknown/duplicate archive member')
            result[member.name] = archive.extractfile(member).read()
    return result


def write_archive(path, entries):
    with path.open('wb') as raw, gzip.GzipFile(filename='', fileobj=raw, mode='wb', mtime=0) as zipped:
        with tarfile.open(fileobj=zipped, mode='w') as archive:
            for name, data in sorted(entries.items()):
                need(not PurePosixPath(name).is_absolute() and '..' not in PurePosixPath(name).parts, 'Unsafe archive member')
                info = tarfile.TarInfo(name); info.size = len(data); info.mode = 0o644; info.mtime = 0
                archive.addfile(info, io.BytesIO(data))
