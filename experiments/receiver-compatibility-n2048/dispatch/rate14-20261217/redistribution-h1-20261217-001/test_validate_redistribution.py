"""Metadata-only tests for the unstarted H1 quarter-rate redistribution."""
from contextlib import contextmanager
import copy
import hashlib
import json
from pathlib import Path
import shutil
import tempfile
import unittest

import validate_redistribution as validator


ROOT = Path(__file__).resolve().parent.parent
PLAN_PATH = Path('redistribution-h1-20261217-001/redistribution.json')


class ValidateRedistributionTests(unittest.TestCase):
    def setUp(self):
        self.plan = json.loads((ROOT / PLAN_PATH).read_text())

    def reject(self, plan=None):
        with self.assertRaises(ValueError):
            validator.validate_redistribution(self.plan if plan is None else plan, root=ROOT)

    @contextmanager
    def temporary_dispatch(self):
        with tempfile.TemporaryDirectory(prefix='.redistribution-test-', dir=ROOT) as directory:
            root = Path(directory)
            for filename in ('queue.json', 'validate_queue.py', 'ACTIVE_QUEUE.json'):
                shutil.copyfile(ROOT / filename, root / filename)
            shutil.copytree(ROOT / 'configs', root / 'configs')
            (root / PLAN_PATH.parent).mkdir()
            shutil.copyfile(ROOT / PLAN_PATH, root / PLAN_PATH)
            withdrawal = PLAN_PATH.with_name('thinkpad-withdrawal.json')
            shutil.copyfile(ROOT / withdrawal, root / withdrawal)
            old_ack = Path('acknowledgements/thinkpad-queued-001/host-ack.json')
            (root / old_ack.parent).mkdir(parents=True)
            shutil.copyfile(ROOT / old_ack, root / old_ack)
            yield root

    def test_valid_plan_has_eight_effective_jobs_and_no_launch_claim(self):
        result = validator.validate_redistribution(self.plan, root=ROOT)
        self.assertEqual(result['status'], 'valid_redistributed_queue_only')
        self.assertEqual((result['effective_jobs'], result['planned_cases']), (8, 54144))
        self.assertEqual(result['h1_cases_per_receiver'], 9024)
        self.assertEqual(result['h1_cases_per_host_per_receiver'], 4512)
        for key in ('execution_confirmed', 'automatic_consumer_installed', 'automatic_launch_authorized'):
            self.assertIs(result[key], False)

    def test_each_receiver_has_disjoint_exhaustive_original_h1_indices(self):
        canonical = [(p, red, snr, frame) for p in ('p025', 'p05', 'p15')
                     for red in (1, 2, 3, 4) for snr in range(0, 31, 2) for frame in range(1, 48)]
        for receiver in ('DARIA s2-log', 'IRIS-BP'):
            groups = []
            for job in self.plan['jobs']:
                if job['receiver'] != receiver:
                    continue
                indices = [index for first, last in job['case_ranges'] for index in range(first, last + 1)]
                expected = {index for index, (_, red, _, _) in enumerate(canonical, 1)
                            if red in job['captures']}
                self.assertEqual(len(indices), 4512)
                self.assertEqual(set(indices), expected)
                self.assertEqual(job['hydrophone'], 1)
                groups.append(set(indices))
            self.assertEqual(len(groups), 2)
            self.assertFalse(groups[0] & groups[1])
            self.assertEqual(groups[0] | groups[1], set(range(1, 9025)))

    def test_parent_is_exact_and_four_other_hydrophone_jobs_are_retained(self):
        data = (ROOT / 'queue.json').read_bytes()
        self.assertEqual(hashlib.sha256(data).hexdigest(), validator.PARENT_SHA)
        parent = json.loads(data)
        retained = [job for job in parent['jobs'] if job['job_id'] in self.plan['retained_job_ids']]
        self.assertEqual(len(retained), 4)
        self.assertEqual({job['hydrophone'] for job in retained}, {2, 3})
        self.assertEqual(sum(job['cases'] for job in retained) +
                         sum(job['cases'] for job in self.plan['jobs']), 54144)

    def test_only_both_original_h1_quarter_jobs_are_superseded(self):
        self.assertEqual(self.plan['superseded_job_ids'],
                         ['DARIA-S2LOG-R14-N2048-H1-001', 'IRIS-BP-R14-N2048-H1-001'])
        self.plan['superseded_job_ids'].pop()
        self.reject()

    def test_wrong_rate_fft_or_population_rejected(self):
        for key, value in (('rate', '1/2'), ('N', 1024), ('effective_execution_jobs', 6),
                           ('planned_total_cases', 54145), ('planned_physical_input_cases', 18048)):
            with self.subTest(key=key):
                plan = copy.deepcopy(self.plan)
                plan[key] = value
                self.reject(plan)

    def test_wrong_parent_hash_or_retained_assignments_rejected(self):
        self.plan['parent_queue_sha256'] = '0' * 64
        self.reject()
        plan = json.loads((ROOT / PLAN_PATH).read_text())
        plan['retained_job_ids'][0] = 'DARIA-S2LOG-R14-N2048-H1-001'
        self.reject(plan)

    def test_missing_or_duplicate_shard_receiver_rejected(self):
        for operation in ('missing', 'duplicate'):
            with self.subTest(operation=operation):
                plan = copy.deepcopy(self.plan)
                if operation == 'missing':
                    plan['jobs'].pop()
                else:
                    plan['jobs'][-1] = copy.deepcopy(plan['jobs'][0])
                self.reject(plan)

    def test_swapped_owner_or_owner_primary_hydrophone_rejected(self):
        for key, value in (('owner', 'gabiel-ThinkPad-L440'), ('owner_primary_hydrophone', 1),
                           ('host_alias', 'Acer')):
            with self.subTest(key=key):
                plan = copy.deepcopy(self.plan)
                plan['jobs'][0][key] = value
                self.reject(plan)

    def test_owner_hydrophone_cannot_replace_data_hydrophone(self):
        self.plan['jobs'][0]['hydrophone'] = 2
        self.reject()

    def test_wrong_capture_selection_rejected(self):
        for captures in ([3, 4], [1], [1, 2, 3], [2, 1]):
            with self.subTest(captures=captures):
                plan = copy.deepcopy(self.plan)
                plan['jobs'][0]['captures'] = captures
                self.reject(plan)

    def test_range_overlap_gap_or_wrong_endpoint_rejected(self):
        for ranges in ([[1, 1505], [3009, 4512], [6017, 7520]],
                       [[2, 1504], [3009, 4512], [6017, 7520]],
                       [[1, 1504], [3009, 4512], [6017, 7519]]):
            with self.subTest(ranges=ranges):
                plan = copy.deepcopy(self.plan)
                plan['jobs'][0]['case_ranges'] = ranges
                self.reject(plan)

    def test_contiguous_half_or_shard_renumbering_rejected(self):
        for ranges in ([[1, 4512]], [[1, 1504], [1505, 3008], [3009, 4512]]):
            with self.subTest(ranges=ranges):
                plan = copy.deepcopy(self.plan)
                plan['jobs'][0]['case_ranges'] = ranges
                self.reject(plan)
        self.plan['case_indexing'] = 'renumber_each_shard_from_one'
        self.reject()

    def test_boolean_capture_or_noninteger_bound_is_not_an_integer_ordinal(self):
        for key in ('capture', 'bound'):
            with self.subTest(key=key):
                plan = copy.deepcopy(self.plan)
                if key == 'capture':
                    plan['jobs'][0]['captures'][0] = True
                else:
                    plan['jobs'][0]['case_ranges'][0][0] = 1.0
                self.reject(plan)

    def test_cross_host_quarter_predecessors_rejected(self):
        self.plan['jobs'][0]['run_after_job_ids'] = [
            'DARIA-S2LOG-R14-N2048-H3-001', 'IRIS-BP-R14-N2048-H3-001']
        self.reject()

    def test_dependency_cycle_rejected(self):
        self.plan['jobs'][0]['run_after_job_ids'] = [self.plan['jobs'][1]['job_id']]
        self.reject()

    def test_daria_must_wait_for_both_owner_quarter_jobs(self):
        for index in (0, 2):
            with self.subTest(job=index):
                plan = copy.deepcopy(self.plan)
                plan['jobs'][index]['run_after_job_ids'].pop()
                self.reject(plan)

    def test_iris_must_wait_for_its_own_shard_daria(self):
        for dependencies in ([], ['DARIA-S2LOG-R14-N2048-H1-SHARD2-001']):
            with self.subTest(dependencies=dependencies):
                plan = copy.deepcopy(self.plan)
                plan['jobs'][1]['run_after_job_ids'] = dependencies
                self.reject(plan)

    def test_half_rate_predecessors_use_owner_not_thinkpad_and_cannot_be_skipped(self):
        for index in range(4):
            for operation in ('missing', 'thinkpad'):
                with self.subTest(job=index, operation=operation):
                    plan = copy.deepcopy(self.plan)
                    deps = plan['jobs'][index]['external_predecessor_job_ids']
                    if operation == 'missing':
                        deps.pop()
                    else:
                        deps[0] = 'DARIA-S2LOG-R12-N2048-H1-001'
                    self.reject(plan)

    def test_half_rate_ownership_is_unchanged_and_no_thinkpad_wait_added(self):
        for key in ('rate12_ownership_changed', 'cross_host_wait_for_thinkpad_rate12_h1'):
            with self.subTest(key=key):
                plan = copy.deepcopy(self.plan)
                plan[key] = True
                self.reject(plan)

    def test_one_shared_unregistered_h1_input_manifest_is_required(self):
        for key, value in (('producer_owner', 'DESKTOP-S3CP09N'), ('hydrophone', 2),
                           ('canonical_population_cases', 4512),
                           ('canonical_input_manifest_sha256', 'a' * 64),
                           ('source_commit', 'b' * 40), ('graph_sha256', 'c' * 64),
                           ('registered', True), ('shared_full_manifest_required', False),
                           ('independent_per_host_reconstruction_allowed', True)):
            with self.subTest(key=key):
                plan = copy.deepcopy(self.plan)
                plan['h1_input_policy'][key] = value
                self.reject(plan)

    def test_queue_launch_and_preparation_flags_cannot_claim_execution(self):
        for key in ('automatic_consumer_installed', 'automatic_launch_authorized',
                    'automatic_failure_retry', 'execution_confirmed', 'source_ready',
                    'receiver_independent_inputs_registered', 'real_input_preflight_passed',
                    'remote_shard_host_acks_verified'):
            with self.subTest(key=key):
                plan = copy.deepcopy(self.plan)
                plan[key] = True
                self.reject(plan)
        for key, value in (('source_commit', 'a' * 40), ('input_manifest_sha256', 'b' * 64),
                           ('source_ready', True), ('independent_reference_ready', True),
                           ('execution_confirmed', True), ('host_ack_required', False)):
            with self.subTest(job_key=key):
                plan = copy.deepcopy(self.plan)
                plan['jobs'][0][key] = value
                self.reject(plan)

    def test_resources_types_and_parent_gates_cannot_be_weakened(self):
        for key, value in (('schema_version', True), ('N', 2048.0), ('threads', True),
                           ('worker_count_per_machine', 2), ('min_free_disk_bytes', 1024**3),
                           ('automatic_launch_authorized', 0),
                           ('all_parent_scientific_and_resource_gates_required', False),
                           ('jobs', {}), ('h1_input_policy', None)):
            with self.subTest(key=key):
                plan = copy.deepcopy(self.plan)
                plan[key] = value
                self.reject(plan)
        for plan in (None, [], 'plan'):
            with self.subTest(plan_type=type(plan).__name__):
                with self.assertRaises(ValueError):
                    validator.validate_redistribution(plan, root=ROOT)

    def test_active_pointer_binds_exact_plan_and_rejects_stale_sha_or_path(self):
        result = validator.validate_active(ROOT)
        self.assertEqual(result['plan_sha256'], hashlib.sha256((ROOT / PLAN_PATH).read_bytes()).hexdigest())
        for key, value in (('plan_sha256', '0' * 64), ('parent_queue_sha256', '1' * 64),
                           ('plan_path', '../redistribution.json'), ('automatic_launch_authorized', True)):
            with self.subTest(key=key), self.temporary_dispatch() as root:
                pointer = json.loads((root / 'ACTIVE_QUEUE.json').read_text())
                pointer[key] = value
                (root / 'ACTIVE_QUEUE.json').write_text(json.dumps(pointer))
                with self.assertRaises(ValueError):
                    validator.validate_active(root)
        with self.temporary_dispatch() as root:
            path = root / PLAN_PATH
            path.write_bytes(path.read_bytes() + b'\n')
            with self.assertRaises(ValueError):
                validator.validate_active(root)

    def test_parent_mutations_and_changed_configuration_bytes_rejected(self):
        with self.temporary_dispatch() as root:
            path = root / 'queue.json'
            path.write_bytes(path.read_bytes() + b'\n')
            with self.assertRaises(ValueError):
                validator.validate_redistribution(self.plan, root=root)
        with self.temporary_dispatch() as root:
            path = root / 'configs/n2048-p025.toml'
            path.write_bytes(path.read_bytes() + b'\n# altered bytes\n')
            with self.assertRaises(ValueError):
                validator.validate_redistribution(self.plan, root=root)

    def test_portable_active_validation_includes_withdrawal_and_preserved_ack(self):
        with self.temporary_dispatch() as root:
            result = validator.validate_active(root)
            self.assertEqual(result['effective_jobs'], 8)
            self.assertIs(result['execution_confirmed'], False)

    def test_withdrawal_bindings_and_no_execution_claims_are_required(self):
        for key, value in (('redistribution_sha256', '0' * 64), ('withdrawn_job_ids', []),
                           ('original_ack_sha256', '1' * 64), ('original_queue_and_ack_preserved', False),
                           ('rate12_h1_ownership_changed', True), ('new_numerical_execution', True),
                           ('completion_claim', True), ('remote_shard_host_acknowledgements_verified', True)):
            with self.subTest(key=key), self.temporary_dispatch() as root:
                path = (root / PLAN_PATH).with_name('thinkpad-withdrawal.json')
                withdrawal = json.loads(path.read_text())
                withdrawal[key] = value
                path.write_text(json.dumps(withdrawal))
                with self.assertRaises(ValueError):
                    validator.validate_active(root)

    def test_historical_ack_bytes_must_remain_unchanged(self):
        with self.temporary_dispatch() as root:
            path = root / 'acknowledgements/thinkpad-queued-001/host-ack.json'
            path.write_bytes(path.read_bytes() + b'\n')
            with self.assertRaises(ValueError):
                validator.validate_active(root)


if __name__ == '__main__':
    unittest.main()
