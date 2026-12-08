#!/usr/bin/env python3
"""Authenticate REBECCA archives and rebuild summaries/plots from saved results."""
import argparse
from collections import Counter, defaultdict
import csv
import hashlib
import io
import itertools
import json
from pathlib import Path
import statistics
import sys
try:
    import tomllib
except ModuleNotFoundError:
    import tomli as tomllib

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT.parent / 'variants'))
from archive import Archive

RUNS = {h: f'rebecca-fast-full-red-h{h}-curve-001-a{3 if h == 1 else 1}' for h in (1, 2, 3)}
BITS = {'p025': 2284, 'p05': 2024, 'p15': 1004}
HASH_FIELDS = ('payload_sha256', 'transmitted_sha256', 'replayed_sha256',
               'noise_sha256', 'received_sha256', 'corrected_sha256')
PIN = '037f55eb0d5b610a768730beeb2d1241c036a6e3898a432f160f6aa784baa990'
SEAL = ROOT / 'SHA256SUMS'


def require(condition, message):
    if not condition:
        raise ValueError(message)


def truth(value):
    require(str(value).lower() in ('true', 'false'), 'Invalid Boolean: ' + str(value))
    return str(value).lower() == 'true'


def rows(raw):
    return list(csv.DictReader(io.StringIO(raw.decode())))


def toml(a, key, expected=None):
    return tomllib.loads(a.read(key, expected).decode())


def cell(r):
    return r['pilot_id'], int(r['capture']), int(r['hydrophone']), float(r['snr_db'])


def csv_bytes(data):
    out = io.StringIO(newline='')
    writer = csv.DictWriter(out, fieldnames=list(data[0]), lineterminator='\n')
    writer.writeheader()
    writer.writerows(data)
    return out.getvalue().encode()


def aggregate(data, fields):
    groups = defaultdict(list)
    for r in data:
        groups[tuple(r[f] for f in fields)].append(r)
    result = []
    for key, group in sorted(groups.items()):
        r = dict(zip(fields, key))
        for field in ('frames', 'payload_errors', 'payload_bits', 'exact_frames', 'strict_accepted_frames'):
            r[field] = sum(x[field] for x in group)
        r['payload_ber'] = r['payload_errors'] / r['payload_bits']
        result.append(r)
    return result


