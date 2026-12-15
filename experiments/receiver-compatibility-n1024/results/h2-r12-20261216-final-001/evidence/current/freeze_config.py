#!/usr/bin/env python3.11
"""Freeze reviewed RUN-01 configuration; creates only a fresh campaign registration."""
from pathlib import Path
import json
import tomllib
import controller as C

R = Path(__file__).resolve().parent
REC = R.parent / 'n1024-r12-h2-input-recovery-20261215-001'
proof = R / 'prefix-preservation.json'
prefix = C.read_json(proof)
pins = {
    str(REC / 'inputs/completion.toml'): 'dc65c28037ca8e0fd861890d37a9be5f0adf08ec572f7189aa9a08164fd3ec50',
    str(REC / 'inputs/reference.toml'): '26ebe0ec216b24d9b15e31ce1747b253a98e31fe18ea12932c70af2c3705ee8f',
    str(REC / 'inputs/source-provenance.toml'): 'f16d29189f0f64690c843457f249dc05e596d634e7b746c95a4853ffec5a1468',
    str(REC / 'input-validation.json'): 'afe033ff4e4ac759328925e9e4c0214caf1cc63f103d4f85eb70d61fccab4530',
    str(REC / 'evidence/recovered-reference.toml'): '49b2774e8625008d73ac3d207ecc3c48494bdd9bf1e157c0cf0c1daa68f7384a',
    str(REC / 'evidence/manifest.json'): '1639f0636f8a06d4ff7be49f7ec23140dd06d3d0438e1d3b998ea0595d538b06',
    str(REC / 'evidence/recovery-audit.json'): '7d203ab23b4673ee4898c522eba1f3bb3da5e45cf71c92c3a15fd04affe6229d',
    str(REC / 'repair-complete.json'): 'fd67e5a0da3af8081ccaf9f018946a500a38311543d3bf48beb25e6111138586',
    str(proof): C.sha(proof),
}
for row in prefix['evidence']:
    pins[row['path']] = row['sha256']
runtime = C.read_toml(R / 'runtime-pins.toml')
for p, h in (('canonical_config_path','canonical_config_sha256'),
             ('recorded_runtime_config_path','recorded_runtime_config_sha256')):
    pins[runtime[p]] = runtime[h]
for path, digest in pins.items():
    C.need(C.sha(path) == digest, 'Input/evidence hash differs: ' + path)
config = dict(
    schema_version=1, authorization='RUN-01', N=1024, rate='1/2', hydrophone=2,
    numerical_lock=str(C.LOCK), minimum_free_disk_bytes=C.RESERVE,
    threads=1, receiver_order=['daria','iris'], resume_h1_automatically=False, automatic_retry=False,
    chunk_cases=47, temporary_state_budget_bytes=536870912, max_worker_rss_bytes=3355443200,
    controller_sha256=C.sha(R / 'controller.py'),
    registered_local_files=['controller.py','freeze_config.py','runtime-pins.toml','input_bundle_h2.jl',
        'daria_worker.jl','iris_worker.jl','test_controller.py','test_input_bundle_h2.py',
        'test_daria_worker.py','test_iris_worker.py','manual-bootstrap-repair.json'],
    input_root=str(REC / 'inputs'), reference_path=str(REC / 'inputs/reference.toml'),
    reference_sha256=pins[str(REC / 'inputs/reference.toml')],
    input_validation_path=str(REC / 'input-validation.json'), input_pins=pins,
    prefix_preservation_path=str(proof), prefix_preservation_sha256=pins[str(proof)],
    h1_pause_path=str(R.parent / 'daria-s2log-n2048-r12-h1-20261215-001/control/operator-pause-20261215-001.json'),
    h1_pause_sha256='1aa9fe1bb77244430ba2b6a42863ecf1b66e75bdec2653867a813c9f37301ccd',
    h1_unit='daria-n2048-r12-h1-campaign-20261215-001.service',
    julia_bin='/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia',
    environment=dict(JULIA_NUM_THREADS='1', OPENBLAS_NUM_THREADS='1', FFTW_NUM_THREADS='1',
        OMP_NUM_THREADS='1', MKL_NUM_THREADS='1', JULIA_NUM_PRECOMPILE_TASKS='1',
        JULIA_PKG_OFFLINE='true', JULIA_PKG_PRECOMPILE_AUTO='0', JULIA_HEAP_SIZE_HINT='1600M',
        MALLOC_ARENA_MAX='2', DARIA_PYTHON='/usr/bin/python3.11',
        DARIA_PACKAGE_ROOT='/home/gabiel/Documents/GitHub/daria-h23-results-ofdm-runners/code',
        DARIA_DATA_ROOT='/home/gabiel/Documents/GitHub/JadeJcade/usb_transfer/DARIA_H23_WINDOWS_4CORE_001/inputs/data'),
    receivers={
        'daria': dict(case_start=8988,case_end=9024,preserved_completed_cases=8987,
            source_commit='6840bb2a8076d50f799940da3f5107b42b555b0c',
            scientific_source_run_path=str(R.parent / 'daria-s2log-r12-h3-final752-20261215-001/output/run.toml'),
            scientific_source_run_sha256='247616fd7e65f1c5a66d8bb0a388711ee0a3a8e054bef2c30de6edff994133eb',
            worker='daria_worker.jl',
            project='/home/gabiel/Documents/GitHub/daria-h23-results-s2log-r12-h1-20261213/experiments/receiver-compatibility-n1024'),
        'iris': dict(case_start=8273,case_end=9024,preserved_completed_cases=8272,
            source_commit='4605e5f283b317c1ab4cb9000f0466257a290995',
            scientific_source_run_path=str(R.parent / 'iris-bp-r12-h3-final752-20261215-002/output/run.toml'),
            scientific_source_run_sha256='b35f73609e01e898ded0fa55844859ca34ebd05232771f90f783681a9eaf753a',
            worker='iris_worker.jl',
            project=str(R.parent / 'iris-bp-r12-h3-final752-20261215-001/frozen-source-003/experiments/receiver-compatibility-n1024')),
    })
C.prefix_guard(config)
C.pause_guard(config)
C.input_guard(config)
C.save(R / 'controller-config.json',config)
print(json.dumps(dict(config_path=str(R/'controller-config.json'),config_sha256=C.sha(R/'controller-config.json'),
    controller_sha256=config['controller_sha256'],input_pins=len(pins),status='frozen'),sort_keys=True))
