#!/usr/bin/env python3
"""Independent artifact cases exercise missing data, unfair pairing, and erasures."""

import csv
import hashlib
import json
from pathlib import Path
import tempfile
import unittest

from validate import RECEIVERS, digest, rows, validate, validate_joint_trace


def write_rows(path, values):
    with path.open("w", newline="", encoding="utf-8") as stream:
        writer = csv.DictWriter(stream, fieldnames=values[0].keys())
        writer.writeheader()
        writer.writerows(values)


def refresh_completion(root):
    schema = json.loads((root / "manifest.json").read_text())["schema_version"]
    complete = dict(schema_version=schema, status="complete", frame_rows=len(rows(root / "frames.csv")),
        aggregate_rows=len(rows(root / "aggregate.csv")),
        manifest_sha256=digest(root / "manifest.json"), frames_sha256=digest(root / "frames.csv"),
        aggregate_sha256=digest(root / "aggregate.csv"))
    (root / "completion.json").write_text(json.dumps(complete))


def fixture(root):
    (root / "traces").mkdir()
    (root / "config.toml").write_text('[campaign]\nnoise="awgn"\nframes=32\nsnr_db=[0,2,4,6,8,10,12]\n')
    manifest = dict(schema_version=1, scope="smoke", source=dict(files=[]), environment=dict(files=[]),
        configuration=dict(campaign=dict(modem_fs=10, payload_bits=8, frames=32, snr_db=list(range(0, 13, 2)))),
        geometry=dict(payload_bits=8, payload_bits_per_block=8, blocks_per_frame=1,
            transmit_samples=10, partial_fft_parts=4, active_carriers=9, bands=2, ldpc_n=16),
        resolved_receivers={name: dict(joint_steps=2, joint_ici_half_width=1) for name in RECEIVERS},
        configuration_sha256=digest(root / "config.toml"),
        matrix=dict(captures=[1], hydrophones=[1], snr_db=[12.0], frames=1,
                    receivers=list(RECEIVERS), frame_rows=4, aggregate_rows=4),
        schedules=[dict(capture=1, hydrophone=1, starts=[1], overlapping_windows=False, support=[dict(
            tap_snapshot_stop=2, tap_snapshot_limit=8, phase_sample_stop=20,
            phase_sample_limit=80, warp_monotonic=True, replay_support_start_seconds=0,
            replay_support_end_seconds=1)])], inputs=[])
    (root / "manifest.json").write_text(json.dumps(manifest))
    frame_rows, aggregate_rows = [], []
    for receiver, errors in zip(RECEIVERS, (0, 1, None, 0)):
        success = errors == 0
        trace_file = f"traces/{receiver}.json"
        trace = dict(receiver=receiver)
        if receiver in ("receiver3", "receiver4"):
            shapes = dict(W=[4], h=[9], z=[16]) if receiver == "receiver3" else dict(C=[4, 2, 3], z=[16])
            trace = [dict(mode=receiver, fallback_used=False, selection="objective_only",
                parameter_shapes=shapes, update_norms={key: 0.1 for key in shapes},
                initial_gradient_norm=2, final_gradient_norm=1, observation_scale=1,
                initial_objective=1, final_objective=0.5, objective_history=[1, 0.5],
                accepted_steps=1, steps_attempted=1, rejected_steps=0, steps_requested=2,
                iteration_history=[dict(iteration=1, accepted=True, step_size=0.1, objective=0.5)],
                initial_terms=dict(observation=1), final_terms=dict(observation=0.5),
                combiner_constraint="fixed_norm_sqrt_parts", combiner_constraint_satisfied=True,
                combiner_norm_history=[2, 2])]
        (root / trace_file).write_text(json.dumps(trace))
        row = dict(capture=1, hydrophone=1, snr_db=12, frame=1, receiver=receiver,
            snapshot=1, channel_start_s=0, channel_stop_s=1, payload_seed=5, noise_seed=6,
            payload_sha256="a" * 64, transmitted_sha256="b" * 64, replayed_sha256="c" * 64,
            noise_sha256="d" * 64, received_sha256="e" * 64, payload_bits=8, transmit_samples=10,
            transmit_seconds=1, reference_power=1, target_noise_power=10 ** -1.2,
            measured_noise_power=0.06, status="decoded" if errors is not None else "decode_error",
            bit_errors=errors if errors is not None else "", decoded_bits=8 if errors is not None else 0,
            frame_success="true" if success else "false", decode_seconds=0.2,
            cfo=0 if errors is not None else "", trace_file=trace_file,
            trace_sha256=digest(root / trace_file), error="" if errors is not None else "fixture erasure")
        frame_rows.append(row)
        aggregate_rows.append(dict(capture=1, hydrophone=1, snr_db=12, receiver=receiver,
            frames=1, decoded_frames=int(errors is not None), decode_errors=int(errors is None),
            total_bits=8, decoded_bits=8 if errors is not None else 0, bit_errors=errors or 0,
            decoded_ber=errors / 8 if errors is not None else "", ber_lower=(errors or 0) / 8,
            ber_upper=errors / 8 if errors is not None else 1, exact_frames=int(success),
            psr=int(success), delivered_bits=8 if success else 0, transmit_seconds=1,
            configured_rate_bps=8, payload_goodput_bps=8 if success else 0,
            decode_seconds_mean=0.2, decode_seconds_median=0.2, decode_seconds_max=0.2))
    write_rows(root / "frames.csv", frame_rows)
    write_rows(root / "aggregate.csv", aggregate_rows)
    refresh_completion(root)