def audit_campaign(a, name):
    prefix = 'consolidated/runs/' + name + '/'
    conf = toml(a, prefix + 'campaign.toml')
    done = toml(a, prefix + 'campaign_completion.toml')
    frame_rows = rows(a.read(prefix + 'frames.csv', done['frames_sha256']))
    native = rows(a.read(prefix + 'aggregate.csv', done['aggregate_sha256']))
    a.read(prefix + 'frozen_sha256.csv', done['frozen_lock_sha256'])
    decoder = conf['decoder']
    a.read(prefix + conf['paths']['frozen_runtime'] + '/' + decoder['source_file'], decoder['source_sha256'])
    require(len(frame_rows) == done['completed_cases'], name + ': frame count')
    require(len({r['case_id'] for r in frame_rows}) == len(frame_rows), name + ': duplicate case')
    groups = defaultdict(list)
    eligible = []
    for r in frame_rows:
        require(r['pilot_id'] in BITS and int(r['payload_bits']) == BITS[r['pilot_id']], name + ': payload length')
        require(r['configuration'] == 'n1024-' + r['pilot_id'], name + ': configuration')
        require(int(r['hydrophone']) == conf['population']['hydrophone'], name + ': hydrophone')
        require(int(r['frame']) in range(1, 48), name + ': frame index')
        groups[cell(r)].append(r)
        if truth(r['ber_eligible']):
            require(int(r['decoded_bits']) == int(r['payload_bits']), name + ': eligible denominator')
            require(0 <= int(r['payload_errors']) <= int(r['decoded_bits']), name + ': error count')
            eligible.append(r)
    require(len(eligible) == done['eligible_cases'], name + ': eligible count')
    require(len({cell(r) for r in native}) == len(native), name + ': duplicate aggregate cell')
    require(set(groups) == {cell(r) for r in native}, name + ': aggregate coverage')
    complete_cells = 0
    points = []
    for r in native:
        group = groups[cell(r)]
        valid = [x for x in group if truth(x['ber_eligible'])]
        complete = len(group) == len(valid) == 47
        require(truth(r['complete_cell']) == complete, name + ': complete cell')
        complete_cells += complete
        errors = sum(int(x['payload_errors']) for x in valid)
        bits = sum(int(x['decoded_bits']) for x in valid)
        strict = sum(truth(x['strict_accepted']) for x in valid)
        require(int(r['completed_frames']) == len(group), name + ': aggregate completed')
        require(int(r['eligible_frames']) == len(valid), name + ': aggregate eligible')
        require(int(r['payload_bit_errors']) == errors and int(r['decoded_bits']) == bits,
                name + ': aggregate numerator/denominator')
        require(int(r['strict_accepted_frames']) == strict, name + ': acceptance count')
        if r['payload_ber']:
            require(bits > 0 and abs(float(r['payload_ber']) - errors / bits) < 1e-14,
                    name + ': aggregate BER')
        if complete:
            points.append(dict(hydrophone=cell(r)[2], pilot_id=r['pilot_id'], capture=cell(r)[1],
                               snr_db=cell(r)[3], frames=len(valid), payload_errors=errors,
                               payload_bits=bits, exact_frames=sum(int(x['payload_errors']) == 0 for x in valid),
                               strict_accepted_frames=strict))
    require(complete_cells == done['complete_cells'], name + ': complete-cell total')
    report = dict(run=name, display_label=conf.get('display_label', name), status=done['status'],
                  hydrophone=conf['population']['hydrophone'], completed_cases=len(frame_rows),
                  eligible_cases=len(eligible), expected_cases=done['expected_cases'],
                  complete_cells=complete_cells, expected_cells=done['expected_cells'],
                  ber_complete=done['ber_complete'], decoder_source=decoder['source_file'],
                  decoder_sha256=decoder['source_sha256'],
                  eligible_payload_errors=sum(int(r['payload_errors']) for r in eligible),
                  eligible_payload_bits=sum(int(r['decoded_bits']) for r in eligible),
                  exact_frames=sum(int(r['payload_errors']) == 0 for r in eligible),
                  strict_accepted_frames=sum(truth(r['strict_accepted']) for r in eligible))
    if name in RUNS.values():
        require(decoder['source_sha256'] == PIN and done['ber_complete'], name + ': complete fast-full source')
        require(set(groups) == set(itertools.product(BITS, range(1, 5), [report['hydrophone']], range(0, 31, 2))),
                name + ': full condition grid')
        for group in groups.values():
            require({int(r['frame']) for r in group} == set(range(1, 48)), name + ': frame coverage')
        reference = rows(a.read(prefix + conf['paths']['reference_index'],
                                conf['provenance']['reference_index_sha256']))
        index = {r['case_id']: r for r in reference}
        require(len(index) == len(reference) and set(index) == {r['case_id'] for r in frame_rows},
                name + ': reference coverage')
        matches = {f: sum(r[f] == index[r['case_id']][f] for r in frame_rows) for f in HASH_FIELDS}
        require(all(n == len(frame_rows) for n in matches.values()), name + ': reference sample mismatch')
        report['reference_identity_matches'] = matches
    return report, points


def audit_benchmark(a):
    prefix = ('consolidated/runtime/experiments/rebecca_fast_exact_01/results/'
              'red_anchor_analytic_structured_paired6_20261124T143600Z/')
    done = toml(a, prefix + 'completion.toml')
    verified, omitted = [], []
    for path, digest in done['artifact_hashes'].items():
        if prefix + path in a.entries:
            a.read(prefix + path, digest)
            verified.append(path)
        else:
            omitted.append(path)
    measured = rows(a.read(prefix + 'runs.csv'))
    require(len(measured) == 12 and done['status'] == 'passed', 'Benchmark completion')
    require(len({r['payload_sha256'] for r in measured}) == 1, 'Benchmark payload identity')
    require(all(int(r['payload_errors']) == 0 for r in measured), 'Benchmark payload errors')
    pairs = {(int(r['pair']), r['arm']): r for r in measured}
    require(set(pairs) == set(itertools.product(range(1, 7), ('old', 'fast'))), 'Benchmark pairs')
    ratios = [float(pairs[p, 'old']['end_to_end_seconds']) / float(pairs[p, 'fast']['end_to_end_seconds'])
              for p in range(1, 7)]
    return dict(status=done['status'], measured_calls=len(measured), pairs=6,
                median_paired_end_to_end_speedup=statistics.median(ratios),
                fast_wins=sum(r > 1 for r in ratios), verified_artifacts=verified,
                excluded_binary_artifacts=omitted)


