#!/usr/bin/env python3
"""Combine reused baselines with any published joint-gradient Red 1/h1 results."""
import argparse
import csv
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
HERE = Path(__file__).resolve().parent
PLAN = HERE/'plan.json'
BASELINE = HERE/'baseline_reference.csv'


def read_json(path):
    return json.loads(Path(path).read_text(encoding='utf-8'))


def read_rows(path):
    with Path(path).open(newline='', encoding='utf-8') as f:
        return list(csv.DictReader(f))


def write_rows(path, rows):
    if not rows:
        raise ValueError('no rows to write')
    fields = list(rows[0])
    with Path(path).open('w', newline='', encoding='utf-8') as f:
        writer = csv.DictWriter(f, fieldnames=fields)
        writer.writeheader()
        writer.writerows(rows)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path)
    args = parser.parse_args()
    plan = read_json(PLAN)
    rows = []
    for row in read_rows(BASELINE):
        rows.append({'result_source': 'reused_baseline', **row})
    package = ROOT/plan['package_root']
    available = []
    active = set(plan.get('active_job_ids', [job['id'] for job in plan['jobs']]))
    missing = []
    inactive_missing = []
    for job in plan['jobs']:
        path = package/'jobs'/job['id']/'aggregate.csv'
        if path.is_file():
            available.append(job['id'])
            for row in read_rows(path):
                rows.append({
                    'result_source': 'joint_gradient',
                    'configuration': job['configuration'],
                    'nominal_pilot_percent': str(job['nominal_pilot_percent']).rstrip('0').rstrip('.'),
                    'source_job': str(path.parent.relative_to(ROOT)),
                    **row,
                })
        else:
            if job['id'] in active:
                missing.append(job['id'])
            else:
                inactive_missing.append(job['id'])
    rows.sort(key=lambda row: (row['configuration'], float(row['snr_db']), row['receiver']))
    if args.output:
        write_rows(args.output, rows)
    print(json.dumps({
        'baseline_rows': sum(1 for row in rows if row['result_source'] == 'reused_baseline'),
        'joint_rows': sum(1 for row in rows if row['result_source'] == 'joint_gradient'),
        'published_joint_jobs': len(available),
        'active_joint_jobs': len(active),
        'missing_joint_jobs': missing,
        'missing_inactive_joint_jobs': inactive_missing,
        'output': str(args.output) if args.output else None,
    }, indent=2))


if __name__ == '__main__':
    main()
