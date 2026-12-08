#!/usr/bin/env python3
"""Publish newly validated two-LFM jobs into an incremental Git package."""
import argparse
import csv
import hashlib
import json
from pathlib import Path
import shutil
import sys
from datetime import datetime, timezone

SCRIPT_DIR = Path(__file__).resolve().parent
sys.path.insert(0, str(SCRIPT_DIR))
from validate import validate  # noqa: E402

JOB_FILES = ('aggregate.csv', 'completion.json', 'config.toml', 'frames.csv', 'manifest.json')
RECEIVER_ORDER = ('standard', 'partial_fft', 'receiver3', 'receiver4')


def sha256(path):
    h = hashlib.sha256()
    with Path(path).open('rb') as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b''):
            h.update(chunk)
    return h.hexdigest()


def read_json(path):
    return json.loads(Path(path).read_text(encoding='utf-8'))


def write_json(path, value):
    Path(path).write_text(json.dumps(value, indent=2) + '\n', encoding='utf-8')


def copy_file(src, dst):
    dst.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(src, dst)


def fmt_float(value):
    if value == '':
        return ''
    return f'{float(value):.12f}'


def trueish(value):
    return str(value).lower() == 'true'


def as_int(value):
    return int(value) if str(value) != '' else 0


def aggregate_rows(rows, keys):
    grouped = {}
    for row in rows:
        key = tuple(row[k] for k in keys)
        g = grouped.setdefault(key, {
            'frames': 0,
            'decoded_frames': 0,
            'decode_errors': 0,
            'total_bits': 0,
            'decoded_bits': 0,
            'bit_errors': 0,
            'exact_frames': 0,
            'delivered_bits': 0,
            'transmit_seconds': 0.0,
        })
        payload_bits = as_int(row['payload_bits'])
        decoded_bits = as_int(row['decoded_bits'])
        bit_errors = as_int(row['bit_errors'])
        g['frames'] += 1
        g['total_bits'] += payload_bits
        g['decoded_bits'] += decoded_bits
        g['bit_errors'] += bit_errors
        g['transmit_seconds'] += float(row['transmit_seconds'])
        if row['status'] == 'decoded':
            g['decoded_frames'] += 1
        else:
            g['decode_errors'] += 1
        if trueish(row['frame_success']):
            g['exact_frames'] += 1
            g['delivered_bits'] += payload_bits
    out = []
    for key, g in grouped.items():
        total = g['total_bits']
        decoded = g['decoded_bits']
        seconds = g['transmit_seconds']
        rec = {k: v for k, v in zip(keys, key)}
        rec.update({
            'frames': g['frames'],
            'decoded_frames': g['decoded_frames'],
            'decode_errors': g['decode_errors'],
            'total_bits': total,
            'decoded_bits': decoded,
            'bit_errors': g['bit_errors'],
            'decoded_ber': '' if decoded == 0 else g['bit_errors'] / decoded,
            'ber_lower': 0.0 if total == 0 else g['bit_errors'] / total,
            'ber_upper': 0.0 if total == 0 else (g['bit_errors'] + total - decoded) / total,
            'exact_frames': g['exact_frames'],
            'psr': 0.0 if g['frames'] == 0 else g['exact_frames'] / g['frames'],
            'delivered_bits': g['delivered_bits'],
            'transmit_seconds': seconds,
            'payload_goodput_bps': 0.0 if seconds == 0 else g['delivered_bits'] / seconds,
        })
        out.append(rec)
    return out


def sort_key(row):
    parts = []
    for name in ('configuration', 'job_id', 'capture', 'hydrophone', 'snr_db', 'receiver'):
        if name in row:
            value = row[name]
            if name in ('capture', 'hydrophone'):
                value = int(value)
            if name == 'snr_db':
                value = float(value)
            if name == 'receiver':
                value = RECEIVER_ORDER.index(value) if value in RECEIVER_ORDER else 99
            parts.append(value)
    return tuple(parts)


def write_csv(path, rows, fieldnames):
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open('w', newline='', encoding='utf-8') as f:
        w = csv.DictWriter(f, fieldnames=fieldnames)
        w.writeheader()
        for row in rows:
            serial = {}
            for k in fieldnames:
                v = row.get(k, '')
                if isinstance(v, float):
                    serial[k] = f'{v:.12f}'
                else:
                    serial[k] = v
            w.writerow(serial)


def job_dirs(package_root):
    jobs_root = package_root / 'jobs'
    if not jobs_root.exists():
        return []
    return sorted((p for p in jobs_root.iterdir() if (p / 'completion.json').exists()), key=lambda p: p.name)


