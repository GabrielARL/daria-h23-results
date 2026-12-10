# DARIA, REBECCA (fast-full) and IRIS-BP, single carrier

This folder contains runnable single-carrier versions of the current DARIA
and REBECCA (fast-full) receivers, together with IRIS-BP. They refine channel
estimates using information from the code. Original numerical sources are preserved under `vendor/`; a
new front end supplies direct time-domain observations. Allocation-specialized
methods reuse storage while preserving numerical operations and update order.

Run from this folder:

```bash
python3 prepare_sources.py
julia --project=. setup.jl
julia --project=. examples/demo.jl
```

The default demo sends one complete 2,024-bit payload through a three-tap
multipath channel with complex noise, then runs all three receivers on the same
received samples. It saves samples and the results in `results/demo/`.
The first call includes Julia compilation; its time is not a warmed benchmark.

For a smaller example:

```bash
julia --project=. examples/demo.jl --small
```

Run the verification suite with:

```bash
julia --project=. test/runtests.jl
```

Julia 1.12 is required by this packaged environment; this installation was
verified with Julia 1.12.6. `Manifest.toml` pins the dependencies. The local
`vendor/JadeJcade` path is relative. `prepare_sources.py` restores 30 exact
upstream files from this repository's pinned public Git objects without network
access; its manifest is `provenance/public_sources.json`. Run it before Julia
on a fresh checkout. Earlier adapter snapshots share that same runtime.
The pinned FFTW dependency and the additional IRIS likelihood source support
the separate OFDM reference tests. The single-carrier provenance still
authenticates its original 29 upstream files.
Keep this folder inside a clone of this repository for source preparation.
Setup may
download missing Julia dependencies. The single-carrier execution itself
uses no FFT or IFFT, carrier grid, partial FFT, or cyclic prefix.

## Repository verification

The repository checkout passed all 9,095 assertions across 52 test groups.
The fresh log is `results/publication_tests.log`. Fresh 12-pair warmed decode
measurements are in `results/publication_iris_speed.toml` and
`results/publication_rebecca_daria_speed.toml`; each benchmark checks complete
outputs and traces against its saved reference implementation. Preparation and
compilation are excluded from these decode measurements. Timings come from a
shared workstation. Earlier reports and their provenance retain their original
values under their existing names.

The source and artifact receipt is `provenance/publication_verification.json`.
`SHA256SUMS` authenticates the packaged source after runtime preparation.

## What was preserved

| Part | DARIA | REBECCA (fast-full) |
| --- | --- | --- |
| Code | Current `frame_sparse` LDPC builder, encoder, bit order and CRC-16/CCITT | Same |
| Default code | 10,200 coded bits, 2,550 message bits, seed 169616412, message-column degree 14 | Same |
| Known bits | 510 original known message-bit values and code coordinates | Same |
| Payload | 2,024 bits, followed by the original 16-bit CRC | Same |
| Observation fit | Symbol mean and variance, robust scale 0.926 | Same |
| Channel terms | Pilot reference 4, correction smoothness 0.2, pilot-derived adjacent-block relation | Same |
| Channel solve | Current SPEED-S2 cached weighted sparse Cholesky solve | Same |
| Code operation | Current majorized shared-bit update, exact local parity-polytope projections and scaled dual updates | Current directed normalized min-sum, scale 0.8 |
| Persistence | One replica/dual state per check edge | One message initialization; check messages retained across the channel refresh |
| Schedule | Bit update → channel update → parity replicas → scaled duals | Channel solve → up to 3 message iterations → code feedback → second channel solve → up to 3 more iterations |
| Budget | Evaluated robust profile: at most 50 outer iterations | Exactly 2 channel solves; at most 6 message iterations |
| Acceptance | Syndrome zero, known bits correct, CRC valid | Same; also checked immediately after the second likelihood refresh |

The DARIA kernel's general API has a 200-iteration default. This adapter
explicitly uses the current paper's evaluated robust profile of 50 iterations;
its `iterations` argument remains available for a specified protocol.
The original receiver sources and their hashes are recorded under
`provenance/`. `verify_upstream()` checks every copied source file.

## IRIS-BP

IRIS-BP starts from the FIR estimate obtained from the known training prefix
and runs up to eight normalized min-sum iterations. If the parity checks,
known bits and CRC do not all pass, it uses a posteriori LLRs to fit the channel
and extrinsic information to cancel interference before continuing the same
directed BP messages. It permits three such updates, with at most eight
message-passing iterations per call and 32 in total.

For each block, IRIS-BP forms three channel fits. Each fit omits the decoder
information for one group of QPSK symbols by setting those symbol means to
zero and uncertainty to one. A target symbol uses the fit that omitted its
group. Its own soft symbol is also excluded from interference cancellation.
This retains the original IRIS-BP feedback rule across overlapping samples of
the causal convolution.

