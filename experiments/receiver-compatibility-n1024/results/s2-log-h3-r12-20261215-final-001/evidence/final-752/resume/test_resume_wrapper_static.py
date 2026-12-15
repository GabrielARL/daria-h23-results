#!/usr/bin/env python3.11
"""Read-only static checks; no numerical receiver execution."""
import hashlib
from pathlib import Path
import unittest

HERE = Path(__file__).resolve().parent
SOURCE = (HERE / "resume_final752.jl").read_text()
ORIGINAL = Path("/home/gabiel/Documents/GitHub/JadeJcade-runs/daria-s2log-r12-h3-final752-20261215-001/run_final752.jl")

class ResumeWrapperTests(unittest.TestCase):
    def test_original_wrapper_immutable(self):
        self.assertEqual(hashlib.sha256(ORIGINAL.read_bytes()).hexdigest(),
                         "1761472967dda1e058fb7fab2a483218090b100260c92426aa6ffd5bc0491e36")

    def test_resume_exact_scope(self):
        for statement in ("const INITIAL = 438", "const REMAINING = 314", "const TOTAL = 752"):
            self.assertIn(statement, SOURCE)
        self.assertIn('options["max-new-cases"]==string(REMAINING)', SOURCE)

    def test_original_main_not_called(self):
        self.assertIn("include(original)", SOURCE)
        self.assertIn("const G = Main.H3Final752", SOURCE)
        self.assertNotIn("G.main(", SOURCE)
        self.assertIn("Base.invokelatest(C.campaign,options,runtime)", SOURCE)

    def test_authorization_and_baseline_pinned(self):
        for fragment in ('DARIA_H3_RESUME_AUTHORIZATION_SHA256', 'sha(regular(path))==digest',
                         'record["baseline_sha256"]', '"resume_wrapper_sha256"=>SELF_SHA',
                         'sha(regular(joinpath(G.OUTPUT,"run.toml")))==RUN_SHA'):
            self.assertIn(fragment, SOURCE)

    def test_preserved_states_checked_after_campaign(self):
        campaign = SOURCE.index("Base.invokelatest(C.campaign,options,runtime)")
        self.assertIn("verify_preserved(baseline)", SOURCE[campaign:])

    def test_requires_existing_smoke(self):
        required = SOURCE.index('for name in ("preflight.toml","original-log.jls","tuned-log.jls")')
        smoke = SOURCE.index("Base.invokelatest(G.smoke,runtime)")
        self.assertLess(required, smoke)

    def test_no_stop_deletion_or_source_snapshot_mutation(self):
        self.assertNotIn("rm(", SOURCE)
        self.assertNotIn("mv(", SOURCE)
        self.assertNotIn("C.source_paths", SOURCE)
        self.assertNotIn("C.snapshot", SOURCE)

    def test_reuses_full_original_guards(self):
        for fragment in ("G.lock_guard()", "G.source_guard()", "G.disk_guard(execution=true)",
                         "G.register()", "C.check_sources(", "G.effective_configuration_proof"):
            self.assertIn(fragment, SOURCE)

    def test_repair_and_failed001_proof_are_bound_in_new_wrapper(self):
        for fragment in ('metadata_repair_proof_sha256', 'failed_attempt_root', 'FAILED_BASELINE_SHA',
                         'ARCHIVED_STOP_SHA', 'H3-R12-FINAL752-RESUME-20261215-002'):
            self.assertIn(fragment, SOURCE)
        self.assertNotIn('joinpath(FAILED_ROOT,"control","failure.toml")', SOURCE)

    def test_failure_evidence_only_new_control(self):
        self.assertIn('path = joinpath(CONTROL,"failure.toml")', SOURCE)
        self.assertNotIn('path = joinpath(G.CONTROL,"failure.toml")', SOURCE)

if __name__ == "__main__":
    unittest.main()

