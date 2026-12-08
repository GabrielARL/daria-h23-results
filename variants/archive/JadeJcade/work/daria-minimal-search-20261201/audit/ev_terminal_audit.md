# EV anchor terminal artifact audit

Date: 2026-12-01

Attempt: `R3-LS-BETA-EV-PARITY-ADMM-RED-H1-001`

Execution root:
`/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-ls-beta-ev-parity-admm-red-h1-001/execution-002/anchor`

Scope: independent read-only inspection of the completed execution. No
receiver was rerun and no receiver, harness, result, or campaign file was
changed.

## Audit conclusion

The execution is an intact, deterministic **terminal numerical rejection**.
Both repeats make the same 29 complete ADMM updates and the same failed 30th
bit-block attempt. The 30th bit block decreases its frozen-dual objective but
does not meet the registered projected-KKT tolerance after all 50 sweeps:

```text
maximum projected residual = 2.1219907678227123e-6
registered tolerance       = 1.0e-8
```

The candidate therefore correctly stops before the 30th channel and
consensus blocks, is not screen-eligible, and does not authorize a campaign.
The durable returned hard word after that failed partial attempt has 30
payload errors and syndrome 599 in both repeats. That word is a useful failure
diagnostic, but it is not the output of a complete 30th ADMM update and must
not be compared as though the receiver completed its registered 50 updates.

## Integrity and identity checks

Every declared artifact hash matched the file currently on disk:

| Hash map | Declared entries | Mismatches |
|---|---:|---:|
| Top-level completion | 18 | 0 |
| Case receipt | 16 | 0 |
| Repeat 1 completion | 6 | 0 |
| Repeat 2 completion | 6 | 0 |

The four frozen source identities in `manifest.toml` also match:

| Source | Verified SHA-256 |
|---|---|
| Candidate | `6ffaa56c30f98bbb6f4ca45473933f7cc259175c12aa0a92d3daf076b02f54b2` |
| Adapter | `e60dc5cb76377f3c5b42b07608f2855a9a0fe8727ea2a04804c90467555ae28c` |
| Cases | `8fa17194c5423e827858d726ebd7ad79f93003fb1c74dd4c612ca24955221469` |
| Runner | `6e8d2852567c4a899bfdf24cd3dd1ba2212f30a3366c91f4f1088b8671625f57` |

The retained old-DARIA `frames.csv` exists and its current SHA-256 matches the
recorded `6799d4f8fe124d922640c908fccf5bebda2e1626feb8a6948bacce4549068850`.
The input record authenticates the same payload, transmitted, replayed,
noise, received, and corrected-sample hashes as the retained one-error DARIA
row. The candidate source identity is also reported unchanged after the run.

The manifest, input, receipt, and trace agree on the candidate configuration:

```text
lambda                    = 4.0
beta                      = 0.8
expected_variance_weight = 1.0
rho                       = 3.0
outer_updates             = 50
bit_max_sweeps            = 50
bit_kkt_tolerance         = 1.0e-8
channel_kkt_tolerance     = 1.0e-10
```

The top-level status is consistently `complete_rejected`, with
`screen_eligible=false`, `campaign_launch_eligible=false`, and
`campaign_launch_authorized=false`. The timed command's exit status 2 is the
registered rejected-profile exit, not evidence of a missing completion: both
case and top-level atomic completion records are durable. The Julia world-age
message in `anchor.log` is a warning; execution proceeded through both
repeats and durable completion.

## Exact repeat determinism

After deserialization, the two repeats agree exactly on:

- all 30 scientific attempt records, including the failed 30th record;
- the payload and 10,200-bit hard word;
- the full posterior vector;
- the complete `3 x 1024 x 5` terminal channel array;
- initialization identity, selected acquisition candidate, status, syndrome,
  fixed-bit validity, CRC, numerical validity, and failure reason;
- the five problem variances and five per-symbol channel movements.

At the top trace level, the only unequal fields are the expected runtime
diagnostics `solve_seconds`, `allocated_bytes`, `gc_seconds`, and
`compile_seconds`. Thus `deterministic_output=true` is correct under the
harness's documented logical/scientific equality test.

