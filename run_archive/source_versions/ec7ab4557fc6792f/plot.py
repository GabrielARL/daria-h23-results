#!/usr/bin/env python3
"""Build N1024R5.pdf using only validated results from the new campaign."""
import argparse
import csv
import json
from pathlib import Path
import textwrap
try:
    import tomllib
except ImportError:
    import tomli as tomllib
import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt
from matplotlib.backends.backend_pdf import PdfPages
from matplotlib.lines import Line2D
from validate import validate, RECEIVERS, SECONDS, sha

ROOT=Path(__file__).resolve().parents[2]
HERE=Path(__file__).resolve().parent
LABELS=['Standard','Partial FFT','Receiver 3','Receiver 4','Receiver 5']
COLORS=['#2467a7','#dc781b','#8352a1','#00988a','#c43f68']
MARKERS=['o','s','^','D','v']


def result_jobs(root):
    found={}
    for completion in sorted(Path(root).rglob('completion.json')) if Path(root).exists() else []:
        folder=completion.parent
        receipt=validate(folder,compact=(folder/'validation.json').exists())
        if receipt['scope']!='full':
            continue
        manifest=json.loads((folder/'manifest.json').read_text())
        m=manifest['matrix']
        ratio=manifest['configuration']['campaign']['pilot_fraction']
        key=(ratio,m['capture'],m['hydrophone'])
        if key in found:
            raise ValueError('duplicate result for '+str(key))
        found[key]=(folder,list(csv.DictReader((folder/'aggregate.csv').open())))
    return found


def paragraph(fig,x,y,text,width=112,size=10):
    lines=textwrap.wrap(text,width=width)
    fig.text(x,y,'\n'.join(lines),ha='left',va='top',fontsize=size,linespacing=1.35)
    return y-(size*1.4/(11.3*72))*len(lines)-.015


