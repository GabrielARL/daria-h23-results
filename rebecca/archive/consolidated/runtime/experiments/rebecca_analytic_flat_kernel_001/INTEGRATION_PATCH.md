# Suggested shared-source integration (not applied)

The implementation is opt-in in
`experiments/jade_awgn/bethe_cccp_analytic_flat_kernels.jl`.  The smallest
include/export change is:

```diff
--- a/experiments/jade_awgn/bethe_cccp.jl
+++ b/experiments/jade_awgn/bethe_cccp.jl
@@
        coordinate_check_messages, analytic_sp_newton_bound!,
+       FlatAnalyticKernelCache, FlatAnalyticDualHessianWorkspace,
+       FlatNewtonPCGWorkspace, update_flat_analytic_dual_hessian!,
+       flat_pcg_newton_direction!,
@@
 include("bethe_cccp_analytic_newton.jl")
+include("bethe_cccp_analytic_flat_kernels.jl")
```

The solver-side substitution is deliberately left to the concurrent exact
solver integration:

```julia
kernel_cache = FlatAnalyticKernelCache(graph)
hessian = kernel_cache.hessian
pcg = kernel_cache.pcg

update_flat_analytic_dual_hessian!(hessian,workspace,graph,coordinate)
cg = flat_pcg_newton_direction!(pcg,gradient,graph,hessian;deadline)
direction = pcg.direction
```

The overloaded `dual_hessian_product!` and `apply_dual_preconditioner!` methods
mean the retained generic PCG routine also accepts the flat Hessian directly.
For entry-scope allocation reuse, retain one `FlatAnalyticKernelCache` per graph
instead of constructing it inside each bound call.