def build_metadata(run_root, package_root, validation_results, generated_by):
    all_frame_rows = []
    job_summary = []
    inventory = []
    validations = []
    configs = []
    captures = set()
    hydrophones = set()
    snrs = set()
    receivers = set()
    total_trace_files = 0
    total_trace_bytes = 0
    total_acq_failures = 0

    for jdir in job_dirs(package_root):
        jid = jdir.name
        manifest = read_json(jdir / 'manifest.json')
        completion = read_json(jdir / 'completion.json')
        rows = list(csv.DictReader((jdir / 'frames.csv').open(newline='', encoding='utf-8')))
        aggregate = list(csv.DictReader((jdir / 'aggregate.csv').open(newline='', encoding='utf-8')))
        validation = validation_results.get(jid)
        if validation is None:
            validation = validate(run_root / 'results' / jid)
        validations.append({'job_id': jid, **validation})

        configuration = manifest['configuration_id'] if 'configuration_id' in manifest else manifest['configuration']['id'] if isinstance(manifest.get('configuration'), dict) and 'id' in manifest['configuration'] else jid.rsplit('-red', 1)[0]
        if configuration not in configs:
            configs.append(configuration)
        capture = manifest['matrix']['capture']
        hydrophone = manifest['matrix']['hydrophone']
        captures.add(capture)
        hydrophones.add(hydrophone)
        for snr in manifest['matrix']['snr_db']:
            snrs.add(float(snr))
        for receiver in manifest['matrix']['receivers']:
            receivers.add(receiver)
        trace_root = run_root / 'results' / jid / 'traces'
        trace_files = list(trace_root.rglob('*.json')) if trace_root.exists() else []
        trace_bytes = sum(p.stat().st_size for p in trace_files)
        total_trace_files += len(trace_files)
        total_trace_bytes += trace_bytes
        total_acq_failures += int(completion.get('acquisition_failures', 0))
        inventory.append({
            'job_id': jid,
            'external_trace_files': len(trace_files),
            'external_trace_bytes': trace_bytes,
            'external_trace_root': str(trace_root),
            'published_trace_policy': 'omitted_from_git_package',
        })
        job_summary.append({
            'job_id': jid,
            'configuration': configuration,
            'capture': capture,
            'hydrophone': hydrophone,
            'pilot_fraction': manifest['geometry']['ofdm_pilot_fraction'],
            'payload_bits': manifest['geometry']['payload_bits'],
            'frame_rows': completion['frame_rows'],
            'aggregate_rows': completion['aggregate_rows'],
            'acquisition_failures': completion['acquisition_failures'],
            'status': completion['status'],
            'finished_utc': completion.get('finished_utc', ''),
            'frames_sha256': completion['frames_sha256'],
            'aggregate_sha256': completion['aggregate_sha256'],
            'manifest_sha256': completion['manifest_sha256'],
            'trace_files_retained_externally': len(trace_files),
            'trace_bytes_retained_externally': trace_bytes,
        })
        for row in rows:
            row = dict(row)
            row['job_id'] = jid
            row['configuration'] = configuration
            row['pilot_fraction'] = f"{manifest['geometry']['ofdm_pilot_fraction']:.12f}"
            all_frame_rows.append(row)

    job_summary.sort(key=sort_key)
    inventory.sort(key=lambda r: r['job_id'])
    write_csv(package_root / 'job_summary.csv', job_summary,
              ['job_id', 'configuration', 'capture', 'hydrophone', 'pilot_fraction', 'payload_bits',
               'frame_rows', 'aggregate_rows', 'acquisition_failures', 'status', 'finished_utc',
               'frames_sha256', 'aggregate_sha256', 'manifest_sha256',
               'trace_files_retained_externally', 'trace_bytes_retained_externally'])
    write_csv(package_root / 'external_evidence_inventory.csv', inventory,
              ['job_id', 'external_trace_files', 'external_trace_bytes', 'external_trace_root', 'published_trace_policy'])

    metric_fields = ['frames', 'decoded_frames', 'decode_errors', 'total_bits', 'decoded_bits', 'bit_errors',
                     'decoded_ber', 'ber_lower', 'ber_upper', 'exact_frames', 'psr', 'delivered_bits',
                     'transmit_seconds', 'payload_goodput_bps']
    for rel, keys in [
        ('overall_summary.csv', ['configuration', 'pilot_fraction', 'receiver']),
        ('per_path_summary.csv', ['job_id', 'configuration', 'capture', 'hydrophone', 'pilot_fraction', 'receiver']),
        ('snr_summary.csv', ['configuration', 'pilot_fraction', 'snr_db', 'receiver']),
        ('per_path_snr_summary.csv', ['job_id', 'configuration', 'capture', 'hydrophone', 'pilot_fraction', 'snr_db', 'receiver']),
    ]:
        rows = sorted(aggregate_rows(all_frame_rows, keys), key=sort_key)
        write_csv(package_root / rel, rows, keys + metric_fields)

    acq_rows = []
    for jid in sorted({r['job_id'] for r in all_frame_rows}):
        selected = [r for r in all_frame_rows if r['job_id'] == jid]
        cases = {}
        for row in selected:
            key = (row['frame'], row['snr_db'])
            cases[key] = trueish(row['acquired'])
        paired = len(cases)
        failures = sum(1 for ok in cases.values() if not ok)
        sample = selected[0]
        acq_rows.append({
            'job_id': jid,
            'configuration': sample['configuration'],
            'capture': sample['capture'],
            'hydrophone': sample['hydrophone'],
            'pilot_fraction': sample['pilot_fraction'],
            'paired_cases': paired,
            'acquired_cases': paired - failures,
            'acquisition_failures': failures,
            'acquisition_failure_rate': 0.0 if paired == 0 else failures / paired,
        })
    write_csv(package_root / 'acquisition_summary.csv', acq_rows,
              ['job_id', 'configuration', 'capture', 'hydrophone', 'pilot_fraction', 'paired_cases',
               'acquired_cases', 'acquisition_failures', 'acquisition_failure_rate'])

    validation_lines = []
    for item in sorted(validations, key=lambda r: r['job_id']):
        validation_lines.append(json.dumps(item, sort_keys=True))
    (package_root / 'validation.log').write_text('\n'.join(validation_lines) + ('\n' if validation_lines else ''), encoding='utf-8')

    queue = read_json(run_root / 'queue.json') if (run_root / 'queue.json').exists() else {}
    published_jobs = [p.name for p in job_dirs(package_root)]
    total_frame_rows = sum(int(r['frame_rows']) for r in job_summary)
    total_agg_rows = sum(int(r['aggregate_rows']) for r in job_summary)
    paired_cases = total_frame_rows // 4
    verification = {
        'schema_version': 1,
        'generated_utc': datetime.now(timezone.utc).replace(microsecond=0).isoformat(),
        'generated_by_machine': generated_by,
        'external_run_root': str(run_root),
        'source_commit': queue.get('source_commit'),
        'source_dirty_state': queue.get('source_dirty_state'),
        'queue_status': queue.get('status'),
        'job_status_counts': {status: sum(1 for j in queue.get('jobs', []) if j.get('status') == status)
                              for status in sorted({j.get('status') for j in queue.get('jobs', [])})},
        'published_jobs': published_jobs,
        'published_job_count': len(published_jobs),
        'expected_job_count': len(queue.get('jobs', [])),
        'incremental_policy': 'publish each validated job as it finishes; final plots are regenerated after all required h1/h2/h3 fixed outputs are present',
        'checks': {
            'all_published_jobs_validated': all(v.get('status') == 'validated' for v in validations),
            'frame_rows_match_jobs': total_frame_rows == 3008 * len(published_jobs),
            'aggregate_rows_match_jobs': total_agg_rows == 64 * len(published_jobs),
            'trace_files_omitted_from_git_package': True,
            'sha256sums_present': False,
        },
        'observed': {
            'frame_rows': total_frame_rows,
            'aggregate_rows': total_agg_rows,
            'paired_cases': paired_cases,
            'receiver_evaluations': total_frame_rows,
            'acquisition_failures': total_acq_failures,
            'captures': sorted(captures),
            'hydrophones': sorted(hydrophones),
            'configurations': configs,
            'snr_db': sorted(snrs),
            'receivers': sorted(receivers),
            'external_trace_files': total_trace_files,
            'external_trace_bytes': total_trace_bytes,
        },
        'overall_status': 'complete' if queue.get('status') == 'complete' and len(published_jobs) == len(queue.get('jobs', [])) else 'partial',
    }
    write_json(package_root / 'verification.json', verification)

    readme = make_readme(package_root.name, verification, job_summary)
    (package_root / 'README.md').write_text(readme, encoding='utf-8')
    (package_root / '.gitattributes').write_text('* -text whitespace=-blank-at-eol,-blank-at-eof,-space-before-tab\n*.csv -diff\n*.json -diff\n*.log -diff\n', encoding='utf-8')

    write_sha256sums(package_root)
    verification = read_json(package_root / 'verification.json')
    verification['checks']['sha256sums_present'] = True
    write_json(package_root / 'verification.json', verification)
    write_sha256sums(package_root)
    return verification


