#!/usr/bin/env python3
"""Rebuild H1-H3 tables/plots from authenticated published records.

Python 3.10+ (tomli on 3.10); Matplotlib is needed only for figures.
--check is read-only.
"""
import argparse
from collections import defaultdict
import csv
import hashlib
import io
import json
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'variants'))
from archive import Archive

FULL = ('JadeJcade-runs/r3-pilot-temporal-robust-frequency-inactive-noise-major-red-h1-001/'
        'execution-001/campaign-exec-002')
BITS = {'p025': 2284, 'p05': 2024, 'p15': 1004}
LABELS = {'daria': 'DARIA — paper', 'normalized': 'DARIA — normalized error',
          'full_objective': 'DARIA — later full objective (H1)',
          'iris': 'IRIS-BP', 'standard': 'OFDM+FEC (BP8)',
          'standard_bp32': 'OFDM+FEC (BP32)', 'partial_fft': 'Partial FFT+FEC'}
STYLES = {'daria': ('#bd342d', '-'), 'normalized': ('#1768ac', '-'),
          'full_objective': ('#7b4296', '-.'), 'iris': ('#dc8b13', '-'),
          'standard': ('#6e7075', ':'), 'standard_bp32': ('#6e7075', '--'),
          'partial_fft': ('#15867d', '--')}
ORDER = list(LABELS)


def rows(raw):
    return list(csv.DictReader(io.StringIO(raw.decode('utf-8-sig'))))


def sha(raw):
    return hashlib.sha256(raw).hexdigest()


def require(test, message):
    if not test:
        raise ValueError(message)


def native(root):
    completion = json.loads((root / 'completion.json').read_bytes())
    for name, expected in completion['artifact_sha256'].items():
        raw = (root / name).read_bytes()
        # The original H2/H3 publisher committed CSVs through Git's text
        # conversion. Authenticate their recorded CRLF bytes explicitly.
        exact = sha(raw) == expected
        restored = name.endswith('.csv') and sha(raw.replace(b'\r\n',b'\n').replace(b'\n',b'\r\n')) == expected
        require(exact or restored, f'Changed native artifact: {root/name}')
    return rows((root / 'frames.csv').read_bytes())


def partial_records():
    table, provenance = [], {}
    for h in (1,2,3):
        directory = ROOT/f'results/n2048/h{h}/partial'
        if not directory.exists():
            provenance[str(directory.relative_to(ROOT))] = 'absent'
            continue
        frames = native(directory)
        source = rows((directory/'ber_vs_snr.csv').read_bytes())
        require(len({r['case_id'] for r in frames}) == len(frames), 'Duplicate partial case')
        for r in source:
            eligible = [f for f in frames if f['pilot_id'] == r['pilot_id'] and
                        float(f['snr_db']) == float(r['snr_db']) and f['ber_eligible'].lower() == 'true']
            bits = sum(int(f['decoded_bits']) for f in eligible)
            errors = sum(int(f['bit_errors']) for f in eligible)
            require(len(eligible)==int(r['eligible_frames']), 'Partial coverage mismatch')
            require(bits==int(r['decoded_bits']) and errors==int(r['bit_errors']), 'Partial numerator/denominator mismatch')
            if bits:
                require(abs(float(r['payload_ber'])-errors/bits)<1e-15, 'Partial BER mismatch')
            else:
                require(r['payload_ber']=='', 'Missing result represented as BER')
        publication = json.loads((directory/'publication.json').read_bytes())
        require(len(frames)==publication['atomic_cases_in_snapshot'], 'Partial population mismatch')
        require(sum(f['ber_eligible'].lower()=='true' for f in frames)==publication['scored_payloads_in_snapshot'], 'Partial scored count mismatch')
        require(sha((directory/'completion.json').read_bytes())==publication['partial_completion_sha256'], 'Partial completion pin mismatch')
        for filename in ('frames.csv','ber_vs_snr.csv','completion.json','publication.json'):
            p=directory/filename
            provenance[str(p.relative_to(ROOT))]=sha(p.read_bytes())
        table.extend(source)
    return table,provenance


