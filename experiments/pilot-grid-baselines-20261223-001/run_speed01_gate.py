"""Execute registered SPEED-01 exactness/timing checks under the numerical lock."""
import argparse
import json
import os
from pathlib import Path
import subprocess

import controller as C

CASES = (
    'p07-snr10-red1-h1-f01', 'p10-snr20-red2-h2-f01',
    'p12-snr30-red3-h3-f01', 'p18-snr10-red4-h1-f47',
    'p20-snr20-red1-h2-f47', 'p22-snr30-red4-h3-f47',
    'p07-snr10-red3-h2-f17', 'p07-snr10-red2-h1-f38',
    'p07-snr30-red1-h1-f06', 'p07-snr10-red2-h1-f15',
)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--reference-run', type=Path, required=True)
    args = parser.parse_args()
    output, old = args.output.absolute(), args.reference_run.absolute()
    with C.numerical_lock() as fd:
        r, reference = C.registration(output), C.registration(old)
        manifest = json.loads(C.regular(r['import_manifest_file']).read_text())
        C.need(manifest['source_run_root'] == str(old) and
               manifest['source_registration_sha256'] == reference['_sha256'],
               'Gate reference differs from authenticated import origin')
        imported = C.imported_completed(output, r)
        lookup = {case['case_id']: case for case in C.all_cases()}
        C.need(all(case_id in imported for case_id in CASES), 'Gate reference cases are not authenticated imports')
        directory = output / 'speed01-gate'
        directory.mkdir()  # Never replace or automatically retry a failed gate.
        batch = directory / 'cases.toml'
        C.write_new(batch, C.toml_bytes(dict(cases=[lookup[key] for key in CASES])))
        script = Path(r['implementation_root']) / 'speed01_gate.jl'
        result_path = directory / 'result.toml'
        environment = os.environ.copy()
        environment.update({key: '1' for key in C.THREAD_KEYS})
        environment.update(PILOT_BASELINE_LOCK_FD=str(fd), JULIA_PKG_OFFLINE='true',
                           JULIA_PKG_PRECOMPILE_AUTO='0', MALLOC_ARENA_MAX='2')
        command = [r['julia'], '--startup-file=no', '--threads=1', '--gcthreads=1',
                   '--project=' + r['project_root'], str(script), str(output / 'registration.toml'),
                   str(old / 'registration.toml'), str(batch), str(result_path)]
        C.save_new(directory / 'started.json', dict(status='started', registration_sha256=r['_sha256'],
            source_registration_sha256=reference['_sha256'], gate_script_sha256=C.sha(script),
            case_list_sha256=C.sha(batch), command=command, started_utc=C.utc(), automatic_retry=False))
        with (directory / 'worker.log').open('xb') as log:
            process = subprocess.run(command, env=environment, pass_fds=(fd,), stdout=log,
                                     stderr=subprocess.STDOUT, cwd=output, check=False)
        if process.returncode != 0:
            C.save_new(directory / 'terminal.json', dict(status='failed_requires_review',
                exit_code=process.returncode, completed_utc=C.utc(), automatic_retry=False))
            raise ValueError('SPEED-01 gate failed; all evidence retained, optimized campaign not authorized')
        result = C.toml(result_path)
        C.need(result['status'] == 'passed' and result['comparison_case_ids'] == list(CASES),
               'Gate result coverage differs')
        C.registration(output)  # Reauthenticate sources, captures and complete origin snapshot.
        report = dict(result, registration_sha256=r['_sha256'],
            source_registration_sha256=reference['_sha256'],
            acquisition_sha256=r['acquisition_sha256'], gate_script_sha256=C.sha(script),
            result_sha256=C.sha(result_path), case_list_sha256=C.sha(batch),
            started_sha256=C.sha(directory / 'started.json'))
        report_path = directory / 'report.json'
        C.save_new(report_path, report)
        C.save_new(directory / 'terminal.json', dict(status='passed', exit_code=0,
            report_sha256=C.sha(report_path), completed_utc=C.utc(), automatic_retry=False))
        print(json.dumps(dict(status='passed', comparison_cases=len(CASES),
            report=str(report_path),
            median_paired_acquisition_speedup=result['median_paired_acquisition_speedup'])))


if __name__ == '__main__':
    main()
