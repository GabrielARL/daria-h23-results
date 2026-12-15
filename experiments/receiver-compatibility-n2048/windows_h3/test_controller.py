from pathlib import Path
from types import SimpleNamespace
import copy,os,subprocess,sys,tempfile,unittest
from unittest.mock import patch
import controller as C

class ControllerTests(unittest.TestCase):
    def job(self,root):
        julia=root/'julia.exe';julia.write_bytes(b'path fixture');depot=root/'depot';depot.mkdir()
        return dict(N=2048,rate='1/2',hydrophone=3,cases=9024,workers=1,threads=1,
            receiver_order=['daria','iris'],preflight_indices=[1,706],minimum_free_disk_bytes=10*1024**3,
            output_root=str(root/'output'),outputs={n:str(root/'output'/n) for n in ('daria','iris')},
            julia=str(julia),depot=str(depot),numerical_lock=str(root/'numerical.lock'))

    def test_reject_foreign_geometry_concurrency_order_and_output_escape(self):
        with tempfile.TemporaryDirectory() as directory:
            root=Path(directory);job=self.job(root);C.validate_job(job)
            for key,value in [('N',1024),('hydrophone',2),('threads',8),('receiver_order',['iris','daria']),
                              ('preflight_indices',[1,2]),('minimum_free_disk_bytes',0)]:
                bad=copy.deepcopy(job);bad[key]=value
                with self.subTest(key=key),self.assertRaises(ValueError):C.validate_job(bad)
            bad=copy.deepcopy(job);bad['outputs']['iris']=str(root/'elsewhere')
            with self.assertRaisesRegex(ValueError,'output'):C.validate_job(bad)

    def test_actual_windows_exclusive_lock_blocks_competing_process(self):
        with tempfile.TemporaryDirectory() as directory:
            lock=Path(directory)/'one.lock'
            code="import sys;sys.path.insert(0,sys.argv[1]);import controller;\nwith controller.exclusive_lock(sys.argv[2]):print('acquired')"
            cmd=[sys.executable,'-B','-c',code,str(C.HERE),str(lock)]
            with C.exclusive_lock(lock):
                result=subprocess.run(cmd,capture_output=True,creationflags=subprocess.CREATE_NO_WINDOW)
                self.assertNotEqual(result.returncode,0)
            result=subprocess.run(cmd,capture_output=True,creationflags=subprocess.CREATE_NO_WINDOW)
            self.assertEqual(result.returncode,0,result.stderr.decode(errors='replace'))

    def test_daria_failure_does_not_start_or_retry_either_receiver(self):
        with tempfile.TemporaryDirectory() as directory:
            root=Path(directory);job=self.job(root);calls=[]
            args=SimpleNamespace(registration=root/'job.toml',sha='a'*64,phase='preflight',budget=None,budget_sha=None)
            def fail(*a):calls.append(a[3]);raise RuntimeError('preserved numerical failure')
            with patch.object(C,'load_job',return_value=job),patch.object(C,'run_worker',side_effect=fail):
                with self.assertRaisesRegex(RuntimeError,'preserved numerical failure'):C.run(args)
            self.assertEqual(calls,['daria'])
            self.assertFalse((Path(job['output_root'])/'preflight-sequence-complete.json').exists())

    def test_successful_sequence_is_daria_then_iris(self):
        with tempfile.TemporaryDirectory() as directory:
            root=Path(directory);job=self.job(root);calls=[]
            args=SimpleNamespace(registration=root/'job.toml',sha='a'*64,phase='preflight',budget=None,budget_sha=None)
            def success(*a):calls.append(a[3]);return {'mocked_controller_test':True}
            with patch.object(C,'load_job',return_value=job),patch.object(C,'run_worker',side_effect=success):C.run(args)
            self.assertEqual(calls,['daria','iris'])
            self.assertTrue((Path(job['output_root'])/'preflight-sequence-complete.json').exists())

if __name__=='__main__':unittest.main()