def collect():
    archive = Archive()
    provenance = {}
    paper = ROOT / 'paper_v4/reference/data/comparison_points.csv'
    sums = dict(line.split('  ', 1)[::-1] for line in (ROOT/'paper_v4/SHA256SUMS').read_text().splitlines())
    require(sha(paper.read_bytes()) == sums['reference/data/comparison_points.csv'], 'Changed paper table')
    provenance[str(paper.relative_to(ROOT))] = sha(paper.read_bytes())
    points = []
    old = {}
    for r in rows(paper.read_bytes()):
        p = dict(receiver=r['receiver'], hydrophone=int(r['hydrophone']), pilot=r['pilot_id'],
                 capture=int(r['red']), snr_db=int(r['snr_db']), frames=int(r['frames']),
                 total_bits=int(r['total_bits']), bit_errors=int(r['bit_errors']), exact_frames=int(r['exact_frames']))
        require(p['frames'] == 47 and p['total_bits'] == 47 * BITS[p['pilot']], 'Paper denominator mismatch')
        points.append(p)
        if p['receiver'] == 'daria':
            old[(p['hydrophone'], p['pilot'], p['capture'], p['snr_db'])] = p['bit_errors']

    def candidate(raw_rows, h, name):
        require(len(raw_rows) == 9024, 'Incomplete candidate population')
        seen, groups = set(), defaultdict(lambda: [0, 0, 0, 0, 0])
        for r in raw_rows:
            key = (r['pilot'], int(r['capture']), int(float(r['snr_db'])), int(r['frame']))
            require(key not in seen, 'Duplicate case')
            seen.add(key)
            expected_id = f'{key[0]}-snr{key[2]:02d}-red{key[1]}-h{h}-f{key[3]:02d}'
            require(r['case_id'] == expected_id, 'Case/hydrophone identity mismatch')
            require(all(r[k].lower() == 'true' for k in ('identity_match', 'payload_scored', 'ber_eligible')), 'Ineligible candidate row')
            count = groups[key[:3]]
            errors = int(r['payload_errors'])
            require(0 <= errors <= BITS[key[0]], 'Impossible error count')
            count[0] += 1
            count[1] += BITS[key[0]]
            count[2] += errors
            count[3] += errors == 0
            count[4] += int(r['old_payload_errors'])
        expected = {(p, red, snr, f) for p in BITS for red in range(1,5) for snr in range(0,31,2) for f in range(1,48)}
        require(seen == expected, 'Case grid mismatch')
        for (p, red, snr), (n, bits, errors, exact, previous) in groups.items():
            require(previous == old[(h,p,red,snr)], 'Archived DARIA comparison differs by condition')
            points.append(dict(receiver=name, hydrophone=h, pilot=p, capture=red, snr_db=snr,
                               frames=n, total_bits=bits, bit_errors=errors, exact_frames=exact))

    for h in (1,2,3):
        directory = ROOT / f'results/h{h}'
        candidate(native(directory), h, 'normalized')
        campaign = directory/'campaign.toml'
        provenance[str(campaign.relative_to(ROOT))] = sha(campaign.read_bytes())
        for filename in ('frames.csv', 'completion.json', 'publication.json'):
            path = directory/filename
            provenance[str(path.relative_to(ROOT))] = sha(path.read_bytes())
        publication = json.loads((directory/'publication.json').read_bytes())
        require(sha((directory/'completion.json').read_bytes())==publication['aggregate_completion_sha256'], 'Completion publication pin mismatch')
        code = ROOT/('code/app/harness/candidate.jl' if h == 1 else 'code/optimized/candidate.jl')
        expected = publication.get('candidate_sha256', publication.get('candidate_source_sha256'))
        require(sha(code.read_bytes()) == expected, 'Candidate source hash mismatch')

    completion_key = FULL + '/aggregation/final/completion.json'
    completion = json.loads(archive.read(completion_key))
    for name, expected in completion['artifact_sha256'].items():
        archive.read(FULL + '/aggregation/final/' + name, expected)
    frame_key = FULL + '/aggregation/final/frames.csv'
    candidate(rows(archive.read(frame_key)), 1, 'full_objective')
    provenance['variants/' + archive.entries[frame_key]['stored']] = archive.entries[frame_key]['sha256']
    # Check the complete full-objective population against its original record.
    summary = json.loads(archive.read(FULL + '/aggregation/final/summary.json'))
    full_points = [p for p in points if p['receiver'] == 'full_objective']
    require(sum(p['bit_errors'] for p in full_points) == summary['candidate_total_errors'] == 838840, 'Full-objective total mismatch')
    for entry in summary['verified_provenance'].values():
        key = entry['path'].removeprefix(archive.index['source_root'] + '/')
        if key in archive.entries:
            archive.read(key, entry['sha256'])
    points.sort(key=lambda p: (p['hydrophone'], p['receiver'], p['pilot'], p['capture'], p['snr_db']))
    return points, provenance


