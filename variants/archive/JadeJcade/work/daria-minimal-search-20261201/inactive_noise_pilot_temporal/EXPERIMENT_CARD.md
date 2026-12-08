# R3-PILOT-TEMPORAL-ROBUST-FREQUENCY-INACTIVE-NOISE-MAJOR-RED-H1-001

Registered 2026-12-01 before implementation, by the Claude session that
continued the search at Gabriel's request after the Codex session stopped at
its usage limit. Authority: Gabriel's instructions of 2026-12-01 ("find a form
of DARIA that can perform as well as the old DARIA and yet does not deviate too
much from the current implementation"; "if it works, then run the whole
campaign, if not keep finding something that works"), as recorded in
`../SEARCH_PLAN.md`. Attempt-ledger SHA-256 at registration:
`372c1e21e37bf070c2a22de840cc81bd29db27a0cc70e3a7b7ce4b9d0d56e066`.
Paper sources, old plots, baselines and the paused LS campaign are not changed.

## Mechanism fingerprint and classification

Retain everything of the closed immediate parent
`R3-PILOT-TEMPORAL-ROBUST-FREQUENCY-MAJOR-RED-H1-001`: Route-3 state
`C,b,z,u`, fixed known bits, exact check-local parity-polytope projections,
persistent scaled duals, hard channel-LLR initialization, 50 outer updates
without early stopping, and the schedule robust weights -> one
Gershgorin-majorized bit update -> fresh robust weights -> coupled quadratic
channel solve -> parity replicas and duals. Keep `lambda=4`, `beta=0.8`,
`rho=3`, expected-QPSK-variance weight one, pseudo-Huber `delta=0.926`,
temporal weight one and correction-frequency weight `0.2`.

The only causal difference is the pilot-noise vector given to the frozen
temporal-prior derivation `derive_prior(problem; anchor_weight=4, pilot_noise)`.
The parent passes zeros. This candidate passes

```text
U_s          = {1..N} \ locals[s].active          (inactive FFT bins of symbol s)
numerator    = sum_s sum_(k in U_s) |locals[s].full_fft[k]|^2
g_(s,k)      = sum_j |r_(s,k)[j]|^2,   G = sum_s sum_(k in U_s) g_(s,k)
n_hat        = numerator / G
pilot_noise_s = N * n_hat / scales_s^2
```

where `r_(s,k)` is the row that maps the modem-rate received vector to
`full_fft_s[k]`, built from the frozen normalized 32-tap Lanczos weights with
their zero-boundary rule, the frontend carrier derotation, CP removal, the
unnormalized FFT, and the residual-CFO rotation of the selected candidate
(`problem.cfo`). The row uses only quantities the receiver itself estimated
or was configured with: the two-LFM acquisition's `timing_samples`,
`time_scale` and `frequency_offset_hz`, the received length, and the frame
geometry. No clipping, gain floor, fitted multiplier, trimming, bin selection
or alternative statistic. The frozen floor `max(v_s,v_(s+1))/4` and the rule
`precision = 1/max(raw - noise, floor)` are unchanged. The prior is derived
once per frame, before the first update, and does not depend on `b`, `z`, `u`
or any objective value.

Classification: a **causal variant** in Route 3. The objective terms are those
of the parent and of the old robust-temporal receiver; the changed operation
is the source of the noise variance inside the temporal precision. It is not a
duplicate: no retained attempt estimates noise from inactive bins inside a
receiver. Closest retained attempts: the parent (closed on the screen parity
gate); `R3-PARITY-ADMM-TEMPORAL-001` and the old robust-temporal DARIA, which
take the replay's injected noise power as known; the pilot-variance proxy
rejected in TEMPORAL-001's review, which floored every pair by construction;
and the closed pooled-mean estimator of
`DARIA-FREQUENCY-ENDPOINT-NOISE-DIAGNOSTIC-001` (`R=0.4197`). This estimator is
the one calibrated in `DARIA-FRONTEND-NOISE-TRANSFER-DIAGNOSTIC-001`
(`R_corrected=0.8150`), unchanged.

