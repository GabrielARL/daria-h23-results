#!/usr/bin/env python3.11
"""Synthetic unit tests only. No measured capture, Julia, or receiver is used."""
from array import array
import copy
import hashlib
import importlib.util
import json
import math
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location('final752_input_verifier', ROOT / 'verify_inputs.py')
V = importlib.util.module_from_spec(spec)
spec.loader.exec_module(V)


def toml(document):
    """Small deterministic TOML writer, for synthetic fixtures only."""
    lines = []

    def scalar(item):
        if isinstance(item, list):
            return '[' + ', '.join(scalar(value) for value in item) + ']'
        if isinstance(item, dict):
            return '{' + ', '.join(json.dumps(key) + ' = ' + scalar(value)
                                   for key, value in item.items()) + '}'
        return json.dumps(item)

    def write_table(value, prefix=()):
        scalars = {key: item for key, item in value.items() if not isinstance(item, dict)}
        nested = {key: item for key, item in value.items() if isinstance(item, dict)}
        if prefix:
            lines.append('[' + '.'.join(json.dumps(key) for key in prefix) + ']')
        for key, item in scalars.items():
            lines.append(json.dumps(key) + ' = ' + scalar(item))
        for key, item in nested.items():
            write_table(item, prefix + (key,))
    write_table(document)
    return '\n'.join(lines) + '\n'


