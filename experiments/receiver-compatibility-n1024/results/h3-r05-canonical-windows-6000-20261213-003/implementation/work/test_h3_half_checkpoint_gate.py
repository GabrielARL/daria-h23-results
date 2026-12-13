from pathlib import Path
import sys,unittest
ROOT=Path(__file__).resolve().parent.parent
sys.path.insert(0,str(ROOT/'work'))
from h3_half_checkpoint_gate import validate_smoke
from h3_half_canonical_controller import SMOKE,PLAN
class CheckpointIntegrityTests(unittest.TestCase):
    def test_original_smoke_is_authenticated(self):
        self.assertEqual(validate_smoke(PLAN/'execution-001',SMOKE)['checkpoints_verified'],4)
    def test_changed_import_is_rejected_before_worker_launch(self):
        with self.assertRaisesRegex(ValueError,'SHA-256 mismatch: p025-snr00-red1-h3-f01'):
            validate_smoke(PLAN/'execution-002',SMOKE)
    def test_incomplete_case_set_is_rejected(self):
        with self.assertRaisesRegex(ValueError,'population'):
            validate_smoke(PLAN/'execution-001',SMOKE[:-1])
if __name__=='__main__':unittest.main()