def collect(a):
    count = a.verify()
    external = {r['path']: r for r in a.index['external_locked_artifacts']}
    locked, excluded = 0, 0
    for campaign in a.index['campaigns']:
        prefix = 'consolidated/runs/' + campaign['name'] + '/'
        records = rows(a.read(prefix + 'frozen_sha256.csv'))
        require(len(records) == campaign['locked_files'], 'Source-lock count')
        for r in records:
            key = prefix + 'frozen/' + r['relative_path']
            if key in external:
                require(external[key]['sha256'] == r['sha256'], 'External input pin')
                excluded += 1
            else:
                a.read(key, r['sha256'])
                locked += 1
    for r in a.index['historical_lock_audit']:
        if r['recovered_path']:
            a.read(r['recovered_path'], r['expected_sha256'])
    reports, points = [], []
    for campaign in a.index['campaigns']:
        if campaign['has_terminal_record']:
            report, data = audit_campaign(a, campaign['name'])
            reports.append(report)
            if campaign['name'] in RUNS.values():
                points.extend(data)
    points.sort(key=lambda r: (r['hydrophone'], r['pilot_id'], r['capture'], r['snr_db']))
    tables = {'by_condition.csv': points,
              'summary.csv': aggregate(points, ['hydrophone']),
              'ber_vs_snr.csv': aggregate(points, ['hydrophone', 'snr_db']),
              'ber_vs_snr_by_pilot.csv': aggregate(points, ['hydrophone', 'pilot_id', 'snr_db'])}
    report = dict(archived_files=count, frozen_source_files_verified=locked,
                  frozen_external_inputs_excluded=excluded,
                  historical_locks=dict(Counter(r['status'] for r in a.index['historical_lock_audit'])),
                  campaigns=reports, analytic_cccp_benchmark=audit_benchmark(a))
    return tables, report


def render(tables, out):
    import matplotlib
    matplotlib.use('Agg')
    import matplotlib.pyplot as plt
    colors = ['#1261a0', '#c45600', '#278447']
    figures = out / 'figures'
    figures.mkdir()

    def line(ax, data, label, color):
        data = sorted(data, key=lambda r: r['snr_db'])
        positive = [r for r in data if r['payload_errors']]
        zero = [r for r in data if not r['payload_errors']]
        ax.semilogy([r['snr_db'] for r in positive], [r['payload_ber'] for r in positive],
                    'o-', color=color, label=label, markersize=3.8)
        if zero:
            ax.scatter([r['snr_db'] for r in zero], [1 / r['payload_bits'] for r in zero],
                       marker='v', facecolors='none', edgecolors=color, zorder=4)

    def style(ax):
        ax.set_xlabel('SNR (dB)')
        ax.set_ylabel('Payload bit error rate')
        ax.set_xticks(range(0, 31, 5))
        ax.grid(True, which='both', alpha=.23)
        ax.legend(frameon=False)

    def save(fig, name):
        fig.savefig(figures / (name + '.png'), dpi=180)
        fig.savefig(figures / (name + '.pdf'), metadata={'CreationDate': None, 'ModDate': None})
        plt.close(fig)

    fig, ax = plt.subplots(figsize=(8.5, 5.1), layout='constrained')
    for h, color in zip((1, 2, 3), colors):
        line(ax, [r for r in tables['ber_vs_snr.csv'] if r['hydrophone'] == h], f'H{h}', color)
    style(ax)
    ax.set_title('REBECCA (fast-full): complete H1–H3 results\nRed 1–4 · 2.5%, 5%, 15% pilots · N = 1024')
    fig.supxlabel('9,024 cases per hydrophone; BER = total payload errors / total payload bits', fontsize=9)
    save(fig, 'h1_h2_h3_overview')
    for h in (1, 2, 3):
        fig, axes = plt.subplots(1, 3, figsize=(13.2, 4.4), sharey=True, layout='constrained')
        for ax, (pilot, label), color in zip(axes, [('p025', '2.5% pilots'), ('p05', '5% pilots'), ('p15', '15% pilots')], colors):
            line(ax, [r for r in tables['ber_vs_snr_by_pilot.csv'] if r['hydrophone'] == h and r['pilot_id'] == pilot],
                 f'H{h}', color)
            style(ax)
            ax.set_title(label)
        fig.suptitle(f'REBECCA (fast-full), H{h} · Red 1–4 · 47 frames per capture and SNR')
        fig.supxlabel('Open downward triangles: zero observed errors, shown at 1 / scored bits (plotting location only).', fontsize=9)
        save(fig, f'h{h}_by_pilot')


