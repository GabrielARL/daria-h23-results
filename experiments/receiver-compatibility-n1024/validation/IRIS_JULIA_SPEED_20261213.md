# IRIS-BP Julia optimization, 13 December 2026

The existing optimized IRIS-BP adapter now constructs carrier folds in one
pass, reuses the initial-response buffer during channel fitting, and evaluates
only the loss when the final gradient is not used. It retains the native
decoder, arithmetic order, update budgets, stopping tests, candidate selection
and returned histories. The frozen implementation and historical BER records
are unchanged. `CompatibleIRISAdapter.decode_variant` already defaults to the
optimized path; `optimized=false` still selects the native reference.

## What changed and why

- The native fold assignment searches the pilot list and coded-carrier list
  for each carrier. One pass records each carrier's first occurrence, then
  excludes pilots. This preserves duplicate/unsorted-list behavior while
  changing the work from quadratic to linear as the carrier count grows.
  The returned fold vector remains a native `Int` vector.
- A concrete per-symbol kernel vector replaces repeated `IdDict{Any,Any}`
  lookups. It is created within one decode, only after round-zero rejection.
  Existing modem locks continue to serialize reuse of each decoder state.
- A retained initial-response matrix replaces one matrix allocation per
  fold fit. Returned responses and histories remain independently owned;
  they are not views into scratch storage.
- The final damped-response check computes the same loss without computing
  a discarded gradient. The smoothness weight is computed once per edge,
  retaining the native edge/slot accumulation order.
- Compact, checked incidence storage is retained: `Int32` offsets, `Int16`
  received indices at N=1024, and `Int8` slots, with widening for larger
  grids. Hot loop indexing uses native `Int`; floating-point work remains
  `Float64`/`ComplexF64`. No blanket `Int64` or precision replacement is made.

The large runtime-sized arrays remain ordinary Julia heap arrays. Reuse, not
an assumed stack placement, removes temporary allocations. The existing
three-term `sum(values(terms))` already allocates zero bytes, so it is retained.
No reduction reassociation, `@fastmath`, replacement FFT, altered BP update,
or early-stop change is used to obtain a speed result.

## Correctness

All 5,938 Julia assertions pass: 3,663 kernel checks, 1,112 fold/problem
construction checks, 814 expanded code-rate checks, and 349 existing adapter
checks. The fold/problem and existing adapter suites also pass with
`--depwarn=error`. Six Python controller tests pass.

The expanded tests use deterministic synthetic frames with N=1024, five OFDM
symbols, n=10,200, and k=2550 or 5100. Both rates cover 250, 510 and 1530 known
pilot bits. Tests compare every returned candidate field, decoded word,
payload and BP scratch field exactly. They include both likelihood settings,
all three feedback updates, early acceptance, zero feedback, half-width-zero
delegation, unsorted/gapped carrier maps, index widening and retained-result
ownership. The earlier fixture defaults reproduce their pre-change hashes.

These are implementation checks, not rate-1/2 Red BER measurements. No full
BER campaign was launched and no paper curve was added by this optimization.

## Recorded-channel checks

Two additional authenticated rate-1/4 frames use N=1024, p05, H2, Red capture 1,
frame 1, at 0 and 18 dB. Each is replayed twice through each implementation.
Both checks preserve the complete candidate histories, selection decisions,
decoded words and stopping counts exactly. Helper and native source hashes
were checked against the current files; corrected-waveform hashes reproduce
the pinned references.

| SNR | BP iterations | Payload errors / 2024 bits | Native/current full-adapter median ms | Native/current allocated MB |
|---|---:|---:|---:|---:|
| 0 dB | 32 | 623 | 512.291 / 268.509 | 118.778 / 11.754 |
| 18 dB | 3 | 0 | 12.314 / 18.553 | 4.637 / 4.637 |

These timings compare the original native reference with the current adapter,
not the immediately preceding optimized version. The early-acceptance frame
is slower in both current-arm samples; no speed gain is claimed for it.
Two frames and two pairs per frame validate implementation behavior, not a
BER population or a general speed ranking. Both temporary diagnostic scopes
ended successfully; their Julia processes have exited.

Saved receipts are [0 dB](iris_speed_recorded_snr00_20261213.toml) and
[18 dB](iris_speed_recorded_snr18_20261213.toml). Their SHA-256 values are
`22bfdb3af3b911b1c9e77f0fb63fc2b944f7e730fed62ca50fe1a0af24b6b6a8`
and `033db9cf3968651ea15dba5125c669eddc82e9ea45b669f15dc0ca078ad1549b`,
respectively.

## Complete-adapter timings

Julia 1.12.6, Haswell CPU, one Julia thread and one BLAS thread. Each condition
uses two warm calls per arm, then six triplets covering all six arm orders.
Arms have separate modems, context caches and BP scratch. GC runs before each
triplet. No timed sample contains compilation. Measurements cover the native
OFDM front end, feedback/channel fitting, BP, histories and payload extraction;
code/layout construction and module loading are excluded.

The comparison separates the immediate pre-change optimized implementation
from the original native implementation. Times are median milliseconds;
allocated MB are cumulative Julia bytes per decode divided by 1,000,000, not
resident memory.

