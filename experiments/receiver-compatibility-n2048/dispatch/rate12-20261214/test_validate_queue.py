"""Registration tests; these do not execute either receiver."""

from copy import deepcopy
import importlib.util
from pathlib import Path
import unittest


SPEC = importlib.util.spec_from_file_location(
    "n2048_queue_validator", Path(__file__).with_name("validate_queue.py"))
VALIDATOR = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(VALIDATOR)


def valid_queue():
    queue = {
        "schema_version": 1,
        "campaign_id": "DARIA-IRIS-R12-N2048-20261214-001",
        "N": 2048, "rate": "1/2", "planned_cases_per_job": 9024,
        "planned_total_cases": 54144,
        "dispatch_transport": "published_git_handoff",
        "automatic_consumer_installed": False,
        "automatic_launch_authorized": False,
        "predecessor_policy": "finish_runnable_n1024_work_first",
        "blocked_prior_cases_do_not_count_as_complete": True,
        "min_free_disk_bytes": 10737418240,
        "worker_count_per_machine": 1, "threads": 1, "preflight_new_cases": 2,
        "base_commit": "a" * 40, "configs": [], "runtime_configs": [], "jobs": [],
    }
    for pilot, payload_bits in VALIDATOR.PAYLOAD_BITS.items():
        queue["configs"].append({
            "pilot": pilot, "config_id": f"n2048-r05-{pilot}",
            "git_path": f"paper_grid/plan/configs/n2048-r05-{pilot}.toml",
            "sha256": "b" * 64,
            "geometry": {"nc": 2048, "ldpc_k": 6120, "ldpc_n": 12240,
                         "frame_ofdm_symbols": 3, "payload_bits": payload_bits},
        })
        config_suffix = f"{VALIDATOR.RUNTIME_CONFIG_ROOT}/n2048-r05-{pilot}.toml"
        queue["runtime_configs"].append({
            "pilot": pilot,
            "manifest_git_path": VALIDATOR.RUNTIME_MANIFEST,
            "cache_path": f"cache/{config_suffix}",
            "source_git_path": f"{VALIDATOR.FROZEN_RUNTIME_ROOT}/{config_suffix}",
            "sha256": VALIDATOR.RUNTIME_CONFIG_SHA256[pilot],
        })
    for hydrophone, owner in VALIDATOR.OWNERS.items():
        daria_id = f"DARIA-R12-N2048-H{hydrophone}-001"
        for receiver in VALIDATOR.RECEIVERS:
            queue["jobs"].append({
                "job_id": daria_id if receiver == "DARIA s2-log"
                else f"IRIS-R12-N2048-H{hydrophone}-001",
                "receiver": receiver, "owner": owner,
                "host_alias": "Acer" if hydrophone == 3 else owner,
                "hydrophone": hydrophone, "case_start": 1,
                "case_end": 9024, "cases": 9024,
                "state": VALIDATOR.STATE, "source_commit": None,
                "source_ready": False, "independent_reference_ready": False,
                "execution_confirmed": False, "host_ack_required": True,
                "run_after_job_ids": [] if receiver == "DARIA s2-log" else [daria_id],
                "gate_reasons": ["N=2048 runner and independent references pending"],
            })
    return queue


