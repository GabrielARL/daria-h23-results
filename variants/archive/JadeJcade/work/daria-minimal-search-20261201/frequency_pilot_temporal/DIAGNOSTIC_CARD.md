# DARIA-FREQUENCY-ENDPOINT-NOISE-DIAGNOSTIC-001

Registered 2026-12-01 after candidate7 was closed in the attempt ledger
(SHA-256 9a5f62ec0f6cd30b2f937b91ccf198d2a84cef43eafe734ee31f9b229a7c8ae6).
This is a bounded offline diagnostic, not a receiver candidate or campaign.

## Question and evidence

The frequency-augmented candidate matches the repeated anchor but returns
zero payload errors, valid CRC and syndrome eight on p025/s12/Red1/H1/frame42.
Its hard vector differs from the preceding candidate at two coordinates;
seven previous errors remain and one moves from 7175 to 3680. All 50 numerical
updates pass. Old DARIA has zero syndrome on the identical physical frame.
The only confirmed scientific difference remaining is temporal precision:
old DARIA subtracts exact injected noise from the pilot regression residual;
the candidate subtracts zero. Exact noise is forbidden receiver input.

Before another receiver, exclude a same-objective bit-operator discrepancy and
test one independently defined receiver-observable variance estimate. No
coefficient, window, quantile or budget is chosen by looking at its result.

## Frozen inputs and truth boundary

- Candidate source SHA-256:
  8eb359a53269795425406a1ab745ad8e94a0dc938843581af353b516d1336314.
- Failed screen completion:
  bf1587d82b98977432b7e98fcd29c09501f7794bee0311a034aabc3ce098c1c2.
- Failed screen receipt:
  a4c0cb0019d87f090df07f2d0b2239dbcce4cdce89b1e139f5a87ff7a298ee55.
- Candidate terminal channel/posterior/trace/word are authenticated through
  that receipt and its repeat completion before reading their values.
- Existing same-case reconstructed problem cache:
  b439d191376b06a3ec3c0ee726991e49ca126e5dcfdcdb685082ee09f1c8891c.
  It is diagnostic-only and truth-bearing; no receiver may load it. Require
  its physical identities, graph, initialization and immutable scaffold hashes
  to agree with the candidate7 input. Use only its receiver-observable problem
  in the first phase. Do not read its truth/noise values until the first-phase
  output is durable. The object contains truth, so this is a field-access
  boundary, not a claim of isolated-process secrecy.

The historical arm is the authenticated scaffold facade `CAJODE.jl`
(c96c0baaff636420ca88503af1483165154a5cc5486271e2d78a69d192cb6993),
whose SPEED-S1 uses the retained robust weights and temporal receiver bit
kernel. Pin these `src/current_routemap` files, and verify their module aliases
all share the same Coordinate/ReceiverCore types before calling them:

- joint_cbz_temporal_speed_s1.jl:
  eae91e2f745e8b443a90774d00566898b078a59c84576aac1a431a860b147caa
- joint_cbz_temporal_receiver.jl:
  47f94e61203c48a9ebb9f3b72308a992fc6333e198006621f6e28ab5668dc35c
- joint_cbz_temporal_admm.jl:
  10b30829be4cc0673dfa3ac5a9ce98ab2ea863f545bed17658fd88547558bea8
- joint_cbz_robust_admm.jl:
  14fa3762e0f124d998b5a268ee069948aa9dc2835695b04a5e84ff522d7590a0
- joint_cbz_coordinate_admm.jl:
  23115d0aef0ddb73a231e8428906f14c754e5790d04d1c1efcbd884b16d5ab84

Also authenticate the complete frozen scaffold lock and its speed-S2/parity
dependencies. Record full function/module identities in the output.

## Part A: common-state bit-operator check

Use the authenticated hard channel-LLR initial state and a separately
initialized common state with the saved terminal C,b. For each common state,
compare old frozen robust/temporal bit routines with candidate7 at identical
delta=.926, EV=1, beta=.8, rho=3, F=.2 and pilot-derived T. T and F are constant
in this block. Compare E, robust weights, K,q,Kx, variance concavity, D,h,
signal gradient, clipped proposal and resulting b,x. Exact equality is required
for indexing, masks and fixed bits; numerical arrays must agree to normalized
maximum error <=1e-12. Any mismatch stops causal interpretation until localized.
The saved terminal z,u were not persisted; the second state uses equal fresh
replicas/duals in both implementations and is not the next receiver step.
No channel, consensus or outer iteration is executed here.
Recover terminal b=(posterior+1)/2 and x=1-2b and verify fixed coordinates.
Each arm receives deep-copied identical C,b,x,z,u and independent workspaces;
the resulting proposal is compared but never persisted as a receiver state or
fed into another block.

## Part B: one inactive-bin variance estimate

For each symbol s let U_s be exactly the complement of local.active in 1:N.
Use every such bin, without trimming, edge removal or a fitted coefficient:

    vhat_FFT = sum_s sum_(k in U_s) |local.full_fft[k]|^2 / sum_s |U_s|,
    pilot_noise_s = vhat_FFT / scales_s^2.

The corresponding time-domain input variance estimate is vhat_FFT/N.
This has the correct expectation for white complex Gaussian noise alone.
Signal leakage can bias it upward; it is not assumed to estimate pure noise
accurately in this replay. Publish bin indices/counts, per-bin energies,
per-symbol contributions, vhat_FFT, scales, pilot_noise, and the resulting
historical derive_prior output before inspecting exact noise or truth.
Require finite positive variance and a nonempty inactive set. Tests include
explicit direct summation, active-bin poison invariance, scaling, and fixed-seed
noise-only Monte Carlo within five standard errors of its analytic expectation.
Do not replace this mean by a median or another window after seeing the data.

Atomically write and hash a precomparison completion before any exact-noise
or truth-field access, using an explicit receiver-observable-field allowlist.
The final report must contain that precomparison-completion hash.
Only after the above output is durable, compare with the exact injected noise
as an offline calibration diagnostic. A necessary gate for further investigation
of this estimator is R=(vhat_FFT/N)/exact_noise_power in [0.5,2.0],
and !all(record.floor_active). Verify every per-symbol estimated/exact
pilot-noise ratio equals R within numerical tolerance. Partial floor activation
is reported but does not by itself fail this gate. Failing closes this estimator
for this blocking observation; no receiver or adjacent estimator sweep follows.
Passing is not evidence of parity recovery or general estimator accuracy.

## Outputs, limits and next boundary

Write a frozen source/card snapshot, precomparison TOML, summary TOML and
completion with hashes in a new result directory. One Julia/BLAS/FFTW/OMP
thread, exclusive Route-3 lock. No receiver solve, C refit, parity projection
after initialization, extra outer updates, codeword repair, full campaign, or
oracle-derived receiver parameter is allowed. Two conditional bit-block
comparisons on separate diagnostic states are allowed solely for equivalence.
Any runtime failure is an invalid execution, not a scientific negative result.
Close this diagnostic before defining any successor. Even if both parts pass,
a receiver candidate needs a separate causal card and the unchanged gates.