| Rate | Synthetic case | Likelihood | Previous optimized ms | Current ms | Native ms | Previous/current allocated MB |
|---|---|---|---:|---:|---:|---:|
| 1/4 | Early acceptance | legacy | 7.227 | 6.329 | 7.835 | 3.036 / 3.036 |
| 1/4 | Early acceptance | pilot variance | 10.033 | 6.906 | 9.248 | 4.637 / 4.637 |
| 1/4 | Three updates | legacy | 159.647 | 179.818 | 430.603 | 12.151 / 10.152 |
| 1/4 | Three updates | pilot variance | 168.847 | 155.996 | 449.699 | 13.752 / 11.753 |
| 1/2 | Early acceptance | legacy | 8.321 | 6.727 | 8.407 | 3.078 / 3.078 |
| 1/2 | Early acceptance | pilot variance | 12.333 | 10.126 | 11.726 | 4.680 / 4.679 |
| 1/2 | Three updates | legacy | 283.116 | 257.416 | 551.183 | 12.256 / 10.258 |
| 1/2 | Three updates | pilot variance | 219.517 | 190.001 | 496.811 | 13.857 / 11.859 |

All three-update cases execute 45 fits, 360 accepted channel steps and 32 BP
iterations in every arm; they reject identically. Early cases accept at round
zero and recover their synthetic payloads exactly. These outcomes exercise
the implementation paths, not decoding improvement.

Three-update allocation decreases by approximately 2.0 MB and 286 allocation
events per decode relative to the already optimized version. The original
native reference allocates about 117--119 MB in those cases. Early-acceptance
allocation is essentially unchanged.

The initial quarter-rate legacy stress comparison is unfavorable and highly
variable: current times range from 132 to 474 ms, previous optimized from 142
to 258 ms, and native from 345 to 941 ms. Its negative result is retained in
the table and raw receipt; it is not removed from the comparison.

A targeted repeat preserves that first result and measures another 18
balanced triplets of the same quarter-rate legacy case. Previous/current
medians are 208.329/211.253 ms (0.986 times), with current faster in 8 of 18
pairs. This does not establish a speedup for that condition. Its allocation
still falls from 12.151 to 10.152 MB (16.45%), with 286 fewer allocation events.
The half-rate feedback cases in the eight-condition run are 1.100 and 1.155
times faster than the earlier optimized implementation (283.116 to 257.416 ms
and 219.517 to 190.001 ms); their allocated bytes decrease by 16.3% and 14.4%,
respectively.

One-pass fold construction alone is 27.9, 40.9 and 101.3 times faster in the
bounded N=1024, 2048 and 4096 microbenchmarks, respectively, with exactly the
same output. Those factors are not complete-receiver speedups.

## Allocation and type checks

For N=1024 and five synthetic blocks, both likelihood settings give zero
warmed heap bytes per call for the objective/gradient/curvature kernel, final
loss-only kernel, likelihood kernels, effective-soft update and existing
workspace getter. The corresponding allocating native objective uses a median
99,072 bytes and native likelihood construction 83,096 bytes per call in this fixture.
All 48 operation/fixture combinations have concrete inferred return types
equal to their actual return types. Workspace array identities remain fixed.

Both native and one-pass fold construction allocate 8264 bytes for the owned
fold vector. The existing compact incidence arrays contain 13,268 payload
bytes per symbol, compared with 57,096 bytes if all three arrays used `Int64`.
That compact storage predates this revision and is not counted as a new gain.
Zero temporary allocation does not establish stack allocation or lower peak
RSS. Public responses and history snapshots still allocate owned arrays.

## Reproduction and evidence

Run from `experiments/receiver-compatibility-n1024`:

```sh
bash run_julia.sh --depwarn=error iris_speed_test_kernels.jl
bash run_julia.sh --depwarn=error iris_speed_test_geometry.jl
IRIS_SPEED_RATES_RECEIPT=/fresh/path/rates.toml bash run_julia.sh --depwarn=error iris_speed_test_rates.jl
IRIS_SPEED_RECEIVER_RECEIPT=/fresh/path/receiver.toml bash run_julia.sh --depwarn=error iris_speed_test_receiver.jl
IRIS_SPEED_BEFORE_ROOT=/path/to/preserved-before IRIS_SPEED_REVISION_BENCHMARK_RECEIPT=/fresh/path/benchmark.toml bash run_julia.sh --depwarn=error iris_speed_revision_benchmark.jl
IRIS_SPEED_BEFORE_ROOT=/path/to/preserved-before IRIS_SPEED_REVISION_FOLLOWUP_RECEIPT=/fresh/path/followup.toml bash run_julia.sh --depwarn=error iris_speed_revision_followup.jl
IRIS_SPEED_ALLOCATION_RECEIPT=/fresh/path/allocations.toml bash run_julia.sh --depwarn=error iris_speed_allocation_audit.jl
python3.11 -B validate_iris_julia_speed.py --check
```

The final command authenticates the five saved benchmark, allocation and
synthetic-receiver receipts without launching Julia. The two recorded-channel
receipts above are separate checks. Reproduce either recorded check with a
new output path:

```sh
bash run_julia.sh --depwarn=error benchmark.jl --family iris --variant iris_bp --pilot p05 --hydrophone 2 --capture 1 --snr 0 --frame 1 --repetitions 2 --output /fresh/path/recorded_snr00.toml
bash run_julia.sh --depwarn=error benchmark.jl --family iris --variant iris_bp --pilot p05 --hydrophone 2 --capture 1 --snr 18 --frame 1 --repetitions 2 --output /fresh/path/recorded_snr18.toml
```

The before directory contains the pre-edit helpers and unchanged source cache
from commit `e04eb25`; benchmark receipts record each helper's exact SHA-256.
The local preserved directory and raw receipts are under
`/home/gabiel/Documents/GitHub/JadeJcade-runs/iris-julia-opt-20261213-TcJEeQ/`.
Historical validation files remain untouched. No commit or push is included.

The seven-entry terminology ledger retains the approved IRIS-BP name and six
existing literature terms. It passes against corpus manifest
`255f4aece68bd073d16381e9832403ca826ac536d91e5984516e2e4478ac5b6f`;
four existing PDFs remain unavailable to text search. No new receiver name or
algorithmic terminology is introduced.