class Helpers(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix='h3-final752-synthetic-')
        self.root = Path(self.temporary.name)
        (self.root / 'objects').mkdir()

    def tearDown(self):
        self.temporary.cleanup()

    def blob(self, values, payload=False):
        raw = bytes(values) if payload else array('d', values).tobytes()
        digest = hashlib.sha256(raw).hexdigest()
        path = self.root / 'objects' / (digest + '.bin')
        path.write_bytes(raw)
        count = len(values) if payload else len(values) // 2
        return dict(path='objects/' + digest + '.bin', sha256=digest, bytes=len(raw),
                    elements=count, shape=[count], dtype='UInt8' if payload else 'ComplexF64',
                    endianness='little', storage_order='column-major')

    def test_exact_population_bounds(self):
        ids = V.population()
        self.assertEqual(len(ids), 752)
        self.assertEqual((ids[0], ids[-1]), ('p15-snr00-red4-h3-f01', 'p15-snr30-red4-h3-f47'))
        self.assertEqual(len(set(ids)), 752)

    def test_exact_digest_and_tampering(self):
        descriptor = self.blob([1.0, 2.0])
        self.assertEqual(list(V.ObjectReader(self.root).read(descriptor)), [1.0, 2.0])
        (self.root / descriptor['path']).write_bytes(bytes(16))
        with self.assertRaisesRegex(V.ValidationError, 'byte hash'):
            V.ObjectReader(self.root).read(descriptor)

    def test_dtype_shape_and_byte_counts(self):
        original = self.blob([1.0, 2.0])
        for key, value in [('dtype', 'Float64'), ('shape', [2, 1]), ('bytes', 15), ('endianness', 'big')]:
            descriptor = {**original, key: value}
            with self.subTest(key=key), self.assertRaises(V.ValidationError):
                V.ObjectReader(self.root).read(descriptor)

    def test_nonfinite_rejected(self):
        descriptor = self.blob([math.inf, 0.0])
        with self.assertRaisesRegex(V.ValidationError, 'Nonfinite'):
            V.ObjectReader(self.root).read(descriptor)

    def test_binary_payload_and_size(self):
        descriptor = self.blob([0] * 3553 + [2], payload=True)
        with self.assertRaisesRegex(V.ValidationError, 'binary payload'):
            V.ObjectReader(self.root).read(descriptor, payload=True)

    def test_path_traversal_and_symlink_rejected(self):
        target = self.root / 'target'
        target.write_text('x')
        with self.assertRaises(V.ValidationError):
            V.child(self.root, '../target')
        (self.root / 'link').symlink_to(target)
        with self.assertRaises(V.ValidationError):
            V.child(self.root, 'link')

    def test_external_pin_mismatch(self):
        p = self.root / 'pin'
        p.write_text('source')
        with self.assertRaisesRegex(V.ValidationError, 'External SHA256 mismatch'):
            V.pinned(p, '0' * 64)

    def test_received_addition_is_exact_including_signed_zero(self):
        record = dict(reference_power=1.0, noise_power=1.0, snr_db=0, frame=1,
                      arrays={key: dict(sha256='a') for key in ('payload', 'transmitted', 'replayed')})
        arrays = dict(replayed=array('d', [1.0, 0.0]), noise=array('d', [0.0, 0.0]),
                      received=array('d', [1.0, 0.0]))
        V.check_construction(arrays, record, {}, 'synthetic')
        arrays['received'][1] = -0.0
        with self.assertRaisesRegex(V.ValidationError, 'not exactly'):
            V.check_construction(arrays, record, {}, 'synthetic')

    def test_power_and_shared_unit_noise_checks(self):
        record = dict(reference_power=1.0, noise_power=1.0, snr_db=0, frame=1,
                      arrays={key: dict(sha256='a') for key in ('payload', 'transmitted', 'replayed')})
        arrays = dict(replayed=array('d', [1., 0.]), noise=array('d', [.5, -.5]), received=array('d', [1.5, -.5]))
        baseline = {}
        V.check_construction(arrays, record, baseline, 'synthetic')
        later = {**record, 'noise_power': .1, 'snr_db': 10}
        bad = dict(replayed=arrays['replayed'], noise=array('d', [.5, -.5]), received=arrays['received'])
        with self.assertRaisesRegex(V.ValidationError, 'shared unit noise'):
            V.check_construction(bad, later, baseline, 'synthetic')
        with self.assertRaisesRegex(V.ValidationError, 'reference power'):
            V.check_construction(arrays, {**record, 'reference_power': 1.1}, {}, 'synthetic')

    def test_source_scope_and_new_input_label(self):
        metadata = dict(N=1024, rate='1/2', hydrophone=3, case_start=8273,
                        case_end=9024, total_cases=752, code_n=10200, code_k=5100,
                        payload_bits=3554, newly_registered=True, historical_reference=False)
        V.check_scope(metadata)
        with self.assertRaises(V.ValidationError):
            V.check_scope({**metadata, 'N': 2048})
        with self.assertRaises(V.ValidationError):
            V.check_scope({**metadata, 'historical_reference': True})

    def test_hash_identity_never_uses_float_tolerance(self):
        with self.assertRaisesRegex(V.ValidationError, 'identity mismatch'):
            V.compare_identity({'noise_sha256': 'a' * 64}, {'noise_sha256': 'b' * 64},
                               ['noise_sha256'], 'synthetic')

    def test_receiver_revision_cannot_masquerade_as_physical_source(self):
        with self.assertRaisesRegex(V.ValidationError, 'physical producer source revision'):
            V.check_sources(dict(source_commit='6840bb2a8076d50f799940da3f5107b42b555b0c',
                                 canonical_runner_sha256=V.RUNNER), {})

    def test_source_closure_is_checked_against_old_provenance_and_actual_bytes(self):
        source = self.root / 'frozen-source.jl'
        source.write_text('synthetic frozen source')
        library = self.root / 'synthetic-library'
        library.write_bytes(b'synthetic runtime library')
        exporter = self.root / 'synthetic-exporter.jl'
        exporter.write_text('synthetic physical-only exporter')
        source_rows = [dict(path=str(source), sha256=V.sha(source))]
        original = dict(source_files=source_rows, git_roots=[],
                        runtime=dict(numerical_libraries={str(library): V.sha(library)}))
        old_path = self.root / 'old-source-provenance.toml'
        old_path.write_text(toml(original))
        config = dict(modem=dict(nc=1024, np=512, ldpc_n=10200, ldpc_k=5100, frame_ofdm_symbols=5),
                      campaign=dict(payload_bits=3554, seed=4))
        config_path = self.root / 'n1024-r05-p15.toml'
        config_path.write_text(toml(config))
        capture = self.root / 'red_4.mat'
        capture.write_bytes(b'synthetic capture, not measured data')
        config_sha, capture_sha, old_sha = V.sha(config_path), V.sha(capture), V.sha(old_path)
        plan = dict(ofdm_n=1024, rate_numerator=1, rate_denominator=2, hydrophone=3,
                    case_start=8273, case_end=9024, case_count=752, payload_bits=3554, frames=47,
                    pilot='p15', capture=4, source_commit=V.SOURCE, runner_sha256=V.RUNNER,
                    graph_sha256=V.GRAPH, historical_reference=False, production_receiver_solves=0,
                    snr_db=list(range(0,31,2)), overlap_case_ids=list(V.OVERLAP_IDS), pins=dict(old_source_provenance=old_sha,
                    h1_reference='1'*64, h3_reference='3'*64), config_sha256=dict(p15=config_sha),
                    capture_sha256=dict(red_4=capture_sha), paths=dict(configs=str(self.root), data=str(self.root)))
        plan_path = self.root / 'input_plan.toml'
        plan_path.write_text(toml(plan))
        provenance = dict(source_commit=V.SOURCE, canonical_runner_sha256=V.RUNNER,
                          frozen_plan_path=str(plan_path), frozen_plan_sha256=V.sha(plan_path),
                          exporter_path=str(exporter), exporter_sha256=V.sha(exporter),
                          old_source_provenance_path=str(old_path), old_source_provenance_sha256=old_sha,
                          julia_version='1.12.6', endianness='little', julia_threads=1, blas_threads=1,
                          fftw_threads=1, **original)
        pins = dict(plan_sha256=V.sha(plan_path), producer_sha256=V.sha(exporter),
                    h1_reference_sha256='1'*64, h3_reference_sha256='3'*64)
        # Only synthetic test pins change; production constants are never configurable.
        with patch.multiple(V, OLD_PROVENANCE=old_sha, REFERENCE_CONFIG=config_sha, CAPTURE=capture_sha):
            result = V.check_sources(provenance, pins)
            self.assertEqual(result['source_files_verified'], 1)
            self.assertEqual(result['numerical_libraries_verified'], 1)
            source.write_text('mutated synthetic frozen source')
            with self.assertRaisesRegex(V.ValidationError, 'External SHA256 mismatch'):
                V.check_sources(provenance, pins)

    def test_complete_synthetic_population(self):
        """Full array/coverage exercise; source closure is tested separately."""
        cases_root = self.root / 'cases'
        cases_root.mkdir()
        ids = V.population()
        payload = self.blob([0] * 3554, True)
        transmitted = self.blob([1.0, 0.0] * 9600)
        replayed = self.blob([1.0, 0.0])
        rows, receipts, h1 = {}, {}, {}
        for index, caseid in enumerate(ids, V.FIRST):
            snr = int(caseid[7:9])
            frame = int(caseid[-2:])
            power = 1.0 / 10.0 ** (snr / 10.0)
            scale = math.sqrt(power)
            noise = self.blob([scale * .5, scale * -.5])
            received = self.blob([1.0 + scale * .5, scale * -.5])
            objects = dict(payload=payload, transmitted=transmitted, replayed=replayed,
                           noise=noise, received=received)
            identity = dict(configuration='n1024-r05-p15', configuration_sha256=V.REFERENCE_CONFIG,
                            capture_sha256=V.CAPTURE, graph_sha256=V.GRAPH, payload_bits=3554,
                            payload_seed=400004 + frame, noise_seed=10403004 + frame, snapshot=frame)
            identity.update({key + '_sha256': value['sha256'] for key, value in objects.items()})
            record = dict(case_id=caseid, population_case_index=index, N=1024, rate='1/2',
                          hydrophone=3, capture=4, pilot='p15', snr_db=snr, frame=frame,
                          no_receiver_solve=True, sample_rate_hz=9600.0, canonical_identity=identity,
                          configuration_sha256=V.REFERENCE_CONFIG, graph_sha256=V.GRAPH,
                          capture_sha256=V.CAPTURE, arrays=objects, reference_power=1.0, noise_power=power)
            path = cases_root / (caseid + '.toml')
            path.write_text(toml(record))
            receipts[caseid] = V.sha(path)
            rows[caseid] = identity
            h1[caseid.replace('-h3-', '-h1-')] = identity
        metadata = dict(N=1024, rate='1/2', hydrophone=3, case_start=V.FIRST,
                        case_end=V.LAST, total_cases=V.COUNT, code_n=10200, code_k=5100,
                        payload_bits=3554, newly_registered=True, historical_reference=False, case_ids=ids)
        documents = {
            'reference.toml': dict(metadata=metadata, cases=rows),
            'canonical-input-request.toml': dict(case_ids=ids, cases=rows, historical_reference=False,
                production_receiver_solves=0, frozen_plan_sha256='e'*64),
            'source-provenance.toml': dict(source_commit=V.SOURCE,
                newly_registered=True, historical_reference=False, production_receiver_solves=0),
        }
        for filename, document in documents.items():
            (self.root / filename).write_text(toml(document))
        request_sha = V.sha(self.root / 'canonical-input-request.toml')
        metadata['request_sha256'] = request_sha
        (self.root / 'reference.toml').write_text(toml(dict(metadata=metadata, cases=rows)))
        for caseid in ids:
            path = cases_root / (caseid + '.toml')
            record = V.load(path)
            record['request_sha256'] = request_sha
            path.write_text(toml(record))
            receipts[caseid] = V.sha(path)
        overlap_rows = {}
        h3 = {}
        for caseid in V.OVERLAP_IDS:
            identity = copy.deepcopy(rows[ids[0]])
            overlap_rows[caseid] = dict(actual=identity)
            h3[caseid] = identity
        overlaps = dict(status='passed', production_receiver_solves=0, cases=overlap_rows)
        (self.root / 'overlap-audit.toml').write_text(toml(overlaps))
        h1path, h3path = self.root / 'h1.toml', self.root / 'h3.toml'
        h1path.write_text(toml(dict(cases=h1)))
        h3path.write_text(toml(dict(cases=h3)))
        pins = {key + '_sha256': V.sha(self.root / filename) for key, filename in
                [('request', 'canonical-input-request.toml'), ('reference', 'reference.toml'),
                 ('provenance', 'source-provenance.toml'), ('overlap', 'overlap-audit.toml')]}
        completion = dict(status='complete', production_receiver_solves=0, cases=receipts,
                          case_ids=ids, newly_registered=True, historical_reference=False,
                          overlap_audit_sha256=pins['overlap_sha256'],
                          **{key: value for key, value in pins.items() if key != 'overlap_sha256'})
        (self.root / 'completion.toml').write_text(toml(completion))
        pins.update(completion_sha256=V.sha(self.root / 'completion.toml'),
                    h1_reference_sha256=V.sha(h1path), h3_reference_sha256=V.sha(h3path))
        actual_source = self.root / 'synthetic-source'
        actual_source.write_text('synthetic source fixture, not a production exporter')
        source_audit = dict(plan_sha256='e'*64, producer_sha256='a'*64, source_files_verified=1,
                            old_source_provenance_sha256=V.OLD_PROVENANCE, numerical_libraries_verified=0)
        with patch.object(V, 'check_sources', return_value=source_audit):
            result = V.validate(self.root, pins, h1_reference=h1path, h3_reference=h3path,
                                source_pins=[(actual_source, V.sha(actual_source))])
        self.assertEqual(result['cases'], 752)
        self.assertTrue(result['all_case_metadata_and_object_hashes_verified'])
        self.assertFalse(result['historical_reference_equivalence_claimed'])
        # An extra case/temporary metadata file must stop validation before use.
        (cases_root / 'unfinished.tmp').write_text('x')
        with patch.object(V, 'check_sources', return_value=source_audit), self.assertRaisesRegex(V.ValidationError, 'Missing/extra'):
            V.validate(self.root, pins, h1_reference=h1path, h3_reference=h3path,
                       source_pins=[(actual_source, V.sha(actual_source))])


if __name__ == '__main__':
    unittest.main(verbosity=2)
