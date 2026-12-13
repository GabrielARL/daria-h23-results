from pathlib import Path
import sys,tomllib,unittest
sys.path.insert(0,str(Path(__file__).resolve().parent))
from h3_half_canonical_controller import assignments,validate_gate,PLAN
class ControllerGateTests(unittest.TestCase):
    def setUp(self):self.ids=tomllib.loads((PLAN/'canonical-input-request.toml').read_text())['case_ids']
    def gate(self):return dict(status='passed',case_count=6000,five_field_identity_verified=True,
        request_sha256='33bcad915294f508c183ccd8b55001b8ac0a06da74dbf578fde0a76a8a0ccf33',
        bundle_completion_sha256='1753352b6f5b259d356c1bb80415d423ff66108515d3d9a0aeafdc1271721878')
    def test_disjoint_eight_worker_coverage(self):
        lanes=assignments(self.ids)
        self.assertEqual([len(x) for x in lanes],[750]*8)
        flat=[id for lane in lanes for id in lane]
        self.assertEqual(len(flat),len(set(flat)));self.assertEqual(set(flat),set(self.ids))
        for bad in (self.ids[:-1],self.ids[:-1]+[self.ids[0]]):
            with self.assertRaises(ValueError):assignments(bad)
    def test_incomplete_or_different_bundle_cannot_launch(self):
        validate_gate(self.gate(),self.ids)
        for key,value in [('status','failed'),('case_count',5999),('five_field_identity_verified',False),
                          ('request_sha256','0'*64),('bundle_completion_sha256','0'*64)]:
            with self.assertRaises(ValueError):validate_gate(dict(self.gate(),**{key:value}),self.ids)
if __name__=='__main__':unittest.main()
