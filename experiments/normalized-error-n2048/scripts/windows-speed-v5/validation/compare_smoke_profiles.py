"""Compare the independently persisted v4 and v5 smoke outputs."""
from pathlib import Path
import datetime
import json
import subprocess
import sys
import tomllib

bundle = Path(__file__).resolve().parents[1] / 'outputs/daria-windows'
sys.path.insert(0,str(bundle))
import runner_case_parallel as runner
cfg = runner.settings(runner.argparse.Namespace(data=None,workers=None,hydrophones=None))
parent = bundle / 'campaign-results-windows-008/h1/campaign/cases'
current = bundle / 'campaign-results-windows-009/h1/campaign/cases'
artifacts = ('posterior.bin', 'terminal-channel.bin')
input_fields = ('case_id', 'received_sha256', 'corrected_sha256', 'replayed_sha256', 'noise_sha256')
result_fields = ('status', 'payload_errors', 'syndrome', 'known_bits_valid', 'crc_valid', 'iterations_run',
                 'payload_output_sha256', 'decoder_bits_sha256')
compared = 0
for receipt_path in parent.rglob('completion.toml'):
    baseline = tomllib.loads(receipt_path.read_text())
    if baseline['ordinal'] > 188:
        continue
    counterpart = current / receipt_path.relative_to(parent)
    candidate = tomllib.loads(counterpart.read_text())
    assert baseline['case_id'] == candidate['case_id']
    assert all(baseline['artifact_sha256'][name] == candidate['artifact_sha256'][name] for name in artifacts), baseline['case_id']
    for filename, fields in (('input.toml', input_fields), ('result.toml', result_fields)):
        left = tomllib.loads(receipt_path.with_name(filename).read_text())
        right = tomllib.loads(counterpart.with_name(filename).read_text())
        assert all(left[field] == right[field] for field in fields), (baseline['case_id'],filename)
    compared += 1
assert compared == 188, compared
values = subprocess.run([str(bundle/'runtime/julia-1.12.6/bin/julia.exe'),
                         '--startup-file=no', '--history-file=no', '--compiled-modules=existing',
                         f'--project={bundle / "campaign-results-windows-009/scaffolds/h1/frozen/environment"}',
                         str(Path(__file__).with_name('compare_smoke_values.jl'))],
                        env=runner.environment(cfg), capture_output=True,text=True,check=True)
assert 'EXACT_SMOKE_VALUES_PASSED cases=188 artifacts=752' in values.stdout
report = dict(status='passed', compared_cases=compared,
              exact_artifact_hash_matches=compared*len(artifacts), artifacts=list(artifacts),
              exact_deserialized_artifact_value_matches=752,
              input_identity_fields=list(input_fields), result_fields=list(result_fields),
              parent_profile='windows-speed-v4', candidate_profile='windows-speed-v5',
              checked_utc=datetime.datetime.now(datetime.timezone.utc).isoformat())
(bundle / 'CASE-PARALLEL-SMOKE-EQUIVALENCE.json').write_text(json.dumps(report,indent=2)+'\n')
print(json.dumps(report))