def inventory(a, report):
    prefix = 'consolidated/runtime/experiments/'
    groups = defaultdict(list)
    for key in a.entries:
        if key.startswith(prefix):
            groups[key[len(prefix):].split('/')[0]].append(key)
    lines = ['# REBECCA archive inventory', '',
             'Original directory names identify the variants and experiments. Counts describe retained files;',
             'a completion-record count includes every recorded outcome. Open the record for its status.', '',
             '## Development source and experiments', '',
             '| Original directory | Files | Completion records |', '| --- | ---: | ---: |']
    for name, keys in sorted(groups.items()):
        link = 'archive/' + prefix + name + '/'
        completions = sum(Path(k).name in ('completion.toml', 'completion.json', 'campaign_completion.toml') for k in keys)
        lines.append(f'| [{name}]({link}) | {len(keys)} | {completions} |')
    lines += ['', '## Frozen campaigns', '',
              '| Run | Locked text sources | External binary inputs | Recorded coverage |',
              '| --- | ---: | ---: | --- |']
    reports = {r['run']: r for r in report['campaigns']}
    for run in a.index['campaigns']:
        name = run['name']
        excluded = sum(r['path'].startswith('consolidated/runs/' + name + '/')
                       for r in a.index['external_locked_artifacts'])
        r = reports.get(name)
        coverage = (f"{r['status']}; {r['completed_cases']:,} completed, {r['eligible_cases']:,} eligible; "
                    f"{r['complete_cells']}/{r['expected_cells']} complete cells") if r else 'Prepared attempt; no terminal frame table'
        lines.append(f"| [{name}](archive/consolidated/runs/{name}/) | {run['locked_files'] - excluded} | {excluded} | {coverage} |")
    lines += ['', '## Earlier anchor snapshots', '']
    for root in a.index['source_roots']:
        if root['prefix'].startswith('anchors/'):
            lines.append(f"- [{root['prefix'].split('/')[-1]}](archive/{root['prefix']}/)")
    lines += ['', '## Historical source locks', '',
              'The exact byte mappings are in [SOURCE_INDEX.json](SOURCE_INDEX.json), under `historical_lock_audit`.', '',
              '| Disposition | Entries |', '| --- | ---: |']
    for status, count in sorted(report['historical_locks'].items()):
        lines.append(f'| `{status}` | {count} |')
    lines += ['', 'The unavailable historical revision is:', '']
    for r in a.index['historical_lock_audit']:
        if r['status'] == 'unrecovered_revision':
            lines.append(f"- `{r['lock']}`: `{r['original_path']}`; SHA-256 `{r['expected_sha256']}`.")
    return '\n'.join(lines) + '\n'


def seal(check=False):
    paths = sorted(p for p in ROOT.rglob('*') if p.is_file() and p != SEAL and '__pycache__' not in p.parts)
    actual = {str(p.relative_to(ROOT)): hashlib.sha256(p.read_bytes()).hexdigest() for p in paths}
    if check:
        expected = {line.split('  ', 1)[1]: line.split('  ', 1)[0] for line in SEAL.read_text().splitlines()}
        require(actual == expected, 'Release file inventory or digest changed')
    else:
        SEAL.write_text(''.join(f'{digest}  {path}\n' for path, digest in actual.items()))
    return len(paths)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--check', action='store_true')
    p.add_argument('--seal', action='store_true', help='seal an intentional release update')
    p.add_argument('--output', type=Path, help='new output directory for tables/plots or extraction')
    p.add_argument('--extract', choices=list(RUNS.values()), help='extract one complete campaign and source tree')
    args = p.parse_args()
    if args.seal:
        print('Sealed', seal(), 'files.')
        return
    a = Archive(ROOT)
    if args.extract:
        require(args.output is not None, '--extract needs --output')
        prefix = 'consolidated/runs/' + args.extract + '/'
        args.output.mkdir(parents=True, exist_ok=False)
        for key in a.entries:
            if key.startswith(prefix):
                target = (args.output / key[len(prefix):]).resolve()
                require(target.is_relative_to(args.output.resolve()), 'Extraction path escapes output')
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(a.read(key))
        print('Extracted', args.extract, 'to', args.output, '; external inputs are listed in SOURCE_INDEX.json.')
        return
    tables, report = collect(a)
    if args.check:
        for name, data in tables.items():
            require((ROOT / 'data' / name).read_bytes() == csv_bytes(data), 'Generated table changed: ' + name)
        require(json.loads((ROOT / 'VALIDATION.json').read_text()) == report, 'Validation report changed')
        require((ROOT / 'INVENTORY.md').read_text() == inventory(a, report), 'Inventory changed')
        print('Verified', seal(check=True), 'release files; all saved campaign aggregates and source pins checked.')
    elif args.output:
        args.output.mkdir(parents=True, exist_ok=False)
        (args.output / 'data').mkdir()
        for name, data in tables.items():
            (args.output / 'data' / name).write_bytes(csv_bytes(data))
        (args.output / 'VALIDATION.json').write_text(json.dumps(report, indent=2, sort_keys=True) + '\n')
        (args.output / 'INVENTORY.md').write_text(inventory(a, report))
        render(tables, args.output)
        print(json.dumps(report, indent=2, sort_keys=True))
    else:
        p.error('Choose --check, --seal, --output, or --extract RUN --output DIR')


if __name__ == '__main__':
    main()
