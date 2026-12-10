# IRIS-BP OFDM Julia speed overlay

This opt-in overlay preserves the archived IRIS ICI candidate's model, channel steps, line searches, three held-out folds, persistent BP messages, eight-iteration BP-call limits, certificates and round selection. The native candidate remains the default.

The implementation reuses fit and effective-soft buffers, computes curvature once per fixed-soft channel fit, and replaces the likelihood's repeated search over every carrier with a cached list of contributing received rows. Compact indices describe that list; channel values and decoder messages retain their original precision. Reverse incidence follows the original active-carrier/response-slot order, including inactive/DC gaps and FFT boundaries. Native BP is unchanged in this OFDM overlay.

`IRISOFDMJuliaSpeed.jl` accepts the native OFDM problem and soft-information tuples. `ReceiverOverlay.jl` loads the shared hash-pinned IRIS source into an isolated runtime, clones only the ICI candidate's AST, and substitutes exactly two channel-kernel calls. Its workspace cache belongs to one candidate invocation. Returned responses, histories and effective-soft arrays retain independent ownership.

## Reproduce

From the repository root, materialize the pinned shared source package first:

```sh
python3.11 experiments/single-carrier/prepare_sources.py
julia --startup-file=no --threads=1 experiments/ofdm-julia-speed/iris/test.jl
julia --project=experiments/single-carrier --startup-file=no --threads=1 experiments/ofdm-julia-speed/iris/test_receiver.jl
julia --project=experiments/single-carrier --startup-file=no --threads=1 experiments/ofdm-julia-speed/iris/benchmark.jl
```

The first command uses the public Git-source pins maintained by the single-carrier package. Receiver integration uses that package's Julia environment and its shared JadeJcade LDPC/Modulations/FFTW dependencies. It does not modify their source. The standalone channel-kernel tests require only Julia standard libraries.

To use the integration, construct the modem/code/layout objects using `IRISOFDMReceiverOverlay.Runtime` and invoke:

```julia
include("experiments/ofdm-julia-speed/iris/ReceiverOverlay.jl")
using .IRISOFDMReceiverOverlay
native = candidate(modem, code, layouts, observations; payload_nbits)
optimized = candidate(modem, code, layouts, observations; payload_nbits, optimize=true)
```

These candidate inputs are synchronized OFDM carrier-domain branch observations, the same boundary used by the archived ICI candidate. Acquisition, synchronization and waveform replay are outside these benchmarks. The fixture uses the unchanged native code construction, CRC, pilot placement and layout methods. It supplies deterministic synthetic adjacent-carrier coupling and noise.

`test.jl` checks native equivalence for one-/three-diagonal responses, varying carrier-grid sizes, unsorted active lists, inactive/DC gaps, both likelihood scalings, every held-out fold and several data caps; it also checks target exclusion and returned-array ownership. `test_receiver.jl` compares every returned field and all native BP scratch fields through early acceptance, all three feedback updates, and half-width-zero delegation to the native one-tap conformance path.

The benchmark alternates twelve warmed native/optimized pairs. Code/layout preparation and compilation are excluded; complete candidate calls include their front end, channel-workspace preparation, BP, refits, result construction and complete returned histories. Standalone kernel measurements reuse prepared geometry and buffers. Timing data are implementation measurements on synthetic inputs, not BER results or measured replay throughput.

The source hashes are checked on load. Original source bytes are shared from `experiments/single-carrier/vendor/iris/reference/`; no duplicate original runtime or new blanket license is introduced here.

## Recorded validation

The recorded runs passed **2,372 checks**: 2,079 channel-kernel checks and 293 complete-candidate checks. The index-widening check uses a 40,000-carrier grid with only five active carriers. Both likelihood front ends preserve every returned candidate field and native BP scratch field.

The full 10,200-bit candidate measurements below use twelve alternating warmed pairs on Julia 1.12.6, with one Julia thread and one BLAS thread. Times are paired-run medians.

| Candidate case | Native | Optimized | Speedup |
| --- | ---: | ---: | ---: |
| Round-zero acceptance, legacy | 8.643 ms | 8.555 ms | 1.01x |
| Round-zero acceptance, pilot variance | 10.164 ms | 10.410 ms | 0.98x |
| Three feedback updates, legacy | 530.185 ms | 240.693 ms | 2.20x |
| Three feedback updates, pilot variance | 585.859 ms | 232.454 ms | 2.52x |

Round-zero acceptance remains approximately unchanged because those calls never enter the optimized channel kernels. Each feedback case executes 32 BP iterations, 45 channel fits and 360 accepted gradient steps. Both feedback fixtures are rejected by both implementations: legacy returns 529 payload errors and syndrome 3338; pilot variance returns five payload errors and syndrome 20. The accepted round-zero cases have zero payload errors. These are fixed workload and equivalence measurements.

Allocated bytes per feedback candidate fall from 116.63 MB to 11.63 MB for legacy and from 118.24 MB to 13.23 MB for pilot variance. Separate prepared-kernel measurements give 61.024 to 0.813 ms for five-symbol likelihood generation and 13.066 to 5.787 ms for a one-symbol three-fold fit. Prepared-kernel timings have a different setup boundary from complete-candidate timings.

The authoritative successful-run receipt is [results/benchmark.toml](results/benchmark.toml), including all paired samples, input hashes, exact-output flags and decoder outcomes. [validation.json](validation.json) records test counts and receipt hashes. The test logs are [results/tests.log](results/tests.log) and [results/receiver_tests.log](results/receiver_tests.log). [results/benchmark.log](results/benchmark.log) is explicitly a summary reconstructed from the authoritative TOML; an older interrupted process appended to the original raw capture, which was retained locally. All three recorded commands exited zero.
