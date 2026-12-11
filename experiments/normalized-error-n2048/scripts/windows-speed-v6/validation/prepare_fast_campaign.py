"""Promote verified v6 smoke artifacts without rewriting their provenance."""
from pathlib import Path
import json,shutil,sys,tomllib,uuid
bundle=Path(__file__).resolve().parents[1]/'outputs/daria-windows'
sys.path.insert(0,str(bundle))
import runner_fast_frontend as runner

cfg=runner.settings(runner.argparse.Namespace(data=None,workers=None,hydrophones=None))
origin=bundle/'validation-fast-frontend/smoke-run'
destination=cfg['results']
assert origin.resolve().is_relative_to(bundle.resolve())
assert destination.resolve()==(bundle/'campaign-results-windows-010').resolve()
with runner.exclusive_lock(destination):
    workers=runner.check(cfg,load_packages=False)
    # Keep the identical frozen H1 reference and source hashes from validation.
    scaffold=destination/'scaffolds/h1'
    if not scaffold.exists():
        scaffold.parent.mkdir(parents=True,exist_ok=True)
        temporary=scaffold.with_name('.i'+uuid.uuid4().hex[:6])
        shutil.copytree(origin/'scaffolds/h1',temporary)
        temporary.rename(scaffold)
    runner.prepare(cfg,workers)
    assert json.loads((origin/'configuration.json').read_text())==json.loads((destination/'configuration.json').read_text())
    src=origin/'h1/campaign';dst=destination/'h1/campaign'
    old=tomllib.loads((src/'campaign.toml').read_text())
    new=tomllib.loads((dst/'campaign.toml').read_text())
    for key in ('schema_version','attempt_id','status','population','execution','comparison','windows_port','fast_frontend_sources'):
        assert old[key]==new[key],key
    for key in ('candidate','scaffold'):
        assert {k:v for k,v in old[key].items() if k!='path'}=={k:v for k,v in new[key].items() if k!='path'},key
    assert {k:v for k,v in old['harness'].items() if k.endswith('_sha256')}=={k:v for k,v in new['harness'].items() if k.endswith('_sha256')}
    attempt=runner.core.ATTEMPT_IDS[1]
    assert runner.verify_chunk(src,0,1,attempt)
    receipt_hashes={}
    for spec in runner.aggregate.expected_specs(1)[:188]:
        source=src/spec.relative_directory
        target=dst/spec.relative_directory
        if not target.exists():
            target.parent.mkdir(parents=True,exist_ok=True)
            temporary=target.with_name('.'+target.name+'-smoke-import-'+uuid.uuid4().hex)
            shutil.copytree(source,temporary)
            temporary.rename(target)
        assert runner.aggregate.verify_case(dst,spec,attempt)['ber_eligible'] is True
        assert (source/'completion.toml').read_bytes()==(target/'completion.toml').read_bytes()
        receipt_hashes[spec.case_id]=runner.digest(target/'completion.toml')
    chunk='ordinal-0001-0188.toml'
    source_chunk=src/'chunks'/chunk
    target_chunk=dst/'chunks'/chunk
    if target_chunk.exists():
        assert target_chunk.read_bytes()==source_chunk.read_bytes()
    else:
        target_chunk.write_bytes(source_chunk.read_bytes())
    assert runner.verify_chunk(dst,0,1,attempt)
    runner.atomic_json(dst/'imported-smoke.json',{
        'status':'verified','cases':188,'attempt_id':attempt,'source_directory':str(src),
        'source_campaign_manifest_sha256':runner.digest(src/'campaign.toml'),
        'destination_campaign_manifest_sha256':runner.digest(dst/'campaign.toml'),
        'chunk_receipt_sha256':runner.digest(target_chunk),'completion_sha256':receipt_hashes,
        'scientific_configuration_identical':True,'all_case_artifacts_preserved_byte_for_byte':True,
        'original_input_source_paths_retained':True,'verified_utc':runner.core.utc_now()})
    if (destination/'STOP').exists():
        raise RuntimeError('New v6 destination unexpectedly has a STOP marker; inspect before launch')
print('V6_READY: 188 verified smoke cases retained; H1-H3 prepared; next ordinal 189',flush=True)