def aggregate(points, keys):
    groups = {}
    for p in points:
        key = tuple(p[k] for k in keys)
        item = groups.setdefault(key, dict(zip(keys, key), frames=0, total_bits=0, bit_errors=0, exact_frames=0))
        for field in ('frames','total_bits','bit_errors','exact_frames'):
            item[field] += p[field]
    result = list(groups.values())
    for item in result:
        item['payload_ber'] = item['bit_errors']/item['total_bits']
    return sorted(result, key=lambda r: tuple(r[k] for k in keys))


def csv_bytes(data):
    stream = io.StringIO(newline='')
    writer = csv.DictWriter(stream, fieldnames=list(data[0]), lineterminator='\n')
    writer.writeheader()
    writer.writerows(data)
    return stream.getvalue().encode()


def figures(points, out):
    import matplotlib
    matplotlib.use('Agg')
    import matplotlib.pyplot as plt
    plt.rcParams.update({'font.size':10, 'axes.spines.top':False, 'axes.spines.right':False,
                         'savefig.dpi':160, 'pdf.fonttype':42})

    def save(fig, name):
        fig.savefig(out/(name+'.png'), bbox_inches='tight', facecolor='white')
        fig.savefig(out/(name+'.pdf'), bbox_inches='tight', metadata={'CreationDate':None, 'ModDate':None})
        plt.close(fig)

    def panel(ax, h, pilot=None):
        selected = [p for p in points if p['hydrophone'] == h and (pilot is None or p['pilot'] == pilot)]
        agg = aggregate(selected, ['receiver','snr_db'])
        for receiver in ORDER:
            values = [p for p in agg if p['receiver'] == receiver]
            if not values:
                continue
            color, style = STYLES[receiver]
            label = LABELS[receiver] + (' *' if receiver == 'partial_fft' and h > 1 else '')
            x, y = [p['snr_db'] for p in values], [p['payload_ber'] for p in values]
            ax.plot(x, [v if v > 0 else float('nan') for v in y], color=color, linestyle=style,
                    marker='o' if receiver in ('daria','normalized') else None, markersize=3, linewidth=1.7, label=label)
            zeros = [xx for xx, yy in zip(x,y) if yy == 0]
            ax.scatter(zeros, [5e-7]*len(zeros), marker='v', color=color, s=25, clip_on=False)
        ax.set(yscale='log', ylim=(5e-7, .6), xlim=(0,30), xlabel='SNR (dB)', ylabel='Payload bit error rate')
        ax.grid(True, which='major', alpha=.22)
        ax.set_xticks(range(0,31,6))

    fig, axes = plt.subplots(1,3,figsize=(14,5))
    for h, ax in enumerate(axes,1):
        panel(ax,h)
        ax.set_ylim(1e-4,.6)
        ax.set_title(f'H{h} · 9,024 frames per receiver')
    handles, labels = axes[0].get_legend_handles_labels()
    labels = [s+' (* H2/H3)' if s=='Partial FFT+FEC' else s for s in labels]
    fig.legend(handles,labels,loc='lower center',ncol=4,bbox_to_anchor=(.5,.015),frameon=False)
    fig.suptitle('DARIA variants and comparison receivers · N=1024', fontsize=16)
    fig.text(.5,.14,'Pooled over Red 1–4 and 2.5%, 5%, 15% pilots. * Historical Partial FFT H2/H3 use different received samples.',ha='center',fontsize=9)
    fig.subplots_adjust(bottom=.28,top=.84,wspace=.28)
    save(fig,'h1_h2_h3_overview')
    for h in (1,2,3):
        fig,axes = plt.subplots(1,3,figsize=(14,5))
        for pilot, ax in zip(BITS,axes):
            panel(ax,h,pilot)
            ax.set_title({'p025':'2.5% pilots','p05':'5% pilots','p15':'15% pilots'}[pilot])
        handles, labels = axes[0].get_legend_handles_labels()
        fig.legend(handles,labels,loc='lower center',ncol=4,bbox_to_anchor=(.5,.015),frameon=False)
        fig.suptitle(f'H{h} · N=1024 · 188 frames at each SNR and pilot ratio',fontsize=16)
        note = 'Zero errors are shown as ▼ at the lower axis boundary.'
        if h > 1:
            note += ' * Partial FFT: historical received samples differ.'
        fig.text(.5,.15,note,ha='center',fontsize=9)
        fig.subplots_adjust(bottom=.29,top=.84,wspace=.28)
        save(fig,f'h{h}_by_pilot')

    fig,axes = plt.subplots(2,3,figsize=(13,7),sharex='col')
    for h in (1,2,3):
        directory = ROOT/f'results/n2048/h{h}/partial'
        upper,lower = axes[:,h-1]
        upper.set_title(f'H{h} · N=2048')
        if not directory.exists():
            for ax in (upper,lower):
                ax.text(.5,.5,'No published results',ha='center',va='center',transform=ax.transAxes)
                ax.set_axis_off()
            continue
        r = native(directory)
        table = rows((directory/'ber_vs_snr.csv').read_bytes())
        require(sum(x['ber_eligible'].lower() == 'true' for x in r) == sum(int(x['eligible_frames']) for x in table), 'Partial eligible count mismatch')
        for pilot in BITS:
            sub = [x for x in table if x['pilot_id']==pilot]
            if not sub:
                continue
            xs = [float(x['snr_db']) for x in sub]
            scored = [x for x in sub if int(x['eligible_frames']) > 0]
            if scored:
                upper.scatter([float(x['snr_db']) for x in scored],
                              [float(x['payload_ber']) for x in scored],label=pilot)
            lower.bar(xs,[int(x['eligible_frames']) for x in sub],width=1.2,label=pilot)
        upper.set(ylabel='Payload bit error rate',yscale='log')
        upper.legend(frameon=False)
        lower.set(xlabel='SNR (dB)',ylabel='Eligible frames per SNR',ylim=(0,195))
        lower.axhline(188,color='grey',linestyle=':',label='188 planned per pilot')
        lower.legend(frameon=False,fontsize=8)
        publication = json.loads((directory/'publication.json').read_bytes())
        upper.text(.03,.05,f"{publication['scored_payloads_in_snapshot']} scored / {publication['atomic_cases_in_snapshot']} returned\n9,024 planned; partial snapshot",transform=upper.transAxes,fontsize=9)
        for ax in (upper,lower):
            ax.grid(True,alpha=.2)
    fig.suptitle('Normalized-error N=2048 campaign · published partial coverage',fontsize=15)
    fig.tight_layout(rect=(0,0,1,.94))
    save(fig,'n2048_partial_coverage')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output',type=Path)
    parser.add_argument('--check',action='store_true')
    args = parser.parse_args()
    points, provenance = collect()
    partial, partial_provenance = partial_records()
    provenance.update(partial_provenance)
    from supplemental import collect as supplemental_collect
    tables = {'by_condition.csv':points,
              'ber_vs_snr.csv':aggregate(points,['hydrophone','receiver','snr_db']),
              'ber_vs_snr_by_pilot.csv':aggregate(points,['hydrophone','receiver','pilot','snr_db']),
              'summary.csv':aggregate(points,['hydrophone','receiver']),
              'supplemental_curves.csv':supplemental_collect(),
              'n2048_partial.csv':partial}
    provenance_bytes = (json.dumps(provenance,indent=2,sort_keys=True)+'\n').encode()
    if args.check:
        for name,data in tables.items():
            require((ROOT/'plots/data'/name).read_bytes()==csv_bytes(data),'Regenerated table differs: '+name)
        require((ROOT/'plots/data/provenance.json').read_bytes()==provenance_bytes, 'Plot source snapshot changed; rebuild figures')
        print(f'Verified {len(points)} condition rows; all plot tables reproduce exactly.')
    if args.output:
        out = args.output.resolve()
        out.mkdir(parents=True,exist_ok=False)
        (out/'data').mkdir()
        for name,data in tables.items():
            (out/'data'/name).write_bytes(csv_bytes(data))
        (out/'data/provenance.json').write_bytes(provenance_bytes)
        figures(points,out)
        from supplemental import plot as supplemental_plot
        supplemental_plot(out)
        print('Wrote plots and tables to',out)
    if not (args.output or args.check):
        parser.error('choose --check and/or --output NEW_DIRECTORY')


if __name__ == '__main__':
    main()
