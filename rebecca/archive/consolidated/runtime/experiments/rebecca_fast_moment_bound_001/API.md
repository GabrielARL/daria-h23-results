# Complete fast-moment bound API

Load the opt-in files inside `BetheCCCP` after the retained module:

```julia
Base.include(BetheCCCP,"bethe_cccp_analytic_flat_kernels.jl")
Base.include(BetheCCCP,"bethe_cccp_flat_schwarz_preconditioner.jl")
Base.include(BetheCCCP,"bethe_cccp_fast_moment_newton.jl")
Base.include(BetheCCCP,"bethe_cccp_fast_moment_newton_bound.jl")
```

Create the cache once for a graph and retain it across accepted CCCP outer
bounds:

```julia
cache = BetheCCCP.FastMomentNewtonBoundWorkspace(graph)
result = BetheCCCP.fast_moment_newton_bound!(
    lambda,base_field,graph,workspace;
    max_inner=80,
    history=10,
    gradient_tol=1e-8,
    deadline=deadline,
    accept_candidate=accept_candidate,
    acceptance_gradient_limit=2feasibility_tol,
    dual_evaluator=dual_evaluator,
    analytic_reference=dual_reference,
    fast_moment_cache=cache,
    warm_coordinate_sweeps=1,
)
```

`lambda` is updated in place only after an Armijo-accepted Newton proposal.
The caller's existing transactional outer guard still decides whether to copy
that vector into the persistent coupled state.

Setting `max_inner=1` performs at most one Armijo-accepted Newton update and
then normally returns `:iteration_limit`. This is an exact inner update, but it
does not relax the outer `1e-7` marginal-consistency requirement. Therefore it
cannot be assumed to produce one accepted CCCP outer bound. Retaining a
multiplier after an outer rejection would change the current rollback
semantics and is outside this API.

The cache-owned `newton_trace` and `final_gradient` buffers are overwritten by
the next call; copy them only when a durable diagnostic is required.