The channel objective is expected residual energy plus the original pilot
anchor (4) and correction smoothness (0.2). Each fit allows eight gradient
steps with initial step 0.2, at most 16 halvings, and final damping 0.5. The
caps on data information remain 0.25, 0.5 and 1.0. The fitting LLRs and
cancellation LLRs are separately clipped to ±20. Applied known-bit LLRs are
clamped to ±20; check messages, a posteriori LLRs and outgoing variable
messages follow the native IRIS rules without that clipping or forced known
decisions. Continuation adds the change in channel LLR to existing outgoing
messages and retains all check messages.

The first round passing parity, known bits and CRC is selected. If no round
passes, the earliest round with the smallest syndrome is selected. The trace
retains every round and the final message state separately. `early_stop=false`
forces the requested refits for verification; each BP call still stops at
syndrome zero as in the original implementation.

IRIS-BP keeps all valid time-varying FIR coefficients in each fit. Its
`channel_folds` and `channel_folds_normalized` contain all three estimates per
block. The standard `channel` tensor chooses each coefficient from the fit
that omitted its source symbol's group; `channel_representation` identifies
this choice. Reproducing IRIS likelihoods requires the complete fits because
each target uses one entire fit for both target and interference coefficients.

The source and transfer details are in `provenance/IRIS_SINGLE_CARRIER.md`.

The prepared IRIS graph uses `Int16` bit indices and `Int32` edge indices for
the default code, with checked wider storage for larger graphs. Contiguous
message loops, reused channel-fit curvature, specialized likelihood loops and
delayed fit-buffer allocation reduce decode time and heap allocations.
Floating-point calculations retain `Float64`/`ComplexF64` and their original
reduction order. Full outputs and traces are compared with the saved previous
implementation. See `provenance/IRIS_SPEED_OPTIMIZATION.md` for measurements.

```bash
julia --startup-file=no --threads=1 --project=. scripts/benchmark_iris_speed.jl
```

Rebecca and DARIA also consume the compact prepared graph. Rebecca uses it
for persistent message updates; DARIA uses it for its Jacobi bit update and
parity updates. Their solve-owned weights reuse observation energies and
retain separate frozen weight storage. Both reuse CHOLMOD solve buffers and
share read-only channel geometry across blocks. Native parity projections,
the two full Rebecca channel solves, and DARIA's update budget are preserved.

The paired comparisons against their preceding implementation are recorded in
`provenance/REBECCA_DARIA_JULIA_SPEED.md`:

```bash
julia --startup-file=no --threads=1 --project=. scripts/benchmark_rebecca_daria_julia_speed.jl
```

## Julia memory use

Each decode owns reusable symbol, likelihood, energy, channel-solution and
residual buffers. The frame plan retains the fixed parity incidence; replicas,
duals and directed messages are freshly initialized for every decode. Large
arrays stay in owned heap storage. Concrete types and function barriers let
Julia keep scalar intermediates and short-lived views out of the heap.

Channel assembly reserves triplet storage, reuses row buffers and locates
entries directly in sorted CSC columns. Temporal index pairs are prepared
once per decode. Objective evaluation reuses scratch without overwriting the
frozen weights of a bit or channel update. Message snapshots use independent
flat storage with the same per-check indexing interface.

Run the reproducible allocation comparison with:

```bash
julia --startup-file=no --threads=1 --project=. scripts/benchmark_allocations.jl
```

It compares against the retained pre-optimization adapter in
`provenance/baseline_before_allocations/`, checks bitwise output and trajectory
equality, then measures six warmed fresh decodes with alternating order and
one BLAS thread. `results/allocations.toml` records heap bytes, allocation
counts and timings. Frame preparation and compilation are excluded. These
are cumulative allocation measurements, not peak memory or stack-size
measurements. Native SuiteSparse factorization and solve workspace allocations
remain visible in the totals.

## Runtime optimization

The current implementation constructs the causal channel graph directly in
CSC order, reuses the fixed bit-quadratic structure after the first update,
and shares observation moments between objective calculations. The bit cache
retains the original duplicate-sum order and removes numerical zeros exactly
as the native sparse assembly does. A one-update decode keeps the native bit
assembly and avoids building that cache. Channel factorization retains the
existing AMD ordering.

The latest decode-speed pass retains CHOLMOD's converted matrix storage,
refills causal observation cliques directly, shares objective/surrogate
evaluations, and recomputes only the consensus term after parity updates.
Rebecca reads its prepared flat graph directly and reuses sample products in
likelihood calculations for up to eight channel taps. Larger channel maps
retain the original likelihood kernel. All traces and update counters remain
available.

