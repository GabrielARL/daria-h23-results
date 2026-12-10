# IRIS-BP single-carrier implementation

The user requested IRIS-BP alongside the existing DARIA and REBECCA
single-carrier receivers. This is a waveform transfer of the retained
IRIS-BP implementation, with its existing name, feedback mechanism and
decoder budget.

## Source and mechanism

The authoritative source is the exported frozen IRIS runtime at
`/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/iris/runtime/JunaCore/src/juna/`,
identified by its README as the `CTRL-OFDM-BP-ICI-H1-001-A1` campaign freeze.
The closest retained mechanism is `CTRL-OFDM-BP-ICI-001-A1`. Four original
files are copied unchanged to `vendor/iris/reference/`:

| File | SHA256 |
| --- | --- |
| `common.jl` | `e19c242157070d88e1b64e841ac718a57f2b2759c40a97271244919780d19ba3` |
| `ofdm_bp_feedback.jl` | `bf3ea731116c2ceafb382a362ec6aff880876f0eac58085c5552d34004b27707` |
| `ofdm_bp_feedback_conformance.jl` | `627378de3428f3ef0a5890a3adb2cc39280a64985db0ab2823be1019832f1622` |
| `ofdm_bp_feedback_ici.jl` | `99cb502231d0203406f09c1b7abb10d28a9ee87cb2168afe93080e6c5dd5d51b` |

`verify_upstream()` verifies these together with the preceding 25 original
source files. `provenance/baseline_before_iris/src/` retains the package source
immediately before this addition.

The mechanism retains one persistent set of directed normalized-min-sum
messages on the existing frame-wide LDPC graph. The initial call allows eight
iterations. Each of up to three updates fits the channel from a posteriori
LLRs, forms new likelihoods with extrinsic interference cancellation, and
continues the same messages for up to eight more iterations. Known bits clamp
only the applied likelihoods. Check messages, ordinary posterior sums and
outgoing variable messages remain unclipped. A likelihood replacement adds
its change to each existing outgoing variable message and preserves check
messages exactly.

The decoder stops each call on syndrome zero after at least one iteration.
The outer loop stops when parity, known bits and CRC all pass. Selection uses
the first such round, otherwise the earliest round with minimum syndrome.
The raw final message state remains available independently of the selected
round. There is one message initialization and at most three replacements,
four calls and 32 message-passing iterations. The default `early_stop=true`
preserves the original stopping rules. `early_stop=false` explicitly forces
all requested refits for verification while retaining the per-call decoder
stop.

## Causal channel map

The waveform, code, bit mapping, training prefix, CRC, noise estimation and
input requirements are shared with the existing single-carrier package.
The pilot-only initial frequency response is replaced by the training-prefix
least-squares FIR estimate. Unknown symbols initially have zero mean and unit
uncertainty. Subsequent fitting uses the original posterior/extrinsic
distinction.

For a source symbol at position `q`, delay `d-1` contributes to received
position `k=q+d-1`. All `N+L-1` observations are retained, including the guard
tail. There is no circular extension. Each fit retains every valid
time-varying FIR coefficient.

Unknown QPSK symbols are assigned group `mod(q-1,3)+1`; pilot positions are
known in all fits. Each of three fits masks its group's decoder means to zero
and uncertainty to one throughout all overlapping observations. The cap on
data information is computed once per source symbol after masking, with the
original caps `(0.25,0.5,1.0)`. A target uses its group's complete fitted
channel and excludes itself from both interference cancellation and
interference variance.

The channel objective is the expected squared observation residual, pilot
anchor with weight 4, and correction smoothness with weight 0.2. Blocks have
independent channel fits and share the frame-wide code. IRIS does not use the
DARIA/REBECCA robust observation weights or adjacent-block temporal prior.
It retains eight channel-gradient steps, diagonal curvature scaling, initial
step 0.2, trials after zero through 16 halvings, strict objective decrease and
final channel damping 0.5. Reusable fit buffers replace repeated allocation;
the numerical reduction order is preserved.

