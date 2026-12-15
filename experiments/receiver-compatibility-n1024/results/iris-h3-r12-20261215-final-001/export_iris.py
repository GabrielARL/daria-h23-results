#!/usr/bin/env python3.11
"""Export existing IRIS H3 results; no Julia decoding or waveform generation."""
import argparse
import json
import shutil
import subprocess
from collections import defaultdict
from datetime import datetime, timezone
from pathlib import Path
from publication_common import *

RUNS = Path('/home/gabiel/Documents/GitHub/JadeJcade-runs')
REPO = Path('/home/gabiel/Documents/GitHub/daria-h23-results-h3-r12-publish-20261215-001')
PUBLISHED_COMMIT = 'f09c982aec3ff540ba5559f4c16ccaf821687767'
PUBLISHED = 'experiments/receiver-compatibility-n1024/results/iris-h3-r05-tail-6001-8272-windows-20261214-001/'
FINAL = RUNS/'iris-bp-r12-h3-final752-20261215-002'
PRIOR = RUNS/'iris-bp-r12-h3-final752-20261215-001'
INPUT = RUNS/'daria-s2log-r12-h3-final752-20261215-001'
HISTORICAL = RUNS/'iris-bp-r12-20261213-001/references/h3.toml'
HISTORICAL_SHA = '70d92c46d2ec004f6bcc0b50e9a10d42135c78aad81e95398da16be4b79ac45d'


def public_tree():
    # Avoid `git archive` on a promisor commit: Git can hydrate unrelated blobs.
    # The materialized checkout is only a byte source; each byte string must
    # reproduce the exact Git blob OID in this fixed commit's scoped tree.
    tree = f'{PUBLISHED_COMMIT}:{PUBLISHED.rstrip("/")}'
    entries = subprocess.check_output(['git', '-C', str(REPO), 'ls-tree', '-r', '-z', tree])
    result = {}
    directory = (REPO/PUBLISHED).resolve()
    for entry in entries.split(b'\0'):
        if not entry:
            continue
        metadata, filename = entry.split(b'\t', 1)
        mode, kind, oid = metadata.decode().split()
        name = filename.decode()
        need(kind == 'blob' and mode == '100644' and name not in result, 'Unsupported public Git entry')
        path = directory/name
        need(path.is_file() and not path.is_symlink() and path.resolve().is_relative_to(directory),
             f'Missing materialized public blob: {name}')
        data = path.read_bytes()
        actual = hashlib.sha1(b'blob '+str(len(data)).encode()+b'\0'+data).hexdigest()
        need(actual == oid, f'Working bytes differ from exact published Git blob: {name}')
        result[name] = data
    need(len(result) == 4584, 'Unexpected exact published subtree size')
    return result


def base_row(case, index, m, identity, state, receipt_sha, marker_sha, run_sha, source, segment, scope):
    p, c, s, f = axis(case)
    prospective = index > 8272
    return dict(case_id=case, population_case_index=index, pilot_id=p, capture=c, snr_db=s, frame=f,
                **m, **{k: identity[k] for k in FIVE}, configuration_sha256=CONFIGS[p], graph_sha256=GRAPH,
                state_sha256=state, receipt_sha256=receipt_sha, completion_marker_sha256=marker_sha,
                run_sha256=run_sha, source_commit=source, segment=segment, verification_scope=scope,
                receipt_metadata_included=index > 6000, state_rehashed_this_export=prospective,
                prospective_inputs=prospective, historical_reference_equivalence_claimed=not prospective)


def audit_run(run, complete, summary, run_data, selected, commit):
    need(run['case_ids'] == selected and run['source_commit'] == commit
         and run['rate'] == '1/2' and run['hydrophone'] == 3
         and run['native_parameters'] == PARAMETERS and run['baseline_likelihood'] == 'legacy'
         and run['native_strict_early_stopping'] is True, 'Native run scope/profile')
    need(complete['status'] == summary['status'] == 'complete'
         and complete['completed_cases'] == summary['completed_cases'] == len(selected)
         and complete['run_sha256'] == summary['run_sha256'] == sha(run_data), 'Native completion binding')
    need(not complete['population_complete'] and not summary['population_complete'], 'Native interval scope')