def make_readme(package_name, verification, job_summary):
    observed = verification['observed']
    configs = observed.get('configurations', [])
    hydrophones = observed.get('hydrophones', [])
    nfft_values = sorted({cfg.split('-', 1)[0].replace('n', 'N=') for cfg in configs if cfg.startswith('n')})
    nfft_text = ', '.join(nfft_values) if nfft_values else 'the configured N values'
    hydrophone_text = ', '.join(str(h) for h in hydrophones) if hydrophones else 'the configured hydrophone'
    machine = verification.get('generated_by_machine', 'the publishing machine')
    lines = [
        f'# {package_name}',
        '',
        f'This package is an incremental two-LFM publication generated by {machine}.',
        f'It contains {nfft_text} jobs for hydrophone {hydrophone_text}.',
        'Each commit adds newly validated jobs while the local launcher continues running the remaining queue.',
        '',
        'Coverage:',
        '',
        f"- Published jobs: {verification['published_job_count']}/{verification['expected_job_count']}.",
        f"- Paired received cases: {verification['observed']['paired_cases']}.",
        f"- Receiver evaluations and frame rows: {verification['observed']['receiver_evaluations']}.",
        f"- Aggregate rows: {verification['observed']['aggregate_rows']}.",
        f"- Acquisition failures in published jobs: {verification['observed']['acquisition_failures']}.",
        '',
        'Published jobs:',
        '',
    ]
    for row in job_summary:
        lines.append(f"- `{row['job_id']}`: {row['frame_rows']} frame rows, {row['aggregate_rows']} aggregate rows, {row['acquisition_failures']} acquisition failures.")
    lines.extend([
        '',
        'The committed package includes per-job `frames.csv`, `aggregate.csv`, `manifest.json`, `completion.json`, `config.toml`, job logs, summary tables, `queue.json`, `setup.log`, validation output and checksums. The per-frame trace JSON files and frozen source copy stay in the external run root; `external_evidence_inventory.csv` records the omitted trace locations and byte counts.',
        '',
        'Final BER/PSR plots for the fixed PDF should be regenerated after the h1, h2 and h3 fixed outputs are all published and pulled.',
        '',
    ])
    return '\n'.join(lines)


