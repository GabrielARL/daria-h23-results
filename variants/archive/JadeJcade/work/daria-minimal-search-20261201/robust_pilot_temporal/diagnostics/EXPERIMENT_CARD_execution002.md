# DARIA-ROBUST-PILOT-TEMPORAL-SCREEN-ENDPOINT-DIAGNOSTIC-001

Registered 2026-12-01 after
`R3-PILOT-TEMPORAL-ROBUST-MAJOR-RED-H1-001` was closed at the first screen
case. This is a two-phase, post-output diagnostic. It is not a receiver
candidate, receiver update, decoder run, BER result, or authorization for a
successor.

## Question and interpretation boundary

For `p025-snr12-red1-h1-f42`, the candidate returned the correct payload and a
valid CRC but a hard vector with syndrome weight eight; old DARIA returned
syndrome zero. Determine whether the remaining disagreement is most consistent
with:

1. a current-objective ranking pressure;
2. failure of the 50-step relaxed ADMM trajectory to reach a better state; or
3. a directional effect associated with the omitted historical frequency term
   or with the difference between pilot-only and oracle noise-corrected temporal
   precision.

The returned hard vector is parity-infeasible and must not be called a wrong
codeword. A lower score for it would not compare two valid codewords. Certified
block descent is not a stationarity certificate for the whole alternating
algorithm, and a diagnostic counterfactual is not a receiver output.

## Frozen case and provenance

The immutable input root is
`/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-pilot-temporal-robust-major-red-h1-001/execution-001/screen5`.
All hashes are SHA-256.

- candidate source: `ea74cf2fa57bf2d2fc4b3ac12b7e01c7ec4958a03052d148c79a44a9bb730ce2`;
- adapter, runner, cases:
  `afb982566c93f000362b6d0bdde2ae9c62031ce0bf7807f3099e251e857cd687`,
  `d05235eff61d8d3d4c5d563053a0ebe6fc3bb4279c25001bd720002d85f0137a`,
  `8fa17194c5423e827858d726ebd7ad79f93003fb1c74dd4c612ca24955221469`;
- screen manifest and completion:
  `5bf291a539ee628abe29a645f32586caf4326030bc6a0a58f7127235f81a1a45`,
  `2e9a0a63b6f891a3f7bf67fe6a0107bcaa7eb9ccc623d909d27121a97590a29f`;
- case input and receipt:
  `6a143736a8c1c704b5200169ec36e98bea1631462dcab3ae8cd09845b32fb792`,
  `30edfa3954c76f4e148937e51bf2901aea20e018748d2ae65f53fe69280ff5f5`;
- repeat completion, trace, posterior, terminal channel, decoder bits, payload,
  and result:
  `e085be60a543b1b912968d0c5f21eb996a48eb81e2542326ee2a556b4e82f71a`,
  `524486c1bf706d571c93e009b66b38fa3570042472608f935bcde4aea1f0f415`,
  `789e4808df0dee3d6072bd557848d8be8c7461164761096073da9da06c665d92`,
  `c4a2ebc9c28be510ea99784e78ae044ca5ff942d8e178c98e9b6b071cdc38dea`,
  `0758f82f092376c9fad12f6b4e673ef4741935fbae8e5180f17300962be2ddfb`,
  `d1e5291b9a712035d9e44250eeef4e324a14c6498a7bd5fb4432971378a11acb`,
  `3bdcb119a19b65b3eff31048cce8e44abc36e5b4bb4ac1aaefb9d1bf010c5e28`;
- canonical returned hard-vector and payload hashes:
  `916383cb937a0548d7cfbb4bd2fd037c93081f2a6526ac77b685e3aeb3365c03`
  and `cc29053ce22761588d8beb506cdb7815614e771a543557c97a2baebca2795686`;
- terminal result record:
  `f0baa0710c5a4360ad085f8689a42d45842e8f5500d3ecc4e3be03410f9da590`;
- old-DARIA row, source and returned-word hashes:
  `6f3cc801c5825019f4fbd71cb56dfaabad761c9ecb577b34beb8af721a46e017`,
  `6799d4f8fe124d922640c908fccf5bebda2e1626feb8a6948bacce4549068850`,
  and `5133e37b582955e72ea0badf2ff067c17690c95c6a011bbdbc1cb89310ad8496`.

