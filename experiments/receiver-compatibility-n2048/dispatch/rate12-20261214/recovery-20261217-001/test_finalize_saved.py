"""Synthetic metadata/state-byte tests; no Julia or receiver is started."""
import ast
import hashlib
import json
import os
from pathlib import Path
import tempfile
import unittest

import finalize_saved as F


def encode(record):
    """Tiny fixture-only TOML writer for scalar/list and nested-table records."""
    lines = []
    def table(value, prefix):
        if prefix:
            lines.append('[' + '.'.join(json.dumps(x) for x in prefix) + ']')
        for key, item in value.items():
            if not isinstance(item, dict):
                lines.append(json.dumps(key) + ' = ' + json.dumps(item))
        for key, item in value.items():
            if isinstance(item, dict):
                table(item, prefix + [key])
    table(record, [])
    return ('\n'.join(lines) + '\n').encode()


def fixture_row(receiver='daria'):
    identifier, pilot, capture, snr, frame = F.POPULATION[0]
    identity = dict(case_id=identifier, pilot_id=pilot, capture=capture, snr_db=snr,
        frame=frame, hydrophone=3, payload_bits=F.PAYLOAD[pilot], configuration='n2048-r05-' + pilot,
        configuration_sha256=F.CONFIG[pilot], graph_sha256=F.GRAPH, completion_sha256='a' * 64,
        payload_seed=100005, noise_seed=10103005, snapshot=1)
    identity.update({name + '_sha256': 'b' * 64 for name in F.FIVE})
    config = (dict(formula='2log1p(E/2)', iterations=50, early_stop_on_accepted=False, weight_formula='2/(2+E)')
              if receiver == 'daria' else dict(N=2048, rate='1/2', code_n=12240, code_k=6120,
                baseline_likelihood='legacy', native_strict_early_stopping=True,
                native_parameters=dict(bp_iterations=8, feedback_updates=3, folds=3)))
    return dict(case_id=identifier, population_case_index=1, receiver=receiver, N=2048, rate='1/2',
        hydrophone=3, status='complete', source_commit=F.SOURCE, run_sha256='c' * 64,
        state_persisted_before_payload_scoring=True, state_lossless_readback_verified=True,
        numerical_status='passed', state_path='states/' + identifier + '.jls.gz', state_sha256='d' * 64,
        state_bytes=123, payload_bits=F.PAYLOAD[pilot], payload_errors=10, crc_valid=False,
        known_bits_valid=True, syndrome=1, strict_accepted=False, false_accept=False,
        input_identity=identity, configuration=config)


def marker(raw, row):
    return encode(dict(case_id=row['case_id'], run_sha256=row['run_sha256'],
                       receipt_sha256=F.digest(raw), state_sha256=row['state_sha256']))


