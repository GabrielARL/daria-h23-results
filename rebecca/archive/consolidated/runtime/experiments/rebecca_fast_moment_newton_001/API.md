# Fast-moment Newton kernel API

The implementation is opt-in. Load these files inside `BetheCCCP`, after the
retained module:

```julia
Base.include(BetheCCCP,"bethe_cccp_analytic_flat_kernels.jl")
Base.include(BetheCCCP,"bethe_cccp_flat_schwarz_preconditioner.jl")
Base.include(BetheCCCP,"bethe_cccp_fast_moment_newton.jl")
```

Construct all reusable storage once:

```julia
cache = BetheCCCP.FastMomentNewtonWorkspace(graph)
dual = BetheCCCP.DualWorkspace(graph; bit_diagonal)
gradient = zeros(length(graph.edge_bits))
```

For the ordinary dual:

```julia
result = BetheCCCP.fast_moment_newton_direction!(
    cache,gradient,lambda,base_field,dual;deadline=Inf)
direction = cache.pcg.direction
```

For the centered numerical representation:

```julia
result = BetheCCCP.fast_centered_moment_newton_direction!(
    cache,gradient,lambda,base_field,dual,reference;deadline=Inf)
```

`result` reports the dual value, PCG status, iterations/products, residual and
tolerance, and the safe/fallback check counts. The Newton direction remains in
the reusable cache.

The lower-level direct-transfer API is:

```julia
BetheCCCP.update_flat_analytic_dual_hessian_from_fast_moments!(
    cache.hessian,dual,cache.moments,graph)
```

Call it only after `fast_analytic_dual_value_gradient!` or
`fast_analytic_centered_dual_value_gradient!` has refreshed both `dual` and
`cache.moments` at the same multiplier vector. It does not reconstruct a
coordinate tree and does not recompute a parity partition or covariance.

`update_fast_moment_newton_hessian!(cache,dual)` additionally refreshes the
bit-block factors and restores the fixed additive-Schwarz weights to
bit:check = 8:1.