The registered coefficients remain `lambda=4`, `beta=0.8`, `rho=3`, expected
variance weight one, pilot-temporal weight one, pseudo-Huber `delta=0.926`, and
50 outer updates. The historical frequency, temporal and robust source files
must be frozen before implementation at hashes
`23115d0aef0ddb73a231e8428906f14c754e5790d04d1c1efcbd884b16d5ab84`,
`10b30829be4cc0673dfa3ac5a9ce98ab2ea863f545bed17658fd88547558bea8`,
and `14fa3762e0f124d998b5a268ee069948aa9dc2835695b04a5e84ff522d7590a0`.

## Phase A: truth-blind reconstruction and recorded trajectory

Before deriving or reading the transmitted codeword:

1. verify the screen completion, case receipt and every nested artifact hash;
2. reconstruct the exact problem, layout and received samples and verify all
   eight physical/graph identity hashes from `input.toml`;
3. recover the terminal relaxed vector as `b=(posterior+1)/2`, because the
   adapter stores `posterior=2b-1`, and deserialize the hard vector, channel
   and trace; hash the recovered vector but do not claim bitwise identity with
   the pre-affine-conversion in-memory state;
4. independently reproduce syndrome eight, valid fixed bits, valid CRC, and
   equality of the returned-payload digest to the pinned payload identity;
   defer the literal payload-error count until Phase B, while also verifying
   50 completed numerical updates, 100 weight refreshes, all nested
   certificates, no accepted iteration and no external decoder call;
5. write an immutable `pretruth_manifest.toml` containing hashes of the raw
   files and reconstructed problem, layout, received samples, terminal channel,
   relaxed vector and hard vector.

Only scalar per-update facts present in `trace.bin` may be reported: syndrome,
integrality RMS/maximum, primal and dual residuals, changed-coordinate count,
actual and predicted bit decrease, majorant gap, projected-KKT diagnostics,
robust-weight statistics, and channel descent/KKT diagnostics. Report all 50
rows and the final ten-row window. The trace has no per-update bit vector or
replica/dual snapshot, so mismatch-coordinate histories, check-neighborhood
histories and threshold crossings must be marked unavailable rather than
reconstructed.

## Truth firewall and terminal topology

After `pretruth_manifest.toml` is durable, re-encode the authenticated payload
with the pinned graph/encoder. Require agreement with the transmitted identity
and independently authenticated old-DARIA row. Then create a new-case-only
truth-bearing cache with `receiver_input_authorized=false`. The old p05 cache,
endpoint, profiles and truth arrays are forbidden inputs.

Compare the terminal hard vector with the re-encoded truth. Using the actual
layout, not a systematic-code assumption, report every differing coded index,
whether it is fixed or free, its payload/data, CRC and redundancy role, its
terminal relaxed value and distance from 1/2, and its incident checks. Report
all unsatisfied checks, degrees, mismatch incidence and connected components.
Because payload and CRC already agree, do not simply label the remaining bits
"parity bits" without this mapping. Continuous replica/dual topology is not
available; only its recorded scalar residuals may be used.

## Current nonlinear robust conditional profiles

For each fixed bit vector--terminal relaxed, returned hard, and re-encoded
truth--evaluate

```text
E_r(C,b) = (|p_r(C,b)-y_r|^2
            + sum_j |C_rj|^2 Var[x_j(b)]) / v_s,
H_delta(E) = 2E / (1 + sqrt(1 + E/delta^2)),
J(C,b) = sum_r H_delta(E_r)
         + 4 sum_s ||C_s-C0_s||_F^2/v_s
         + T_pilot(C) + 0.8 sum_free b_i(1-b_i).
```

ADMM augmentation is excluded. Evaluate `J` at `C0`, the stored terminal
channel, and an independently computed nonlinear stationary channel profile.
For each profile run deterministic touching IRLS/MM from both `C0` and the
stored channel, with at most 100 weight refreshes. Every refresh must solve the
coupled frozen-weight quadratic exactly, leave anchor and temporal priors
unweighted, preserve full-array padding, certify surrogate and actual-objective
nonincrease, and satisfy relative linear KKT at `1e-10`.

Stop only when both relative channel change and maximum weight change are at
most `1e-12` and an independently assembled true nonlinear gradient satisfies

```text
||g_active||_inf /
max(1, ||g_data||_inf + ||g_anchor||_inf + ||g_temporal||_inf) <= 1e-10.
```

Call these stationary profiles, not exact global conditional minimizers. If
the two starts converge to distinct stationary points beyond `1e-8` relative
channel or objective tolerance, retain both and mark the ranking locally
ambiguous; do not choose the favorable start. A failed cap or certificate makes
the diagnostic invalid.