class FinalizeSavedTests(unittest.TestCase):
    def gate_fixture(self, root):
        directory = root / 'validation'; directory.mkdir()
        for pilot in F.PAYLOAD:
            state = directory / (pilot + '.jls.gz'); state.write_bytes(b'saved-native-proof-' + pilot.encode())
            report = dict(status='passed', receiver='daria', run_sha256='c' * 64,
                full_raw_exact=True, bp_scratch_exact=True, input_unchanged=True,
                case_id=next(identifier for identifier, p, *_ in F.POPULATION if p == pilot),
                state_path='validation/' + pilot + '.jls.gz', state_sha256=F.sha_file(state))
            (directory / (pilot + '.toml')).write_bytes(encode(report))
        return directory

    def check(self, row):
        raw = encode(row)
        return F.validate_pair(raw, marker(raw, row), {}, 'c' * 64,
            {'inputs': {'completion_sha256': 'a' * 64}}, row['receiver'], F.POPULATION[0], 1)

    def reject(self, row):
        with self.assertRaises(ValueError):
            self.check(row)

    def test_valid_daria_and_iris_metadata(self):
        for receiver in ('daria', 'iris'):
            self.assertEqual(self.check(fixture_row(receiver))['receiver'], receiver)

    def test_foreign_receiver_geometry_run_source_or_index_rejected(self):
        for key, value in (('N', 1024), ('rate', '1/4'), ('hydrophone', 1),
                           ('population_case_index', 2), ('source_commit', 'a' * 40),
                           ('run_sha256', 'a' * 64)):
            with self.subTest(key=key):
                row = fixture_row(); row[key] = value; self.reject(row)

    def test_original_readback_and_numerical_gates_required(self):
        for key, value in (('state_persisted_before_payload_scoring', False),
                           ('state_lossless_readback_verified', False), ('numerical_status', 'failed')):
            with self.subTest(key=key):
                row = fixture_row(); row[key] = value; self.reject(row)

    def test_unsafe_or_empty_saved_state_binding_rejected(self):
        for key, value in (('state_path', '../outside.jls.gz'), ('state_sha256', 'bad'), ('state_bytes', 0)):
            with self.subTest(key=key):
                row = fixture_row(); row[key] = value; self.reject(row)

    def test_marker_must_authenticate_exact_receipt_bytes(self):
        row = fixture_row(); raw = encode(row)
        bad = encode(dict(case_id=row['case_id'], run_sha256=row['run_sha256'],
                          receipt_sha256='0' * 64, state_sha256=row['state_sha256']))
        with self.assertRaises(ValueError):
            F.validate_pair(raw, bad, {}, 'c' * 64, {'inputs': {'completion_sha256': 'a' * 64}},
                            'daria', F.POPULATION[0], 1)

    def test_invalid_payload_error_or_acceptance_fields_rejected(self):
        for key, value in (('payload_errors', -1), ('payload_errors', 5805), ('payload_bits', 2744),
                           ('payload_errors', True), ('strict_accepted', True), ('false_accept', True)):
            with self.subTest(key=key, value=value):
                row = fixture_row(); row[key] = value; self.reject(row)

    def test_wrong_h3_seed_config_graph_or_physical_hash_rejected(self):
        for key, value in (('payload_seed', 100006), ('noise_seed', 10101005),
                           ('configuration_sha256', '0' * 64), ('graph_sha256', '1' * 64),
                           ('received_sha256', 'missing')):
            with self.subTest(key=key):
                row = fixture_row(); row['input_identity'][key] = value; self.reject(row)

    def test_daria_loss_or_schedule_cannot_change(self):
        for key, value in (('formula', 'E'), ('iterations', 49), ('early_stop_on_accepted', True)):
            with self.subTest(key=key):
                row = fixture_row(); row['configuration'][key] = value; self.reject(row)

    def test_iris_geometry_or_schedule_cannot_change(self):
        row = fixture_row('iris'); row['configuration']['code_k'] = 3060; self.reject(row)
        row = fixture_row('iris'); row['configuration']['native_parameters']['bp_iterations'] = 9; self.reject(row)

    def test_sha_file_rejects_symlinks_and_detects_actual_bytes(self):
        with tempfile.TemporaryDirectory(dir=Path(__file__).parent, prefix='.test-') as directory:
            root = Path(directory); source = root / 'data'; source.write_bytes(b'checkpoint')
            self.assertEqual(F.sha_file(source), hashlib.sha256(b'checkpoint').hexdigest())
            link = root / 'link'; link.symlink_to(source)
            with self.assertRaises(ValueError):
                F.sha_file(link)

    def test_source_closure_and_immutable_snapshot_both_required(self):
        with tempfile.TemporaryDirectory(dir=Path(__file__).parent, prefix='.test-') as directory:
            root = Path(directory); source = root / 'source'; snapshot = root / 'snapshot'
            source.write_bytes(b'frozen'); snapshot.write_bytes(b'frozen')
            record = dict(path=str(source), snapshot=str(snapshot), sha256=F.sha_file(source))
            reg = {'sources': {str(i): record for i in range(629)}}
            self.assertEqual(F.source_audit(reg), 629)
            snapshot.write_bytes(b'changed')
            with self.assertRaises(ValueError):
                F.source_audit(reg)

    def test_new_proof_is_exclusive_and_binds_helper_bytes(self):
        with tempfile.TemporaryDirectory(dir=Path(__file__).parent, prefix='.test-') as directory:
            path = Path(directory) / 'new.json'
            F.write_proof(path, {'receiver_runs_started': 0})
            proof = json.loads(path.read_text())
            self.assertEqual(proof['helper_sha256'], F.sha_file(F.__file__))
            with self.assertRaises(FileExistsError):
                F.write_proof(path, {})

    def test_linux_cannot_finalize_remote_windows_states(self):
        if os.name != 'nt':
            with self.assertRaises(ValueError):
                F.finalize_local(Path('absent-registration.toml'), Path('no-proof-written.json'))

    def test_exact_inventory_rejects_orphans_directories_and_symlinks(self):
        with tempfile.TemporaryDirectory(dir=Path(__file__).parent, prefix='.test-') as directory:
            root = Path(directory); (root / 'one.toml').write_bytes(b'case')
            self.assertEqual(len(F.exact_directory(root, ['one.toml'], 'cases')), 1)
            extra = root / 'orphan.tmp'; extra.write_bytes(b'partial')
            with self.assertRaises(ValueError): F.exact_directory(root, ['one.toml'], 'cases')
            extra.unlink(); extra.mkdir()
            with self.assertRaises(ValueError): F.exact_directory(root, ['one.toml'], 'cases')
            extra.rmdir(); (root / 'one.toml').unlink(); (root / 'one.toml').mkdir()
            with self.assertRaises(ValueError): F.exact_directory(root, ['one.toml'], 'cases')

    def test_all_three_native_gate_reports_and_states_required(self):
        with tempfile.TemporaryDirectory(dir=Path(__file__).parent, prefix='.test-') as directory:
            root = Path(directory); validation = self.gate_fixture(root)
            self.assertEqual(set(F.native_gate_audit(root, 'daria', 'c' * 64)), set(F.PAYLOAD))
            (validation / 'p05.toml').unlink()
            with self.assertRaisesRegex(ValueError, 'Evidence hold'):
                F.native_gate_audit(root, 'daria', 'c' * 64)

    def test_native_gate_run_flags_and_safe_state_path_required(self):
        with tempfile.TemporaryDirectory(dir=Path(__file__).parent, prefix='.test-') as directory:
            root = Path(directory); validation = self.gate_fixture(root)
            report = F.parse((validation / 'p025.toml').read_bytes())
            for key, value in [('run_sha256', 'e' * 64), ('receiver', 'iris'), ('full_raw_exact', False),
                               ('bp_scratch_exact', False), ('input_unchanged', False),
                               ('state_path', '../outside.jls.gz')]:
                changed = dict(report, **{key: value})
                with self.subTest(key=key), self.assertRaises(ValueError):
                    F.validate_gate_report(changed, 'daria', 'p025', 'c' * 64)

    def test_native_gate_state_must_match_fresh_bytes(self):
        with tempfile.TemporaryDirectory(dir=Path(__file__).parent, prefix='.test-') as directory:
            root = Path(directory); validation = self.gate_fixture(root)
            (validation / 'p05.jls.gz').write_bytes(b'changed')
            with self.assertRaisesRegex(ValueError, 'state bytes differ'):
                F.native_gate_audit(root, 'daria', 'c' * 64)

    def test_registry_pins_checked_from_actual_files(self):
        with tempfile.TemporaryDirectory(dir=Path(__file__).parent, prefix='.test-') as directory:
            root = Path(directory); pins = {'root': str(root)}
            for name, suffix in [('completion', '.toml'), ('reference', '.toml'),
                                 ('provenance', '.json'), ('verification', '.json')]:
                path = root / (name + suffix); path.write_bytes(name.encode())
                pins[name + '_sha256'] = F.sha_file(path)
            self.assertEqual(len(F.registry_audit({'inputs': pins})), 4)
            (root / 'reference.toml').write_bytes(b'changed')
            with self.assertRaises(ValueError): F.registry_audit({'inputs': pins})

    def test_control_snapshot_includes_journals_logs_and_root_sequence(self):
        with tempfile.TemporaryDirectory(dir=Path(__file__).parent, prefix='.test-') as directory:
            root = Path(directory); (root / 'preflight-sequence-complete.json').write_bytes(b'{}')
            for receiver in ('daria', 'iris'):
                output = root / receiver; output.mkdir()
                for name in ('states', 'cases', 'case_completion', 'validation'):
                    (output / name).mkdir(); (output / name / 'ignored').write_bytes(b'scientific')
                journal = output / 'status.json.journal'; journal.mkdir()
                (journal / '0001.json').write_bytes(b'original-status')
                execution = output / 'controller-campaign-123'; execution.mkdir()
                (execution / 'stderr.log').write_bytes(b'startup-timeout')
            before = F.control_snapshot(root)
            self.assertIn('iris/status.json.journal/0001.json', before)
            self.assertIn('daria/controller-campaign-123/stderr.log', before)
            self.assertIn('preflight-sequence-complete.json', before)
            self.assertFalse(any('/states/' in p for p in before))
            (root / 'iris/status.json.journal/0002.json').write_bytes(b'new')
            self.assertNotEqual(F.control_snapshot(root), before)

    def test_no_receiver_or_process_spawning_dependency(self):
        tree = ast.parse(Path(F.__file__).read_text())
        imports = [name.name for node in ast.walk(tree) if isinstance(node, ast.Import) for name in node.names]
        self.assertNotIn('subprocess', imports)
        self.assertNotIn('importlib', imports)
        calls = {node.func.id if isinstance(node.func, ast.Name) else node.func.attr
                 for node in ast.walk(tree) if isinstance(node, ast.Call)
                 and isinstance(node.func, (ast.Name, ast.Attribute))}
        self.assertTrue(calls.isdisjoint({'Popen', 'solve', 'load_runtime', 'run_worker', 'run_cases'}))


if __name__ == '__main__':
    unittest.main()
