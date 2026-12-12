"""Read immutable Git/local H3 evidence into an additive diagnostic directory."""
from pathlib import Path
import csv, hashlib, io, json, subprocess, tarfile, tomllib

ROOT=Path(__file__).resolve().parent.parent
REPO=ROOT/'work/daria-h23-results'
OUT=ROOT/'outputs/h3-input-diagnostics-20261212-001'
OUT.mkdir(exist_ok=True)
E=OUT/'evidence'; E.mkdir(exist_ok=True)
GIT=['git','-c',f'safe.directory={REPO.as_posix()}','-C',str(REPO)]
COMMIT='dd71a8b177950b57f9d435515a5985f089423de1'
sha=lambda b:hashlib.sha256(b).hexdigest()
def save(name,data):
    p=E/name
    if p.exists(): assert p.read_bytes()==data,name
    else:p.write_bytes(data)
    return {'file':name,'sha256':sha(data),'bytes':len(data)}
sources={}
for name,path in {
 'thinkpad-reference.csv':'code/app/scaffolds/h3/frozen/evidence/reference_index.csv',
 'thinkpad-campaign.toml':'code/app/scaffolds/h3/campaign.toml',
 'thinkpad-tail-receipts.tar.gz':'experiments/receiver-compatibility-n1024/results/s2-log-h3-tail-6001-9024-20261212-001/receipts.tar.gz',
 'thinkpad-tail-run.toml':'experiments/receiver-compatibility-n1024/results/s2-log-h3-tail-6001-9024-20261212-001/run.toml',
 'thinkpad-h3-audit.json':'experiments/receiver-compatibility-n1024/results/s2-log-h2h3-validation-20261212-001/h3_combined_audit.json',
}.items():
    data=subprocess.run(GIT+['show',COMMIT+':'+path],capture_output=True,check=True).stdout
    sources[name]={**save(name,data),'git_commit':COMMIT,'git_path':path}
for name,path in {
 'acer-original-reference.csv':'outputs/daria-s2log-h3-scaffold-20261211-001/package/app/scaffolds/h3/frozen/evidence/reference_index.csv',
 'acer-corrected-reference.csv':'outputs/daria-s2log-h3-reference-repair-20261212-001/reference_index.corrected.csv',
 'acer-repair-registration.toml':'outputs/daria-s2log-h3-reference-repair-20261212-001/registration.toml',
 'acer-reference-repair.json':'outputs/daria-s2log-h3-reference-repair-20261212-001/reference_repair.json',
 'acer-parent-failure.toml':'outputs/daria-s2log-h3-campaign-20261211-001/failure.toml',
 'acer-builder.jl':'outputs/daria-s2log-h3-scaffold-20261211-001/build_h3_reference.jl',
}.items():sources[name]={**save(name,(ROOT/path).read_bytes()),'local_relative_path':path}
(OUT/'evidence-provenance.json').write_text(json.dumps(sources,indent=2)+'\n')
for name in ('thinkpad-reference.csv','acer-original-reference.csv'):
    rows=list(csv.DictReader((E/name).open(newline='')))
    print(name,len(rows),rows[0])
with tarfile.open(E/'thinkpad-tail-receipts.tar.gz') as t:
    members=t.getnames();print('tail_archive',len(members),members[:8])
print('source_files',len(sources))
