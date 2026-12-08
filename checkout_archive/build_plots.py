#!/usr/bin/env python3
"""Build historical N1024R5 tables and figures from authenticated archive files.

Python 3.10+; Matplotlib is needed only to draw figures. --check is read-only.
Only top-level completed jobs in this checkout are included, never ZIP copies.
"""
import argparse
from collections import defaultdict
import csv
import hashlib
import io
import itertools
import json
from pathlib import Path
import re

from snapshot import Snapshot, ROOT

RECEIVERS = ('standard', 'partial_fft', 'receiver3', 'receiver4', 'receiver5')
LABELS = ('Standard', 'Partial FFT', 'Receiver 3', 'Receiver 4', 'Receiver 5')
COLORS = ('#2467a7', '#dc781b', '#8352a1', '#00988a', '#c43f68')
MARKERS = ('o', 's', '^', 'D', 'v')
PILOTS = ('p025', 'p05', 'p075', 'p12', 'p15')
PERCENT = (2.5, 5, 7.5, 12, 15)
BITS = (6424, 5696, 4996, 3708, 2840)
SNR = tuple(range(0, 21, 2))
HASH_FIELDS = ('payload_sha256', 'transmitted_sha256', 'received_sha256',
               'corrected_sha256', 'noise_sha256', 'replayed_sha256')
COUNTS = ('frames', 'total_bits', 'bit_errors', 'exact_frames')
JOB = re.compile(r'experiments/n1024r5/results/h([123])/jobs/'
                 r'n1024r5-n1024-(p025|p05|p075|p12|p15)-red([1-4])-h\1/completion.json')
DEFAULT_OUTPUT = ROOT / 'plots'


def require(test, message):
    if not test:
        raise ValueError(message)


def sha(raw):
    return hashlib.sha256(raw).hexdigest()


def rows(raw):
    return list(csv.DictReader(io.StringIO(raw.decode('utf-8-sig'), newline='')))


