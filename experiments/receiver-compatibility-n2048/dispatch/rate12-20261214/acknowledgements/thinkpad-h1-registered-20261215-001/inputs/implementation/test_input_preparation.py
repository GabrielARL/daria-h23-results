#!/usr/bin/env python3.11
"""Input preparation tests only: never invoke generation, modulation or receivers."""
import hashlib,importlib.util,io,json,os,subprocess,tempfile,tomllib,unittest,gzip
from pathlib import Path
from unittest.mock import patch
ROOT=Path(__file__).resolve().parent
def module(name,path):
 s=importlib.util.spec_from_file_location(name,path);m=importlib.util.module_from_spec(s);s.loader.exec_module(m);return m
C=module("input_compat",ROOT/"input_compat.py")
G=module("input_guard",ROOT/"input_guard.py")
class InputPreparation(unittest.TestCase):
 def test_file_digest_matches_stdlib(self):
  for data in (b"",b"x",bytes(range(256))*5000):
   self.assertEqual(C.file_digest(io.BytesIO(data),"sha256").hexdigest(),hashlib.sha256(data).hexdigest())
 def test_fd_inherited_without_changing_other_args(self):
  seen={}
  def original(*args,**kwargs):seen.update(args=args,kwargs=kwargs);return 7
  f=C.inherited_subprocess_run(9,original)
  self.assertEqual(f(["julia"],pass_fds=(5,9),env={"a":"b"}),7)
  self.assertEqual(seen["kwargs"]["pass_fds"],(5,9));self.assertEqual(seen["kwargs"]["env"],{"a":"b"})
 def test_missing_global_route_rejected(self):
  with patch.dict(os.environ,{},clear=True):
   with self.assertRaisesRegex(ValueError,"global"):C.guard_route()
 def test_wrong_global_route_rejected(self):
  with patch.dict(os.environ,{"DARIA_IRIS_NUMERICAL_LOCK":"/dev/shm/jadejcade-r3-exclusive.lock"}):
   with self.assertRaisesRegex(ValueError,"global"):C.guard_route()
 def test_wrong_inherited_inode_rejected(self):
  with tempfile.TemporaryFile()as stream,patch.dict(os.environ,{"DARIA_IRIS_NUMERICAL_LOCK":"/tmp/jadejcade-r3-exclusive.lock"}):
   os.environ["DARIA_PRODUCER_LOCK_FD"]=str(stream.fileno())
   with self.assertRaisesRegex(ValueError,"inode"):C.guard_route()
 def test_correct_inherited_inode(self):
  with Path("/tmp/jadejcade-r3-exclusive.lock").open("rb")as stream:
   with patch.dict(os.environ,{"DARIA_IRIS_NUMERICAL_LOCK":"/tmp/jadejcade-r3-exclusive.lock","DARIA_PRODUCER_LOCK_FD":str(stream.fileno())}):
    self.assertEqual(C.guard_route(),stream.fileno())
 def test_python310_numpy_compatibility(self):
  code="import importlib.util,numpy as np; s=importlib.util.spec_from_file_location('c',"+repr(str(ROOT/"input_compat.py"))+"); m=importlib.util.module_from_spec(s); s.loader.exec_module(m); m.install_compatibility(); import tomllib,hashlib,io; assert tomllib.loads('a=1')['a']==1; assert hashlib.file_digest(io.BytesIO(b'x'),'sha256').hexdigest()==hashlib.sha256(b'x').hexdigest(); assert np.array_equal(np.array([1j])+np.array([2j]),np.array([3j])); print('pass')"
  r=subprocess.run(["/usr/bin/python3.10","-B","-c",code],text=True,capture_output=True,check=True)
  self.assertEqual(r.stdout.strip(),"pass")
 def test_geometry(self):
  for p,bits in (("p025",5804),("p05",5492),("p15",4268)):
   d=tomllib.loads((ROOT/f"frozen-source/experiments/receiver-compatibility-n2048/configs/n2048-r05-{p}.toml").read_text())
   self.assertEqual(d["modem"]["nc"],2048);self.assertEqual(d["modem"]["ldpc_n"],12240);self.assertEqual(d["modem"]["ldpc_k"],6120);self.assertEqual(d["modem"]["frame_ofdm_symbols"],3)
 def test_generator_h1_supported(self):
  text=(ROOT/"frozen-source/experiments/receiver-compatibility-n2048/inputs/bundle.py").read_text()
  self.assertIn("choices=(1,2,3)",text)
 def test_producer_has_no_receiver_entrypoints(self):
  text=(ROOT/"frozen-source/experiments/receiver-compatibility-n2048/inputs/export_inputs.jl").read_text()
  for forbidden in ("lfm.acquire(","score_word(","D.solve(","decode_variant("):self.assertNotIn(forbidden,text)
 def test_source_closure_hashes(self):
  d=json.loads((ROOT/"receiver-source-closure.json").read_text())
  self.assertEqual(d["source_commit"],"1d5abcf759b5430f0bd65b0c09a4b2d918403ad5")
  for x in d["files"]:self.assertEqual(G.sha(x["path"]),x["sha256"])
 def test_transmitter_reference_pin(self):
  p=ROOT/"frozen-source/experiments/receiver-compatibility-n2048/dispatch/rate12-20261214/acknowledgements/h2/inputs-001/reference.toml.gz"
  data=gzip.decompress(p.read_bytes())
  self.assertEqual(hashlib.sha256(data).hexdigest(),"0c23dc4aa26158d23b78a1cb8167cf29deb15297afd21a4c7aa899979c7b33ea")
  d=tomllib.loads(data.decode());self.assertEqual(len(d["cases"]),9024);self.assertEqual(d["metadata"]["hydrophone"],2)
 def test_no_cross_hydrophone_replay_identity_requirement(self):
  text=(ROOT/"input_guard.py").read_text()
  self.assertIn('("payload_sha256","transmitted_sha256","payload_bits","payload_seed")',text)
  self.assertIn("replayed_noise_received_comparison_required=False",text)
 def test_runtime_source_count(self):
  d=json.loads((ROOT/"runtime-preparation.json").read_text())
  self.assertEqual(d["status"],"passed");self.assertGreaterEqual(d["runtime_source_files"],190)
  self.assertEqual(d["receiver_runs"],0);self.assertEqual(d["physical_inputs_generated"],0)
 def test_captures_are_space_preserving_hardlinks(self):
  d=json.loads((ROOT/"runtime-preparation.json").read_text())
  for path,x in d["captures"].items():
   self.assertEqual(os.stat(path).st_ino,os.stat(x["source"]).st_ino);self.assertEqual(os.stat(path).st_dev,os.stat(x["source"]).st_dev)
 def test_invalid_scope_rejected(self):
  with self.assertRaisesRegex(ValueError,"scope"):G.source_guard(dict(schema_version=1,N=1024,rate="1/2",hydrophone=1))
if __name__=="__main__":unittest.main()

