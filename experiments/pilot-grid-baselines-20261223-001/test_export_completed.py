"""Pure metadata/export tests; no Julia, physical recordings or receiver runs."""
import importlib.util
import json
from pathlib import Path
import shutil
import tarfile
import tempfile
import types
import unittest
from unittest.mock import patch


def module(name, file):
    spec = importlib.util.spec_from_file_location(name, Path(__file__).with_name(file))
    result = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(result)
    return result


E = module('completed_export', 'export_completed.py')
C = module('completed_export_controller_test', 'controller.py')


def toml_bytes(data):
    scalars, tables, arrays = [], [], []
    for key, value in data.items():
        key = json.dumps(key)
        if isinstance(value, dict):
            tables.append('['+key+']\n'+''.join(json.dumps(k)+' = '+json.dumps(v)+'\n' for k, v in value.items()))
        elif isinstance(value, list) and value and isinstance(value[0], dict):
            arrays.extend('[['+key+']]\n'+''.join(json.dumps(k)+' = '+json.dumps(v)+'\n' for k, v in row.items()) for row in value)
        else:
            scalars.append(key+' = '+json.dumps(value)+'\n')
    return ''.join(scalars+tables+arrays).encode()


def write(path, data):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)


def reseal(root):
    files = {p.relative_to(root).as_posix(): dict(bytes=p.stat().st_size, sha256=E.digest(p.read_bytes()))
             for p in root.rglob('*') if p.is_file() and p != root/'SHA256.json'}
    write(root/'SHA256.json', E.json_bytes(dict(schema_version=1, files=files)))


def receipt_case(root, case, run_sha, errors=0, strict=True):
    directory = root/'cases'/case['case_id']
    state = ('mock test bytes, not Julia serialization: '+case['case_id']).encode()
    write(directory/'state.jls', state)
    config = root/'frozen/configs'/(case['configuration']+'.toml')
    inp = dict(case, schema_version=1, run_sha256=run_sha,
        capture_sha256=C.CAPTURE_HASHES[case['red']-1], configuration_sha256=E.digest(config.read_bytes()),
        **{key: 'a'*64 for key in ('graph_sha256', 'payload_sha256', 'transmitted_sha256',
                                  'replayed_sha256', 'noise_sha256', 'received_sha256', 'corrected_sha256')},
        sample_identity_basis=E.SAMPLE_IDENTITY, geometry=dict(fs=9600.0, packet_samples=9600))
    write(directory/'input.toml', toml_bytes(inp))
    for receiver in E.RECEIVERS:
        row = dict(case, schema_version=1, status='complete', numerical_status='passed', receiver=receiver,
            run_sha256=run_sha, payload_errors=errors, exact_payload=errors==0, strict_accepted=strict,
            crc_valid=strict, syndrome=0, known_bits_valid=True, decoder_iterations=8,
            saved_state_readback_exact=True, input_sha256=E.digest((directory/'input.toml').read_bytes()),
            state_sha256=E.digest(state), solve_seconds=0.0, decode_seconds=0.01)
        write(directory/(receiver+'.toml'), toml_bytes(row))
    marker = dict(schema_version=1, status='complete', case_id=case['case_id'], run_sha256=run_sha,
        artifacts={name: E.digest((directory/name).read_bytes())
                   for name in ('input.toml', 'state.jls', 'standard_ofdm.toml', 'partial_fft.toml')})
    write(directory/'complete.toml', toml_bytes(marker))
    return marker