Two serialization qualifications should remain explicit:

1. The repeat trace files have different SHA-256 values because their timing
   and allocation fields differ, even though `trace.updates` is exactly equal.
2. The serialized payload and hard-word files also have different artifact
   hashes, but each pair deserializes to exactly equal `BitVector` values and
   has the same logical bit hash. The posterior and terminal-channel artifact
   files are byte-identical. Therefore the result demonstrates exact logical
   output determinism, not byte-for-byte identity of every serialized file.

Logical hashes shared by both repeats are:

```text
payload     b74176f38b624a59ee6af54dd46d578b55619fe6c1697fe7262e087a07d99536
hard word   d274ba7de010ccf70ec9c9c63990176a575a419b2ed5af9169e8b6415491a146
posterior   81e558571d6e36e0310de1f7c10293e5bacdbf87b0413c68413dc3367ddd654a
channel     65d1bb51eb0c15feaf6a3a1ee772388b17125c63dffb216c3dedf72b7bf071ad
```

The last two are artifact hashes because those files are byte-identical; the
first two are logical bit hashes, not artifact hashes.

## Correct interpretation of the failed trace

The solver trace contains 30 attempt records but only 29 complete updates:

```text
iterations_requested       = 50
iterations_run             = 29
update_attempts            = 30
numerical_failure_update   = 30
numerical_reason           = bit_projected_kkt_not_met
final_consensus_update     = 29
acceptance_checks          = 0
```

Attempt 30 is explicitly marked:

```text
completed       = false
stopped_after   = bit_block
channel_ran     = false
consensus_ran   = false
bit_sweeps      = 50
bit_objective_change = -43.611919418259276
```

The last complete update is update 29. Its trace records syndrome 642,
integrality RMS `0.08272082483159164`, and maximum distance from binary
`0.4975694395315392`. The top-level `final_primal_rms`, `final_dual_rms`, and
integrality diagnostics are deliberately copied from this last completed
consensus record.

In contrast, `result.word`, the serialized posterior, and the reported 30
payload errors / syndrome 599 are derived from the in-memory `b` after the
failed attempt-30 bit block. The channel and parity consensus state were last
updated at update 29. Consequently:

- the attempt is unambiguously rejected by its numerical gate;
- 30 errors / syndrome 599 may be reported as the durable returned partial
  state;
- it must not be called a certified completed-update endpoint;
- it does not establish that EV is scientifically worse or better than the
  beta-only 50-update endpoint.

## Exact channel-movement diagnostic

Both repeats store the same per-symbol squared movements:

```text
[32.00181490074587,
 31.48107021987483,
 36.949165063260295,
 45.23912928953381,
 42.0443010539083]
```

Together with

```text
v_s = [0.7409976516741481,
       0.6506123646454970,
       0.6145986063610313,
       0.5121893763565335,
       0.4472042768842989],
```

this gives:

```text
sum_s ||C_s-C0_s||_F^2                   = 187.71548052732308
current unscaled anchor, 4 * movement     = 750.8619221092923
scaled-anchor counterfactual,
  4 * sum_s movement_s/v_s               = 1336.137450494747
```

The trace's printed anchor term differs only at floating-point summation
roundoff (`750.8619221092963`). These movements describe the retained channel
after update 29, since attempt 30 never ran its channel block. They give the
exact anchor counterfactual that was unavailable from the beta-only trace.

## Resource and claim boundary

The warmed repeat used `0.9113032 s` of solver time. Its outer measured
allocation was `24,502,384` bytes, and the solver-internal trace recorded
`11,540,920` bytes; both are far below the registered 6 GiB ceiling. Resource
gates passed, but resource success cannot override the numerical failure.

This audit closes only the registered EV operator at its exact 50-sweep,
`1e-8` bit-block certificate. It does not justify increasing the sweep budget,
loosening the tolerance, or treating the partial state as a completed
receiver result. Any successor must use a new ID and one preregistered causal
change.
