# Symmetric Schwarz diagnostic result

## Verdict

Rejected for speed.  The exact palindromic local Schwarz sweep reduced the
late-tolerance outer PCG product count by 5.21x, but each preconditioner
application was expensive enough that total PCG time became 1.54x slower than
equal-additive Schwarz.  No Red frame was read, no receiver was integrated,
and no campaign was launched.

## Correctness

The focused suite passed 316 of 316 checks.  It materialized the shifted
Hessian and preconditioner on randomized small graphs, verified symmetry and
strictly positive eigenvalues, compared the exposed Hessian product with the
dense matrix, checked positive residual quadratics, and measured zero bytes
allocated by a warmed preconditioner application.

For the compact two-family construction, with shifted Hessian `A`, exact
check-block inverse `C`, and exact bit-block inverse `D`, the applied operator
is

```text
B = C + (I - C*A) * D * (I - A*C).
```

It is symmetric because the right factor is the transpose of the left factor,
and it is positive definite because `C` is positive definite while the second
term is positive semidefinite.

For the local sweep, each exact local correction has error propagator
`Q_j = I - P_j*A`, an orthogonal projection in the `A` inner product.  The
palindromic check--bit--check order makes the full error propagator
`E = F^*_A F`.  Because the local check spaces already span all Tanner-edge
coordinates, the induced inverse `(I-E)*A^-1` is symmetric positive definite.

## Protocol-scale measurements

The primary late-tolerance shared-bit stress measurement used the recorded
protocol-scale structure and the unchanged inexact-Newton stopping policy.
All three rows came from the same warmed, CPU-pinned invocation:

| Preconditioner | Outer products | Median PCG time | Warm allocation |
|---|---:|---:|---:|
| Check only | 129 | 77.017 ms | 0 bytes |
| Equal additive check+bit | 99 | 79.433 ms | 0 bytes |
| Palindromic local check-bit-check | 19 | 122.233 ms | 0 bytes |

Thus the local sweep achieved `99/19 = 5.21x` product reduction but only
`79.433/122.233 = 0.65x` time speed, i.e. it was 1.54x slower.

On the ordinary deterministic state, the corresponding counts were 5 and 2,
but time changed from 5.576 ms to 12.895 ms, making the local sweep 2.31x
slower there as well.

The compact two-family operator also failed: on the same late-tolerance stress
state it reached the 200-product PCG cap with a residual above target and took
about 373 ms in the completed diagnostic invocation.  Its two hidden Hessian
products per preconditioner call make its effective work still larger.

## Reproduction and API

Run the focused proof tests with:

```bash
taskset -c 1 julia --project=. --startup-file=no \
  experiments/jade_awgn/test_bethe_cccp_symmetric_multiplicative_schwarz.jl
```

The isolated implementation is
`experiments/jade_awgn/bethe_cccp_symmetric_multiplicative_schwarz.jl`.
After including the flat analytic kernels and this file, integration would be:

```julia
h = FlatAnalyticDualHessianWorkspace(graph)
update_flat_analytic_dual_hessian!(h, workspace, graph, coordinate)
p = FlatAnalyticSymmetricSweepSchwarzWorkspace(graph, h)
update_flat_symmetric_sweep_schwarz!(p, graph)
pcg_newton_direction!(direction, gradient, graph, p,
    residual, preconditioned, search, product; deadline)
```

The standard `dual_hessian_product!` method delegates to the unchanged flat
Hessian, so the Newton system is identical.  The method is intentionally not
included in the shared module because it failed the time gate.