def expand_full_fixture(root, frames, *, support_seconds=1.0, snrs=None):
    """Expand the artifact case across all paths/SNRs with distinct frame positions."""
    manifest = json.loads((root / "manifest.json").read_text())
    snrs = list(range(0, 13, 2)) if snrs is None else list(snrs)
    templates = rows(root / "frames.csv")
    aggregate_templates = rows(root / "aggregate.csv")
    manifest["scope"] = "full"
    manifest["configuration"]["campaign"]["frames"] = frames
    manifest["configuration"]["campaign"]["snr_db"] = snrs
    (root / "config.toml").write_text(f'[campaign]\nnoise="awgn"\nframes={frames}\nsnr_db={snrs}\n')
    manifest["configuration_sha256"] = digest(root / "config.toml")
    manifest["matrix"].update(captures=[1, 2, 3, 4], hydrophones=[1, 2, 3],
        snr_db=snrs, frames=frames, frame_rows=12*len(snrs)*frames*4,
        aggregate_rows=12*len(snrs)*4)
    support = manifest["schedules"][0]["support"][0]
    manifest["schedules"] = [dict(capture=capture, hydrophone=hydrophone,
        starts=list(range(1, frames+1)), overlapping_windows=frames > 1 and support_seconds > 1,
        support=[dict(support, replay_support_start_seconds=frame-1,
            replay_support_end_seconds=frame-1+support_seconds) for frame in range(1, frames+1)])
        for capture in range(1, 5) for hydrophone in range(1, 4)]
    frame_rows, aggregate_rows = [], []
    counts = ("frames", "decoded_frames", "decode_errors", "total_bits", "decoded_bits",
              "bit_errors", "exact_frames", "delivered_bits", "transmit_seconds")
    for capture in range(1, 5):
        for hydrophone in range(1, 4):
            for snr in snrs:
                for frame in range(1, frames+1):
                    for template in templates:
                        frame_rows.append(dict(template, capture=capture, hydrophone=hydrophone,
                            snr_db=snr, frame=frame, snapshot=frame,
                            channel_start_s=frame-1, channel_stop_s=frame-1+support_seconds,
                            target_noise_power=10 ** (-snr/10)))
                for template in aggregate_templates:
                    aggregate = dict(template, capture=capture, hydrophone=hydrophone, snr_db=snr)
                    aggregate.update({name: int(template[name])*frames for name in counts})
                    aggregate_rows.append(aggregate)
    (root / "manifest.json").write_text(json.dumps(manifest))
    write_rows(root / "frames.csv", frame_rows)
    write_rows(root / "aggregate.csv", aggregate_rows)
    refresh_completion(root)


