#!/usr/bin/python3.11
"""Freeze metadata only; never clear a STOP or execute a receiver."""
import importlib.util
import json
import os
from pathlib import Path
import shutil

ROOT = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location('resume', ROOT / 'resume_controller.py')
R = importlib.util.module_from_spec(spec)
spec.loader.exec_module(R)
PINS = {
    'control/operator-pause-20261215-001.json': '1aa9fe1bb77244430ba2b6a42863ecf1b66e75bdec2653867a813c9f37301ccd',
    'control/failure.json': '93d4ac50318993300895a17c7215b750fd4331fbabf23b23b0c5e179f19476d8',
    'control/status.json': '0042b77460bae1f27c30ceab4f22f864aba20ec123ca032ac7acfcf97061a339',
    'control/logs/production-0802-0848.process.json': '62e05efbd72f338f0266e50182c999bb80537b4d146917e4d550a8bc87a8aa30',
    'control/logs/production-0802-0848.stderr.log': 'e7e2b8add3a5c1c3925a86f75b32359af337f04a600a339059c18de80facff7e',
    'control/logs/production-0802-0848.stdout.log': '9a4c4c98127c4e06dc695e5aaf3ca0faee0bd679f45f08c5b87f4b1efddd3531',
    'control/run.toml': R.RUN_SHA,
    'control/registration.json': '55c2f5df404d26317a163ae2fe330120030e514d99524d371b3fa30455fe20a5',
    'control/source-publication.json': '428548382b379be5b2eec906030c6320a3ccb1acb676d1d34e74c9427dcc9e2d',
    'control/preflight-passed.json': '07febd7b3fc3ed735467ed1f057b730790e926197f84e8661fcd0174c21762a9',
}


def copy_exact(source, target, expected):
    R.require(R.sha(source) == expected and not target.exists(), 'Changed source/existing destination: ' + str(source))
    target.parent.mkdir(parents=True, exist_ok=True)
    with source.open('rb') as src, target.open('xb') as dst:
        shutil.copyfileobj(src, dst)
    R.require(R.sha(target) == expected, 'Copied metadata differs')


def main():
    R.require(not (ROOT / 'config.json').exists(), 'Freeze is single-use')
    C = R.controller()
    files = {}
    for relative, expected in PINS.items():
        source = R.OLD / relative
        target = ROOT / 'evidence' / relative.replace('/', '-')
        copy_exact(source, target, expected)
        files[str(source)] = files[str(target)] = expected
    for name in ('run.toml', 'registration.json', 'source-publication.json', 'preflight-passed.json'):
        expected = PINS['control/' + name]
        target = ROOT / 'control' / name
        copy_exact(R.OLD / 'control' / name, target, expected)
        files[str(target)] = expected
    snapshots = ROOT / 'control/source_snapshot'
    snapshots.mkdir()
    for source in sorted((R.OLD / 'control/source_snapshot').iterdir()):
        R.require(R.sha(source) == source.name, 'Original source snapshot corrupt')
        os.link(source, snapshots / source.name)
    for relative, expected in R.STOP_PINS.items():
        target = ROOT / 'evidence' / ('original-' + relative.replace('/', '-'))
        copy_exact(R.OLD / relative, target, expected)
        files[str(target)] = expected
    h2pins = {'controller-config.json': '68685e42d6e8ef45cc0a2b2f2afebf810a2535b5abb7506eeda8938f7a515422',
              'control/terminal.json': '153d24bef4bb8d571d6e94048d98bee15fdf860fcec3858e16def8b24590fb2d'}
    for relative, expected in h2pins.items():
        source = R.H2 / relative
        target = ROOT / 'evidence' / ('h2-' + relative.replace('/', '-'))
        copy_exact(source, target, expected)
        files[str(source)] = files[str(target)] = expected
    classification = dict(schema_version=1, status='reviewed_operator_stop_not_receiver_failure', preserved_cases=804, next_case=805,
                          original_run_sha256=R.RUN_SHA, old_failure_retained=True, original_sources_config_status_untouched=True,
                          old_stop_files_preserved_until_explicit_start=True, stop_archive_policy='rename exact original bytes under all three exclusive locks; never delete',
                          numerical_execution=False, iris_queued_only=True, source_evidence=PINS, stop_sha256=R.STOP_PINS)
    C.write_json(ROOT / 'operator-stop-classification.json', classification, True)
    for name in ('resume_controller.py', 'test_resume_controller.py', 'freeze_resume_config.py', 'operator-stop-classification.json'):
        files[str(ROOT / name)] = R.sha(ROOT / name)
    files[str(R.OLD / 'receiver-config.json')] = R.OLD_CONFIG_SHA
    files[str(R.OLD / 'linux_controller.py')] = R.OLD_CONTROLLER_SHA
    meta = dict(schema_version=1, N=2048, rate='1/2', hydrophone=1, receiver='daria', preserved_cases=804, next_case=805,
                original_run_sha256=R.RUN_SHA, control_root=str(ROOT / 'control'), output_root=str(R.OLD / 'output'),
                only_effective_configuration_override='control_root', automatic_retry=False, start_iris_automatically=False,
                numerical_lock='/tmp/jadejcade-r3-exclusive.lock', minimum_free_disk_bytes=10*1024**3,
                threads=1, maximum_chunk_cases=47, files=files)
    C.write_json(ROOT / 'config.json', meta, True)
    print(json.dumps(dict(config_sha256=R.sha(ROOT / 'config.json'), files=len(files), numerical_execution=False), sort_keys=True))


if __name__ == '__main__':
    main()