def validate_job(manifest, completion, frames, aggregates, h, pilot, capture):
    """Recompute every plotted aggregate and verify paired receiver inputs."""
    matrix = manifest['matrix']
    config = manifest['configuration']
    modem, campaign = config['modem'], config['campaign']
    bits = BITS[PILOTS.index(pilot)]
    require(manifest['study'] == 'n1024r5' and manifest['scope'] == 'full', 'Wrong study/scope')
    require(matrix['capture'] == capture and matrix['hydrophone'] == h, 'Wrong job identity')
    require(tuple(matrix['receivers']) == RECEIVERS, 'Receiver list changed')
    require(matrix['frame_indices'] == list(range(1, 48)) and tuple(matrix['snr_db']) == SNR,
            'Unexpected case grid')
    require((modem['nc'], modem['np'], modem['ldpc_k'], modem['ldpc_n'],
             modem['frame_ofdm_symbols']) == (1024, 384, 7140, 28560, 14), 'Modem configuration changed')
    require(campaign['payload_bits'] == bits and campaign['frames'] == 47, 'Payload/frames changed')
    require(campaign['pilot_fraction_reference'] == 'coded_bits', 'Pilot definition changed')
    require(abs(campaign['pilot_fraction'] - (7140 - bits - 16) / 28560) < 1e-12,
            'Pilot fraction mismatch')
    require(completion['status'] == 'complete' and completion['acquisition_failures'] == 0,
            'Incomplete job or failed acquisition')
    require(len(frames) == matrix['frame_rows'] == completion['frame_rows'] == 2585,
            'Frame row count mismatch')
    grouped, identities, seen = defaultdict(list), {}, set()
    for row in frames:
        snr, frame, receiver = float(row['snr_db']), int(row['frame']), row['receiver']
        key = (snr, frame, receiver)
        require(key not in seen, 'Duplicate frame case')
        seen.add(key)
        require(int(row['capture']) == capture and int(row['hydrophone']) == h, 'Wrong frame identity')
        require(row['status'] == 'decoded' and row['acquired'] == 'true', 'Unscored frame')
        require(int(row['payload_bits']) == int(row['decoded_bits']) == bits, 'Incomplete payload scoring')
        errors = int(row['bit_errors'])
        require(0 <= errors <= bits, 'Invalid bit-error count')
        require(row['frame_success'] == str(errors == 0).lower(), 'Exact-frame flag mismatch')
        identity = tuple(row[field] for field in HASH_FIELDS)
        require(all(re.fullmatch('[0-9a-f]{64}', value) for value in identity), 'Missing sample hash')
        require(identities.setdefault((snr, frame), identity) == identity, 'Receiver sample mismatch')
        grouped[(snr, receiver)].append(row)
    expected = set(itertools.product(SNR, range(1, 48), RECEIVERS))
    require(seen == expected, 'Missing or unexpected frame case')
    require(len(aggregates) == completion['aggregate_rows'] == 55, 'Aggregate row count mismatch')
    points, seen_aggregate = [], set()
    for row in aggregates:
        key = (float(row['snr_db']), row['receiver'])
        require(key not in seen_aggregate and key in grouped, 'Duplicate or unexpected aggregate')
        seen_aggregate.add(key)
        group = grouped[key]
        counts = dict(frames=len(group), total_bits=sum(int(r['decoded_bits']) for r in group),
                      bit_errors=sum(int(r['bit_errors']) for r in group),
                      exact_frames=sum(r['frame_success'] == 'true' for r in group))
        require(all(int(row[k]) == v for k, v in counts.items()), 'Aggregate differs from frame records')
        require(int(row['capture']) == capture and int(row['hydrophone']) == h, 'Wrong aggregate identity')
        require(int(row['decoded_frames']) == counts['frames'] and int(row['decode_errors']) == 0
                and int(row['decoded_bits']) == counts['total_bits'], 'Aggregate scoring mismatch')
        require(abs(float(row['decoded_ber']) - counts['bit_errors'] / counts['total_bits']) < 1e-12,
                'Aggregate BER mismatch')
        points.append(dict(hydrophone=h, pilot=pilot, nominal_pilot_percent=PERCENT[PILOTS.index(pilot)],
                           actual_pilot_fraction=campaign['pilot_fraction'], capture=capture,
                           snr_db=int(key[0]), receiver=key[1], **counts,
                           payload_ber=counts['bit_errors'] / counts['total_bits']))
    require(seen_aggregate == set(grouped), 'Missing aggregate condition')
    return points


def collect():
    snapshot = Snapshot()
    provenance = {}

    def read(path):
        raw = snapshot.read(snapshot.by_path[path])
        provenance[path] = sha(raw)
        return raw

    plan = json.loads(read('experiments/n1024r5/plan.json'))
    require(tuple(plan['configurations']) == tuple('n1024-' + p for p in PILOTS)
            and tuple(plan['nominal_pilot_percent']) == PERCENT, 'Plan pilot grid changed')
    require(plan['receiver_evaluations'] == 60 * 2585, 'Plan coverage changed')
    points, jobs = [], set()
    for path in sorted(snapshot.by_path):
        match = JOB.fullmatch(path)
        if not match:
            continue
        h, pilot, capture = int(match[1]), match[2], int(match[3])
        key = (h, pilot, capture)
        require(key not in jobs, 'Duplicate job')
        jobs.add(key)
        directory = path.rsplit('/', 1)[0]
        completion = json.loads(read(path))
        contents = {}
        for stem, suffix in (('aggregate', 'csv'), ('frames', 'csv'), ('manifest', 'json')):
            raw = read(f'{directory}/{stem}.{suffix}')
            require(sha(raw) == completion[stem + '_sha256'], 'Completion hash mismatch: ' + directory)
            contents[stem] = rows(raw) if suffix == 'csv' else json.loads(raw)
        manifest = contents['manifest']
        require(sha(read(directory + '/config.toml')) == manifest['configuration_sha256'],
                'Configuration hash mismatch')
        validation = json.loads(read(directory + '/validation.json'))
        require(validation['status'] == 'validated' and validation['scope'] == 'full'
                and validation['completion_sha256'] == provenance[path], 'Validation receipt mismatch')
        require(validation['runtime_sha256'] == plan['runtime_sha256'], 'Runtime receipt mismatch')
        points.extend(validate_job(manifest, completion, contents['frames'], contents['aggregate'],
                                   h, pilot, capture))
    require([sum(key[0] == h for key in jobs) for h in (1, 2, 3)] == [13, 18, 10],
            'Historical snapshot coverage changed')
    coverage = [dict(hydrophone=h, pilot=p, nominal_pilot_percent=PERCENT[PILOTS.index(p)],
                     capture=c, status='complete' if (h, p, c) in jobs else 'unavailable')
                for h, p, c in itertools.product((1, 2, 3), PILOTS, range(1, 5))]
    points.sort(key=lambda r: (r['hydrophone'], PILOTS.index(r['pilot']), r['capture'],
                               r['snr_db'], RECEIVERS.index(r['receiver'])))
    return points, coverage, dict(source_commit=snapshot.source['source_commit'],
                                  inventory_sha256=snapshot.source['inventory_sha256'], inputs=provenance)


