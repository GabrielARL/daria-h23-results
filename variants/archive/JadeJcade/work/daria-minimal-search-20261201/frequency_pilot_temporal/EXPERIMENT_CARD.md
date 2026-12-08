# R3-PILOT-TEMPORAL-ROBUST-FREQUENCY-MAJOR-RED-H1-001

Registered 2026-12-01 before implementation. The user authorized continued
causal tests and a complete H1 campaign after the unchanged anchor and screen
pass. Paper sources, old plots, baselines and the paused LS campaign are not
changed.

## Mechanism fingerprint and classification

Retain the immediate parent's Route-3 state C,b,z,u, fixed known bits, exact
check-local parity-polytope projections, persistent scaled duals, hard
channel-LLR initialization and 50 outer updates without early stopping.
Retain the schedule: robust weights -> one Gershgorin-majorized bit update ->
fresh robust weights -> quadratic channel solve -> parity replicas and duals.
Keep lambda=4, beta=0.8, rho=3, expected-QPSK-variance weight one,
pseudo-Huber delta=0.926 and pilot-only temporal weight one.

The only causal difference is the historical frequency penalty on the channel
correction, with its retained coefficient 0.2:

```text
F(C) = sum_s 0.2/v_s * sum_(l,r in smooth_edges_s)
       sum_(j: neighbor_idx[j,l] != 0 and neighbor_idx[j,r] != 0)
       |(C[j,r,s]-C0[j,r,s]) - (C[j,l,s]-C0[j,l,s])|^2,
J_new(C,b) = J_parent(C,b) + F(C).
```

Edges are the frozen local smooth-edge indices mapped through `active`, not
arbitrary adjacent stored columns. This penalizes the correction C-C0, not C.
The full-array variance-scaled anchor and all padding semantics are unchanged.
F is unweighted by the robust observation weights and is included exactly once
in the scientific objective and every applicable surrogate/certificate. It is
constant in the bit block. The channel block uses the already frozen temporal
assembly with only `channel_smoothness_weight=0.2` changed. Use fresh systems;
no cache/schedule optimization is part of this receiver change.

Classification: an isolated transfer/repeat of the historical frequency term,
not a new route or a new likelihood. Closest attempts are the closed immediate
parent R3-PILOT-TEMPORAL-ROBUST-MAJOR-RED-H1-001 and historical RED-001,
ROBUST-XFER-001 and majorized temporal DARIA. Historical valid-competitor
ranking failures (-0.983833 and -0.082092 in their respective objectives/cases)
and earlier small/nonreversing endpoint frequency effects remain limitations.
This is one addition relative to the immediate parent, not a one-term change
relative to the user's original two-term LS implementation. The architecture
is retained, but several historical objective terms have already been restored.

No exact replay-noise value, truth array, offline diagnostic cache, terminal
word repair, external decoder, word selector or fallback enters the receiver.
The temporal prior still uses pilots with zero noise subtraction, so this is
not an exact reproduction of old DARIA.

## Blocking observation and new causal evidence

The parent passed both p05/s30/Red1/H1/frame23 anchor repeats with one payload
error and zero syndrome, matching old DARIA. At the first screen case,
p025/s12/Red1/H1/frame42, all 50 numerical updates passed, payload errors were
zero and CRC was valid, but syndrome was eight rather than old DARIA's zero.
The other four screen cases were not run. That candidate is closed.

The authenticated offline diagnostic reconstructs the same samples and graph.
Its eight hard-vector disagreements are all redundancy coordinates, each
incident to one of the eight unsatisfied checks. Holding the stored relaxed
bits fixed, two channel solves use identical terminal robust weights: the
current objective and that objective plus F at 0.2. Both pass independent
linear stationarity, exact fresh/cached-system agreement and surrogate descent.
Finite differences independently validate the nonlinear observation gradient.

For every one of the eight disagreements,
`A_i = -(g_F[i]-g_control[i])*(truth[i]-b_terminal[i])` is positive:
minimum 0.00593152295, maximum 0.15298396110, sum 0.57833734322.
These eight coordinates account for 85.5143 percent of the absolute alignment
mass over all 9,950 free bits. This is a local observation-gradient effect;
it excludes parity/dual forces and does not predict an ADMM step. The control
set also contains adverse directions. No receiver update was executed.