def registration(root, imports=None):
    for pilot in E.PILOTS:
        write(root/'frozen/configs'/('n1024-'+pilot+'.toml'), b'mock identical test configuration')
    controller_path = root/'frozen/implementation/controller.py'
    write(controller_path, b'mock controller fixture; not executed')
    captures = [dict(capture=i+1, path='/not-a-real-recording/'+str(i+1), sha256=sha, bytes=1)
                for i, sha in enumerate(C.CAPTURE_HASHES)]
    reg = dict(schema_version=1, run_id=root.name, output_root=str(root), N=1024, rate='1/4',
        decoder_iterations=8, source_commit='a'*40, implementation_root=str(controller_path.parent),
        source_files=[dict(path=str(controller_path), sha256=E.digest(controller_path.read_bytes()), bytes=controller_path.stat().st_size)],
        capture_files=captures)
    if imports is not None:
        write(root/'import-manifest.json', E.json_bytes(imports))
        reg.update(acquisition_mode='speed01', acquisition_sha256='b'*64, gate_script_sha256='c'*64,
            import_manifest_file=str(root/'import-manifest.json'),
            import_manifest_sha256=E.digest((root/'import-manifest.json').read_bytes()))
    write(root/'registration.toml', toml_bytes(reg))
    write(root/'case-plan.toml', toml_bytes(dict(cases=E.cases())))
    sha = E.digest((root/'registration.toml').read_bytes())
    write(root/'preparation.json', E.json_bytes(dict(registration_sha256=sha,
        case_plan_sha256=E.digest((root/'case-plan.toml').read_bytes()))))
    return dict(reg, _sha256=sha)


def gate(root, reg, oldsha):
    plan = E.cases()
    chosen = [next(c for c in plan if c['pilot'] == pilot and c['hydrophone'] == 1+i%3)
              for i, pilot in enumerate(E.PILOTS)]
    ids = [case['case_id'] for case in chosen]
    rows = [dict(case_id=case_id, state_sha256='d'*64) for case_id in ids]
    result = dict(schema_version=1, status='passed', comparison_case_ids=ids, comparison_cases=len(ids),
        cases=rows, registration_sha256=reg['_sha256'], source_registration_sha256=oldsha,
        **{key: True for key in C.GATE_CHECKS})
    directory = root/'speed01-gate'
    write(directory/'result.toml', toml_bytes(result))
    write(directory/'cases.toml', toml_bytes(dict(cases=chosen)))
    started = dict(status='started', automatic_retry=False, registration_sha256=reg['_sha256'],
        source_registration_sha256=oldsha, gate_script_sha256=reg['gate_script_sha256'],
        case_list_sha256=E.digest((directory/'cases.toml').read_bytes()))
    write(directory/'started.json', E.json_bytes(started))
    report = dict(result, acquisition_sha256=reg['acquisition_sha256'], gate_script_sha256=reg['gate_script_sha256'],
        result_sha256=E.digest((directory/'result.toml').read_bytes()),
        case_list_sha256=E.digest((directory/'cases.toml').read_bytes()),
        started_sha256=E.digest((directory/'started.json').read_bytes()))
    payload = E.json_bytes(report)
    write(directory/'report.json', payload)
    write(root/'speed01-gate.json', payload)
    write(root/'gate-acceptance.json', E.json_bytes(dict(status='accepted', registration_sha256=reg['_sha256'],
                                                       report_sha256=E.digest(payload))))
    write(directory/'terminal.json', E.json_bytes(dict(status='passed', exit_code=0, automatic_retry=False,
                                                      report_sha256=E.digest(payload))))


class SelectionTests(unittest.TestCase):
    def test_nonprefix_selects_only_complete_population(self):
        plan = E.cases()
        point = [c['case_id'] for c in plan if c['pilot'] == 'p07' and c['snr_db'] == 10]
        observed = point + [plan[-1]['case_id']]
        groups, selected = E.select_complete(observed)
        self.assertEqual(groups, [('p07', 10)])
        self.assertEqual(selected, point)
        self.assertEqual(len(E.coverage_rows(observed)), 36)
        self.assertEqual(E.select_complete(point[:-1])[0], [])

    def test_duplicate_and_foreign_observed_ids_rejected(self):
        with self.assertRaisesRegex(ValueError, 'Duplicate'):
            E.select_complete(['p07-snr10-red1-h1-f01']*2)
        with self.assertRaisesRegex(ValueError, 'outside'):
            E.select_complete(['unregistered-case'])


class ExportTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temporary = tempfile.TemporaryDirectory(prefix='completed-export-test-')
        cls.root = Path(cls.temporary.name)
        oldroot, newroot = cls.root/'native-003', cls.root/'speed01-004'
        old = registration(oldroot)
        selected = [c for c in E.cases() if c['pilot'] == 'p07' and c['snr_db'] == 10]
        marker = receipt_case(oldroot, selected[0], old['_sha256'], strict=False)
        imports = dict(schema_version=1, status='authenticated_import', source_run_root=str(oldroot),
            source_registration_sha256=old['_sha256'],
            source_preparation_sha256=E.digest((oldroot/'preparation.json').read_bytes()),
            source_case_plan_sha256=E.digest((oldroot/'case-plan.toml').read_bytes()),
            source_source_commit=old['source_commit'], source_acquisition_mode='native', imported_case_count=1,
            cases=[dict(case_id=selected[0]['case_id'], marker_sha256=E.digest((oldroot/'cases'/selected[0]['case_id']/'complete.toml').read_bytes()),
                        artifacts=marker['artifacts'])])
        new = registration(newroot, imports)
        for i, case in enumerate(selected[1:]):
            receipt_case(newroot, case, new['_sha256'], errors=1 if i==0 else 0, strict=i!=0)
        extra = E.cases()[-1]
        write(newroot/'cases'/extra['case_id']/'complete.toml', toml_bytes(dict(schema_version=1,
            status='complete', case_id=extra['case_id'], run_sha256=new['_sha256'])))
        gate(newroot, new, old['_sha256'])
        fake = types.SimpleNamespace(registration=lambda path: old if Path(path)==oldroot else new,
            check_gate=lambda *args: None, completed_case=C.completed_case, all_cases=E.cases)
        cls.exported = cls.root/'exported'
        with patch.object(E, 'load_controller', return_value=fake):
            cls.snapshot = E.export(newroot, cls.exported)

    @classmethod
    def tearDownClass(cls):
        cls.temporary.cleanup()

    def copy_export(self):
        temporary = tempfile.TemporaryDirectory(prefix='completed-export-mutation-')
        self.addCleanup(temporary.cleanup)
        target = Path(temporary.name)/'copy'
        shutil.copytree(self.exported, target)
        return target

    def test_export_and_offline_aggregate_verification(self):
        proof = E.verify_export(self.exported)
        self.assertEqual((proof['selected_inputs'], proof['receiver_rows'], proof['complete_pooled_points']), (564, 1128, 2))
        self.assertFalse(proof['numerical_replay'])
        self.assertEqual(self.snapshot['excluded_observed_inputs'], 1)
        self.assertFalse(any(p.suffix in ('.jls', '.mat') for p in self.exported.rglob('*')))

    def test_goodput_uses_exact_payload_not_strict_acceptance(self):
        import csv
        with (self.exported/'pooled.csv').open() as stream:
            row = next(csv.DictReader(stream))
        self.assertEqual(int(row['exact_frames']), 563)
        self.assertEqual(int(row['strict_accepted_frames']), 562)
        self.assertEqual(float(row['transmitted_seconds']), 564.0)
        self.assertEqual(float(row['correct_payload_bits_per_second']), 563*1824/564)

    def test_preserves_native_and_speed01_receipt_run_ids(self):
        import csv
        with (self.exported/'frames.csv').open() as stream:
            rows = list(csv.DictReader(stream))
        self.assertEqual({r['origin_acquisition_mode'] for r in rows}, {'native', 'speed01'})
        self.assertTrue(all(r['run_sha256'] == r['origin_run_sha256'] for r in rows))

    def test_unsealed_file_tamper_rejected(self):
        root = self.copy_export()
        (root/'pooled.csv').write_bytes(b'wrong aggregate')
        with self.assertRaisesRegex(ValueError, 'file hash differs'):
            E.verify_export(root)

    def test_resealed_aggregate_tamper_recomputed(self):
        root = self.copy_export()
        (root/'pooled.csv').write_bytes(b'wrong aggregate')
        reseal(root)
        with self.assertRaisesRegex(ValueError, 'recomputation differs'):
            E.verify_export(root)

    def test_nested_extra_seal_cannot_hide(self):
        root = self.copy_export()
        write(root/'unexpected/SHA256.json', b'not an allowed extra file')
        with self.assertRaisesRegex(ValueError, 'inventory differs'):
            E.verify_export(root)

    def test_resealed_coverage_and_boundary_tamper_rejected(self):
        for field, value in [('full_saved_states_included', True), ('source_commit', 'f'*40),
                             ('local_selected_state_hashes_verified', 1), ('selected_inputs', 1)]:
            with self.subTest(field=field):
                root = self.copy_export()
                path = root/'snapshot.json'
                obj = json.loads(path.read_text()); obj[field] = value
                path.write_bytes(E.json_bytes(obj)); reseal(root)
                with self.assertRaises(ValueError):
                    E.verify_export(root)

    def test_resealed_validation_counter_tamper_rejected(self):
        root = self.copy_export()
        path = root/'validation.json'
        obj = json.loads(path.read_text()); obj['selected_inputs'] = 1
        path.write_bytes(E.json_bytes(obj)); reseal(root)
        with self.assertRaisesRegex(ValueError, 'validation counters'):
            E.verify_export(root)

    def test_receipt_hash_and_resealed_invalid_score_rejected(self):
        state = json.loads((self.exported/'state-manifest.json').read_text())[0]
        origin = next(o for o in self.snapshot['origins'] if o['run_id'] == state['origin_run_id'])
        reg = E.tomllib.loads((self.exported/'evidence/runs'/origin['run_id']/'registration.toml').read_text())
        case = next(case for case in E.cases() if case['case_id'] == state['case_id'])
        with tarfile.open(self.exported/'receipts.tar.gz') as archive:
            raw = {name: archive.extractfile(state['archive_prefix']+'/'+name).read() for name in E.ARTIFACTS}
        changed = dict(raw); changed['standard_ofdm.toml'] += b'\n# hash mutation\n'
        with self.assertRaisesRegex(ValueError, 'artifact hash differs'):
            E.check_case_bytes(changed, case, origin, state, reg)
        receipt = E.tomllib.loads(raw['standard_ofdm.toml'].decode()); receipt['payload_errors'] = -1
        raw['standard_ofdm.toml'] = toml_bytes(receipt)
        marker = E.tomllib.loads(raw['complete.toml'].decode())
        marker['artifacts']['standard_ofdm.toml'] = E.digest(raw['standard_ofdm.toml'])
        raw['complete.toml'] = toml_bytes(marker)
        state = dict(state, completion_marker_sha256=E.digest(raw['complete.toml']))
        with self.assertRaisesRegex(ValueError, 'scoring fields invalid'):
            E.check_case_bytes(raw, case, origin, state, reg)

    def test_missing_and_duplicate_coordinate_rows_rejected(self):
        import csv
        with (self.exported/'frames.csv').open() as stream:
            rows = list(csv.DictReader(stream))
        for row in rows:
            for field in ('snr_db', 'hydrophone', 'red', 'frame', 'payload_errors', 'payload_bits'):
                row[field] = int(row[field])
            for field in ('exact_payload', 'strict_accepted'):
                row[field] = row[field] == 'True'
            row['frame_seconds'] = float(row['frame_seconds'])
        with self.assertRaisesRegex(ValueError, 'exactly 564'):
            E.aggregates(rows[1:])
        with self.assertRaisesRegex(ValueError, 'Duplicate'):
            E.aggregates(rows + [rows[0]])


if __name__ == '__main__':
    unittest.main()
