import hashlib
import importlib.util
import json
from pathlib import Path
import tarfile
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

HERE = Path(__file__).resolve().parent
SPEC = importlib.util.spec_from_file_location('receiver_registration_package_under_test', HERE / 'package_receiver_registration.py')
m = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(m)


class RegistrationPackageTests(unittest.TestCase):
    def sources(self, root):
        control = root / 'control'
        (control / 'source_snapshot').mkdir(parents=True)
        records = []
        for name, data in [('worker.jl', b'# original source\n'), ('build-helper', b'\x7fELFsynthetic source helper fixture')]:
            source = root / name
            source.write_bytes(data)
            digest = hashlib.sha256(data).hexdigest()
            (control / 'source_snapshot' / digest).write_bytes(data)
            records.append(dict(path=str(source), sha256=digest))
        return control, dict(files=records)

    def test_exact_source_inventory_and_archive_round_trip_accept_build_helpers(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            control, run = self.sources(root)
            digests = m.snapshot_inventory(control, run)
            target = root / 'source.tar.gz'
            result = m.archive_snapshots(control, target, digests)
            self.assertEqual(result['members'], 2)
            self.assertTrue(result['independent_readback_passed'])
            with tarfile.open(target) as archive:
                self.assertEqual(archive.getnames(), ['source_snapshot/' + d for d in digests])

    def test_unregistered_snapshot_or_changed_blob_rejected(self):
        for changed in (False, True):
            with self.subTest(changed=changed), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                control, run = self.sources(root)
                if changed:
                    (control / 'source_snapshot' / run['files'][0]['sha256']).write_bytes(b'changed')
                else:
                    (control / 'source_snapshot' / ('0' * 64)).write_bytes(b'extra')
                with self.assertRaises(ValueError):
                    m.snapshot_inventory(control, run)

    def test_raw_states_arrays_and_objects_are_not_source(self):
        for name in ('state.jls', 'array.bin', 'record.mat', 'state.xz', 'data.npy', 'objects/abcdef'):
            with self.subTest(name=name), self.assertRaisesRegex(ValueError, 'not publishable'):
                m.safe_source_path(name)

    def test_duplicate_registered_source_paths_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            control, run = self.sources(Path(tmp))
            run['files'].append(run['files'][0])
            with self.assertRaisesRegex(ValueError, 'Duplicate'):
                m.snapshot_inventory(control, run)

    def test_failed_admission_creates_no_package(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            output = root / 'publication'
            with patch.object(m, 'admit', side_effect=ValueError('synthetic gates incomplete')):
                with self.assertRaisesRegex(ValueError, 'incomplete'):
                    m.package(root, output, '0' * 64, root / 'inputmetadata')
            self.assertFalse(output.exists())

    def test_different_nested_input_registration_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            output = root / 'publication'
            config = dict(input_pins={'reference_sha256': 'a' * 64}, input_guard_proofs={})
            inputs = dict(input_pins={'reference_sha256': 'b' * 64}, reviewed_input_acceptance={})
            with patch.object(m, 'admit', return_value=(config, None, '0' * 64, {}, [])), \
                    patch.object(m, 'input_package_inventory', return_value=([], inputs, {})):
                with self.assertRaisesRegex(ValueError, 'not the registered input experiment'):
                    m.package(root, output, '0' * 64, root / 'inputs-metadata')
            self.assertFalse(output.exists())

    def test_independent_review_must_bind_metadata_manifest(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            output = root / 'publication'
            input_metadata = root / 'inputs-metadata'
            input_metadata.mkdir()
            (input_metadata / 'manifest.json').write_text('{}\n')
            config = dict(input_pins={}, input_guard_proofs={})
            inputs = dict(input_pins={}, reviewed_input_acceptance={})
            review = dict(status='passed', toml_receipts_checked=9024, receiver_solves=0,
                          raw_arrays_read_or_exported=0, package_files=0, package_manifest_sha256='0' * 64)
            (root / 'independent-input-metadata-review.json').write_text(json.dumps(review))
            with patch.object(m, 'admit', return_value=(config, None, '0' * 64, {}, [])), \
                    patch.object(m, 'input_package_inventory', return_value=([], inputs, {})):
                with self.assertRaisesRegex(ValueError, 'Independent metadata review'):
                    m.package(root, output, '0' * 64, input_metadata)
            self.assertFalse(output.exists())

    def test_controller_gate_is_sha_pinned_and_no_receiver_action_is_invoked(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / 'linux_controller.py').write_text('# altered placeholder, never imported\n')
            with patch.object(m, 'module') as loader:
                with self.assertRaisesRegex(ValueError, 'controller changed'):
                    m.admit(root, '0' * 64)
                loader.assert_not_called()
        code = (HERE / 'package_receiver_registration.py').read_text()
        self.assertIn('m.check(config)', code)
        self.assertIn('m.registration(config)', code)
        self.assertNotIn('m.register(', code)
        self.assertNotIn('m.preflight(', code)
        self.assertNotIn('m.campaign(', code)
        self.assertNotIn('subprocess', code.replace('Synthetic subprocess', 'Synthetic process'))

    def test_allowlist_keeps_synthetic_hash_receipts_not_state_blobs(self):
        self.assertIn('daria/receipt.toml', m.PREREQUISITE_FILES)
        self.assertIn('geometry-iris.toml', m.PREREQUISITE_FILES)
        self.assertFalse(any(Path(n).suffix in m.RAW_SUFFIXES for n in m.PREREQUISITE_FILES))
        self.assertNotIn('source-publication.json', m.ROOT_METADATA)
        self.assertIn('finalize_receiver_config.py', m.IMPLEMENTATION)
        self.assertIn('finalize_receiver_config_v2.py', m.IMPLEMENTATION)


if __name__ == '__main__':
    unittest.main()