def frame_fixture(root):
    """Promote a complete artifact into the independent schema4 frame geometry."""
    from frame_validation_test import outer_fixture
    manifest = json.loads((root / 'manifest.json').read_text())
    frame = outer_fixture()
    manifest.update(frame)
    manifest['configuration']['campaign'].update(frames=47, snr_db=list(range(0, 31, 5)))
    support = manifest['schedules'][0]['support'][0]
    support.update(pre_guard_samples=7, nominal_output_start_index=8, guarded_output_samples=19207)
    for parameters in manifest['resolved_receivers'].values():
        parameters.update(joint_steps=2, joint_ici_half_width=1)
    (root / 'manifest.json').write_text(json.dumps(manifest))
    data = rows(root / 'frames.csv')
    for row in data:
        receiver = row['receiver']
        row.update(payload_bits=19, transmit_samples=240,
            decoded_bits=19 if row['status'] == 'decoded' else 0,
            raw_guarded_replay_sha256='f'*64, raw_guarded_replay_samples=19207,
            discarded_replay_guard_samples=7, receiver_start_capture_sample=8, receiver_input_samples=240)
        path = root / row['trace_file']
        record = dict(ldpc_scope='frame', ofdm_symbols=2, codewords=1, decoder_syndrome=0,
            decoder_valid=True, fallback_used=False, decoder_calls=1,
            mode='pfft' if receiver == 'partial_fft' else receiver, bp_input='channel_metrics',
            frame_crc_bits=16, crc_valid=row['frame_success'] == 'true', bp_iterations=8,
            decoder_iterations=3)
        if receiver in ('receiver3', 'receiver4'):
            record.update(json.loads(path.read_text())[0])
            shapes = dict(W=[1, 2], h=[63, 2], z=[160]) if receiver == 'receiver3' else dict(C=[1, 1, 3, 2], z=[160])
            record.update(parameter_shapes=shapes, update_norms={key: .1 for key in shapes},
                parity_checks=120, cross_symbol_checks=frame['ldpc_codes'][receiver]['cross_symbol_checks'],
                physical_loss_normalization='mean_over_symbols', parity_evaluations_per_objective=1,
                bp_input='negative_optimized_logits', combiner_constraint='per_symbol_fixed_norm_sqrt_parts',
                combiner_norm_history=[[1, 1], [1, 1]])
        path.write_text(json.dumps([record]))
        row['trace_sha256'] = digest(path)
    write_rows(root / 'frames.csv', data)
    aggregates = rows(root / 'aggregate.csv')
    for row in aggregates:
        decoded = int(row['decoded_frames']) == 1
        errors, exact = int(row['bit_errors']), int(row['exact_frames'])
        row.update(total_bits=19, decoded_bits=19 if decoded else 0,
            decoded_ber=errors/19 if decoded else '', ber_lower=errors/19,
            ber_upper=errors/19 if decoded else 1, delivered_bits=19*exact,
            configured_rate_bps=19, payload_goodput_bps=19*exact)
    write_rows(root / 'aggregate.csv', aggregates)
    refresh_completion(root)