Honest position against the search's aim: this is not a simplified receiver.
With this change the candidate is the old robust-temporal objective and
operator with one substitution, the receiver's own noise estimate in place of
the replay's injected noise power. Relative to the two-term LS implementation
it has restored the robust fit, expected-symbol variance, variance-scaled
anchor, binary attraction, temporal coupling and frequency correction, and
replaced the cyclic bit minimization by the majorized bit update.

No exact replay-noise value, truth array, offline diagnostic cache, terminal
word repair, external decoder, word selector or fallback enters the receiver.
The adapter keeps recording the exact replay noise in the trace for offline
analysis only; it is not passed to the solver.

## Blocking observation and causal evidence

The parent matched old DARIA on both repeats of the anchor (one payload error,
syndrome zero) and failed the first screen case, p025/s12/Red1/H1/frame42:
zero payload errors and valid CRC, but syndrome eight against old DARIA's
zero. All 50 updates and every nested certificate passed.

- `audit/thin_pilot_remaining_difference_audit.md`: after the frequency
  transfer, the one objective-level difference left between the parent and
  old DARIA is the temporal precision. On this frame old DARIA's precisions
  are 1.39 to 2.44 times the parent's, and the floor is inactive on all four
  pairs.
- `DARIA-FREQUENCY-ENDPOINT-NOISE-DIAGNOSTIC-001`, Part A: the historical and
  candidate bit operators agree to `3.6e-15` on two common states (its
  stricter CSC-storage gate failed and stays failed).
- `DARIA-FRONTEND-NOISE-TRANSFER-DIAGNOSTIC-001`: on this frame the estimate
  is 0.8150 of the exact noise, and yields precisions
  `[9.877, 3.691, 6.539, 5.748]`, between the parent's
  `[5.120, 2.846, 4.304, 3.892]` and old DARIA's
  `[12.516, 3.958, 7.413, 6.446]`.

Known weaknesses, stated before the run: the calibration is one frame whose
gain and exact noise were already known; twenty bins give a noise-only
relative standard deviation near 28 percent; fifteen of the twenty bins sit
at the band edge, where the resampler's gain is small and varies with the
timing fraction; the gain `G` assumes noise that is white at the modem rate
before the front end, which this replay guarantees by construction and a sea
channel would not; leakage and ICI from the active neighbours of bin 1 can
bias the estimate upward when the noise is small; and no experiment has shown
that temporal precision is what leaves the eight redundancy bits wrong. The
last point is what this candidate tests.

Disclosure of what was seen before the freeze: the preflight script was
rehearsed once on unfrozen files (scratch output, no receiver solve, no truth
or injected-noise access). On the first screen frame it reproduced the
registered estimate and precisions with relative difference zero. On the
anchor frame it showed `n_hat=0.009495867235781474` and precisions
`[4.201, 4.369, 4.228, 4.856]` against `[3.946, 4.069, 3.935, 4.488]` with
zero subtraction, no floor active. Bin 1 supplies 81 percent of the anchor's
pooled energy but 40 percent of its gain (per-gain energy 0.0192 against
0.0030 for bins 512 to 514), which is the leakage sign listed above; its
effect on the anchor's precisions is 6 to 8 percent. Nothing in the source,
the estimator or the gates was changed after this was seen.

Falsifiable prediction: with the estimated noise subtracted, the candidate
keeps the anchor match and returns syndrome zero on the first screen case
within the same 50 updates, and passes the remaining four unchanged screen
cases. Failure closes this candidate with no estimator variant, coefficient
sweep or additional iterations.

## Pinned evidence

All hashes are SHA-256.

- Parent source: `8eb359a53269795425406a1ab745ad8e94a0dc938843581af353b516d1336314`.
- Parent failed screen receipt: `a4c0cb0019d87f090df07f2d0b2239dbcce4cdce89b1e139f5a87ff7a298ee55`.
- Endpoint/noise diagnostic completion: `e05b9c8930c6221b3fa42a3998eeff7a7f6ca992a89a56fa3d79c1f8b5f44dbc`.
- Transfer diagnostic completion, precomparison, summary:
  `916536bd508851f137a7deae0aea7bb482d4829c47afea2fd3d294cd664724aa`,
  `a542d4bda28f7450bfc376501e1c35c52f4be94600fa3a5ccd17c3f399c1307a`,
  `f419583447d3229cf6feb333ce51dc208500d3d0041174232f31759ad0520a86`.
