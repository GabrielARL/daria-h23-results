# Robust pilot-temporal candidate validation

Candidate `R3-PILOT-TEMPORAL-ROBUST-MAJOR-RED-H1-001` passed its independent
implementation suite on 2026-12-01. This is an implementation-correctness
result only. It is not a replay result or evidence that the candidate matches
the historical DARIA performance curve.

## Frozen identities

- Experiment card: `EXPERIMENT_CARD.md`
  - SHA-256: `7f6e3b4198021ef8576ab4dda0d906265561755879859eca3347b13b72e6bb9a`
- Candidate source: `robust_pilot_temporal_parity_admm.jl`
  - SHA-256 before and after the successful test:
    `ea74cf2fa57bf2d2fc4b3ac12b7e01c7ec4958a03052d148c79a44a9bb730ce2`
- Implementation notes: `IMPLEMENTATION.md`
  - SHA-256: `73cf6716539302caccfb3e26d435ac302b2c79f36955a45fce040b13843eb6a8`
- Immediate parent source:
  `../pilot_temporal/least_squares_pilot_temporal_parity_admm.jl`
  - SHA-256: `d4740617612e63c1cfcb6953058fbbb0ddd67624bec73d1d187c45667e6613c8`
- Independent test: `test_robust_pilot_temporal.jl`
  - SHA-256: `0826345322c792d0356deaa292a963111609a15771fd1d76e9de0c2e957aeea7`
- Direct successful process log: `test_robust_pilot_temporal.second-run.log`
  - SHA-256: `360ad10dd8a8f9f5a64715d0946d816d1bd0fc26437d989675811700c3d8be01`

## Successful command and result

The stdout and stderr streams were redirected to the recorded log at process
invocation; the log is not a later transcription.

```bash
JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 \
/usr/bin/time -p \
/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia \
  --project=/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/rebecca-fast-full-red-h1-curve-001-a3/frozen/environment \
  --startup-file=no --history-file=no \
  work/daria-minimal-search-20261201/robust_pilot_temporal/test_robust_pilot_temporal.jl \
  > work/daria-minimal-search-20261201/robust_pilot_temporal/test_robust_pilot_temporal.second-run.log 2>&1
```

The process exited successfully with 416/416 checks passing in 58.74 seconds
of recorded wall time. The count comprises all 226 immediate-parent checks
plus 190 robust-specific checks:

- 52 scalar pseudo-Huber formula, derivative, tangent, dual, and infinite-scale
  checks;
- 13 literal complex objective checks with unequal observation variances and
  an explicit no-double-counting check;
- 33 independent weighted-bit finite-difference, dense-Hessian, Gershgorin,
  and nested-descent checks;
- 17 independent dense coupled-channel checks, including unweighted channel
  anchor and pilot-temporal prior, padding reset, frozen-weight KKT scope, and
  a nonzero refreshed nonlinear gradient;
- 15 checks of the two-refresh order and independently reconstructed bit-start
  and channel-start weights;
- 34 exact `delta=Inf` scientific-state comparisons with the immediate parent;
- 26 finite-value guards, fixed-bit checks, and deterministic three-update
  robust-solve checks.

Before the successful process, the fixed test source passed a recursive
`Meta.parseall` audit with no `Expr(:error)` or `Expr(:incomplete)` nodes.

## Preserved first-run failure

The first process reached and passed all 226 inherited checks plus the first
52 robust scalar checks, then stopped at a test-file parse error caused by a
multiline `@test` tolerance expression. It did not expose an implementation
failure. Both artifacts are preserved rather than overwritten:

- `test_robust_pilot_temporal.first-run.jl`
  - SHA-256: `9398d4a2586dc15f66477af48c2194cc977d432ffeac2d39cae421d7a299c5a7`
- `test_robust_pilot_temporal.first-run.log`
  - SHA-256: `22000904ad033e8ffd51016c3be2c4e26ccc5e44f2a79a0b7b130fcd5f07c58f`

The correction changed only the independent test syntax. The candidate source
remained at the frozen SHA-256 above throughout both processes.

## Audited boundary

Relative to the immediate parent, the active configuration changes only the
observation fit to pseudo-Huber with registered `delta=0.926`. The eliminated
weights are refreshed before the bit block and again after the bit update,
before the channel block. Each frozen-weight channel solve is exact only for
its quadratic tangent surrogate; its KKT certificate is not labelled as
stationarity of the nonlinear pseudo-Huber objective. The channel anchor and
pilot-derived temporal prior are not observation-weighted. The Route-3
variables, one simultaneous majorized bit update, persistent parity state,
exact parity-polytope projections, pilot-only temporal prior, zero frequency
smoothness, and absence of replay-noise metadata are unchanged.
