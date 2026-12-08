#!/usr/bin/env python3
"""Plot validated two-LFM results for one complete hydrophone assignment."""
import argparse
import csv
from pathlib import Path
import json
import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt
from validate import validate

RECEIVERS = ('standard', 'partial_fft', 'receiver3', 'receiver4')
LABELS = ('Standard', 'Partial FFT', 'Receiver 3', 'Receiver 4')
COLORS = ('#2166ac', '#e08214', '#8e63b0', '#009688')
MARKERS = ('o', 's', '^', 'D')


def plot(root):
    root = Path(root)
    queue = json.loads((root/'queue.json').read_text())
    assert all(j['status'] == 'validated' for j in queue['jobs'])
    hydrophone = queue['jobs'][0]['hydrophone']
    configs = []
    for job in queue['jobs']:
        config = job['configuration']
        if config not in configs:
            configs.append(config)
    nfft_values = []
    for config in configs:
        stem = config.split('-', 1)[0]
        if stem.startswith('n') and stem[1:].isdigit():
            value = int(stem[1:])
            if value not in nfft_values:
                nfft_values.append(value)
    n_note = 'N=' + '/'.join(str(n) for n in nfft_values) if nfft_values else 'N=unknown'
    plt.rcParams.update({'font.family': 'serif', 'font.size': 9})
    for metric in ('ber_upper', 'psr'):
        fig, axs = plt.subplots(len(configs), 4, figsize=(11, 2.4*len(configs)+.4),
                                sharex=True, sharey=True, squeeze=False)
        for i, config in enumerate(configs):
            for r in range(1, 5):
                p = root/'results'/f'{config}-red{r}-h{hydrophone}'
                validate(p)
                m = json.loads((p/'manifest.json').read_text())
                rows = list(csv.DictReader((p/'aggregate.csv').open()))
                ax = axs[i, r-1]
                for receiver, label, color, marker in zip(RECEIVERS, LABELS, COLORS, MARKERS):
                    selected = sorted((x for x in rows if x['receiver'] == receiver), key=lambda x: float(x['snr_db']))
                    x = [float(a['snr_db']) for a in selected]
                    raw = [float(a[metric]) for a in selected]
                    y = [(v if v > 0 or metric == 'psr' else .5/int(a['total_bits'])) for v, a in zip(raw, selected)]
                    ax.plot(x, y, color=color, marker=marker, markersize=3, linewidth=1.1, label=label)
                    if metric == 'ber_upper':
                        zero = [k for k, v in enumerate(raw) if v == 0]
                        ax.plot([x[k] for k in zero], [y[k] for k in zero], linestyle='none', marker=marker,
                                markersize=3, markerfacecolor='white', markeredgecolor=color)
                if metric == 'ber_upper':
                    ax.set_yscale('log'); ax.set_ylim(1e-6, 1.05)
                else:
                    ax.set_ylim(-.03, 1.03)
                ax.grid(True, alpha=.25)
                if i == 0:
                    ax.set_title(f'Red {r} / hydrophone {hydrophone}')
                if r == 1:
                    ax.set_ylabel(f"{100*m['geometry']['ofdm_pilot_fraction']:.3g}% pilots\n" +
                                  ('Payload BER upper bound' if metric == 'ber_upper' else 'Exact payload fraction'))
                if i == len(configs)-1:
                    ax.set_xlabel('SNR (dB)')
        handles, labels = axs[0, 0].get_legend_handles_labels()
        fig.legend(handles, labels, loc='upper center', ncol=4, frameon=False)
        frames = len(m['matrix']['frame_indices'])
        unit = 'frame' if frames == 1 else 'frames'
        note = f'Two LFM signals; {n_note}; {frames} {unit} per point; {queue["scope"]} run. '
        if metric == 'ber_upper':
            note += 'Erasures count as all bits wrong. Open markers: zero errors at half one-error resolution.'
        else:
            note += 'Acquisition and decoder failures remain in the denominator.'
        fig.text(.5, .01, note, ha='center', fontsize=8)
        fig.tight_layout(rect=(0, .04, 1, .96))
        fig.savefig(root/f'{metric}_h{hydrophone}.png', dpi=180)
        fig.savefig(root/f'{metric}_h{hydrophone}.pdf')
        plt.close(fig)


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('output')
    plot(p.parse_args().output)
