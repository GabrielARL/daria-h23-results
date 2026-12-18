"""Metadata/guard regressions and toy-byte verification, never Red replay/decoding."""
import copy
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch
import r14_inputs as P
import verify_inputs as V

V.single_thread_environment()
try:
    import numpy as np
except ImportError:
    np = None


def toml_write(path, value):
    def scalar(value):
        if isinstance(value, bool):
            return 'true' if value else 'false'
        if isinstance(value, str):
            return json.dumps(value)
        if isinstance(value, list):
            return '[' + ', '.join(scalar(x) for x in value) + ']'
        return repr(value)
    lines = []
    def section(value, keys):
        if keys:
            lines.append('[' + '.'.join(json.dumps(k) for k in keys) + ']')
        for key, item in value.items():
            if not isinstance(item, dict):
                lines.append(json.dumps(key) + ' = ' + scalar(item))
        for key, item in value.items():
            if isinstance(item, dict):
                section(item, keys + [key])
    section(value, [])
    path.write_text('\n'.join(lines) + '\n', encoding='utf-8')


def metadata(mode='sample', h=1):
    indices = V.selection(mode)
    canonical = V.population(h)
    return dict(N=2048, rate='1/4', code_n=12240, code_k=3060,
                frame_ofdm_symbols=3, hydrophone=h, population_cases=9024,
                cases=len(indices), case_indices=indices,
                population_complete=mode == 'full',
                case_ids=[canonical[i - 1][0] for i in indices])


def provenance(mode='sample', h=1):
    return dict(mode=mode, N=2048, rate='1/4', hydrophone=h, producer_hostname=V.OWNERS[h],
                runtime_revision=V.REVISION, runtime_source_manifest_sha256=V.RUNTIME_MANIFEST_SHA,
                graph_sha256=V.GRAPH, configs=V.CONFIG.copy(), captures=V.CAPTURE.copy(),
                source_commit='a' * 40, producer_commit='a' * 40,
                receiver_solves=0, offline=True, case_indices=V.selection(mode),
                numerical_lock='C:/DARIA_H23/n2048-receiver.lock',
                execution=dict(threads=1, julia_threads=1, blas_threads=1, fftw_threads=1,
                               gc_threads=1, compiled_modules=False,
                               reserve_bytes=P.RESERVE, temporary_reserve_bytes=P.TEMP_RESERVE))