def export(out):
    need(not out.exists(), 'Fresh output directory required')
    ids = population()
    published = public_tree()
    manifest = json.loads(published['manifest.json'])['files']
    for name, meta in manifest.items():
        need(name in published and len(published[name]) == meta['bytes'] and sha(published[name]) == meta['sha256'],
             f'Published Git artifact differs: {name}')
    review = json.loads((FINAL/'prefix-preservation.json').read_text())
    for path, digest in review['bound_artifacts'].items():
        name = str(Path(path)).split(PUBLISHED, 1)[1]
        need(sha(published[name]) == digest, 'Pinned 8272 predecessor artifact differs')
    verification = json.loads(published['completion-verification.json'])
    need(verification['status'] == 'passed' and verification['combined_completed_cases'] == 8272
         and verification['authenticated_preserved_prefix_cases'] == 6000 and verification['authenticated_tail_cases'] == 2272
         and verification['all_state_receipt_marker_triples_authenticated'] is True
         and verification['all_rejections_retained'] is True and verification['worker_exit_code'] == 0, 'Published predecessor completion')
    historical = load(HISTORICAL)
    need(hash_file(HISTORICAL) == HISTORICAL_SHA and set(historical['cases']) == set(ids[:8272]), 'Historical physical reference')
    prospect = load(INPUT/'inputs/reference.toml')
    need(set(prospect['cases']) == set(ids[8272:]), 'Prospective reference scope')
    input_validation = json.loads((INPUT/'input-validation.json').read_text())
    need(input_validation['status'] == 'passed' and input_validation['cases'] == 752
         and input_validation['historical_reference_equivalence_claimed'] is False
         and input_validation['historical_h3_overlap_cases_verified'] == 8, 'Prospective input independent validation')
    for key, name in [('reference_sha256', 'reference.toml'), ('completion_sha256', 'completion.toml'),
                      ('request_sha256', 'canonical-input-request.toml'), ('provenance_sha256', 'source-provenance.toml')]:
        need(input_validation[key] == hash_file(INPUT/'inputs'/name), 'Prospective input binding')
    rows, pairs, source_maps = [], {}, {}
    for label, directory, start, end, commit in [('published_prefix_1_6000', 'preserved-prefix', 1, 6000, CORE),
                                               ('published_tail_6001_8272', 'tail', 6001, 8272, TAIL_CORE)]:
        run_data = published[f'{directory}/run.toml']
        run = toml(run_data); comp = toml(published[f'{directory}/completion.toml'])
        summary = toml(published[f'{directory}/summary.toml'])
        audit = json.loads(published['prefix-audit.json' if start == 1 else 'tail-audit.json'])
        need(sha(published[f'{directory}/summary.toml']) == comp['summary_sha256'] == audit['summary_sha256']
             and sha(published[f'{directory}/completion.toml']) == audit['completion_sha256'], 'Published summary/audit binding')
        audit_run(run, comp, summary, run_data, ids[start-1:end], commit)
        need(run['reference_sha256'] == HISTORICAL_SHA and audit['status'] == 'passed'
             and audit['authenticated_cases'] == end-start+1 and audit['source_closure_authenticated'] is True,
             'Published predecessor audit/profile')
        csv_data = csv_rows(published['prefix-results.csv' if start == 1 else 'tail-results.csv'])
        need([r['case_id'] for r in csv_data] == ids[start-1:end], 'Published result table population/order')
        inventory = {r['case_id']: r for r in audit['inventory']}
        need(set(inventory) == set(ids[start-1:end]), 'Published checkpoint inventory')
        before = len(rows)
        for index, csv_row in enumerate(csv_data, start):
            case = csv_row['case_id']; inv = inventory[case]
            need(int(csv_row['population_case_index']) == inv['population_case_index'] == index, 'Published population index')
            m = metrics(csv_row)
            need(inv['state_bytes'] == m['state_bytes'] and summary['case_receipt_sha256'][case] == inv['receipt_sha256'],
                 'Published CSV/checkpoint binding')
            scope = 'published_metrics_and_publisher_checkpoint_audit'
            if start > 1:
                rb, mb = published[f'tail/cases/{case}.toml'], published[f'tail/case_completion/{case}.toml']
                rec, rm = verify_receipt(case, rb, mb, sha(run_data), commit, historical['cases'][case])
                need(rm == m and sha(rb) == inv['receipt_sha256'] and sha(mb) == inv['marker_sha256']
                     and rec['state_sha256'] == inv['state_sha256'], 'Published tail receipt/CSV/inventory binding')
                pairs[f'cases/{case}.toml'], pairs[f'case_completion/{case}.toml'] = rb, mb
                scope = 'published_receipt_marker_bytes_and_publisher_state_audit'
            rows.append(base_row(case, index, m, historical['cases'][case], inv['state_sha256'],
                                 inv['receipt_sha256'], inv['marker_sha256'], sha(run_data), commit, label, scope))
        need(totals(rows[before:]) == summary['totals'] == audit['totals'], 'Recomputed published totals')
        source_maps[label] = run['sources']
    need(totals(rows) == verification['totals'], 'Recomputed 8272 totals')
    print('Published 8272 metrics and audits verified; 2272 raw receipt/marker pairs checked.', flush=True)
    output = FINAL/'output'
    run_data = (output/'run.toml').read_bytes(); run = toml(run_data)
    comp = load(output/'completion.toml'); summary = load(output/'summary.toml')
    audit_run(run, comp, summary, run_data, ids[8272:], CORE)
    need(comp['summary_sha256'] == hash_file(output/'summary.toml'), 'Final summary SHA')
    terminal = json.loads((FINAL/'control/terminal.json').read_text())
    audit = json.loads((FINAL/'control/final-audit.json').read_text())
    need(terminal['state'] == 'complete' and terminal['completed_cases'] == 752 and terminal['pending_cases'] == 0
         and terminal['final_audit_sha256'] == hash_file(FINAL/'control/final-audit.json')
         and audit['status'] == 'passed' and audit['completed_cases'] == 752 and audit['run_sha256'] == sha(run_data), 'Final terminal audit')
    live = json.loads((FINAL/'control/live-production-verified.json').read_text())
    need(live['lock_path'] == '/tmp/jadejcade-r3-exclusive.lock' and live['lock_contention_probe_blocked'] is True
         and live['controller_time_and_julia_inherited_same_lock'] is True, 'Global numerical lock audit')
    for name in ('launch.json', 'preflight-passed.json', 'production-launch.json'):
        need(live[name]['sha256'] == hash_file(FINAL/'control'/name), 'Live production evidence binding')
    prior_review = json.loads((FINAL/'prior-attempt-review.json').read_text())
    need(prior_review['completed_cases'] == 0 and prior_review['automatic_retry'] is False, 'Prior stopped attempt scope')
    for path, digest in prior_review['bound_artifacts'].items():
        need(hash_file(path) == digest, 'Prior stopped attempt evidence changed')
    for name in ('cases', 'states', 'case_completion', 'validation'):
        path = PRIOR/'output'/name
        need(not path.exists() or not any(path.iterdir()), 'Prior stopped attempt has scientific cases')
    need(run['prospective_new_inputs'] is True and run['historical_reference_equivalence_claimed'] is False
         and run['orchestration_attempt_id'] == 'H3-R12-IRIS-FINAL752-20261215-002', 'Prospective run registration')
    for kind in ('cases', 'case_completion', 'states'):
        expected = {f'{case}.jls.gz' if kind == 'states' else f'{case}.toml' for case in ids[8272:]}
        need({p.name for p in (output/kind).iterdir()} == expected, f'Final {kind} complete inventory')
    before = len(rows); state_bytes = 0
    for index, case in enumerate(ids[8272:], 8273):
        rb = (output/f'cases/{case}.toml').read_bytes(); mb = (output/f'case_completion/{case}.toml').read_bytes()
        rec, m = verify_receipt(case, rb, mb, sha(run_data), CORE, prospect['cases'][case])
        identity = rec['input_identity']
        need(identity['prospective_new_inputs'] is True and identity['historical_reference_equivalence_claimed'] is False,
             'Prospective receipt label')
        need(summary['case_receipt_sha256'][case] == sha(rb) and rec['population_case_index'] == index, 'Final receipt/index binding')
        path = output/rec['state_path']
        need(path.resolve() == (output/'states'/f'{case}.jls.gz').resolve() and hash_file(path) == rec['state_sha256']
             and path.stat().st_size == rec['state_bytes'], f'Actual local state SHA/size: {case}')
        state_bytes += path.stat().st_size
        daria = load(INPUT/f'output/cases/{case}.toml')['input_identity']
        need(all(identity[k] == daria[k] for k in FIVE), 'IRIS/DARIA physical inputs differ')
        rows.append(base_row(case, index, m, identity, rec['state_sha256'], sha(rb), sha(mb), sha(run_data),
                             CORE, 'local_prospective_8273_9024', 'local_receipt_marker_and_full_state_bytes'))
        pairs[f'cases/{case}.toml'], pairs[f'case_completion/{case}.toml'] = rb, mb
        if index % 200 == 0:
            print(f'Fresh local state hashing through case {index}/9024.', flush=True)
    need(totals(rows[before:]) == summary['totals'], 'Recomputed final 752 totals')
    gate = load(output/'validation/p15.toml')
    need(gate['status'] == 'passed' and gate['full_raw_exact'] and gate['bp_scratch_exact']
         and gate['input_unchanged'] and gate['payload_scoring_calls'] == 0
         and gate['run_sha256'] == sha(run_data) and hash_file(output/gate['state_path']) == gate['state_sha256'], 'Native full-state equivalence gate')
    source_maps['local_prospective_8273_9024'] = run['sources']
    compatibility, source_blobs, excluded = {}, {}, {}
    normalized_local = {k.replace('\\', '/'): v for k, v in run['sources'].items()}
    kernel_keys = [k for k in normalized_local if k.startswith('prepared/iris/') or
                   k in ('runner/iris_adapter.jl', 'runner/iris_speed_adapter.jl', 'runner/iris_speed_geometry.jl',
                         'runner/iris_speed_kernels.jl', 'runner/iris_campaign.jl', 'runner/iris_campaign_card.toml')]
    need(len(kernel_keys) >= 11, 'Scientific kernel inventory')
    for label, mapping in source_maps.items():
        if label == 'local_prospective_8273_9024':
            continue
        normal = {k.replace('\\', '/'): v for k, v in mapping.items()}
        for key in kernel_keys:
            need(normal[key]['sha256'] == normalized_local[key]['sha256'], f'Native scientific kernel changed {label}: {key}')
        compatibility[label] = {key: normal[key]['sha256'] for key in kernel_keys}
    for key, binding in run['sources'].items():
        data = (output/binding['snapshot']).read_bytes()
        need(sha(data) == binding['sha256'] == hash_file(binding['path']), 'Frozen source snapshot changed')
        suffix = str(binding['path']).lower()
        if any(suffix.endswith(x) for x in ('.jls', '.jls.gz', '.bin', '.mat', '.npz')):
            excluded[binding['sha256']] = dict(logical_name=key, path=binding['path'], bytes=len(data),
                                               reason='Binary scientific arrays retained locally, excluded from Git')
        else:
            source_blobs[f'source_snapshot/{binding["sha256"]}'] = data
    grouped, by_snr = defaultdict(list), defaultdict(list)
    for row in rows:
        grouped[row['pilot_id'], row['capture'], row['snr_db']].append(row)
        by_snr[row['pilot_id'], row['snr_db']].append(row)
    need([r['case_id'] for r in rows] == ids and len(grouped) == 192 and len(by_snr) == 48, 'Full population/group inventory')
    cells, curves = [], []
    for groups, result, expected_size in ((grouped, cells, 47), (by_snr, curves, 188)):
        for key, group in groups.items():
            need(len(group) == expected_size, 'Incomplete aggregate cell')
            p, s = key[0], key[-1]
            axes = dict(pilot_id=p, pilot_ratio={'p025': .025, 'p05': .05, 'p15': .15}[p], snr_db=s)
            if len(key) == 3:
                axes['capture'] = key[1]
            t = totals(group)
            result.append(dict(**axes, **t, ber=t['payload_errors']/t['payload_bits'], complete=True,
                               prospective_input_cases=sum(r['prospective_inputs'] for r in group)))
    total = totals(rows)
    need(total['cases'] == 9024 and total['payload_bits'] == 38989696 and len(pairs) == 6048, 'Complete denominator/receipt metadata count')
    out.mkdir(parents=True)
    write_csv(out/'frames.csv', rows); write_csv(out/'cells.csv', cells); write_csv(out/'ber_vs_snr.csv', curves)
    write_archive(out/'receipts-and-markers.tar.gz', pairs)
    write_archive(out/'frozen-source-snapshots.tar.gz', source_blobs)
    write_json(out/'source-map.json', source_maps)
    write_json(out/'retained-local-source-blobs.json', excluded)
    write_json(out/'scientific-kernel-compatibility.json', dict(status='passed', scientific_kernels_equal=True,
        kernel_count=len(kernel_keys), source_commits=[CORE, TAIL_CORE], comparisons=compatibility,
        wrapper_and_input_loader_identity_claimed=False, cross_platform_state_equality_claimed=False))
    for name, data in published.items():
        if name.startswith(('tail/cases/', 'tail/case_completion/')):
            continue
        destination = out/'evidence/published-8272'/name
        destination.parent.mkdir(parents=True, exist_ok=True); destination.write_bytes(data)
    for directory, target in [(FINAL, 'successful-002'), (PRIOR, 'stopped-001')]:
        for path in directory.iterdir():
            if path.is_file() and path.suffix in ('.json', '.toml', '.py', '.jl'):
                dest = out/'evidence'/target/path.name; dest.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(path, dest)
        for folder in ('control', 'output'):
            for path in (directory/folder).iterdir():
                if path.is_file() and path.name not in ('queue.lock', 'controller.lock'):
                    need(not path.name.endswith(('.jls', '.jls.gz')), 'Unexpected direct binary state')
                    dest = out/'evidence'/target/folder/path.name; dest.parent.mkdir(parents=True, exist_ok=True)
                    shutil.copyfile(path, dest)
    for name in ('generation-registration.toml', 'canonical-input-request.toml', 'reference.toml', 'source-provenance.toml',
                 'overlap-audit.toml', 'completion.toml'):
        dest = out/'evidence/prospective-inputs'/name; dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(INPUT/'inputs'/name, dest)
    for name in ('input-validation.json', 'verify_inputs.py', 'test_verify_inputs.py', 'input_plan.toml', 'produce_inputs.jl'):
        shutil.copyfile(INPUT/name, out/'evidence/prospective-inputs'/name)
    shutil.copyfile(HISTORICAL, out/'evidence/published-8272/historical-reference.toml')
    write_archive(out/'prospective-input-metadata.tar.gz', {f'cases/{p.name}': p.read_bytes()
                  for p in (INPUT/'inputs/cases').glob('*.toml')})
    (out/'evidence/successful-002/native-validation').mkdir(parents=True, exist_ok=True)
    shutil.copyfile(output/'validation/p15.toml', out/'evidence/successful-002/native-validation/p15.toml')
    write_json(out/'snapshot.json', dict(schema_version=1, status='complete', receiver='IRIS-BP', N=1024, rate='1/2', hydrophone=3,
        completed_cases=9024, pending_cases=0, population_total_cases=9024, complete_cells=192, frames_per_cell=47,
        complete_snr_aggregates=48, frames_per_snr_aggregate=188, totals=total,
        source_commit=CORE, published_tail_source_commit=TAIL_CORE, publication_commit=PUBLISHED_COMMIT,
        baseline_likelihood='legacy', native_parameters=PARAMETERS, native_strict_early_stopping=True,
        source_closure_before_decode=True, historical_reference_cases=8272, newly_registered_input_cases=752,
        historical_reference_equivalence_claimed_for_prospective_inputs=False, raw_receipt_marker_pairs_included=3024,
        prefix6000_raw_receipts_available_in_this_package=False, prefix6000_verification_scope='Original publisher audit and published metrics/hash inventory',
        published_state_hashes_authenticated_by_publisher=8272, local_state_hashes_freshly_rechecked=752,
        local_state_bytes_freshly_rechecked=state_bytes, input_hashes_match_daria_for_final752=True,
        receiver_reexecution_or_payload_rescoring_performed=False, speed_comparison_claimed=False,
        created_utc=datetime.now(timezone.utc).isoformat()))
    write_json(out/'validation.json', dict(schema_version=1, status='passed', metrics_cases_verified=9024,
        raw_receipt_marker_pairs_verified=3024, prefix_metrics_and_publisher_checkpoint_audit_cases=6000,
        published_state_audit_cases=8272, local_saved_states_freshly_sha256_checked=752, local_state_bytes=state_bytes,
        local_input_identities_match_daria_cases=752, actual_receipt_five_input_hashes_rechecked=3024,
        prefix6000_input_identity_fields_source='Pinned historical reference; no raw prefix receipt available in this package',
        all_cases_included_in_ber=True, complete_cells=192, complete_snr_aggregates=48,
        source_blobs_hashed=len(source_blobs)+len(excluded), source_blobs_published=len(source_blobs),
        retained_local_binary_source_blobs=len(excluded), prospective_input_cases=752,
        historical_reference_equivalence_claimed_for_prospective_inputs=False, native_equivalence_gate='Full raw state and BP scratch exact',
        original_001_preserved_with_zero_cases=True, explicit_global_numerical_lock_verified=True,
        new_receiver_execution_or_scoring=False))
    print(json.dumps(dict(status='passed', totals=total, local_state_bytes=state_bytes, source_blobs=len(source_blobs)), indent=2))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, required=True)
    export(parser.parse_args().output.resolve())
