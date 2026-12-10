# OFDM REBECCA (fast-full): Julia implementation optimizations

This overlay applies the checked compact Tanner incidence and exact message
loops from `experiments/single-carrier` to the pinned OFDM **REBECCA
(fast-full)** implementation. It preserves the full K=1 channel, exactly two
robust temporal channel solves, the existing early exits within the 3+3 NMS
ceiling, alpha 0.8, clipped check messages, fixed-bit rules, retained messages,
diagnostics and certificates. Floating values remain `Float64`.

Bit IDs use signed `Int16` when they fit. The 43,350 edge IDs use signed
`Int32`; offsets additionally check that the final sentinel fits. Larger
graphs select checked wider storage. Static incidence is prepared outside each
decode. Every message state remains local to a fresh decode.

The native source is the exact compatibility-cache Git blob
`sources/rebecca/runtime/experiments/fix_fast_fullc_01/fullc_nms_2pass.jl`,
SHA-256 `037f55eb0d5b610a768730beeb2d1241c036a6e3898a432f160f6aa784baa990`.
Its files and original methods remain unchanged. The loader resolves its
CAJODE include path to the hash-verified vendored facade. Its campaign basis
loader's single `isdefined` guard uses `invokelatest` so it sees the module just
defined by `include_string` under Julia 1.12 world-age rules. Both loader
changes are outside numerical expressions. Installation derives
separate orchestration methods from that source and verifies the exact number
of initialization, sweep, rebase, problem-wrapper and observer call sites. The
two observer `native` fields expose the original raw NamedTuple, including its
object aliases, while the channel solve privately uses its workspace wrapper.
All remaining
front-end, stopping, history, output, locking and dynamic-scrubbing statements
are retained.

The optional shared DARIA overlay reuses numeric sparse-matrix conversion,
factor solve workspaces and typed buffers for the same OFDM channel system.
Its actual OFDM observation map is retained; the single-carrier causal FIR
pattern builder is not used.

From the repository root, with Julia 1.12 and the prepared shared environment:

```sh
julia --startup-file=no --threads=1 --project=experiments/single-carrier experiments/ofdm-julia-speed/rebecca/test.jl
julia --startup-file=no --threads=1 --project=experiments/single-carrier experiments/ofdm-julia-speed/rebecca/test.jl --shared-channel
julia --startup-file=no --threads=1 --project=experiments/single-carrier experiments/ofdm-julia-speed/rebecca/benchmark.jl --shared-channel
```

Append `--benchmark` to the test command to run the same paired benchmark after
validation in one Julia process, reusing compilation. This does not reuse a
decoded message state or channel fit.

The reference loader needs FFTW, which is explicitly declared by the shared
environment. `--quick` restricts validation to p05 or the benchmark to three
paired repetitions. The normal test covers registered p025, p05 and p15 layouts
with both a generated coded waveform and a deterministic arbitrary waveform
that exercises all six sweeps. It compares all returned numerical arrays,
message fields, trace histories, audit counters and statuses using `isequal`.
Only `solve_seconds` and `decode_seconds_internal` are excluded. Inputs and
empty dynamic-state audits are checked after repeated calls. The p05
arbitrary-input observer additionally checks event field types, original
object aliases and event-time numerical snapshots. Cold warm-ups use
the source's configurable 120-second deadline. Subsequent validation and all
measured calls use the unchanged five-second default and compare statuses.

The benchmark uses seven alternating warmed pairs of fresh complete prepared
decodes on each of two synthetic p05 inputs. It includes the native
waveform-to-model front end, initialization, solves, messages, tracing,
validation and scrubbing. Compilation and static plan/incidence preparation
are excluded. `results/benchmark_*.toml` records both paired samples, allocation
counts, bytes, source/input hashes and the additional prepared-storage sizes.
These checks provide synthetic implementation evidence; they are not a Red
replay, a BER curve or a campaign promotion.

The recorded Julia 1.12.6 shared-channel run passed **111 checks** with
`--depwarn=error`, including observer compatibility. Both receivers completed
every validation and measured call within the unchanged five-second deadline.
Seven alternating warmed pairs gave these complete-decode medians on the
shared Haswell workstation, with one Julia and one BLAS thread:

| Synthetic p05 input | NMS sweeps | Native time | Optimized time | Native bytes | Optimized bytes |
| --- | ---: | ---: | ---: | ---: | ---: |
| Generated coded waveform | 1 | 114.73 ms | 64.10 ms | 113,703,072 | 60,455,944 |
| Arbitrary waveform | 6 | 124.30 ms | 70.20 ms | 113,703,808 | 60,456,648 |

These combined message/channel results include an additional prepared compact
graph of 331,700 bytes and native parity metadata of 1,953,616 bytes per plan.
The [validation receipt](results/tests_shared.toml),
[paired benchmark receipt](results/benchmark_shared.toml) and
[strict test log](results/test_shared.log) record the exact hashes, inputs,
samples and comparison boundary. [CHECKSUMS.sha256](CHECKSUMS.sha256) inventories
the five source/documentation files and these three final artifacts. Absolute
latency can vary with other host activity.

Minimal API:

```julia
include("experiments/ofdm-julia-speed/rebecca/OfdmRebeccaJuliaSpeed.jl")
native = OfdmRebeccaJuliaSpeed.load_native()
# Prepare native registered plan through native.prepare_registered_plan(...).
context = OfdmRebeccaJuliaSpeed.install!(native)
OfdmRebeccaJuliaSpeed.prepare!(context, plan)
result = OfdmRebeccaJuliaSpeed.decode_prepared(context, plan, waveform;
    noise_power=noise_power)
reference = native.decode_prepared(plan, waveform; noise_power=noise_power)
```

For channel-buffer reuse, include `../daria/OfdmDariaJuliaSpeed.jl`, construct
`channel = OfdmDariaJuliaSpeed.install!(native.S2)`, and pass
`channel_overlay=channel` to the REBECCA installation call. Installation occurs
once per native module; repeated decoding reuses only the prepared geometry.

Other REBECCA variants retain their existing compatibility adapters and source:
the physical Gaussian/SP and exact Bethe/CCCP, analytic, coordinate, Anderson,
L-BFGS, fast-moment and D-root variants do not receive a new speed claim from
this work. Their operators differ from this NMS receiver. The physical-point
NMS route could reuse this incidence strategy, but it has not been changed or
benchmarked here. Existing Gaussian speed code already owns reusable dense
factorization buffers and caches incoming-edge tanh values. Archived source
closure loading is separate evidence from complete-decoder equivalence.