def toy_bundle(root, fault=None):
    """Synthetic fixed arrays only; no channel files, Julia, RNG or receiver calls."""
    for name in ('cases', 'objects', 'source_snapshot'):
        (root / name).mkdir()
    def snapshot(raw):
        digest = hashlib.sha256(raw).hexdigest()
        (root / 'source_snapshot' / digest).write_bytes(raw)
        return digest
    dummy = snapshot(b'synthetic non-executable runtime fixture\n')
    manifest = dict(revision=V.REVISION,
                    files=[dict(path=f'cache/synthetic/{i}.jl', sha256=dummy) for i in range(196)])
    manifest_sha = snapshot(json.dumps(manifest).encode())
    sources = {'runtime/synthetic/' + str(i) + '.jl': dict(sha256=dummy) for i in range(196)}
    sources['parent/experiments/receiver-compatibility-n1024/sources/runtime/manifest.json'] = dict(sha256=manifest_sha)
    for pilot, expected in V.CONFIG.items():
        raw = (P.HERE.parent / 'configs' / ('n2048-' + pilot + '.toml')).read_bytes()
        assert snapshot(raw) == expected
        sources['closure/experiments/receiver-compatibility-n2048/configs/n2048-' + pilot + '.toml'] = dict(sha256=expected)
    exporter_sha = snapshot(b'synthetic non-executable exporter fixture\n')
    sources['closure/experiments/receiver-compatibility-n2048/inputs/export_inputs.jl'] = dict(sha256=exporter_sha)
    sources['tool/verify_inputs.py'] = dict(sha256=snapshot(Path(V.__file__).read_bytes()))
    prep = dict(source_commit='a' * 40, sources=sources, runtime_revision=V.REVISION,
                runtime_source_manifest_sha256=manifest_sha, configs=V.CONFIG,
                graph_sha256=V.GRAPH, captures=V.CAPTURE, tooling_committed_verified=True,
                source_inventory_sha256=V.inventory_sha(sources))
    P.write_json(root / 'preparation.json', prep)
    prov = provenance()
    prov.update(runtime_source_manifest_sha256=manifest_sha, sources=sources,
                preparation_sha256=V.sha(root / 'preparation.json'),
                source_inventory_sha256=V.inventory_sha(sources), exporter_sha256=exporter_sha)
    P.write_json(root / 'provenance.json', prov)
    prov_sha = V.sha(root / 'provenance.json')
    meta = metadata()
    meta['provenance_sha256'] = prov_sha
    references, receipts = {}, {}
    for index in meta['case_indices']:
        identifier, pilot, capture, snr, frame = V.population(1)[index - 1]
        payload = np.zeros(V.PAYLOAD[pilot], dtype='u1')
        replay = np.ones(8, dtype='<c16')
        noise = np.full(8, 10 ** (-snr / 20), dtype='<c16')
        values = dict(payload=payload, transmitted=np.zeros(9600, dtype='<c16'),
                      replayed=replay, noise=noise, received=replay + noise)
        if fault == 'payload':
            payload[0] = 2
        elif fault == 'nonfinite':
            replay[0] = complex(float('nan'), 0)
        elif fault == 'received':
            values['received'][0] += .5
        elif fault == 'transmitted_length':
            values['transmitted'] = values['transmitted'][:-1]
        arrays, identity = {}, dict(case_id=identifier, configuration='n2048-' + pilot,
            configuration_sha256=V.CONFIG[pilot], graph_sha256=V.GRAPH,
            capture_sha256=V.CAPTURE[capture - 1], payload_bits=V.PAYLOAD[pilot],
            payload_seed=4 + 100000 * capture + frame,
            noise_seed=4 + 10000000 + 100000 * capture + 1000 + frame, snapshot=1)
        for name, value in values.items():
            raw = value.tobytes()
            digest = hashlib.sha256(raw).hexdigest()
            relative = 'objects/' + digest + '.bin'
            (root / relative).write_bytes(raw)
            arrays[name] = dict(path=relative, sha256=digest, elements=len(value), bytes=len(raw),
                                dtype='UInt8' if name == 'payload' else 'ComplexF64',
                                endianness='little', shape=[len(value)], storage_order='column-major')
            identity[name + '_sha256'] = digest
        if fault == 'elements_boolean':
            arrays['payload']['elements'] = True
        row = dict(N=2048, rate='1/4', hydrophone=1, population_case_index=index,
                   case_id=identifier, pilot=pilot, capture=capture, snr_db=snr, frame=frame,
                   sample_rate_hz=9600.0, no_receiver_solve=True, provenance_sha256=prov_sha,
                   reference_power=1.0, noise_power=10 ** (-snr / 10),
                   canonical_identity=identity, arrays=arrays)
        receipt = root / 'cases' / (identifier + '.toml')
        toml_write(receipt, row)
        references[identifier], receipts[identifier] = identity, V.sha(receipt)
    toml_write(root / 'reference.toml', dict(metadata=meta, cases=references))
    done = dict(status='complete', julia_version='1.12.6', production_receiver_solves=0, metadata=meta,
                cases=receipts, reference_sha256=V.sha(root / 'reference.toml'), exporter_sha256=exporter_sha)
    toml_write(root / 'completion.toml', done)
    return manifest_sha, V.sha(root / 'completion.toml'), prov_sha


