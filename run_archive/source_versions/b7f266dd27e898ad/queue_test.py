"""Validate the queued comparison without launching measured-channel jobs."""
import copy
import csv
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location('receiver67_queue', Path(__file__).with_name('queue.py'))
q = importlib.util.module_from_spec(spec)
spec.loader.exec_module(q)


class QueueTests(unittest.TestCase):
    def test_exact_matrix_and_owners(self):
        plan = q.read_json(q.PLAN)
        q.check_plan(plan)
        self.assertIsInstance(plan['launch_authorized'], bool)
        for owner in plan['assignments']:
            jobs = [j for j in plan['jobs'] if j['machine'] == owner['machine']]
            self.assertEqual(len(jobs), 20)
            self.assertEqual({j['hydrophone'] for j in jobs}, {owner['hydrophone']})
        for change in ('duplicate', 'receiver', 'owner', 'snr'):
            bad = copy.deepcopy(plan)
            if change == 'duplicate': bad['jobs'][1] = bad['jobs'][0]
            if change == 'receiver': bad['jobs'][0]['receivers'].append('standard')
            if change == 'owner': bad['jobs'][0]['machine'] = 'DESKTOP-18TO2OC'
            if change == 'snr': bad['snr_db'].pop()
            with self.assertRaises(ValueError): q.check_plan(bad)

    def test_archived_references_are_complete_and_pinned(self):
        for job in q.read_json(q.PLAN)['jobs']:
            cases, manifest = q.reference_rows(job)
            self.assertEqual(len(cases), 752)
            self.assertEqual(manifest['configuration']['modem']['np'], 512)
        bad = copy.deepcopy(job)
        bad['reference_hashes']['frames.csv'] = '0' * 64
        with self.assertRaises(ValueError): q.reference_rows(bad)

    def test_per_frame_replay_fields_and_per_case_pairing(self):
        job = q.read_json(q.PLAN)['jobs'][0]
        rows = q.read_rows(q.ROOT / job['reference_job'] / 'frames.csv')
        q.select_cases(rows)
        bad = copy.deepcopy(rows)
        bad[1]['corrected_sha256'] = '0' * 64
        with self.assertRaises(ValueError): q.select_cases(bad)
        bad = copy.deepcopy(rows)
        frame = bad[0]['frame']; snr = bad[4]['snr_db']
        for row in bad:
            if row['frame'] == frame and row['snr_db'] == snr: row['noise_seed'] = '99'
        with self.assertRaisesRegex(ValueError, 'frame'): q.select_cases(bad)

    def test_launch_denied_before_side_effects(self):
        plan = q.read_json(q.PLAN)
        plan['launch_authorized'] = False
        with tempfile.TemporaryDirectory() as tmp, patch.object(q.subprocess, 'run') as run, \
                patch.object(q.subprocess, 'check_output') as read:
            out = Path(tmp) / 'must-not-exist'
            with self.assertRaisesRegex(ValueError, 'not authorized'):
                q.launch(plan, out, Path(tmp), 'julia')
            self.assertFalse(out.exists())
            run.assert_not_called(); read.assert_not_called()

    def test_result_pairing_and_cross_platform_limits(self):
        reference = q.reference_rows(q.read_json(q.PLAN)['jobs'][0])[0][0]
        row = dict(reference, receiver='receiver6', status='decoded', bit_errors='0',
                   decoded_bits=reference['payload_bits'], frame_success='true', sample_hashes_match='true',
                   **{'reference_'+f:reference[f] for f in q.HASH_FIELDS})
        q.check_result_row(row, reference)
        for field, value in [('receiver', 'standard'), ('corrected_sha256', '0'*64),
                             ('payload_seed', '1'), ('decoded_bits', '0')]:
            with self.assertRaises(ValueError): q.check_result_row(dict(row, **{field:value}), reference)
        different = dict(row, corrected_sha256='0'*64, sample_hashes_match='false')
        q.check_result_row(different, reference, cross_platform=True)
        for field,value in [('payload_sha256','0'*64), ('reference_power','1'), ('timing_samples','123')]:
            with self.assertRaises(ValueError):
                q.check_result_row(dict(different, **{field:value}), reference, cross_platform=True)

    def test_full_validation_rejects_incomplete_wrong_trace_and_corruption(self):
        plan = q.read_json(q.PLAN); job = plan['jobs'][0]
        cases, original = q.reference_rows(job)
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp)
            q.prepare_cases(job, out/'reference_cases.toml')
            (out/'config.toml').write_bytes((q.ROOT/job['reference_job']/'config.toml').read_bytes())
            files=[]
            for archive in ['source/JunaCore/src/JunaCore.jl', 'environment/Project.toml', 'environment/Manifest.toml']:
                target=out/archive; target.parent.mkdir(parents=True,exist_ok=True); target.write_text('fixture')
                files.append({'archive':archive,'sha256':q.sha(target),'path':str(target)})
            plan=copy.deepcopy(plan); plan['source_sha256']={'JunaCore/src/JunaCore.jl':files[0]['sha256']}
            inputs=[]
            for capture in range(1,5):
                path=out/f'red_{capture}.mat'; path.write_text(f'fixture {capture}')
                digest=q.sha(path);plan['input_sha256'][path.name]=digest
                inputs.append({'capture':capture,'path':str(path),'sha256':digest,'bytes':path.stat().st_size})
            rows=[]
            for receiver in q.RECEIVERS:
                q.write_json(out/(receiver+'.json'), [{'mode':receiver,'baseline_likelihood':'pilot_variance',
                    'variance_combiner':'fixed','fallback_used':False,'ldpc_scope':'frame',
                    'frontend':'standard' if receiver=='receiver6' else 'pfft','decoder_calls':1,'codewords':1}])
                for r in cases:
                    rows.append(dict(r,**{'reference_'+f:r[f] for f in q.HASH_FIELDS},receiver=receiver,status='decoded',bit_errors='1',decoded_bits=r['payload_bits'],
                        frame_success='false',sample_hashes_match='true',receiver_trace=receiver+'.json',
                        receiver_trace_sha256=q.sha(out/(receiver+'.json'))))
            def write_csv(name, items):
                with (out/name).open('w',newline='') as f:
                    w=csv.DictWriter(f,fieldnames=list(items[0]));w.writeheader();w.writerows(items)
            manifest={'study':'receiver67_n1024','scope':'full','matrix':{'receivers':list(q.RECEIVERS),
                'capture':job['capture'],'hydrophone':job['hydrophone'],'frame_indices':list(range(1,48)),
                'snr_db':list(range(0,31,2)),'frame_rows':1504},'reference_job':job['id'],
                'reference_hashes':job['reference_hashes'],'reference_kernel':original['environment']['kernel'],
                'configuration_sha256':job['reference_hashes']['config.toml'],
                'reference_cases_sha256':q.sha(out/'reference_cases.toml'),
                'source':{'files':files[:1]},'frontend_source':[], 'inputs':inputs,
                'environment':{'julia':'1.12.6','threads':1,'kernel':original['environment']['kernel'],'files':files[1:]}}
            def seal():
                write_csv('frames.csv',rows)
                write_csv('aggregate.csv',q.aggregate_rows(rows,['snr_db','receiver']))
                q.write_json(out/'manifest.json',manifest)
                q.write_json(out/'completion.json',{'status':'complete','frame_rows':1504,'aggregate_rows':32,
                    **{stem+'_sha256':q.sha(out/(stem+'.'+ext)) for stem,ext in
                       [('frames','csv'),('aggregate','csv'),('manifest','json')]}})
            seal()
            self.assertEqual(q.validate_result(out,job,plan=plan)['paired_cases'],752)
            valid_trace=q.read_json(out/'receiver6.json')
            for field,value in [('frontend','pfft'),('ldpc_scope','block'),('decoder_calls',2),('codewords',2)]:
                changed=copy.deepcopy(valid_trace);changed[0][field]=value
                q.write_json(out/'receiver6.json',changed)
                for r in rows:
                    if r['receiver']=='receiver6':r['receiver_trace_sha256']=q.sha(out/'receiver6.json')
                seal()
                with self.assertRaisesRegex(ValueError,'trace'):q.validate_result(out,job,plan=plan)
            q.write_json(out/'receiver6.json',valid_trace)
            for r in rows:
                if r['receiver']=='receiver6':r['receiver_trace_sha256']=q.sha(out/'receiver6.json')
            removed=rows.pop();seal()
            with self.assertRaisesRegex(ValueError,'matrix'):q.validate_result(out,job,plan=plan)
            rows.append(removed);seal()
            q.write_json(out/'receiver6.json',[{'mode':'standard','baseline_likelihood':'legacy','variance_combiner':'fixed'}])
            for r in rows:
                if r['receiver']=='receiver6':r['receiver_trace_sha256']=q.sha(out/'receiver6.json')
            seal()
            with self.assertRaisesRegex(ValueError,'trace'):q.validate_result(out,job,plan=plan)
            q.write_json(out/'receiver6.json',[{'mode':'receiver6','baseline_likelihood':'pilot_variance','variance_combiner':'fixed','fallback_used':False,
                'ldpc_scope':'frame','frontend':'standard','decoder_calls':1,'codewords':1}])
            for r in rows:
                if r['receiver']=='receiver6':r['receiver_trace_sha256']=q.sha(out/'receiver6.json')
            seal();(out/'aggregate.csv').write_text('corrupt')
            with self.assertRaisesRegex(ValueError,'hash'):q.validate_result(out,job,plan=plan)
            seal();(out/'red_1.mat').write_text('changed')
            with self.assertRaisesRegex(ValueError,'input'):q.validate_result(out,job,plan=plan,verify_inputs=True)


if __name__=='__main__': unittest.main()
