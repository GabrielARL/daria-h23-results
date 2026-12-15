import importlib.util
from pathlib import Path
from types import SimpleNamespace
import tempfile
import unittest
from unittest.mock import patch

HERE = Path(__file__).resolve().parent
SPEC = importlib.util.spec_from_file_location('reviewed_metadata_export_under_test', HERE / 'export_input_metadata_v2.py')
m = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(m)


class ReviewedMetadataExportTests(unittest.TestCase):
    def helpers(self, digest=None):
        def need(ok, message):
            if not ok:
                raise ValueError(message)
        return SimpleNamespace(sha=lambda p: digest or m.ORIGINAL_EXPORTER_SHA,
                               need=need, read_json=lambda p: {})

    def test_changed_original_archiver_blocks_before_review_or_output(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            target = root / 'publication'
            with patch.object(m, 'load', return_value=self.helpers('0' * 64)) as load:
                with self.assertRaisesRegex(ValueError, 'Original reviewed archiver changed'):
                    m.export(root, target)
            self.assertEqual(load.call_count, 1)
            self.assertFalse(target.exists())

    def test_missing_reviewed_acceptance_blocks_before_output(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            target = root / 'publication'
            def reject(*args):
                raise RuntimeError('reviewed proof absent')
            reviewer = SimpleNamespace(verify_reviewed=reject)
            with patch.object(m, 'load', side_effect=[self.helpers(), reviewer]):
                with self.assertRaisesRegex(RuntimeError, 'reviewed proof absent'):
                    m.export(root, target)
            self.assertFalse(target.exists())

    def test_source_guard_or_unfinished_verification_blocks_before_output(self):
        for stage in ('frozen_sources', 'finished_inputs'):
            with self.subTest(stage=stage), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                target = root / 'publication'
                def reject(*args):
                    raise RuntimeError('frozen or incomplete input admission')
                reviewer = SimpleNamespace(verify_reviewed=lambda *a: {}, original_failure=lambda *a: {},
                                           frozen_sources=lambda *a: {}, finished_inputs=lambda *a: ({}, {}, {}, {}))
                setattr(reviewer, stage, reject)
                with patch.object(m, 'load', side_effect=[self.helpers(), reviewer]):
                    with self.assertRaisesRegex(RuntimeError, 'frozen or incomplete'):
                        m.export(root, target)
                self.assertFalse(target.exists())

    def test_preserves_old_failure_and_never_synthesizes_old_terminal(self):
        code = (HERE / 'export_input_metadata_v2.py').read_text()
        self.assertIn("'input-failure.json'", code)
        self.assertIn("'input-acceptance-reviewed.json'", code)
        self.assertIn("'transmitter-crosscheck-reviewed.json'", code)
        self.assertNotIn("'input-terminal.json'", code)
        self.assertNotIn('.unlink(', code)
        self.assertNotIn('subprocess', code)
        self.assertIn('old.archive_cases(', code)
        self.assertIn('old.gzip_exact(', code)


if __name__ == '__main__':
    unittest.main()