def aggregate(points, keys):
    groups = defaultdict(list)
    for point in points:
        groups[tuple(point[k] for k in keys)].append(point)
    output = []
    for key, group in sorted(groups.items()):
        counts = {k: sum(row[k] for row in group) for k in COUNTS}
        jobs = {(r['hydrophone'], r['pilot'], r['capture']) for r in group}
        output.append(dict(zip(keys, key), completed_jobs=len(jobs), **counts,
                           payload_ber=counts['bit_errors'] / counts['total_bits']))
    return output


def csv_bytes(table):
    stream = io.StringIO(newline='')
    writer = csv.DictWriter(stream, fieldnames=list(table[0]), lineterminator='\n')
    writer.writeheader()
    writer.writerows(table)
    return stream.getvalue().encode()


def tables(points, coverage):
    return {'by_condition.csv': points, 'coverage.csv': coverage,
            'summary.csv': aggregate(points, ('hydrophone', 'receiver')),
            'ber_vs_snr.csv': aggregate(points, ('hydrophone', 'receiver', 'snr_db')),
            'ber_vs_snr_by_pilot.csv': aggregate(points, ('hydrophone', 'pilot', 'receiver', 'snr_db'))}


def markdown_tables(data):
    summary = {(r['hydrophone'], r['receiver']): r for r in data['summary.csv']}
    totals = ['| Hydrophone | Completed jobs | Frames per receiver | Payload bits per receiver |',
              '| --- | ---: | ---: | ---: |']
    for h in (1, 2, 3):
        r = summary[h, 'standard']
        totals.append(f"| H{h} | {r['completed_jobs']}/20 | {r['frames']:,} | {r['total_bits']:,} |")
    errors = ['| Receiver | H1 payload-bit errors | H2 payload-bit errors | H3 payload-bit errors |',
              '| --- | ---: | ---: | ---: |']
    for receiver, label in zip(RECEIVERS, LABELS):
        errors.append('| ' + label + ' | ' + ' | '.join(f"{summary[h, receiver]['bit_errors']:,}"
                                                       for h in (1, 2, 3)) + ' |')
    coverage = ['| Hydrophone | 2.5% | 5% | 7.5% | 12% | 15% |',
                '| --- | --- | --- | --- | --- | --- |']
    for h in (1, 2, 3):
        cells = []
        for p in PILOTS:
            captures = [str(r['capture']) for r in data['coverage.csv']
                        if r['hydrophone'] == h and r['pilot'] == p and r['status'] == 'complete']
            cells.append('Red ' + ', '.join(captures) if captures else 'Unavailable')
        coverage.append(f'| H{h} | ' + ' | '.join(cells) + ' |')
    return {'totals': '\n'.join(totals), 'errors': '\n'.join(errors), 'coverage': '\n'.join(coverage)}