class QueueTests(unittest.TestCase):
    def setUp(self):
        self.queue = valid_queue()

    def reject(self, mutation):
        changed = deepcopy(self.queue)
        mutation(changed)
        with self.assertRaises(ValueError):
            VALIDATOR.validate_queue(changed)

    def test_valid_six_job_handoff_has_no_execution_claim(self):
        result = VALIDATOR.validate_queue(self.queue)
        self.assertEqual(result["jobs"], 6)
        self.assertEqual(result["planned_cases"], 54144)
        self.assertFalse(result["execution_confirmed"])
        self.assertFalse(result["automatic_launch_authorized"])

    def test_validation_does_not_mutate_queue(self):
        before = deepcopy(self.queue)
        VALIDATOR.validate_queue(self.queue)
        self.assertEqual(self.queue, before)

    def test_fixed_registration_fields_cannot_drift(self):
        replacements = {
            "schema_version": 2, "campaign_id": "another-campaign", "N": 1024,
            "rate": "1/4", "planned_cases_per_job": 8272,
            "planned_total_cases": 49632, "dispatch_transport": "automatic",
            "automatic_consumer_installed": True, "automatic_launch_authorized": True,
            "predecessor_policy": "interrupt_n1024",
            "blocked_prior_cases_do_not_count_as_complete": False,
            "min_free_disk_bytes": 0, "worker_count_per_machine": 2,
            "threads": 2, "preflight_new_cases": 0,
        }
        for key, value in replacements.items():
            with self.subTest(key=key):
                self.reject(lambda q: q.__setitem__(key, value))

    def test_missing_required_top_level_fields(self):
        for key in self.queue:
            with self.subTest(key=key):
                self.reject(lambda q: q.pop(key))

    def test_boolean_and_numeric_types_are_not_interchangeable(self):
        self.reject(lambda q: q.__setitem__("schema_version", True))
        self.reject(lambda q: q.__setitem__("automatic_consumer_installed", 0))
        self.reject(lambda q: q["jobs"][0].__setitem__("hydrophone", True))
        self.reject(lambda q: q["jobs"][0].__setitem__("source_ready", 0))

    def test_full_base_commit_required(self):
        for value in (None, "a" * 7, "g" * 40, "A" * 40):
            with self.subTest(value=value):
                self.reject(lambda q: q.__setitem__("base_commit", value))

    def test_exactly_three_distinct_pilots(self):
        self.reject(lambda q: q["configs"].pop())
        self.reject(lambda q: q["configs"].append(deepcopy(q["configs"][0])))
        self.reject(lambda q: q["configs"].__setitem__(1, deepcopy(q["configs"][0])))

    def test_config_pins_and_geometry(self):
        for key, value in (("config_id", "n1024-r05-p025"),
                           ("git_path", "paper_grid/plan/configs/n1024-r05-p025.toml"),
                           ("sha256", "x" * 64), ("pilot", "p20")):
            with self.subTest(key=key):
                self.reject(lambda q: q["configs"][0].__setitem__(key, value))
        for key in self.queue["configs"][0]["geometry"]:
            with self.subTest(geometry=key):
                self.reject(lambda q: q["configs"][0]["geometry"].__setitem__(key, 1))

    def test_payload_count_is_pilot_specific(self):
        self.reject(lambda q: q["configs"][1]["geometry"].__setitem__("payload_bits", 5804))

    def test_runtime_pins_are_required_separately_from_paper_grid(self):
        self.reject(lambda q: q["runtime_configs"].pop())
        self.reject(lambda q: q.__setitem__("runtime_configs", deepcopy(q["configs"])))
        self.reject(lambda q: q["runtime_configs"].__setitem__(1, deepcopy(q["runtime_configs"][0])))

    def test_executable_runtime_config_identity_is_exact(self):
        replacements = {
            "manifest_git_path": "some/other/manifest.json",
            "cache_path": "paper_grid/plan/configs/n2048-r05-p025.toml",
            "source_git_path": "paper_grid/plan/configs/n2048-r05-p025.toml",
            "sha256": "b" * 64,
        }
        for key, value in replacements.items():
            with self.subTest(key=key):
                self.reject(lambda q: q["runtime_configs"][0].__setitem__(key, value))

    def test_runtime_pin_cannot_belong_to_another_pilot_or_n1024(self):
        self.reject(lambda q: q["runtime_configs"][0].__setitem__(
            "sha256", VALIDATOR.RUNTIME_CONFIG_SHA256["p05"]))
        self.reject(lambda q: q["runtime_configs"][0].__setitem__(
            "cache_path", "cache/sonique/research/jade/experiments/two_lfm/configs/n1024-r05-p025.toml"))

    def test_exactly_six_unique_receiver_hydrophone_jobs(self):
        self.reject(lambda q: q["jobs"].pop())
        self.reject(lambda q: q["jobs"].append(deepcopy(q["jobs"][0])))
        self.reject(lambda q: q["jobs"][1].__setitem__("job_id", q["jobs"][0]["job_id"]))
        self.reject(lambda q: q["jobs"][1].__setitem__("receiver", "DARIA s2-log"))

    def test_host_ownership_and_acer_hostname(self):
        self.reject(lambda q: q["jobs"][0].__setitem__("owner", "DESKTOP-BIIAJA2"))
        self.reject(lambda q: q["jobs"][4].__setitem__("owner", "Acer"))
        self.reject(lambda q: q["jobs"][4].__setitem__("host_alias", "ThinkPad"))

    def test_no_truncated_population_or_ready_running_claims(self):
        replacements = {
            "case_start": 6001, "case_end": 8272, "cases": 2272,
            "state": "running", "source_commit": "c" * 40,
            "source_ready": True, "independent_reference_ready": True,
            "execution_confirmed": True, "host_ack_required": False,
        }
        for key, value in replacements.items():
            with self.subTest(key=key):
                self.reject(lambda q: q["jobs"][0].__setitem__(key, value))

    def test_source_commit_field_is_explicit_even_when_null(self):
        self.reject(lambda q: q["jobs"][0].pop("source_commit"))

    def test_no_hidden_top_level_readiness_claim(self):
        for key in ("runner_ready", "source_ready", "independent_reference_ready",
                    "execution_confirmed"):
            with self.subTest(key=key):
                self.reject(lambda q: q.__setitem__(key, True))

    def test_explicit_nonempty_gate_reasons(self):
        for value in (None, [], "not ready", [""], ["  "], [False]):
            with self.subTest(value=value):
                self.reject(lambda q: q["jobs"][0].__setitem__("gate_reasons", value))

    def test_dependencies_are_exact_and_local_to_host(self):
        self.reject(lambda q: q["jobs"][0].__setitem__("run_after_job_ids", [q["jobs"][1]["job_id"]]))
        self.reject(lambda q: q["jobs"][1].__setitem__("run_after_job_ids", []))
        self.reject(lambda q: q["jobs"][1].__setitem__("run_after_job_ids", [q["jobs"][2]["job_id"]]))
        self.reject(lambda q: q["jobs"][1].__setitem__("run_after_job_ids", ["nonexistent"]))

    def test_arbitrary_job_and_config_order_is_allowed(self):
        self.queue["jobs"].reverse()
        self.queue["configs"].reverse()
        self.queue["runtime_configs"].reverse()
        VALIDATOR.validate_queue(self.queue)

    def test_malformed_collection_members_raise_value_error(self):
        for mutation in (
            lambda q: q["jobs"].__setitem__(0, None),
            lambda q: q["configs"].__setitem__(0, None),
            lambda q: q["jobs"][0].__setitem__("job_id", []),
            lambda q: q["jobs"][0].__setitem__("receiver", []),
            lambda q: q["configs"][0].__setitem__("pilot", []),
            lambda q: q["runtime_configs"].__setitem__(0, None),
            lambda q: q["runtime_configs"][0].__setitem__("pilot", []),
        ):
            self.reject(mutation)


if __name__ == "__main__":
    unittest.main()
