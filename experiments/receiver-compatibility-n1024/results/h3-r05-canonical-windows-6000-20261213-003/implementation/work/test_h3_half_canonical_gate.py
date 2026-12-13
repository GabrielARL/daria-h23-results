from pathlib import Path
import hashlib,sys,tempfile,unittest
sys.path.insert(0,str(Path(__file__).resolve().parent))
from verify_h3_half_canonical_inputs import validate_identity,verify_object,FIVE
class CanonicalGateTests(unittest.TestCase):
    def reference(self):
        return {**{s+'_sha256':'a'*64 for s in FIVE},'configuration_sha256':'b'*64,
                'snapshot':1,'payload_seed':100005,'noise_seed':10103005,'payload_bits':4834}
    def test_five_fields_required(self):
        expected=self.reference()
        for stage in FIVE:
            actual=dict(expected);actual[stage+'_sha256']='c'*64
            with self.assertRaises(ValueError):validate_identity(actual,expected)
        for key in expected:
            missing=dict(expected);del missing[key]
            with self.assertRaises(ValueError):validate_identity(missing,missing)
    def test_corrected_samples_are_separate(self):
        expected=self.reference();expected['corrected_sha256']='d'*64
        actual=dict(expected,corrected_sha256='e'*64)
        validate_identity(actual,expected)
    def test_content_addressed_bytes(self):
        with tempfile.TemporaryDirectory() as d:
            root=Path(d);(root/'objects').mkdir();data=b'\0\1\0\1';digest=hashlib.sha256(data).hexdigest()
            path=root/'objects'/(digest+'.bin');path.write_bytes(data)
            info=dict(path='objects/'+digest+'.bin',sha256=digest,bytes=4,elements=4,dtype='UInt8',
                endianness='little',storage_order='column-major',shape=[4])
            verify_object(root,info,'payload',digest,set())
            with self.assertRaises(ValueError):verify_object(root,dict(info,path='../escape'),'payload',digest,set())
            with self.assertRaises(ValueError):verify_object(root,dict(info,shape=[2,2]),'payload',digest,set())
            path.write_bytes(b'\0\0\0\0')
            with self.assertRaises(ValueError):verify_object(root,info,'payload',digest,set())
    def test_existing_windows_probe_rejected(self):
        import tomllib
        root=Path(__file__).resolve().parent.parent
        out=root/'outputs/daria-s2log-h3-r05-20261212-001'
        expected=tomllib.loads((out/'thinkpad-inputs.toml').read_text())['cases']
        probe=tomllib.loads((out/'input-probe.toml').read_text())['cases']
        self.assertEqual(len(probe),9)
        for id,row in probe.items():
            actual=dict(row['actual'],configuration_sha256=expected[id]['configuration_sha256'])
            with self.assertRaises(ValueError):validate_identity(actual,expected[id])
if __name__=='__main__':unittest.main()