def draw(data, output):
    import matplotlib
    matplotlib.use('Agg')
    import matplotlib.pyplot as plt
    from matplotlib.colors import ListedColormap
    from matplotlib.patches import Patch
    from matplotlib.lines import Line2D
    plt.rcParams.update({'font.size': 10, 'axes.spines.top': False, 'axes.spines.right': False,
                         'axes.titleweight': 'bold', 'savefig.dpi': 160})
    handles = [Line2D([], [], color=c, marker=m, label=l, markersize=5)
               for c, m, l in zip(COLORS, MARKERS, LABELS)]
    all_ber = [r['payload_ber'] if r['bit_errors'] else 0.5 / r['total_bits']
               for r in data['ber_vs_snr_by_pilot.csv']]
    import math
    floor = 10 ** math.floor(math.log10(min(all_ber)))

    def curves(ax, subset):
        for receiver, color, marker in zip(RECEIVERS, COLORS, MARKERS):
            group = sorted((r for r in subset if r['receiver'] == receiver), key=lambda r: r['snr_db'])
            if not group:
                continue
            x = [r['snr_db'] for r in group]
            y = [r['payload_ber'] if r['bit_errors'] else float('nan') for r in group]
            ax.plot(x, y, color=color, marker=marker, markersize=4, linewidth=1.5)
            for r in group:
                if not r['bit_errors']:
                    ax.plot(r['snr_db'], 0.5 / r['total_bits'], color=color, marker=marker,
                            markersize=5, markerfacecolor='white', linestyle='none')
        ax.set(xlabel='SNR (dB)', ylabel='Payload BER', yscale='log', ylim=(floor, 1),
               xlim=(-0.5, 20.5), xticks=range(0, 21, 4))
        ax.grid(True, which='both', alpha=0.22)

    names = []

    def save(fig, name):
        for suffix in ('png', 'pdf'):
            path = output / f'{name}.{suffix}'
            metadata = {'CreationDate': None, 'ModDate': None} if suffix == 'pdf' else {}
            fig.savefig(path, metadata=metadata)
            names.append(path.name)
        plt.close(fig)

    note = ('BER = summed payload errors / summed payload bits. Five receivers share cases within each panel.\n'
            'Historical checkout e3b2406a; coverage differs across hydrophones. Open markers: zero errors, displayed at 0.5 / bits.')
    fig, axes = plt.subplots(1, 3, figsize=(14, 5.3))
    for h, ax in enumerate(axes, 1):
        subset = [r for r in data['ber_vs_snr.csv'] if r['hydrophone'] == h]
        curves(ax, subset)
        n = subset[0]['completed_jobs']
        ax.set_title(f'H{h} — {n}/20 jobs available')
    fig.suptitle('Historical N1024R5 · N = 1024 · rate 1/4 · available jobs', fontsize=15, y=0.98)
    fig.legend(handles=handles, loc='upper center', bbox_to_anchor=(0.5, 0.91), ncol=5, frameon=False)
    fig.text(0.5, 0.02, note, ha='center', fontsize=9)
    fig.subplots_adjust(left=0.06, right=0.98, bottom=0.23, top=0.77, wspace=0.28)
    save(fig, 'h1_h2_h3_overview')

    for h in (1, 2, 3):
        fig, axes = plt.subplots(2, 3, figsize=(13, 8))
        for p, percent, ax in zip(PILOTS, PERCENT, axes.flat):
            subset = [r for r in data['ber_vs_snr_by_pilot.csv'] if r['hydrophone'] == h and r['pilot'] == p]
            captures = [str(r['capture']) for r in data['coverage.csv']
                        if r['hydrophone'] == h and r['pilot'] == p and r['status'] == 'complete']
            if subset:
                curves(ax, subset)
                ax.set_title(f'{percent:g}% nominal pilots · Red {", ".join(captures)}', fontsize=10)
            else:
                ax.set_axis_off()
                ax.text(0.5, 0.62, f'{percent:g}% nominal pilots', ha='center', transform=ax.transAxes, weight='bold')
                ax.text(0.5, 0.45, 'Unavailable in this checkout', ha='center', transform=ax.transAxes, color='#646b73')
        axes[1, 2].set_axis_off()
        axes[1, 2].legend(handles=handles, loc='center left', frameon=False, fontsize=11)
        fig.suptitle(f'Historical N1024R5 · H{h} by pilot fraction\nN = 1024 · rate 1/4 · 47 frames per capture and SNR', fontsize=14)
        fig.text(0.5, 0.02, note, ha='center', fontsize=9)
        fig.subplots_adjust(left=0.07, right=0.98, bottom=0.14, top=0.85, hspace=0.44, wspace=0.30)
        save(fig, f'h{h}_by_pilot')

    fig, ax = plt.subplots(figsize=(13, 3.5))
    grid = [[int(r['status'] == 'complete') for r in data['coverage.csv'] if r['hydrophone'] == h]
            for h in (1, 2, 3)]
    ax.imshow(grid, cmap=ListedColormap(['#e8ebef', '#2467a7']), vmin=0, vmax=1, aspect='auto')
    for h in range(3):
        for j in range(20):
            ax.text(j, h, str(j % 4 + 1), ha='center', va='center',
                    color='white' if grid[h][j] else '#606873', fontsize=11)
    ax.set(yticks=range(3), yticklabels=['H1 · 13/20', 'H2 · 18/20', 'H3 · 10/20'],
           xticks=[1.5, 5.5, 9.5, 13.5, 17.5], xticklabels=[f'{p:g}%' for p in PERCENT],
           xlabel='Nominal pilot fraction; each cell is one Red capture (1–4)')
    for j in (3.5, 7.5, 11.5, 15.5):
        ax.axvline(j, color='white', linewidth=3)
    for i in (0.5, 1.5):
        ax.axhline(i, color='white', linewidth=3)
    fig.suptitle('Historical N1024R5 coverage · 41/60 planned jobs present', fontsize=14, y=0.97)
    fig.legend(handles=[Patch(color='#2467a7', label='Completed: all five receivers'),
                        Patch(color='#e8ebef', label='Unavailable in this checkout')],
               loc='upper center', bbox_to_anchor=(0.5, 0.89), ncol=2, frameon=False)
    fig.subplots_adjust(left=0.12, right=0.98, bottom=0.23, top=0.70)
    save(fig, 'coverage')
    return names


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check', action='store_true', help='Verify sources, saved outputs and README tables without writing')
    parser.add_argument('--output', type=Path, default=DEFAULT_OUTPUT)
    args = parser.parse_args()
    if not args.check and args.output.exists():
        raise FileExistsError('Choose a new output directory; existing plots are preserved.')
    points, coverage, provenance = collect()
    data = tables(points, coverage)
    provenance['builder_sha256'] = sha(Path(__file__).read_bytes())
    provenance['verified_jobs'] = sum(r['status'] == 'complete' for r in coverage)
    provenance['verified_frame_receiver_rows'] = sum(r['frames'] for r in points)
    provenance['verified_aggregate_rows'] = len(points)
    provenance['verified_sample_hashes'] = list(HASH_FIELDS)
    if args.check:
        for name, table in data.items():
            require((args.output / name).read_bytes() == csv_bytes(table), 'Generated table differs: ' + name)
        saved = json.loads((args.output / 'PROVENANCE.json').read_bytes())
        require(saved['source'] == provenance, 'Generated provenance differs')
        expected_outputs = set(data) | {f'{stem}.{suffix}' for stem in
                           ('h1_h2_h3_overview', 'h1_by_pilot', 'h2_by_pilot', 'h3_by_pilot', 'coverage')
                           for suffix in ('png', 'pdf')}
        require(set(saved['outputs']) == expected_outputs, 'Generated artifact inventory differs')
        for name, digest in saved['outputs'].items():
            require(sha((args.output / name).read_bytes()) == digest, 'Generated artifact hash differs: ' + name)
        for name, table in markdown_tables(data).items():
            require(table in (ROOT / 'README.md').read_text(), 'Checkout README table differs: ' + name)
            if name != 'coverage':
                require(table in (ROOT.parent / 'README.md').read_text(), 'Root README table differs: ' + name)
    else:
        args.output.mkdir(parents=True)
        for name, table in data.items():
            (args.output / name).write_bytes(csv_bytes(table))
        figures = draw(data, args.output)
        report = dict(source=provenance,
                      outputs={name: sha((args.output / name).read_bytes()) for name in sorted([*data, *figures])})
        (args.output / 'PROVENANCE.json').write_text(json.dumps(report, indent=2, sort_keys=True) + '\n')
        print('\n\n'.join(markdown_tables(data).values()))
    print(json.dumps({k: v for k, v in provenance.items() if k.startswith('verified_')}, indent=2))


if __name__ == '__main__':
    main()