- Transfer helper used by that diagnostic: `d00a9b3d53a8ad063c72b852d4e2eaa51e6c570d728a8f5eabfd9cc01fa62993`.
- Frozen `frontend.jl`, `tracking.jl`, `joint_cz_projected_gradient.jl`,
  `joint_cbz_temporal_admm.jl`:
  `8759b78cfdd6f8c60b0afb5d3c36eaaf6902fadf661f01dc82988787f0070a49`,
  `40423742c02400d924d77e0a3adde41e3899bfa362ed486a155028b3cb751a01`,
  `8349fec77101292ef19d88f085358672bab8002bf9a3ca2f022a7f79875578ab`,
  `10b30829be4cc0673dfa3ac5a9ce98ab2ea863f545bed17658fd88547558bea8`.
- Parent harness (adapter, runner, case registry):
  `afb982566c93f000362b6d0bdde2ae9c62031ce0bf7807f3099e251e857cd687`,
  `d05235eff61d8d3d4c5d563053a0ebe6fc3bb4279c25001bd720002d85f0137a`,
  `8fa17194c5423e827858d726ebd7ad79f93003fb1c74dd4c612ca24955221469`.

## Harness change

The solver needs the acquisition record. The whole harness is one folder,
`harness-snapshot/`. Against the parent harness (`../harness/`) it differs
only as follows:

- `receiver_adapter.jl`: one keyword, `frontend`, forwarded to `solve`, and
  two trace labels (`exact_replay_noise_power_passed_to_solver=false`,
  `frontend_record_passed_to_solver`).
- `run_profile.jl`: one function, `frontend_record(case, context)`, called at
  both decode sites. It takes `timing_samples`, `time_scale`,
  `frequency_offset_hz` and `input_samples` from the reconstructed case's
  acquisition `diagnostics` and `payload_start`, `payload_samples` and `fs`
  from the configuration's frozen frontend geometry, after checking that the
  acquisition succeeded and that its payload and output lengths equal the
  geometry's.
- `run_campaign_worker.jl` (used only by gate 3): the same function and the
  same two call-site insertions. Without them every campaign case would stop
  at the missing record.
- `cases.toml`, `prepare_campaign.py`, `campaign_controller.py` and
  `campaign_aggregate.py`: byte-identical copies.

Reconstruction, authentication, old-DARIA rows, the durable-output-before-
truth order, the per-case gate and the stop at the first screen failure are
those of the parent harness. All seven hashes are recorded in
`VALIDATION.toml` when frozen.

## Implementation validation before any replay

1. All 544 inherited assertions with the new switch off
   (`noise_subtraction=0`), plus an exact reduction test against the parent
   module: objective, bit block, channel block, three-update solve and every
   parent trace field equal bitwise.
2. Lanczos coefficients against the frozen `_sinc_sample` at integer,
   fractional and both boundary locations.
3. Rows against the frozen `TwoLFM.correct` -> `_frame_observations` ->
   `_joint_cz_problem` path on fixed-seed inputs with non-integer timing,
   non-unit time scale, nonzero frontend frequency and, separately, zero and
   nonzero residual CFO; normalized error at most `1e-12`.
4. Integer-timing, unit-scale, zero-offset limit: every gain equals `N` and
   `n_hat` equals the pooled inactive energy divided by `N` per bin.
5. Estimator arithmetic against an independent direct computation; inactive
   sets equal the complement of `active`; poisoning active bins leaves the
   estimate unchanged; scaling the input by `a` scales `n_hat` by `a^2`.
6. The prior equals the frozen `derive_prior` given the estimated vector; the
   trace carries the switch, the estimate record and `noise_metadata_used =
   false`; the solver refuses the switch without a frontend record and never
   falls back silently.