def build(output,results):
    plan=json.loads((HERE/'plan.json').read_text())
    jobs=result_jobs(results)
    configs=[tomllib.loads((HERE/'configs'/f'{stem}.toml').read_text()) for stem in plan['configurations']]
    plt.rcParams.update({'font.family':'DejaVu Serif','font.size':9,'axes.titlesize':10,
                         'axes.labelsize':9,'pdf.fonttype':42})
    output=Path(output);output.parent.mkdir(parents=True,exist_ok=True)
    with PdfPages(output) as pdf:
        for h in (1,2,3):
            fig,axes=plt.subplots(5,4,figsize=(11.7,11.3),sharex=True,sharey=True)
            fig.subplots_adjust(left=.08,right=.98,bottom=.14,top=.82,hspace=.30,wspace=.16)
            fig.suptitle(f'N1024R5 — Hydrophone {h}',fontsize=17,y=.982)
            handles=[Line2D([],[],color=c,marker=m,lw=1.3,ms=4,label=l)
                     for c,m,l in zip(COLORS,MARKERS,LABELS)]
            handles.append(Line2D([],[],color='black',marker='o',mfc='white',ls='',label='zero observed errors'))
            fig.legend(handles=handles,loc='upper center',bbox_to_anchor=(.5,.96),ncol=6,frameon=False,fontsize=9)
            count=sum(k[2]==h for k in jobs)
            fig.text(.5,.915,f'N = 1024; CP = 384; 14 OFDM symbols; frame = {SECONDS:.4f} s; dc = 14; {count}/20 validated jobs',ha='center',fontsize=10)
            for i,config in enumerate(configs):
                ratio=config['campaign']['pilot_fraction']
                for r in (1,2,3,4):
                    ax=axes[i,r-1];ax.set_yscale('log');ax.set_ylim(1e-7,1);ax.set_xlim(-.5,20.5)
                    ax.set_xticks(range(0,21,4));ax.set_yticks([1,1e-2,1e-4,1e-6]);ax.grid(True,alpha=.22)
                    if i==0:ax.set_title(f'Red {r}\nCP > stored support\nSpacing < approximate Bc\nDoppler / coherence: unverified',fontsize=8)
                    if r==1:ax.set_ylabel(f'{plan["nominal_pilot_percent"][i]:g}% pilots\nPayload BER')
                    if i==4:ax.set_xlabel('SNR (dB)')
                    item=jobs.get((ratio,r,h))
                    if item is None:
                        ax.text(.5,.5,'Queued\nNo N1024R5 result',transform=ax.transAxes,ha='center',va='center',color='#777777',fontsize=9)
                        continue
                    _,rows=item;first=[]
                    for name,label,color,marker in zip(RECEIVERS,LABELS,COLORS,MARKERS):
                        group=sorted((a for a in rows if a['receiver']==name),key=lambda a:float(a['snr_db']))
                        x=[];y=[];zeros=[]
                        for a in group:
                            snr=float(a['snr_db']);bits=int(a['decoded_bits']);errors=int(a['bit_errors'])
                            # Erasures stay missing, and cannot earn a zero-error marker.
                            if bits!=int(a['total_bits']):
                                x.append(snr);y.append(float('nan'));continue
                            x.append(snr);y.append(errors/bits if errors else .5/bits)
                            if not errors:zeros.append((snr,.5/bits))
                        ax.plot(x,y,color=color,marker=marker,ms=2.7,lw=1,label=label)
                        if zeros:
                            ax.scatter(*zip(*zeros),s=14,facecolors='white',edgecolors=color,marker=marker,zorder=4)
                            first.append((zeros[0][0],label))
                    if first:
                        snr=min(v[0] for v in first)
                        label=', '.join(l for s,l in first if s==snr)
                        note=f'First zero: {label}\n{snr:g} dB'
                    else:note='No zero-error point'
                    ax.text(.025,.025,'\n'.join(textwrap.wrap(note,width=32)),transform=ax.transAxes,va='bottom',fontsize=6.5)
            fig.text(.08,.047,'Each full point uses 47 frames. All five receivers share the transmitted frame, channel, noise and two-LFM correction.\nOpen markers indicate no observed bit errors over all returned payloads and appear at 0.5 / tested bits.\nReplay windows overlap. Missing or failed jobs do not supply BER curves. These panels use only the N1024R5 configuration.',fontsize=9,linespacing=1.4)
            pdf.savefig(fig);plt.close(fig)
        fig=plt.figure(figsize=(11.7,11.3));fig.suptitle('N1024R5 — Configuration and rates',y=.96,fontsize=17)
        y=.905
        paragraphs=[
            'We compare five receivers with orthogonal frequency-division multiplexing (OFDM), quadrature phase-shift keying (QPSK), and one rate-1/4 low-density parity-check (LDPC) codeword per frame. We retain the single set of pilots inserted before encoding.',
            'We use Standard (OFDM + FEC) and Partial FFT + FEC with the anchored combiner. Receiver 3 jointly estimates W, soft bits and diagonal H. Receiver 4 estimates banded C and soft bits; Receiver 5 estimates W, banded C and soft bits. FEC denotes forward error correction; FFT denotes fast Fourier transform. Partial FFT uses four segments. Receivers 4 and 5 use K = 1, covering each carrier and its two neighbours.',
            'We set N = 1024 and cyclic prefix (CP) = 384 samples at a complex sampling rate of 9600 samples/s and carrier frequency of 25 kHz. The subcarrier spacing is 9600 / 1024 = 9.375 Hz. The useful symbol duration is 1024 / 9600 = 106.667 ms; CP duration is 384 / 9600 = 40 ms. Each complete OFDM symbol lasts 146.667 ms.',
            'Fourteen symbols require 14 × (1024 + 384) = 19712 samples. Two linear frequency-modulated (LFM) chirps and two guards each require 480 samples, or 50 ms. Total airtime is (19712 + 1920) / 9600 = 2.253333 s, the nearest whole-symbol frame to the requested 2.22 s with these chirps and guards. The receiver estimates one timing offset, one time scale and its corresponding carrier frequency offset (CFO) from both chirps.',
            'The codeword contains n = 2 × 14 × 1020 = 28560 coded bits and k = n / 4 = 7140 input bits. In this code, dc means ldpc_npc = 14 nonzero entries per message column of the parity-check matrix. Parity columns have degree one. The mean check-node degree is (14k + n − k) / (n − k) = 5.6667; it is not a regular check degree of 14. The frame_sparse builder records the no-four-cycle option but does not enforce it.',
        ]
        for p in paragraphs:y=paragraph(fig,.07,y,p)
        data=[]
        for nominal,c in zip(plan['nominal_pilot_percent'],configs):
            b=c['campaign']['payload_bits'];frac=c['campaign']['pilot_fraction'];pilots=round(frac*1020)
            data.append([f'{nominal:g}',f'{100*frac:.4f}',str(pilots),str(b),f'{b/SECONDS:.2f}',f'{b/SECONDS/9600:.5f}'])
        ax=fig.add_axes([.065,y-.16,.87,.145]);ax.axis('off')
        table=ax.table(cellText=data,colLabels=['Nominal pilots (%)','Actual coded (%)','Pilots / symbol','Payload bits','Payload rate (bit/s)','Rate / 9600 Hz'],loc='center',cellLoc='center')
        table.auto_set_font_size(False);table.set_fontsize(8.3);table.scale(1,1.65)
        y-=.19
        y=paragraph(fig,.07,y,'Payload bits equal 7140 minus 28 times the pilot tones per symbol, minus a 16-bit cyclic redundancy check (CRC). Configured payload rate divides these bits by 2.253333 s. The last column divides that rate by the nominal 9600-Hz complex OFDM band. The 1020 coded tones correspond to 9562.5 Hz of tone spacing; the LFM sweep is 7680 Hz. These bandwidth values do not measure the filtered analogue spectrum.',size=9)
        paragraph(fig,.07,y,'Measured payload goodput counts only exact returned payloads and divides their bits by the complete transmitted airtime, including chirps, guards and CP. Each job has 47 × 11 × 5 = 2585 receiver evaluations over 0:2:20 dB. Each machine receives 20 jobs, giving 60 jobs and 155100 evaluations in total. No full sweep result is implied by a preparation test.',size=9)
        pdf.savefig(fig);plt.close(fig)
        channel=ROOT/'paper/channel_explanation_20260909/channel_summary.csv'
        fig=plt.figure(figsize=(11.7,11.3));fig.suptitle('N1024R5 — Channel checks',y=.96,fontsize=17)
        data=[]
        for row in csv.DictReader(channel.open()):
            rms=float(row['rms_delay_ms']);span=float(row['energy90_span_ms'])
            data.append([f'Red {row["capture"]} / h{row["hydrophone"]}',f'{rms:.3f}',f'{span:.3f}',f'{200/rms:.2f}','40 > 39.948','9.375 < Bc','Unmeasured'])
        ax=fig.add_axes([.06,.44,.88,.43]);ax.axis('off')
        table=ax.table(cellText=data,colLabels=['Path','RMS delay (ms)','90% span (ms)','Bc (Hz)','CP / support (ms)','Spacing / Bc','Doppler / Tc'],loc='center',cellLoc='center')
        table.auto_set_font_size(False);table.set_fontsize(9);table.scale(1,1.8)
        y=.40
        for p in [
            'These channel summaries use the earlier audit of 235 channel states per path, or 2820 states in total. They are context for the new geometry and are not measurements of the new replay schedule. Delay entries are medians; they are not the largest delay of each new frame.',
            'The complete stored 768-tap channel spans (768 − 1) / 19200 = 39.9479 ms. The 40-ms CP covers that stored support, leaving only 0.0521 ms. Residual timing error and resampling-filter transients require separate checks; channel support alone does not establish an adequate CP margin.',
            'We estimate coherence bandwidth Bc by 1 / (5 times the RMS delay spread). Subcarrier spacing should be small relative to coherence bandwidth for an approximately flat response within a carrier. The table gives this approximate comparison, not an exact flat-fading guarantee.',
            'Doppler spread and coherence time Tc remain unmeasured. They have different units and cannot be compared directly. Useful symbol duration should be short relative to coherence time, and residual Doppler spread should be small relative to subcarrier spacing. A mean CFO estimate is not Doppler spread.',
            'Further checks concern residual CFO relative to spacing, timing error within the CP margin, channel change during each symbol, and pilot spacing relative to channel variation. Estimator observability, sampling-clock error, clipping and noise also require checks. The new sweeps will record acquisition decisions, decoded bits, erasures and exact-payload goodput; the three column checks alone do not guarantee decoding.'
        ]:y=paragraph(fig,.07,y,p,width=115,size=9)
        pdf.savefig(fig);plt.close(fig)
    metadata={'report':str(output),'study':'n1024r5','validated_jobs':len(jobs),'expected_jobs':60,
              'plan_sha256':sha(HERE/'plan.json'),'channel_summary_sha256':sha(ROOT/'paper/channel_explanation_20260909/channel_summary.csv'),
              'results':[{'path':str(folder),'completion_sha256':sha(folder/'completion.json')} for folder,_ in jobs.values()]}
    output.with_suffix('.json').write_text(json.dumps(metadata,indent=2)+'\n')
    print(json.dumps(metadata))


if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--output',required=True,type=Path)
    p.add_argument('--results',type=Path,default=HERE/'results')
    a=p.parse_args();build(a.output,a.results)
