"""Nontrivial numeric and corruption checks for the published portable reader."""
import array, hashlib, math, sys, tempfile, unittest
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parent))
from compare_h3_arrays import metrics, read_array, checked_path
class ComparatorTests(unittest.TestCase):
    def test_complex_error_norm(self):
        r=metrics([4.,6.,0.,0.],[1.,2.,0.,0.],True)
        self.assertEqual(r['max_absolute_difference'],5.)
        self.assertAlmostEqual(r['relative_l2_norm'],math.sqrt(5))
        self.assertEqual(r['first_numerically_different_linear_index_1based'],1)
    def test_zero_reference(self):
        self.assertIsNone(metrics([1.],[0.],False)['relative_l2_norm'])
        self.assertEqual(metrics([0.],[0.],False)['relative_l2_norm'],0.)
    def test_endianness_and_corruption(self):
        with tempfile.TemporaryDirectory() as d:
            root=Path(d);a=array.array('d',[1.,-2.,3.,4.]);a.byteswap();data=a.tobytes()
            (root/'a.bin').write_bytes(data)
            info=dict(path='a.bin',sha256=hashlib.sha256(data).hexdigest(),storage_order='column-major',
                endianness='big' if sys.byteorder=='little' else 'little',dtype='ComplexF64',shape=[2],bytes=32)
            self.assertEqual(read_array(root,info)[1].tolist(),[1.,-2.,3.,4.])
            bad=dict(info,shape=[3])
            with self.assertRaises(ValueError):read_array(root,bad)
            (root/'a.bin').write_bytes(bytes([data[0]^1])+data[1:])
            with self.assertRaises(ValueError):read_array(root,info)
            with self.assertRaises(ValueError):checked_path(root,'../escape')
if __name__=='__main__':unittest.main()
