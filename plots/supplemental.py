"""Authenticate and display complete historical per-configuration curves."""
import csv
import io
from pathlib import Path, PurePosixPath
import sys
try:
    import tomllib
except ModuleNotFoundError:  # Python 3.10
    import tomli as tomllib

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'variants'))
from archive import Archive


def collect():
    a = Archive()
    output = []
    for record in a.index['completion_records']:
        key = record['source']
        if not ('/r3-cajode-paper-fill-001/' in key and '/jobs/' in key and record.get('status') == 'complete'):
            continue
        completion = tomllib.loads(a.read(key).decode())
        base = PurePosixPath(key).parent.as_posix()
        raw = a.read(base+'/frames.csv',completion['artifacts']['frames.csv'])
        rows = list(csv.DictReader(io.StringIO(raw.decode())))
        if len(rows) != 752 or len({(r['frame'],r['snr_db']) for r in rows}) != 752:
            raise ValueError('Incomplete or duplicated historical curve: '+key)
        for snr in range(0,31,2):
            subset = [r for r in rows if float(r['snr_db']) == snr]
            if len(subset) != 47 or {int(r['frame']) for r in subset} != set(range(1,48)):
                raise ValueError('Historical SNR coverage mismatch: '+key)
            bits = sum(int(r['decoded_bits']) for r in subset)
            errors = sum(int(r['bit_errors']) for r in subset)
            if any(int(r['decoded_bits']) != int(r['payload_bits']) for r in subset):
                raise ValueError('Historical payload length mismatch')
            output.append(dict(attempt_id=completion['attempt_id'], configuration=completion['configuration'],
                               capture=completion['capture'],hydrophone=completion['hydrophone'],snr_db=snr,
                               frames=47,total_bits=bits,bit_errors=errors,payload_ber=errors/bits,
                               source=key,frames_sha256=completion['artifacts']['frames.csv']))
    return sorted(output,key=lambda r:(r['hydrophone'],r['configuration'],r['capture'],r['attempt_id'],r['snr_db']))


def plot(out):
    import matplotlib
    matplotlib.use('Agg')
    import matplotlib.pyplot as plt
    from build_plots import csv_bytes
    data = collect()
    (out/'data/supplemental_curves.csv').write_bytes(csv_bytes(data))
    colors = dict(zip(['p025','p05','p075','p12','p15','p20'],['#1768ac','#bd342d','#15867d','#dc8b13','#7b4296','#6e7075']))
    styles = {'003':':','004':'--','005':'-'}
    def draw(ax, subset):
        groups = sorted({(r['configuration'],r['capture'],r['attempt_id']) for r in subset})
        for config,red,attempt in groups:
            r = [x for x in subset if (x['configuration'],x['capture'],x['attempt_id'])==(config,red,attempt)]
            short = attempt[-3:]
            color = colors[config.split('-')[1]]
            ax.plot([x['snr_db'] for x in r],[x['payload_ber'] if x['bit_errors'] else float('nan') for x in r],
                    color=color,linestyle=styles[short],label=f'{config.split("-")[1]} · Red {red} · attempt {short}',linewidth=1.5)
            zeros = [x['snr_db'] for x in r if not x['bit_errors']]
            ax.scatter(zeros,[5e-7]*len(zeros),marker='v',color=color,s=18)
        ax.set(yscale='log',ylim=(5e-7,.6),xlabel='SNR (dB)',ylabel='Payload bit error rate')
        ax.grid(True,alpha=.2)
        ax.legend(fontsize=8,frameon=False)
    def save(fig,name):
        fig.savefig(out/(name+'.png'),dpi=160,bbox_inches='tight')
        fig.savefig(out/(name+'.pdf'),bbox_inches='tight',metadata={'CreationDate':None,'ModDate':None})
        plt.close(fig)
    for h in (1,2,3):
        sub = [r for r in data if r['hydrophone']==h and r['configuration'].startswith('n2048')]
        captures = sorted({r['capture'] for r in sub})
        fig,axes = plt.subplots(1,len(captures),figsize=(7*len(captures),5),squeeze=False)
        for ax,red in zip(axes[0],captures):
            draw(ax,[r for r in sub if r['capture']==red])
            ax.set_title(f'Red {red} · 47 frames per SNR')
        fig.suptitle(f'Historical DARIA curves · H{h} · N=2048',fontsize=15)
        fig.text(.5,.01,'Separate attempts retain their own schedules; zero errors: ▼. Pilot IDs: p025=2.5%, p05=5%, p075=7.5%, p12=12%, p15=15%.',ha='center',fontsize=8)
        fig.tight_layout(rect=(0,.04,1,.94))
        save(fig,f'supplemental_n2048_h{h}')
    fig,axes=plt.subplots(1,3,figsize=(15,5))
    for h,ax in enumerate(axes,1):
        draw(ax,[r for r in data if r['hydrophone']==h and r['configuration'].startswith('n1024')])
        ax.set_title(f'H{h} · N=1024 · 20% pilots')
    fig.suptitle('Historical DARIA curves · 47 frames per SNR and capture',fontsize=15)
    fig.tight_layout(rect=(0,0,1,.93))
    save(fig,'supplemental_n1024_p20')
    return data


if __name__ == '__main__':
    print('Authenticated',len(collect())//16,'complete historical curves.')
