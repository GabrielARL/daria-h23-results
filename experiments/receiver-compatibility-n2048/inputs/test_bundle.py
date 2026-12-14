import os
from pathlib import Path
import shutil
import tempfile
import unittest
import bundle

class BundleTests(unittest.TestCase):
    def test_population(self):
        for h in (1,2,3):
            rows=bundle.population(h)
            self.assertEqual(len(rows),9024)
            self.assertEqual(len({r[0] for r in rows}),9024)
            self.assertEqual(rows[3008][0],f'p05-snr00-red1-h{h}-f01')
            self.assertEqual(rows[-1][0],f'p15-snr30-red4-h{h}-f47')

    @unittest.skipUnless(os.environ.get('N2048_INPUT_SAMPLE'),'Set N2048_INPUT_SAMPLE to generated sample')
    def test_sample_and_tamper_rejection(self):
        source=Path(os.environ['N2048_INPUT_SAMPLE'])
        c=bundle.sha(source/'completion.toml');p=bundle.sha(source/'provenance.json')
        self.assertEqual(bundle.verify(source,c,p)['cases'],6)
        with self.assertRaisesRegex(ValueError,'External completion'):
            bundle.verify(source,'0'*64,p)
        with tempfile.TemporaryDirectory() as directory:
            out=Path(directory)/'copy';shutil.copytree(source,out)
            first=next((out/'objects').glob('*.bin'))
            data=bytearray(first.read_bytes());data[0]^=1;first.write_bytes(data)
            with self.assertRaisesRegex(ValueError,'Object changed'):
                bundle.verify(out,c,p)
        with tempfile.TemporaryDirectory() as directory:
            out=Path(directory)/'copy';shutil.copytree(source,out)
            path=out/'completion.toml'
            path.write_text(path.read_text().replace('N = 2048','N = 1024'))
            with self.assertRaisesRegex(ValueError,'Foreign geometry'):
                bundle.verify(out,bundle.sha(path),p)

if __name__=='__main__':unittest.main()