class MetadataTests(unittest.TestCase):
    def good(self, mode='sample'):
        meta = metadata(mode)
        return dict(status='complete', julia_version='1.12.6', production_receiver_solves=0,
                    metadata=meta, cases=dict.fromkeys(meta['case_ids'], '0' * 64)), provenance(mode)

    def test_population_and_sample_coordinates(self):
        self.assertEqual(len(V.population(1)), 9024)
        self.assertEqual(len(set(V.selection('sample'))), 24)
        rows = [V.population(1)[i - 1] for i in V.selection('sample')]
        self.assertEqual({(r[1], r[2], r[3]) for r in rows},
                         {(p, c, s) for p in V.PAYLOAD for c in range(1, 5) for s in (0, 30)})
        self.assertTrue(all(r[4] == 1 for r in rows))

    def test_valid_metadata_sample_and_full(self):
        for mode in ('sample', 'full'):
            done, prov = self.good(mode)
            self.assertEqual(V.validate_metadata(done, prov)['cases'], 24 if mode == 'sample' else 9024)

    def test_wrong_half_geometry_and_foreign_pins(self):
        for key, value in [('N', 1024), ('code_k', 6120), ('rate', '1/2'), ('cases', True)]:
            done, prov = self.good()
            done['metadata'][key] = value
            with self.assertRaises(ValueError):
                V.validate_metadata(done, prov)

    def test_commit_aliases_and_single_thread_policy(self):
        for mutation in ('commit', 'threads', 'compiled', 'receiver_bool'):
            done, prov = self.good()
            if mutation == 'commit':
                prov['producer_commit'] = 'b' * 40
            elif mutation == 'threads':
                prov['execution']['julia_threads'] = 2
            elif mutation == 'compiled':
                prov['execution']['compiled_modules'] = True
            else:
                done['production_receiver_solves'] = False
            with self.assertRaises(ValueError):
                V.validate_metadata(done, prov)
        for key, value in [('graph_sha256', '0' * 64), ('producer_hostname', 'ThinkPad'),
                           ('runtime_source_manifest_sha256', '0' * 64), ('offline', False)]:
            done, prov = self.good()
            prov[key] = value
            with self.assertRaises(ValueError):
                V.validate_metadata(done, prov)

    def test_reject_sample_as_full_or_shard_or_bool_index(self):
        for change in ('full_claim', 'shard', 'bool'):
            done, prov = self.good()
            if change == 'full_claim':
                done['metadata']['population_complete'] = True
            elif change == 'shard':
                prov['case_indices'] = list(range(1, 4513))
            else:
                done['metadata']['case_indices'][0] = True
            with self.assertRaises(ValueError):
                V.validate_metadata(done, prov)

    def test_owner_is_actual_machine_not_assigned_label(self):
        P.validate_owner(1, 'DESKTOP-BIIAJA2')
        P.validate_owner(2, 'desktop-biiaja2')
        for h, host in [(True, 'DESKTOP-BIIAJA2'), (1, 'DESKTOP-S3CP09N'), (1, 'ThinkPad')]:
            with self.assertRaises(ValueError):
                P.validate_owner(h, host)

    def test_wrong_lock_refused_without_creating_file(self):
        with tempfile.TemporaryDirectory() as name:
            path = Path(name) / 'foreign.lock'
            with self.assertRaises(ValueError):
                with P.exclusive(path):
                    self.fail('foreign lock admitted')
            self.assertFalse(path.exists())

    def test_fresh_existing_or_symlink_output_refused(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            with self.assertRaises(ValueError):
                P.fresh(root)
            link = root / 'link'
            link.symlink_to(root, target_is_directory=True)
            with self.assertRaises(ValueError):
                P.fresh(link)
            with self.assertRaises(ValueError):
                P.fresh(link / 'new-output')
            value = root / 'file'
            value.write_text('test')
            with self.assertRaises(ValueError):
                V.safe_file(link / 'file')

    def test_logged_environment_has_no_inherited_secret(self):
        with patch.dict(os.environ, {'TEST_SECRET_DO_NOT_LOG': 'redacted'}):
            env, logged = P.runtime_environment(dict(package='fixture'), 'fixture-depot')
        self.assertIn('TEST_SECRET_DO_NOT_LOG', env)
        self.assertNotIn('TEST_SECRET_DO_NOT_LOG', logged)
        self.assertEqual(logged['JULIA_NUM_THREADS'], '1')
        self.assertEqual(logged['JULIA_PKG_OFFLINE'], 'true')

    def test_inventory_is_order_invariant_but_content_bound(self):
        self.assertEqual(V.inventory_sha({'a': 1, 'b': 2}), V.inventory_sha({'b': 2, 'a': 1}))
        self.assertNotEqual(V.inventory_sha({'a': 1}), V.inventory_sha({'a': 2}))

    def test_anchored_exporter_reuses_physical_math(self):
        source = Path('/home/gabiel/Documents/GitHub/JadeJcade-runs/daria-s2log-n2048-r12-h1-20261215-001/frozen-source')
        path = source / P.N2048 / 'inputs/export_inputs.jl'
        if not path.is_file():
            self.skipTest('Optional original frozen-source audit unavailable on this machine')
        raw = path.read_bytes()
        result = P.derive_exporter(raw)
        self.assertIn(b'"rate"=>"1/4"', result)
        self.assertIn(b'"code_k"=>3060', result)
        old, new = raw.decode(), result.decode()
        start, end = 'function generate(', 'if abspath(PROGRAM_FILE)'
        # All geometry/RSS substitutions are outside the physical loop except metadata labels.
        self.assertEqual(old[old.index(start):old.index(end)].replace('"rate"=>"1/2"', '"rate"=>"1/4"').replace('"code_k"=>6120', '"code_k"=>3060').replace('10*1024^3 + 64*1024^2', '10*1024^3 + 512*1024^2'),
                         new[new.index(start):new.index(end)])
        with self.assertRaises(ValueError):
            P.derive_exporter(raw + b'\n')

    def test_num_dependencies_checked_before_generation(self):
        source = Path(P.__file__).read_text()
        self.assertLess(source.index('import numpy  # Fail'), source.index('run_process(command, env, out, lock_fd)', source.index('def generate(')))
        self.assertIn("require(args.hydrophone in (1, 2, 3)", source)
        self.assertIn("def acer_h3_lock", source)
        self.assertIn("prep['tooling_committed_verified'] is True", source)
        self.assertIn("'Full generation requires an independently verified sample'", source)

    def test_linux_child_inherits_the_existing_lock_descriptor(self):
        process = SimpleNamespace(returncode=0, poll=lambda: 0)
        with tempfile.TemporaryDirectory() as name, patch.object(P.subprocess, 'Popen', return_value=process) as launch:
            P.run_process(['not-executed-test-command'], {}, Path(name), 27)
            self.assertEqual(launch.call_args.kwargs['pass_fds'], (27,))
            self.assertFalse(P.read_json(Path(name) / 'process.json')['automatic_retry'])


@unittest.skipIf(np is None, 'Run physical toy-byte checks with Python3.10 + NumPy')
class PhysicalVerifierTests(unittest.TestCase):
    def run_fixture(self, fault=None):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            manifest_sha, completion_sha, prov_sha = toy_bundle(root, fault)
            with patch.object(V, 'RUNTIME_MANIFEST_SHA', manifest_sha):
                return V.verify(root, completion_sha, prov_sha)

    def test_positive_saved_byte_verification(self):
        result = self.run_fixture()
        self.assertEqual((result['status'], result['cases'], result['receiver_solves']), ('passed', 24, 0))
        self.assertFalse(result['population_complete'])

    def test_physical_fail_closed(self):
        for fault in ('payload', 'nonfinite', 'received', 'transmitted_length', 'elements_boolean'):
            with self.subTest(fault=fault), self.assertRaises(ValueError):
                self.run_fixture(fault)


if __name__ == '__main__':
    unittest.main()
