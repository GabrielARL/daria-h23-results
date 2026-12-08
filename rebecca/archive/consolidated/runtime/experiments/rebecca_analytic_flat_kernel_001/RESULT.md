# Exact analytic flat-kernel result

Attempt: `R3-REBECCA-ANALYTIC-FLAT-KERNEL-DIAGNOSTIC-001`

This is an implementation-only synthetic diagnostic.  It is not a frame
runtime, BER result, feasibility result, or Red campaign launch gate.

## Verification

Command:

```text
julia --project=. experiments/jade_awgn/test_bethe_cccp_analytic_flat_kernels.jl
```

Result: 40/40 tests passed.  The suite compares structured and exact
zero-field dense-fallback covariances, shifted and unshifted Hessian products,
block-preconditioner actions, and PCG directions against the retained nested
implementation.  On the protocol-scale synthetic graph, ten repeated flat
Hessian products and ten repeated flat preconditioner applications each
allocated zero bytes after compilation.

## Warmed single-thread benchmark

Command:

```text
nice -n 10 taskset -c 0 julia --threads=1 --project=. \
  experiments/rebecca_analytic_flat_kernel_001/benchmark.jl
```

Environment: Julia 1.12.6, one Julia thread, ThinkPad L440 i3-4100M.  An
unrelated one-thread campaign remained active, so absolute timings are
contention-exposed.  Each nested/flat pair was measured in the same process.
Times are medians after warm-up.

| Kernel | Retained nested | Flat edge-aligned | Speedup |
|---|---:|---:|---:|
| Exact Hessian/preconditioner update | 17.316235 ms | 16.812854 ms | 1.0299x |
| Shifted Hessian product | 287.04084 us | 226.50560 us | 1.2673x |
| Block preconditioner | 260.76680 us | 193.39488 us | 1.3484x |
| PCG direction (one product in this synthetic state) | 917.127 us | 729.205 us | 1.2577x |

All four warmed operations allocated zero bytes for ten repeated calls in both
implementations.  The allocation improvement supplied by the new API is at
solver-entry scope: `FlatNewtonPCGWorkspace` retains the five vectors that the
current bound routine constructs afresh for every call.

The synthetic graph exactly contains 9,492 bits, 7,452 checks, and 36,012
edges; maximum bit and check degrees are 14; bit and check degree-square sums
are 407,292 and 200,098.  No recorded waveform or authenticated frame was
opened.

