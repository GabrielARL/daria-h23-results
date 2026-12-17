"""Metadata-only regression checks for the quarter-rate queue registration."""
import copy
import hashlib
import json
from pathlib import Path
import shutil
import tempfile
import tomllib
import unittest

import validate_queue as validator


ROOT = Path(__file__).resolve().parent


class ValidateQueueTests(unittest.TestCase):
    def setUp(self):
        self.queue = json.loads((ROOT / 'queue.json').read_text())

    def reject(self, queue=None, root=ROOT):
        with self.assertRaises(ValueError):
            validator.validate_queue(self.queue if queue is None else queue, root=root)

    def test_valid_registration_has_six_jobs_and_no_launch_claim(self):
        result = validator.validate_queue(self.queue, root=ROOT)
        self.assertEqual(result['status'], 'valid_queue_registration_only')
        self.assertEqual(result['jobs'], 6)
        self.assertEqual(result['planned_cases'], 54144)
        self.assertEqual(result['planned_physical_inputs'], 27072)
        for key in ('execution_confirmed', 'automatic_launch_authorized',
                    'automatic_consumer_installed'):
            self.assertIs(result[key], False)

    def test_all_three_configuration_bytes_and_quarter_rate_partitions(self):
        expected = {'p025': (2744, 300), 'p05': (2432, 612), 'p15': (1208, 1836)}
        for row in self.queue['runtime_configs']:
            with self.subTest(pilot=row['pilot']):
                data = (ROOT / row['dispatch_path']).read_bytes()
                self.assertEqual(hashlib.sha256(data).hexdigest(), row['sha256'])
                config = tomllib.loads(data.decode())
                self.assertEqual((config['modem']['ldpc_n'], config['modem']['ldpc_k']),
                                 (12240, 3060))
                self.assertEqual(config['modem']['frame_ofdm_symbols'], 3)
                payload, known = expected[row['pilot']]
                self.assertEqual((row['geometry']['payload_bits'], row['geometry']['known_bits']),
                                 (payload, known))
                self.assertEqual(payload + known + 16, 3060)

    def test_half_rate_or_wrong_fft_length_rejected(self):
        for key, value in (('rate', '1/2'), ('N', 1024)):
            with self.subTest(key=key):
                queue = copy.deepcopy(self.queue)
                queue[key] = value
                self.reject(queue)

    def test_half_rate_geometry_rejected(self):
        self.queue['runtime_configs'][0]['geometry']['ldpc_k'] = 6120
        self.reject()

    def test_wrong_payload_or_known_bit_partition_rejected(self):
        for key in ('payload_bits', 'known_bits', 'frame_crc_bits'):
            with self.subTest(key=key):
                queue = copy.deepcopy(self.queue)
                queue['runtime_configs'][0]['geometry'][key] += 1
                self.reject(queue)

    def test_swapped_configuration_hashes_rejected(self):
        a, b = self.queue['runtime_configs'][:2]
        a['sha256'], b['sha256'] = b['sha256'], a['sha256']
        self.reject()

    def test_tampered_configuration_bytes_rejected(self):
        with tempfile.TemporaryDirectory(prefix='.queue-test-', dir=ROOT) as directory:
            root = Path(directory)
            shutil.copytree(ROOT / 'configs', root / 'configs')
            config = root / self.queue['runtime_configs'][0]['dispatch_path']
            config.write_bytes(config.read_bytes() + b'\n# altered bytes\n')
            self.reject(root=root)

    def test_configuration_symlink_rejected(self):
        with tempfile.TemporaryDirectory(prefix='.queue-test-', dir=ROOT) as directory:
            root = Path(directory)
            shutil.copytree(ROOT / 'configs', root / 'configs')
            config = root / self.queue['runtime_configs'][0]['dispatch_path']
            config.unlink()
            config.symlink_to(ROOT / self.queue['runtime_configs'][0]['dispatch_path'])
            self.reject(root=root)

    def test_duplicate_configuration_rejected(self):
        self.queue['runtime_configs'][1] = copy.deepcopy(self.queue['runtime_configs'][0])
        self.reject()

    def test_swapped_host_owner_rejected(self):
        self.queue['jobs'][0]['owner'] = self.queue['jobs'][2]['owner']
        self.reject()

    def test_missing_job_rejected(self):
        self.queue['jobs'].pop()
        self.reject()

    def test_duplicate_job_rejected(self):
        self.queue['jobs'][-1] = copy.deepcopy(self.queue['jobs'][0])
        self.reject()

    def test_cross_host_new_job_dependency_rejected(self):
        self.queue['jobs'][1]['run_after_job_ids'] = [self.queue['jobs'][2]['job_id']]
        self.reject()

    def test_cyclic_new_job_dependencies_rejected(self):
        self.queue['jobs'][0]['run_after_job_ids'] = [self.queue['jobs'][1]['job_id']]
        self.reject()

    def test_iris_cannot_skip_its_new_daria_predecessor(self):
        self.queue['jobs'][1]['run_after_job_ids'] = []
        self.reject()

    def test_both_half_rate_predecessors_are_required_for_every_job(self):
        for index in range(6):
            with self.subTest(job=index):
                queue = copy.deepcopy(self.queue)
                queue['jobs'][index]['external_predecessor_job_ids'].pop()
                self.reject(queue)

    def test_cross_host_or_wrong_rate_external_predecessors_rejected(self):
        for value in ('DARIA-S2LOG-R12-N2048-H2-001', 'DARIA-S2LOG-R14-N2048-H1-001'):
            with self.subTest(predecessor=value):
                queue = copy.deepcopy(self.queue)
                queue['jobs'][0]['external_predecessor_job_ids'][0] = value
                self.reject(queue)

    def test_no_automatic_launch_consumer_or_failure_retry_claim(self):
        for key in ('automatic_consumer_installed', 'automatic_launch_authorized',
                    'automatic_failure_retry'):
            with self.subTest(key=key):
                queue = copy.deepcopy(self.queue)
                queue[key] = True
                self.reject(queue)

    def test_readiness_holds_cannot_be_marked_passed(self):
        for key, value in self.queue['readiness'].items():
            if value is False:
                with self.subTest(key=key):
                    queue = copy.deepcopy(self.queue)
                    queue['readiness'][key] = True
                    self.reject(queue)

    def test_job_readiness_execution_and_ack_flags_are_truthful(self):
        for key, value in (('source_ready', True), ('independent_reference_ready', True),
                           ('execution_confirmed', True), ('host_ack_required', False)):
            with self.subTest(key=key):
                queue = copy.deepcopy(self.queue)
                queue['jobs'][0][key] = value
                self.reject(queue)

    def test_unregistered_source_or_input_pins_cannot_claim_readiness(self):
        for key, value in (('source_commit', 'a' * 40), ('input_manifest_sha256', 'b' * 64)):
            with self.subTest(key=key):
                queue = copy.deepcopy(self.queue)
                queue['jobs'][0][key] = value
                self.reject(queue)

    def test_resource_lock_and_case_coverage_limits_are_fixed(self):
        for key, value in (('threads', 2), ('worker_count_per_machine', 2),
                           ('min_free_disk_bytes', 1024**3), ('numerical_lock', '/tmp/other.lock'),
                           ('planned_total_cases', 54143)):
            with self.subTest(key=key):
                queue = copy.deepcopy(self.queue)
                queue[key] = value
                self.reject(queue)
        self.queue['jobs'][0]['case_start'] = 2
        self.reject()

    def test_receiver_settings_cannot_be_retuned_or_relabelled(self):
        for key, value in (('daria_transform', 'E'), ('daria_outer_iterations', 49),
                           ('native_bp_iterations_per_call', 9), ('retune_for_rate14', True)):
            with self.subTest(key=key):
                queue = copy.deepcopy(self.queue)
                queue['scientific_settings'][key] = value
                self.reject(queue)

    def test_metadata_types_and_missing_records_are_rejected(self):
        for key, value in (('schema_version', True), ('N', 2048.0), ('threads', True),
                           ('automatic_launch_authorized', 0), ('base_commit', 123),
                           ('jobs', {}), ('runtime_configs', {}), ('shared_launch_gates', [])):
            with self.subTest(key=key, value=value):
                queue = copy.deepcopy(self.queue)
                queue[key] = value
                self.reject(queue)
        for value in (None, [], 'queue'):
            with self.subTest(queue_type=type(value).__name__):
                with self.assertRaises(ValueError):
                    validator.validate_queue(value, root=ROOT)
        self.queue['jobs'][0]['hydrophone'] = True
        self.reject()


if __name__ == '__main__':
    unittest.main()