def write_sha256sums(package_root):
    files = sorted(p for p in package_root.rglob('*') if p.is_file() and p.name != 'SHA256SUMS')
    with (package_root / 'SHA256SUMS').open('w', encoding='utf-8', newline='') as f:
        for p in files:
            rel = p.relative_to(package_root).as_posix()
            f.write(f'{sha256(p)}  {rel}\n')


def publish(run_root, package_root, jobs, generated_by):
    queue = read_json(run_root / 'queue.json')
    queue_jobs = {j['id']: j for j in queue.get('jobs', [])}
    if jobs:
        selected = jobs
    else:
        selected = [j['id'] for j in queue.get('jobs', []) if j.get('status') == 'validated']
    new_jobs = []
    validation_results = {}
    for jid in selected:
        if jid not in queue_jobs:
            raise SystemExit(f'job {jid} is not in queue.json')
        if queue_jobs[jid].get('status') != 'validated':
            continue
        src = run_root / 'results' / jid
        if not src.exists():
            raise SystemExit(f'missing external job directory: {src}')
        target = package_root / 'jobs' / jid
        src_completion = src / 'completion.json'
        dst_completion = target / 'completion.json'
        if dst_completion.exists() and sha256(src_completion) == sha256(dst_completion):
            continue
        validation_results[jid] = validate(src)
        for name in JOB_FILES:
            copy_file(src / name, target / name)
        log = run_root / f'{jid}.log'
        if log.exists():
            copy_file(log, package_root / 'logs' / f'{jid}.log')
        new_jobs.append(jid)
    if not new_jobs:
        return {'status': 'no_new_jobs', 'published_jobs': [], 'package_root': str(package_root)}
    copy_file(run_root / 'queue.json', package_root / 'queue.json')
    if (run_root / 'setup.log').exists():
        copy_file(run_root / 'setup.log', package_root / 'setup.log')
    verification = build_metadata(run_root, package_root, validation_results, generated_by)
    return {'status': 'published', 'published_jobs': new_jobs, 'package_root': str(package_root), 'verification': verification}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--run-root', required=True)
    parser.add_argument('--package-root', required=True)
    parser.add_argument('--machine', default='DESKTOP-BIIAJA2')
    parser.add_argument('--jobs', default='', help='comma-separated job ids; defaults to all validated jobs not yet packaged')
    args = parser.parse_args()
    jobs = [x.strip() for x in args.jobs.split(',') if x.strip()]
    result = publish(Path(args.run_root), Path(args.package_root), jobs, args.machine)
    print(json.dumps(result, indent=2))


if __name__ == '__main__':
    main()