Current-objective channel profiles still favor the parity-infeasible returned
hard vector over truth by 11.6593436966, with numerical bound 9.30e-8.
This compares fixed-bit slices, not two valid codewords. The diagnostic did
not compute nonlinear profiles of the frequency-augmented objective and does
not establish a ranking reversal or global identifiability.

Falsifiable prediction: transferring only this frequency penalty changes the
joint trajectory enough to preserve the anchor match and remove the first
screen case's parity disagreement within the same 50 updates, while passing
the remaining unchanged screen cases. Failure closes this transfer with no
adjacent-weight sweep, additional iterations or automatic oracle correction.

## Pinned evidence and implementation validation

All hashes are SHA-256.

- Immediate parent source:
  `ea74cf2fa57bf2d2fc4b3ac12b7e01c7ec4958a03052d148c79a44a9bb730ce2`.
- Failed screen receipt:
  `30edfa3954c76f4e148937e51bf2901aea20e018748d2ae65f53fe69280ff5f5`.
- Phase-A authenticated cache (offline only, forbidden receiver input):
  `b439d191376b06a3ec3c0ee726991e49ca126e5dcfdcdb685082ee09f1c8891c`.
- Phase-B execution source:
  `75614ca094f23ee9b806b9a3b3a02ea445a0235475215746c7e7c3b64a398a75`.
- Phase-B report and completion:
  `3174a3f64153bdb1fd878019e4d0bff15297137a7cc2ed08e7275035b7585f61`,
  `abd367f2b0d18a9b791ffdb092b955c3cd1864c69443eaf0328e5b827d7f6d5c`.
- Frozen historical coordinate assembly:
  `23115d0aef0ddb73a231e8428906f14c754e5790d04d1c1efcbd884b16d5ab84`.
- Unchanged adapter, runner and case registry:
  `afb982566c93f000362b6d0bdde2ae9c62031ce0bf7807f3099e251e857cd687`,
  `d05235eff61d8d3d4c5d563053a0ebe6fc3bb4279c25001bd720002d85f0137a`,
  `8fa17194c5423e827858d726ebd7ad79f93003fb1c74dd4c612ca24955221469`.

Before replay: run all 416 inherited checks with frequency zero; verify exact
parent reduction of objective, updates and trace scientific states; test the
frequency energy/complex derivatives, exact valid-edge selection and padding,
dense frozen-weight equations, unweighted priors and objective counting,
majorant/tangent/descent certificates, and effective configuration/trace.
Only frequency values zero (regression) and 0.2 (this experiment) are allowed.
Freeze candidate source, tests, card and unchanged harness before replay.

## Protocol fingerprint, gates and stop rule

Use the same authenticated reconstruction scaffold and actual old-DARIA CSVs,
not REBECCA outputs as a performance reference. Retain captures, graph, seeds,
FFT size 1024, rate 1/4, H1, pilots, samples and input hashes. One Julia, BLAS,
FFTW and OpenMP thread; pinned Julia 1.12.6; exclusive Route-3 lock. Fresh
state per invocation, no state between frames and no output-based selection.
Durable returned artifacts precede truth scoring.

First run the unchanged two-repeat p05/s30/Red1/H1/frame23 anchor. Require
at most one payload error and zero syndrome in each, deterministic scientific
output, fixed bits, all 50 numerical updates/certificates, no decoder/fallback
calls, warmed time below 60 s and allocation below 6 GiB. Keep the registered
bit diagnostic tolerance 1e-8, nominal 50-sweep field and channel KKT 1e-10;
the executable bit operator is still one majorized update per outer step.

Only after anchor pass, run `harness/cases.toml` screen5 unchanged and stop on
the first failure. All five require old-DARIA-level payload and hard-word
validity. No skipped case may be described as passed.

Only after both gates pass, prepare and launch the full H1 campaign under the
user's existing authorization: 3 pilot ratios x 4 Red captures x 16 SNRs
(0:2:30 dB) x 47 frames = 9,024 cases and 192 aggregate cells. Score every
returned payload without CRC/parity filtering. Require aggregate errors no
greater than 857,567 and strict successes no fewer than 4,070; in each cell,
`100*candidate_errors <= 105*old_errors`, with old zero-error cells staying
zero. Authenticate every case. A screen pass is not population evidence.

After any primary failure, preserve artifacts, close the candidate in the
attempt ledger, and diagnose the blocking observation before any successor.
