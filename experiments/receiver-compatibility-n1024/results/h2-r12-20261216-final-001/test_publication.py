#!/usr/bin/env python3.11
"""Bounded metadata tests; no receiver, Julia or waveform reconstruction."""
import io
import tarfile
import tempfile
from pathlib import Path
import unittest
import publication_common as C
import export_h2 as E
import verify_package as V

class PublicationTests(unittest.TestCase):
    def test_exact_population_and_nonoverlapping_ranges(self):
        ids=C.population();self.assertEqual(len(ids),9024);self.assertEqual(len(set(ids)),9024)
        self.assertEqual(ids[8987],'p15-snr30-red4-h2-f11')
        self.assertEqual(ids[-1],'p15-snr30-red4-h2-f47')
        self.assertEqual(C.START,{'daria':8988,'iris':8273})

    def test_invalid_case_and_foreign_hydrophone_rejected(self):
        for case in ('p15-snr31-red4-h2-f11','p15-snr30-red4-h3-f11','p15-snr30-red4-h2-f48'):
            with self.assertRaises(ValueError):C.axis(case)

    def test_all_decodes_in_weighted_denominator(self):
        rows=[dict(payload_bits=100,payload_errors=20,strict_accepted=False,false_accept=False),
              dict(payload_bits=200,payload_errors=0,strict_accepted=True,false_accept=False)]
        self.assertEqual(C.totals(rows),dict(cases=2,payload_bits=300,payload_errors=20,
                                           exact_payloads=1,strict_successes=1,false_accepts=0))

    def test_complete_192_cells_48_snr_count_weighted(self):
        rows=[]
        for index,case in enumerate(C.population(),1):
            p,c,s,f=C.axis(case)
            rows.append(dict(pilot_id=p,capture=c,snr_db=s,payload_bits=C.BITS[p],payload_errors=f%2,
                strict_accepted=False,false_accept=False,newly_registered_input=index>=8988,
                recovered_preexisting_input=False))
        cells=C.aggregate(rows,True);snr=C.aggregate(rows,False)
        self.assertEqual(len(cells),192);self.assertEqual(len(snr),48)
        self.assertTrue(all(x['cases']==47 and x['complete'] for x in cells))
        self.assertTrue(all(x['cases']==188 and x['ber']==x['payload_errors']/x['payload_bits'] for x in snr))
        self.assertEqual(sum(x['newly_registered_input_cases'] for x in cells),37)
        with self.assertRaises(ValueError):C.aggregate(rows[:-1],True)

    def test_state_arrays_and_platform_binary_suffixes_excluded(self):
        for path in ('a.jls','a.jls.gz','a.bin','a.mat','a.npz','a.so','lib.so.1.2','a.dll','a.dylib','a.ji'):
            self.assertTrue(C.scientific_binary(path),path)
        for path in ('source.jl','config.toml','state-manifest.json','receipts.tar.gz'):
            self.assertFalse(C.scientific_binary(path),path)

    def test_safe_archive_roundtrip_and_link_rejection(self):
        with tempfile.TemporaryDirectory() as d:
            path=Path(d)/'safe.tar.gz';C.write_archive(path,{'cases/a.toml':b'x = 1\n'})
            self.assertEqual(C.archive(path.read_bytes()),{'cases/a.toml':b'x = 1\n'})
        buf=io.BytesIO()
        with tarfile.open(fileobj=buf,mode='w') as t:
            m=tarfile.TarInfo('bad');m.type=tarfile.SYMTYPE;m.linkname='/tmp/foreign';t.addfile(m)
        with self.assertRaises(ValueError):C.archive(buf.getvalue())

    def test_archive_traversal_is_rejected(self):
        buf=io.BytesIO()
        with tarfile.open(fileobj=buf,mode='w') as t:
            m=tarfile.TarInfo('../bad');m.size=1;t.addfile(m,io.BytesIO(b'x'))
        with self.assertRaises(ValueError):C.archive(buf.getvalue())

    def test_existing_destination_is_refused_before_writing(self):
        with tempfile.TemporaryDirectory() as d:
            root=Path(d);(root/'preserved.txt').write_text('preserved')
            with self.assertRaises(ValueError):E.export(root)
            self.assertEqual(sorted(p.name for p in root.iterdir()),['preserved.txt'])

    def test_sealed_package_cannot_be_resealed(self):
        with tempfile.TemporaryDirectory() as d:
            root=Path(d);(root/'one.txt').write_text('one');V.seal(root)
            before=(root/'SHA256.json').read_bytes()
            with self.assertRaises(ValueError):V.seal(root)
            self.assertEqual((root/'SHA256.json').read_bytes(),before)

    def test_native_profiles_are_fixed_and_no_decoder_entrypoint(self):
        text=Path(E.__file__).read_text();common=Path(C.__file__).read_text()
        self.assertIn('hash_file(state)==rec[\'state_sha256\']',text)
        self.assertIn('wrapper_runtime_byte_identity_claimed=False',text)
        self.assertIn('rec[\'native_bp_scratch_exact\']',common)
        self.assertIn("cfg['formula']=='2log1p(E/2)'",common)
        self.assertIn('recovered_preexisting_cases_exact',text)
        for forbidden in ('systemctl','julia --','solve_case(','F.score_word'):
            self.assertNotIn(forbidden,text)

if __name__=='__main__':unittest.main()