7. Source firewall: the candidate source contains none of the strings
   `noise_power`, `replay_noise`, `truth_cache`, `truth_word`, `oracle`.

8. The adapter's registered-mechanism audit accepts a solve made with the
   switch on, and its trace survives a serialization round trip.

Then one **estimator preflight** through the final frozen harness, with no
receiver solve, no update of any block and no truth access: reconstruct the
anchor frame and the first screen frame, materialize each problem through the
adapter, and evaluate only the estimator and the prior. On the first screen
frame `n_hat` must equal `0.08937347717084106` and the four precisions must
equal `[9.876995715482332, 3.6910466059786473, 6.538693375520583,
5.7482596587116]`, each to relative `1e-10`. The anchor frame's
receiver-observable estimate is recorded and not compared with the injected
noise before the anchor gate.

## Protocol fingerprint, gates and stop rule

Same authenticated reconstruction scaffold, captures, graph, seeds, FFT size
1024, rate 1/4, H1, pilots, samples and input hashes as the parent, and the
actual old-DARIA CSVs as the reference. One Julia, BLAS, FFTW and OpenMP
thread; pinned Julia 1.12.6; exclusive Route-3 lock. Fresh state per
invocation, no state between frames, no output-based selection. Durable
returned artifacts precede truth scoring. Registered configuration:
`lambda=4 beta=0.8 expected_variance_weight=1 rho=3 temporal_weight=1
delta=0.926 frequency_weight=0.2 noise_subtraction=1`.

1. **Anchor**, unchanged: p05/s30/Red1/H1/frame23, two fresh-state repeats.
   Each needs at most one payload error and zero syndrome, deterministic
   scientific output, valid fixed bits, all 50 updates and certificates, zero
   decoder or fallback calls, warmed solve below 60 s and allocation below
   6 GiB.
2. **Screen**, only after an anchor pass: `cases.toml` `screen5` unchanged,
   stop at the first failure. Each case needs payload errors and syndrome no
   greater than old DARIA's, and strict packet success wherever old DARIA has
   it. A case that was not run is not a pass.
3. **Full H1 campaign**, only after both pass, under Gabriel's standing
   instruction: 3 pilot ratios x 4 Red captures x 16 SNRs (0:2:30 dB) x 47
   frames = 9,024 cases, 192 cells. Every returned payload is scored without
   CRC or parity filtering. Require all 9,024 authenticated cases, aggregate
   payload errors no greater than 857,567, strict successes no fewer than
   4,070, and in every cell `100*candidate_errors <= 105*old_errors` with old
   zero-error cells staying zero. A screen pass is not population evidence.

Stop rule, decided before the run:

- **Invalid execution.** A failure of the implementation tests or of the
  estimator preflight; an exception raised before the solver's first outer
  update of a gate case; or an exception raised by harness code (adapter
  audits, artifact writing and hashing, scaffold or source re-verification)
  rather than by the solver. The execution number is retired with its logs
  and the cause is recorded in the ledger.
  - If the cause is in the harness, the tests or the preflight script, that
    code is repaired, the receiver source stays byte-identical, and one
    harness-only re-execution may follow. The receiver is deterministic, so
    a re-execution cannot return a different word; if its scientific output
    differs from any durable output of the retired execution, that is a
    primary failure.
  - If the cause is in the frozen receiver source, this ID is closed without
    a measurement. A corrected source is a new ID with its own card,
    labelled as an implementation repeat of this mechanism.
- **Primary failure.** A numerical or resource failure of the solver, an
  exception raised by the solver after its first outer update of a gate
  case, and any failed accuracy, parity or determinism gate. Artifacts are
  preserved, the candidate is closed in the ledger, and no rerun, extra
  update, estimator variant (other bins, trimming, median, multiplier,
  clipping), coefficient change or relaxed gate follows under any ID that
  shares this mechanism and blocking observation.
- After a primary failure the next step is a diagnosis of the blocking
  observation, not a successor chosen in advance.