The receiver uses normalized observations and responses already prepared by
the package. Multiplying fitted coefficients by the saved block scale restores
physical FIR units. `channel_folds_normalized` and `channel_folds` contain all
three estimates per block. The ordinary `channel` tensor takes each
coefficient from the fit holding out its source's group. Its
`channel_representation` is `:source_fold_coefficients`. Reproducing a target's
likelihood requires its complete group-specific fit, rather than this
representative tensor alone.

## Use and verification

```julia
using SingleCarrierReceivers
observation = prepare_observation(plan, received_samples)
iris = decode_iris_bp(observation)
iris.payload
iris.accepted
iris.audit.decoder_iterations
iris.trace.rounds
```

`compare_receivers` returns the added receiver as `.iris`. The demo and CLI run
all three receivers by default. The CLI accepts `--receiver iris_bp` and
exports both representative coefficients and all three fits.

```bash
julia --startup-file=no --threads=1 --project=. test/runtests.jl
julia --startup-file=no --threads=1 --project=. examples/demo.jl --out results/iris_demo
julia --startup-file=no --threads=1 --project=. scripts/decode.jl results/iris_demo/received.csv --out results/iris_decoded
julia --startup-file=no --threads=1 --project=. scripts/benchmark_iris.jl
```

The tests construct expected convolution losses independently, check complex
derivatives at causal boundaries, perturb held-group and target information,
check information caps and descending fit objectives, exercise continuation
and round selection, and reject a wrong-CRC word with zero syndrome. The
frozen BP definitions execute unchanged as a reference for all directed
messages and decisions. The frozen channel definitions execute unchanged on
the causal map as a second reference for loss, gradient, curvature, complete
fit histories and likelihood arithmetic.

The successful test count, fixed-frame outcomes, CSV round trip and warmed
decode measurements are recorded in `verification.json` and
`results/iris_benchmark.toml`. These are implementation checks on synthetic
single-carrier samples.

## Initial transfer verification

The counts and timings below record the implementation before the subsequent
Julia speed changes. Current paired measurements and verification are in
`IRIS_SPEED_OPTIMIZATION.md` and `results/iris_speed.toml`.

All 4,466 assertions in 33 regression groups passed with exit status 0. This includes 2,185 new IRIS assertions and the preceding 2,281 DARIA/REBECCA and shared checks. The new tests include 370 bitwise channel/likelihood comparisons against the frozen equations and 96 persistent-BP assertions against the frozen decoder definitions.

The full-size default frame has 10,200 coded bits, 2,024 payload bits, five blocks and three causal taps. At 25 dB, all three receivers recovered the payload with zero errors, zero syndrome and a valid CRC. Saving and loading the received samples through CSV reproduced each exact payload. The received-sample SHA256 is `bd8ac101331502d1490fde178d9406394d00bf01365abf3e87c308311cb6f1de`.

The following are medians of six warmed fresh IRIS decodes on that fixed frame, using one Julia and one BLAS thread with full traces enabled. Preparation and compilation are excluded.

| Mode | Median ms | Allocated MB | BP calls / iterations | Channel fits | Selected round |
| --- | ---: | ---: | ---: | ---: | ---: |
| Default stopping | 6.95 | 7.60 | 1 / 1 | 0 | 0 |
| Force all three refits | 94.71 | 18.18 | 4 / 4 | 45 | 0 |

This frame passes its initial BP call, so the default performs no feedback refit. The forced case exercises all 45 fits (five blocks times three groups times three updates) and retains the first accepted round as required. The decoder still stops each call at syndrome zero; the tests also exercise all eight iterations on unresolved words. Timings do not establish an error-rate or speed ranking against another receiver.

Artifacts: `results/iris_full_tests.log`, `results/iris_demo/summary.toml`, `results/iris_decoded/summary.toml` and `results/iris_benchmark.toml`.