For hard vectors, derive and report the floating-point upper bound on the
expected-symbol-variance term from the maximum literal QPSK-variance roundoff,
the weighted active coefficient sum, and the summation gamma. Require the
measured term to lie below that bound plus `64eps(Float64)*max(1,bound)`; do not
assert exact zero.

Report `J_returned-J_truth` with a propagated numerical error bound at the
stored channel and at each stationary-profile pairing. Positive values favor
truth under the current scientific objective; negative values favor the
parity-infeasible returned vector and are not a wrong-codeword proof.

## One frozen-weight frequency counterfactual

This phase tests one fixed historical coefficient, not a receiver candidate or
sweep. At the authenticated terminal relaxed vector and terminal channel,
freeze
`w_r=1/sqrt(1+E_r/delta^2)`. With these identical weights, assemble:

- a control coupled channel system with the current anchor and pilot-only
  temporal prior; and
- one system adding only
  `0.2/v_s * |(C_r-C0_r)-(C_l-C0_l)|^2` on every historical smooth edge
  and response slot for which both edge carriers have nonzero `neighbor_idx`.

Solve each system once to relative KKT `1e-10`; do not refresh weights and do
not update bits, parity replicas or duals. The paired control separates the
effect of the newly refreshed terminal weights from the frequency term. Report
stored-to-control drift and control-to-frequency drift. At both the control
channel and frequency-solved channel, report the full two-by-two table of the
control frozen surrogate `Q0` and `QF=Q0+F`. Certify that the control solve
minimizes/descends `Q0` and the frequency solve minimizes/descends `QF`; do not
require `Q0` to decrease under the frequency solve. Also report the true robust
objective and frequency energy at both channels. Neither solve is a true
nonlinear profile or receiver update.

At the same stored relaxed vector, independently evaluate the nonlinear robust
observation gradient with respect to every free bit at the two solved channels.
For coded mismatch index `i`, define

```text
d_i = b_truth_i - b_terminal_i,
A_i = -(g_frequency_i - g_control_i) d_i.
```

Positive `A_i` means the frequency-induced channel change increases the local
scientific data-gradient drive toward truth. Report every mismatch coordinate,
all free-coordinate summaries, and a truth-blind control set consisting of the
32 free coordinates closest to 1/2, ordered by margin then index. The binary
gradient is unchanged; parity/dual forces are unavailable. Therefore `A_i`
cannot predict the next ADMM step or show that frequency coupling repairs the
packet.

If a retained SPEED-S1 sparse-pattern cache is directly compatible, it may be
used only after a fresh assembly/solve of the same control and frequency
systems reproduces matrix, RHS, channel and frozen objective within `1e-10`
relative tolerance. Otherwise use fresh systems only. Cache reuse is an
acceleration, never a different objective.

## Temporal-precision provenance check

From the same authenticated `C0` and shared pilots, derive once:

- the current pilot-only gain and precision with zero noise subtraction; and
- the historical precision using the exact authenticated replay-noise value.

Keep gain, raw innovation, anchor floor and coefficient fixed. Report every
raw innovation, subtraction, floor flag, precision ratio and the temporal
energy/channel-gradient difference at the stored and stationary channels.
Localize channel-gradient row norms to carriers used by the terminal mismatch
coordinates. A rejected preimplementation pilot-noise proxy in the attempt
ledger was floor-bound by construction; it is not the authenticated old-case
oracle precision. Report the authenticated floor flag separately for every
pair, whether active or inactive, and do not propose a pilot-variance
substitution. Exact replay noise is oracle provenance, not deployable receiver
input. Do not refit a channel with the oracle precision.

## Outputs, validity and exclusions

Write, atomically and without modifying the closed run:
`pretruth_manifest.toml`, one report TOML, trajectory/profile/mismatch CSVs,
and the hashed truth-bearing cache under a new diagnostic result root. Freeze
this card and the diagnostic source as distinct-inode snapshots. Use pinned
Julia 1.12.6 and one Julia/BLAS/FFTW/OpenMP thread.

The report is `complete_valid` only if all provenance and truth-boundary checks,
independent objective/gradient evaluations, profile convergence certificates,
fresh-versus-cached checks when applicable, finite-value checks, and the two
linear counterfactual KKT checks pass. Otherwise write `complete_invalid` and
draw no causal conclusion.

No receiver rerun, additional outer update, decoder solve, bit/dual update,
early-stop reinterpretation, coefficient/tolerance/initialization sweep,
frequency successor, replay-noise receiver, or automatic combination is
authorized. The report may support a later separately registered causal test;
it cannot select or launch one.
