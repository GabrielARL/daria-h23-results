# REBECCA flat Schwarz speed diagnostic 001

## Purpose and claim boundary

This is a synthetic, protocol-scale kernel diagnostic for the exact analytic
REBECCA Newton system. It compares the retained flat check-block PCG
preconditioner with an exact bit-plus-check additive Schwarz preconditioner.
It is not a Red-channel run, a decoded frame, a BER result, or evidence that
REBECCA passes the two-second frame gate.

The objective, analytic Hessian-vector product, Newton forcing rule, and final
acceptance oracle are unchanged. Only the inverse approximation used inside
PCG changes.

## Fixed follow-on rule

For the next authenticated anchor, the candidate is fixed before that run to

```julia
check_weight = 1.0
bit_weight = 8.0
```

The ratio is the first tested positive bit weight that reached the four-product
plateau in the deterministic late-Newton diagnostic. It must not be retuned
from the anchor result. Both weights are positive, so the weighted sum of the
two symmetric positive-definite exact local inverse families remains a valid
PCG preconditioner.

## Synthetic problem

- Bits: 9,492
- Checks: 7,452
- Tanner edges: 36,012
- Maximum bit and check degree: 14
- Graph constructor: `synthetic_protocol_graph.jl`
- Late state: deterministic shared-bit-coupling construction
- Gradient scale: `1e-4`
- Resulting `maximum(abs, gradient)`: `6.509914354e-05`
- Production PCG relative tolerance: `8.068404027e-03`

## Commands and environment

Working directory:

```text
/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runtime
```

Test command:

```bash
taskset -c 0 env JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 julia --startup-file=no --project=. experiments/jade_awgn/test_bethe_cccp_flat_schwarz_preconditioner.jl
```

Benchmark command:

```bash
taskset -c 0 env JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 julia --startup-file=no --project=. experiments/jade_awgn/benchmark_bethe_cccp_flat_schwarz_preconditioner.jl
```

- Julia: 1.12.6
- Kernel: Linux 6.8.0-149-generic x86-64
- CPU: Intel Core i3-4100M at 2.50 GHz, two cores/four hardware threads
- Julia threads: 1
- BLAS threads: 1, also enforced by `BLAS.set_num_threads(1)`
- CPU affinity: logical CPU 0
- Timestamp for environment capture: `2026-11-25T00:11:55+08:00`
- The runtime tree has no available Git identity; the hashes below are the
  source identity.

The host was not quiesced. An unrelated single-thread JunaV2 production job
was active on logical CPU 3, and ordinary desktop/background services remained
active. A separate Schwarz diagnostic seen earlier on CPU 1 had exited before
the pinned measurement. Therefore the paired within-process comparison is the
useful result; the millisecond values are not isolated-machine limits.

## Source hashes

SHA-256:

```text
3dded9d54a83b52177862d8983d6ff8aa5f8f4d38cf4fb57375583ad9bafd655  experiments/jade_awgn/bethe_cccp_flat_schwarz_preconditioner.jl
c72cbe3f7dd2bff7cd2d079f38f077b34857f1e2feb2cdf443fef1da79b2c8b3  experiments/jade_awgn/test_bethe_cccp_flat_schwarz_preconditioner.jl
d1bf78bf4534643506dc8a855085f864a8af1d1a2382be70452464349eb85555  experiments/jade_awgn/benchmark_bethe_cccp_flat_schwarz_preconditioner.jl
9b9ee90a52cc42689040e6d3083cfc18015f883dd5802d2a1242a519f25493a6  experiments/jade_awgn/bethe_cccp_analytic_flat_kernels.jl
9b63d3ed867685dcffc3d702aabc26c773a83239490e7e205c1670bac6f23655  experiments/jade_awgn/bethe_cccp.jl
a9b8a2994300be6446f5d28c305b47f7ec01e7af4068991243027ce39c452cce  experiments/jade_awgn/bethe_cccp_newton.jl
0406581cbc6760febd6b529d732fcc3e8506923c71a8e737841fa1e29ab4b2ba  experiments/jade_awgn/bethe_cccp_coordinate.jl
0d7c3ce1b7e63873e4ca46eb931a8db62e33056c094f3be1d0fd718e29db76c1  experiments/jade_awgn/bethe_cccp_analytic_newton.jl
25e3f9700867a6ff1acc4f931f7e63e29b4a305b784e20b6e8c8928062ee0cdc  experiments/jade_awgn/bethe_cccp_fast_moments.jl
9f056901b6f32577734678a40a06b4f85ce4fe5d5b1734232fbf3e7103fff747  experiments/jade_awgn/bethe_cccp_fast_lbfgs.jl
e105f5d975180cc33fa093364e0fdb655d50e6782cf4423fefa9c242276284c6  experiments/jade_awgn/bethe_cccp_anderson.jl
7a8555a275d3d13483c98138a2265e210875eec069dc40842d2a27360f1bca97  experiments/rebecca_analytic_flat_kernel_001/synthetic_protocol_graph.jl
7ea80a1fc1d0d46aa81b91eb4dfb4a2848b77e74588d72c7208a9a37d4930f54  Project.toml
1e3425a79d2a87ad306e69f5277e37549eeb5727e38b14b7d002cc0448ba0fcc  Manifest.toml
```

