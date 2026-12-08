# REBECCA

`runtime/` is a runnable JadeJcade package rooted at commit
`736c9150912e578a5283f3ba31fc7b7886263f7c`. The REBECCA files under
`runtime/experiments/` come from the authenticated
`RUN-REBECCA-RED-ANCHOR-01` v4 archive because those files were untracked in
the development checkout.

The algorithm closure is:

- `experiments/jade_awgn/bethe_cccp.jl` and `bethe_cccp_newton.jl`;
- `experiments/jade_red12/bethe_cccp_conditioning.jl`;
- `experiments/jade_red12/bethe_cccp_coupled.jl`;
- `experiments/jade_red12/bethe_cccp_physical.jl`;
- `experiments/jade_red12/bethe_cccp_receiver.jl`.

The receiver minimizes the temperature-one Bethe objective using a double-loop
CCCP belief update and an analytical channel update. Its channel model retains
the centre diagonal and its two adjacent diagonals of the complex
frequency-domain channel matrix. The public candidate
entry point is `BetheCCCPReceiver.decode_rebecca`; the retained profile sets
`penalty_beta=0.0` and `centered_dual=true`.

The exact faster entry point is `BetheCCCPReceiver.decode_rebecca_fast`. It
keeps the same objective, CCCP outer bound, Newton--PCG tolerances, channel
step, persistent multipliers and stopping certificate. It replaces enumerated
parity-pattern work inside Newton--PCG with exact analytic sum-product moments,
uses a diagonal-plus-signed-rank-one check covariance for linear-time Hessian
products and block preconditioning, and reuses its analytic workspaces across
outer updates.

The original v4 archive omitted one dependency of the centered-dual unit test.
`bethe_cccp_dual_diagnostic.jl` was recovered from its preserved diagnostic
archive and is identified separately in the code lock. It is test support, not
part of the six-file REBECCA algorithm closure.

The historical `provenance/CODE_SHA256SUMS` remains the immutable lock for the
consolidated v4 runtime. `provenance/FAST_ANALYTIC_SHA256SUMS` separately locks
the source, tests, experiment cards, paired benchmark harness, and Julia
environment for `R3-REBECCA-ANALYTIC-SP-NEWTON-SPEED-001`. This is a Route-3
inner-solver implementation snapshot. Its six-pair terminal comparison passed:
the fast receiver was faster in all six pairs, with median paired end-to-end
and solve speedups of 1.4263 and 1.4269, respectively, while returning the same
certified zero-error payload on the authenticated Red anchor. The human-readable
result and claim boundary are in
`runtime/experiments/rebecca_fast_exact_01/RESULT.md`. Verify the source lock
from this directory with:

```bash
sha256sum -c provenance/FAST_ANALYTIC_SHA256SUMS
```

No provenance file is listed in the new lock, so the checksum set does not
refer to itself.

Run all seven numerical preflight groups with:

```bash
tmpdir="$(mktemp -d)"
julia --startup-file=no --project=runtime \
  runtime/experiments/rebecca_red_anchor_01/run_preflight.jl \
  --out "$tmpdir/preflight"
```

The terminal v4 anchor evidence and original environment are preserved under
`evidence/` and `provenance/`. The anchor decoded one disclosed Red case with
zero payload errors, but it did not establish stationary convergence, estimate
BER, or authorize a curve. Replaying the original measured runner also needs
the external Red recording, historical comparator packages, and a clean
Sonique support checkout.