class OuterFrameCampaign(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        fixture(self.root)
        frame_fixture(self.root)

    def tearDown(self):
        self.temp.cleanup()

    def test_complete_schema4_artifact(self):
        self.assertEqual(validate(self.root), dict(scope='smoke', frame_rows=4,
            aggregate_rows=4, decode_errors=1))

    def test_full_reference_matrix_keeps_requested_grid(self):
        expand_full_fixture(self.root, 47, snrs=range(0, 31, 5))
        self.assertEqual(validate(self.root), dict(scope='full', frame_rows=15792,
            aggregate_rows=336, decode_errors=3948))

    def test_frame_schema_does_not_hardcode_campaign_count_or_snr_grid(self):
        expand_full_fixture(self.root, 3, snrs=[-5, 0, 7])
        self.assertEqual(validate(self.root), dict(scope='full', frame_rows=432,
            aggregate_rows=144, decode_errors=108))

    def test_rehashed_crc_metadata_is_checked_through_artifact_entrypoint(self):
        path = self.root / 'traces/standard.json'
        trace = json.loads(path.read_text())
        trace[0]['frame_crc_bits'] = 0
        path.write_text(json.dumps(trace))
        data = rows(self.root / 'frames.csv')
        data[0]['trace_sha256'] = digest(path)
        write_rows(self.root / 'frames.csv', data)
        refresh_completion(self.root)
        with self.assertRaisesRegex(ValueError, 'CRC'):
            validate(self.root)

    def test_crc_pass_does_not_establish_payload_success(self):
        path = self.root / 'traces/partial_fft.json'
        trace = json.loads(path.read_text())
        trace[0]['crc_valid'] = True
        path.write_text(json.dumps(trace))
        data = rows(self.root / 'frames.csv')
        data[1]['trace_sha256'] = digest(path)
        write_rows(self.root / 'frames.csv', data)
        refresh_completion(self.root)
        self.assertEqual(validate(self.root)['decode_errors'], 1)
        data[1]['frame_success'] = 'true'
        write_rows(self.root / 'frames.csv', data)
        refresh_completion(self.root)
        with self.assertRaisesRegex(ValueError, 'payload-exact'):
            validate(self.root)


class CampaignContract(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        fixture(self.root)

    def tearDown(self):
        self.temp.cleanup()

    def test_complete_smoke_with_explicit_erasure(self):
        self.assertEqual(validate(self.root)["decode_errors"], 1)

    def test_missing_condition(self):
        write_rows(self.root / "frames.csv", rows(self.root / "frames.csv")[:-1])
        refresh_completion(self.root)
        with self.assertRaisesRegex(ValueError, "coverage"):
            validate(self.root)

    def test_duplicate_condition(self):
        data = rows(self.root / "frames.csv")
        data[-1] = dict(data[0])
        write_rows(self.root / "frames.csv", data)
        refresh_completion(self.root)
        with self.assertRaisesRegex(ValueError, "duplicate"):
            validate(self.root)

    def test_different_receiver_noise(self):
        data = rows(self.root / "frames.csv")
        data[-1]["received_sha256"] = "f" * 64
        write_rows(self.root / "frames.csv", data)
        refresh_completion(self.root)
        with self.assertRaisesRegex(ValueError, "identical payload/channel/noise"):
            validate(self.root)

    def test_wrong_success_rate(self):
        data = rows(self.root / "aggregate.csv")
        data[0]["psr"] = "0.5"
        write_rows(self.root / "aggregate.csv", data)
        refresh_completion(self.root)
        with self.assertRaisesRegex(ValueError, "derived psr"):
            validate(self.root)

    def test_erasure_cannot_claim_zero_ber(self):
        data = rows(self.root / "aggregate.csv")
        data[2]["decoded_ber"] = "0"
        write_rows(self.root / "aggregate.csv", data)
        refresh_completion(self.root)
        with self.assertRaisesRegex(ValueError, "BER must be absent"):
            validate(self.root)

    def test_source_trace_tampering(self):
        (self.root / "traces/receiver3.json").write_text("{}")
        with self.assertRaisesRegex(ValueError, "trace hash"):
            validate(self.root)

    def test_rehashed_trace_cannot_claim_baseline_fallback(self):
        path = self.root / "traces/receiver4.json"
        trace = json.loads(path.read_text())
        trace[0]["fallback_used"] = True
        path.write_text(json.dumps(trace))
        data = rows(self.root / "frames.csv")
        data[3]["trace_sha256"] = digest(path)
        write_rows(self.root / "frames.csv", data)
        refresh_completion(self.root)
        with self.assertRaisesRegex(ValueError, "receiver/selection"):
            validate(self.root)

    def test_rehashed_trace_must_optimize_the_declared_variables(self):
        path = self.root / "traces/receiver4.json"
        trace = json.loads(path.read_text())
        trace[0]["update_norms"] = dict(W=0.1, z=0.1)
        path.write_text(json.dumps(trace))
        data = rows(self.root / "frames.csv")
        data[3]["trace_sha256"] = digest(path)
        write_rows(self.root / "frames.csv", data)
        refresh_completion(self.root)
        with self.assertRaisesRegex(ValueError, "optimized variables"):
            validate(self.root)

    def test_receiver3_norm_constraint_is_checked_numerically(self):
        trace = json.loads((self.root / "traces/receiver3.json").read_text())
        manifest = json.loads((self.root / "manifest.json").read_text())
        validate_joint_trace(trace, "receiver3", manifest)
        trace[0]["combiner_norm_history"][1] = 1
        with self.assertRaisesRegex(ValueError, "combiner norm"):
            validate_joint_trace(trace, "receiver3", manifest)

    def test_joint_objective_cannot_increase(self):
        trace = json.loads((self.root / "traces/receiver4.json").read_text())
        manifest = json.loads((self.root / "manifest.json").read_text())
        trace[0].update(initial_objective=0.5, final_objective=1, objective_history=[0.5, 1])
        with self.assertRaisesRegex(ValueError, "objective increased"):
            validate_joint_trace(trace, "receiver4", manifest)

    def test_smoke_cannot_be_called_full(self):
        path = self.root / "manifest.json"
        manifest = json.loads(path.read_text())
        manifest["scope"] = "full"
        path.write_text(json.dumps(manifest))
        refresh_completion(self.root)
        with self.assertRaisesRegex(ValueError, "twelve Red"):
            validate(self.root)


class ConfiguredFrameCount(unittest.TestCase):
    setUp = CampaignContract.setUp
    tearDown = CampaignContract.tearDown

    def update_manifest(self, update):
        path = self.root / "manifest.json"
        manifest = json.loads(path.read_text())
        update(manifest)
        path.write_text(json.dumps(manifest))
        refresh_completion(self.root)

    def test_full_47_frames(self):
        # Nominal one-second transmissions touch; their channel tails overlap.
        expand_full_fixture(self.root, 47, support_seconds=1.25)
        self.assertEqual(validate(self.root), dict(scope="full", frame_rows=15792,
            aggregate_rows=336, decode_errors=3948))

    def test_explicit_smoke_requires_selected_30_db_point(self):
        self.update_manifest(lambda m: m["configuration"]["campaign"].update(
            snr_db=list(range(0,31,5)), smoke_snr_db=30))
        with self.assertRaisesRegex(ValueError, "smoke matrix"):
            validate(self.root)

    def test_invalid_smoke_point(self):
        for value in (30, True, 2.5, float("inf"), "12"):
            with self.subTest(value=value):
                self.update_manifest(lambda m: m["configuration"]["campaign"].update(smoke_snr_db=value))
                with self.assertRaisesRegex(ValueError, "campaign.smoke_snr_db"):
                    validate(self.root)

    def test_historical_full_32_frames(self):
        expand_full_fixture(self.root, 32)
        self.assertEqual(validate(self.root), dict(scope="full", frame_rows=10752,
            aggregate_rows=336, decode_errors=2688))

    def test_full_matrix_must_match_configured_frames(self):
        expand_full_fixture(self.root, 47)
        self.update_manifest(lambda m: m["matrix"].update(frames=32))
        with self.assertRaisesRegex(ValueError, "configured frame count"):
            validate(self.root)

    def test_full_requires_all_configured_snrs(self):
        expand_full_fixture(self.root, 47)
        self.update_manifest(lambda m: m["matrix"].update(snr_db=[0, 2, 4, 6, 8, 10]))
        with self.assertRaisesRegex(ValueError, "configured SNR"):
            validate(self.root)

    def test_full_requested_0_5_30_grid(self):
        expand_full_fixture(self.root, 47, snrs=range(0, 31, 5))
        self.assertEqual(validate(self.root), dict(scope="full", frame_rows=15792,
            aggregate_rows=336, decode_errors=3948))

    def test_legacy_grid_cannot_replace_requested_grid(self):
        expand_full_fixture(self.root, 47, snrs=range(0, 31, 5))
        self.update_manifest(lambda m: m["matrix"].update(snr_db=list(range(0, 13, 2))))
        with self.assertRaisesRegex(ValueError, "configured SNR"):
            validate(self.root)

    def test_configured_snr_values_are_validated_even_for_smoke(self):
        for value in ([], [0, 5, 5], [10, 5], [0, 2.5], [0, float("inf")],
                      [0, float("nan")], [False, True], ["0", "5"], 5, None):
            with self.subTest(value=value):
                self.update_manifest(lambda m: m["configuration"]["campaign"].update(snr_db=value))
                with self.assertRaisesRegex(ValueError, "campaign.snr_db"):
                    validate(self.root)

    def test_full_requires_all_twelve_paths(self):
        expand_full_fixture(self.root, 47)
        self.update_manifest(lambda m: m["matrix"].update(hydrophones=[1, 2]))
        with self.assertRaisesRegex(ValueError, "twelve Red"):
            validate(self.root)

    def test_full_requires_four_receivers(self):
        expand_full_fixture(self.root, 47)
        self.update_manifest(lambda m: m["matrix"].update(receivers=list(RECEIVERS[:-1])))
        with self.assertRaisesRegex(ValueError, "receiver matrix"):
            validate(self.root)

    def test_full_last_frame_cannot_be_missing(self):
        expand_full_fixture(self.root, 47)
        data = [row for row in rows(self.root / "frames.csv") if row["frame"] != "47"]
        write_rows(self.root / "frames.csv", data)
        refresh_completion(self.root)
        with self.assertRaisesRegex(ValueError, "coverage"):
            validate(self.root)

    def test_smoke_overrides_47_configured_frames(self):
        self.update_manifest(lambda m: m["configuration"]["campaign"].update(frames=47))
        self.assertEqual(validate(self.root)["frame_rows"], 4)

    def test_smoke_still_requires_one_frame(self):
        self.update_manifest(lambda m: m["configuration"]["campaign"].update(frames=47))
        self.update_manifest(lambda m: m["matrix"].update(frames=47))
        with self.assertRaisesRegex(ValueError, "smoke matrix"):
            validate(self.root)

    def test_invalid_configured_frames(self):
        for value in (True, False, 0, -1, 47.0, 47.5, "47", None):
            with self.subTest(value=value):
                self.update_manifest(lambda m: m["configuration"]["campaign"].update(frames=value))
                with self.assertRaisesRegex(ValueError, "campaign.frames must be a positive integer"):
                    validate(self.root)

    def test_missing_configured_frames(self):
        self.update_manifest(lambda m: m["configuration"]["campaign"].pop("frames"))
        with self.assertRaisesRegex(ValueError, "campaign.frames must be a positive integer"):
            validate(self.root)

    def test_matrix_frames_cannot_be_boolean_or_float(self):
        for value in (True, 1.0):
            with self.subTest(value=value):
                self.update_manifest(lambda m: m["matrix"].update(frames=value))
                with self.assertRaisesRegex(ValueError, "matrix.frames must be a positive integer"):
                    validate(self.root)

    def test_rehashed_overlap_flag_cannot_hide_channel_tails(self):
        expand_full_fixture(self.root, 47, support_seconds=1.25)
        self.update_manifest(lambda m: m["schedules"][0].update(overlapping_windows=False))
        with self.assertRaisesRegex(ValueError, "replay overlap"):
            validate(self.root)

    def test_touching_support_windows_are_not_overlapping(self):
        expand_full_fixture(self.root, 47)
        self.update_manifest(lambda m: m["schedules"][0].update(overlapping_windows=True))
        with self.assertRaisesRegex(ValueError, "replay overlap"):
            validate(self.root)

    def test_smoke_overlap_flag_must_be_false_boolean(self):
        for value in (True, 0, None):
            with self.subTest(value=value):
                self.update_manifest(lambda m: m["schedules"][0].update(overlapping_windows=value))
                with self.assertRaisesRegex(ValueError, "replay overlap"):
                    validate(self.root)


if __name__ == "__main__":
    unittest.main()