Compare runtime against the source immediately preceding this decode-speed
pass:

```bash
julia --startup-file=no --threads=1 --project=. scripts/benchmark_decode_speed.jl
```

The benchmark checks complete bitwise output and trajectory equality before
eight alternating pairs of warmed fresh decodes. `results/decode_speed.toml` records
all timing samples, allocation totals, update counts, CPU and Julia version.
It excludes setup and compilation. The fixed frame uses the default code,
2,024 payload bits and 25 dB simulated SNR. Its reference source is retained
in `provenance/baseline_before_decode_speed/`. The earlier allocation and
algorithmic-speed measurements are retained in their own reports and snapshots.

See `provenance/DECODE_SPEED_OPTIMIZATION.md` for the measured results. The regression
suite covers matrix structure and values, disappearing/reappearing numerical
zeros, causal boundary rows, disabled coupling terms, factors, numerical
checks and receiver trajectories. Unsupported channel geometries retain the
generic assembly path.

Rebecca's channel LLRs and check-to-variable messages are clipped to ±20.
The code-only feedback follows the original helper exactly: subtract the
applied channel LLR from the a posteriori LLR, clip to ±50, then apply
`tanh(L/2)`. Known bits are explicitly restored. Ordinary variable-message
sums and a posteriori LLRs are not clipped after summation. The second channel
solve runs even when the first message block passes CRC. It can then return
immediately if the refreshed decision passes the certificate.

DARIA invokes no normalized min-sum decoder. Rebecca invokes no DARIA bit
update, parity projection or dual update. Neither adapter adds a terminal
decoder, list, truth-based selector or fallback.

## The single-carrier model

The complex input is sampled once per QPSK symbol after symbol timing and
carrier-offset correction. For block `s`, the receiver fits

\[
y[n,s]=\sum_{\ell=0}^{L-1}h[\ell,n,s]x[n-\ell,s]+w[n,s].
\]

`x` is zero outside the transmitted block. There are `N` QPSK symbols followed
by `L-1` transmitted zeros. All `N+L-1` received samples are retained,
including the channel tail inside that guard. There is no circular wrap-around.

The full channel freedom is preserved: every valid delay coefficient can vary
with received-symbol position and block. A constant FIR tap vector and one
tap vector per block are supported simulation cases. This is the time-domain
counterpart of fitting every retained coefficient of the original channel
matrix. It is not an added constraint that forces one shared tap vector over
an entire data block.

In the unchanged kernels, legacy names such as `carrier`, `neighbor_idx` and
`C` remain. The adapter maps them to received-symbol positions, causal symbol
neighbours and FIR coefficients. The public output `channel[delay+1,n,s]`
contains these physical time-domain coefficients. Only entries for which
`1 <= n-delay <= N` are estimated; other entries are zero and are omitted
from exported channel tables and channel-error counts.

The observation-dependent changes are:

1. QPSK symbols are sent directly instead of placed on OFDM carriers.
2. Known code bits are permuted into a training prefix in every block. Their
   original code coordinates and values are unchanged. The permutation is
   reversible and gives the training sequence varied QPSK points.
3. Least squares on the known prefix supplies initial FIR taps, repeated
   across that block as the starting channel. It assumes a locally constant
   channel over the training prefix; subsequent joint updates can vary the
   coefficients across time.
4. The correction-smoothness term acts along received-symbol time at a fixed
   delay. The adjacent-block term connects corresponding positions and delays.
5. The adjacent-block gain and precision use the same regression and
   noise-corrected innovation construction, with the actual training LS
   covariance. No OFDM FFT noise-scaling factor is used. A tap estimate is
   counted once when forming this covariance correction, even though its
   initialization is replicated over time.

No timing acquisition, resampling, pulse-shaping/matched-filter front end,
passband conversion or carrier-offset search is added. Supply synchronized,
carrier-corrected symbol-rate complex samples. These input requirements are
separate from joint channel estimation and decoding.

## Use the API

```julia
using SingleCarrierReceivers, Random

plan = prepare()  # current p05 code and payload size; 3 causal channel taps
payload = bitrand(MersenneTwister(4), payload_length(plan))
frame = encode(plan, payload)

sim = simulate(plan, frame, ComplexF64[1, 0.2-0.08im, 0.07+0.04im];
               snr_db=25, seed=10004)
result = compare_receivers(plan, sim.samples)

result.daria.payload
result.rebecca.payload
result.iris.payload
result.daria.accepted
result.rebecca.accepted
result.iris.accepted
```

For already received samples:

```julia
observation = prepare_observation(plan, received_samples)
daria = decode_daria(observation)
rebecca = decode_rebecca_fast_full(observation)
iris = decode_iris_bp(observation)
```

`prepare_observation` accepts no transmitted payload or true channel. Its
default observation-error variance comes from the training residuals. A
scalar or per-block `noise_variance` can be supplied when that variance is
known. It is the complex variance `E|w|²`; each real component has half of it.
The positive `variance_floor` prevents division by zero in noiseless tests.

Set the geometry through `SCConfig`, for example:

```julia
config = SCConfig(code_n=512, code_k=128, blocks=2, pilot_symbols=8, taps=3)
small_plan = prepare(config)
```

At least two blocks are required to preserve the current coupled temporal
channel solver; the default uses five. Pilot symbols must number at least
`taps+2` per block. Code bits must divide
into complete QPSK symbols across the requested blocks. The known-bit and CRC
allocation must leave a nonempty payload. Invalid geometry, nonfinite samples,
zero pilot energy and rank-deficient training are rejected.

Each result includes the final codeword and payload, acceptance/CRC/syndrome,
the channel coefficients in physical and normalized units, the solver state,
and the work audit. DARIA's `decision_values` are bipolar relaxed-bit values;
Rebecca's are a posteriori LLRs. `decision_value_kind` identifies that
convention. DARIA has `posterior_llrs = nothing`. Rebecca's `soft_bits` are
the feedback values used in the second channel solve, while its final
decisions use the final a posteriori LLRs.

## Decode sample files

CSV sample files have a `real,imag` header and one complex sample per row.
`save_samples` and `load_samples` use this format. Blocks, including their
guard observations, are concatenated in transmission order.

```bash
julia --project=. scripts/decode.jl results/demo/received.csv \
  --config configs/default.toml --out results/decoded
```

The CLI runs all three receivers by default. To run IRIS-BP alone:

```bash
julia --project=. scripts/decode.jl results/demo/received.csv \
  --receiver iris_bp --out results/iris_decoded
```

`compare_receivers` also includes IRIS-BP as `result.iris`; pass
`include_iris=false` to run the original pair. IRIS-BP's CLI output includes
`iris_bp_channel_folds.csv` with the complete three channel fits per block.

The decoder writes each payload as a bit string, each estimated channel as
CSV, and a TOML acceptance summary. It reports no payload BER for unknown
received data. The CSV configuration must describe the transmitter's actual
code, training permutation, block geometry and channel memory.

## Verification and limits of the example

The tests cover unmodified source hashes, the original full-size LDPC graph,
QPSK/known-bit mapping, CRC rejection of a wrong but parity-valid word,
linear-convolution boundaries and the retained channel tail. They check the
time-domain operator and complex adjoints, bit derivatives against independent
sample sums, channel LLRs against a dense calculation, and the coupled channel
solve against an independently assembled dense system. The feedback is
compared directly with the locked original helper functions, including their
±50 clipping. Schedule audits check message retention, the mandatory second
solve, DARIA's persistent parity state and numerical non-increase checks.

`results/rebecca_daria_julia_tests.log` records the current full suite;
`results/iris_demo/summary.toml` retains the saved-sample demonstration.
`provenance/verification.json` records the verified test count and saved-sample
round trip. `sha256sum -c SHA256SUMS` checks the packaged source snapshot.
The demo is one simulated frame. Its error count and CRC outcome do not
establish a BER curve or measured-channel performance.

Source layout:

- `src/waveform.jl`: code/pilot mapping, direct QPSK transmission and channel simulation.
- `src/observation.jl`: training estimate, scaling, direct time-domain maps and temporal prior.
- `src/receivers.jl`: DARIA entry point and exact fast-full schedule around the preserved update operators.
- `src/optimized_*.jl`: solve-owned buffers, allocation-specialized objectives and sparse channel operations.
- `src/fast_channel_geometry.jl` and `src/bit_pattern_cache.jl`: direct channel structure and reusable bit-quadratic structure.
- `src/decode_*_speed.jl`: retained channel storage and shared bit-block evaluation.
- `src/iris_bp.jl` and `src/iris_kernels.jl`: persistent IRIS-BP schedule, causal channel fits and interference likelihoods.
- `src/iris_bp_speed.jl`: shared compact incidence and contiguous IRIS message updates.
- `src/rebecca_julia_speed.jl`: compact graph traversal with Rebecca's native clipping and message diagnostics.
- `vendor/`: unchanged current numerical sources and reference feedback helpers.
- `provenance/`: original paths, hashes, current OFDM p05 configuration and transfer record.

Terminology evidence is recorded in `provenance/terminology.md`; the receiver
names are the existing user-requested project names. No algorithm name was
created for this waveform transfer.
