# REBECCA analytic flat-kernel diagnostic

- Attempt ID: `R3-REBECCA-ANALYTIC-FLAT-KERNEL-DIAGNOSTIC-001`
- Classification: implementation-only diagnostic; not a receiver route and not
  a campaign authorization.
- Objective: unchanged retained Bethe/CCCP objective.
- Solver: unchanged exact analytic Newton--PCG arithmetic and stopping rules.
- Permitted implementation change: replace per-check hot-path vectors by
  edge-aligned contiguous buffers, avoid materializing structured covariance
  blocks, and reuse the five PCG work vectors.
- Dense fallback: retained exactly for zero-field checks and numerically unsafe
  Sherman--Morrison blocks.
- Inputs: synthetic Tanner graph only.  It matches the recorded protocol-scale
  dimensions (9,492 bits, 7,452 checks, 36,012 edges), maximum degrees (14),
  and the bit/check degree-square totals (407,292 and 200,098).  No Red
  waveform, authenticated frame, or result artifact may be opened.

## Gates

1. Check covariance, Hessian products, block-preconditioner applications, and
   PCG directions agree with the retained nested implementation to numerical
   precision on structured and dense-fallback cases.
2. Repeated structured Hessian products and preconditioner applications allocate
   zero bytes after compilation.
3. Report median per-call time and allocation counts for both implementations
   on the synthetic protocol-scale graph.
4. Do not claim decoder BER, feasibility, frame latency, or campaign readiness
   from this kernel-only diagnostic.

