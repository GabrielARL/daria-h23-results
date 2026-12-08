# Terminal authenticated-anchor result

Status: **authenticated anchor passed both user speed gates; campaign not
launched by this experiment**.

This result is an internal Route-3 approximation diagnostic.  It is not exact
REBECCA, not the retained RED-SP Route-2 receiver, and not BER evidence.

## Authenticated Red anchor

After the exact fused implementation remained above the speed threshold, the
pre-registered anchor was executed once from the frozen source closure:

```text
p05, Red 1, hydrophone 1, 10 dB, frame 36, 2,024 payload bits
max_outer=80, one D-root sweep and one analytical channel step per outer
one Julia/BLAS/FFTW/OpenMP thread, pinned to logical CPU 0
```

A complete non-measured full-path warmup preceded three measured calls.  All
three calls certified syndrome zero, valid known bits and valid CRC, used 17
outer updates, and returned zero payload errors.  Timing was:

| Call | Time/frame | Time/1,000 payload bits | Allocated bytes |
|---|---:|---:|---:|
| 1 | 0.842031227 s | 0.4160233335 s | 405,821,544 |
| 2 | 0.985392851 s | 0.4868541754 s | 405,821,544 |
| 3 | 0.834649762 s | 0.4123763646 s | 405,821,704 |
| median | **0.842031227 s** | **0.4160233335 s** | — |

The strict `<2 s/frame` and `<1 s/1,000 bits` gates both passed.  Every
accepted update evaluated exactly 36,012 check messages.  The trace records
one multiplier initialization, zero resets, zero post-sweep residual passes,
and zero BP, min-sum, decoder-derivative or fallback calls.  The 23.2058416-s
warmup is not a latency measurement: it includes 22.208892353 s of
compilation.

The manifest records unchanged source and evidence hashes and a completed
three-call gate.  Truth was deserialized only after all selected payload,
trace, multiplier and raw timing artifacts were durable.  Evidence is under:

```text
/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runtime/experiments/rebecca_droot_single_sweep_approx_001/results/anchor_20261124T164651Z
```

Manifest, completion and scoring SHA-256 values are respectively
`b3365838eb048d109d40d1e39e7c47936e2c1170c5fa2609942eebf1e7bf2a98`,
`3ef3e055543fe36de2494fc0287c98d01a81a116437345614212e7d2334aa962`,
and `8820c5b6b7c3d00633196af15186849dba47f93f2581af1361bb5e987d6127df`.

This one disclosed, already-easy anchor establishes launch-speed eligibility,
not a BER or cross-channel accuracy result.  The separately controlled
apples-to-apples campaign remains the next gate.

## Verification

Command:

```text
julia --project=. --startup-file=no experiments/rebecca_droot_single_sweep_approx_001/test_droot_single_sweep_approx.jl
```

All 51 tests passed.  They cover:

- bit-for-bit one-sweep agreement with the retained `coordinate_sweep!` on a
  signed-check graph;
- exact zero-safe check moments against enumerated conditioned-check beliefs;
- the previous-belief degree field and nonzero `D_ii` root;
- deterministic multiplier retention over four outer updates with one
  initialization and zero resets;
- one actual small independent-QPSK physical-field and analytical-channel
  update with unchanged fixed noise variances; and
- absence of calls to the retained Route-2 implementation, normalized
  min-sum, decoder feedback, or a decoder entry point.

The tests do not require the one-sweep state to meet the exact `1e-7`
marginal-consistency gate and do not assert Bethe/CCCP monotonic descent.

## Protocol-scale synthetic timing

Command:

```text
env JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 \
  taskset -c 0 julia --project=. --startup-file=no \
  experiments/rebecca_droot_single_sweep_approx_001/benchmark_droot_single_sweep_approx.jl
```

The deterministic graph has 9,492 bits, 7,452 conditioned checks and 36,012
Tanner edges.  Twenty-one warmed repetitions gave:

| Kernel | Median | Min | Max | Warm allocation |
|---|---:|---:|---:|---:|
| coordinate sweep only | 16.314759 ms | 16.181067 ms | 16.532646 ms | 0 bytes |
| physical tangent field + sweep + state commit | 16.505260 ms | 16.387417 ms | 16.717081 ms | 0 bytes |

After 25 persistent synthetic outer updates, the diagnostic exact-tangent
marginal residual was `0.00447299888286`.  This nonzero residual is expected
and directly records the approximation being made.

One unrelated single-thread production Julia worker and the interactive
desktop were active.  The candidate was pinned to logical CPU 0; treat these
absolute times as a readiness diagnostic, not an idle-machine timing claim.
The measured update excludes acquisition, actual measured-channel energy
construction, and the analytical channel step.  Therefore it does not itself
establish either user speed gate.

## Synthetic verdict that authorized the anchor

The hot one-sweep and complete synthetic bit-outer kernels were allocation-free
and justified the single authenticated anchor above.  The actual full receiver
still allocated about 405.8 MB per measured call, primarily outside the
zero-allocation Tanner-edge sweep; this is a retained engineering diagnostic,
not a reason to alter the frozen passing algorithm before its campaign.

## Source identity

The consolidated runtime is not a Git checkout.  File SHA-256 values at this
terminal synthetic result are:

```text
fa25af5fcae4332fa93999236b5457ba1fe3415e6b93f1704ca1b8a654475e34  EXPERIMENT_CARD.md
0d99b9321ba9784bbccf56c2b9cc6bb13f55f88df39ffab23ab63c3ad8b21dc5  benchmark_droot_single_sweep_approx.jl
61f5af8908cb0f5401ec18faf58460fcd9f139ef97c76957cd0007c1048da047  droot_single_sweep_approx.jl
795102d0340ba7342bb70941a0e70d03ae38f082f6deb8918d901ca1b38b75d3  receiver_extension.jl
617b3be1c47d04ee0c859ec310fa8a4d28fb5220eacd5e93bd61916013f277eb  run_anchor.jl
a358633c5e125ce49cd6e58c6cb098ce91b2b016194858a929c9a2baab127a2a  synthetic_protocol_graph.jl
f4076e5e617d59a329017033dd1469c89f49a90ebf923ea63dac614510cd703d  test_droot_single_sweep_approx.jl
```

