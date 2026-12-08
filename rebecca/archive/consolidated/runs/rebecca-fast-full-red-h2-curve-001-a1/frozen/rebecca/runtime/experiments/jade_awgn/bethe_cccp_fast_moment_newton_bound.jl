# Opt-in full exact Newton--PCG bound solver using the fused fast-moment
# Hessian kernel.  Load after bethe_cccp_fast_moment_newton.jl.

const FastMomentNewtonTraceEntry = NamedTuple{
    (:iteration,:value,:gradient_norm,:shift,:step,:cg_iterations,
     :hessian_products,:linear_residual,:linear_tolerance,:cg_status,:status),
    Tuple{Int,Float64,Float64,Float64,Float64,Int,Int,Float64,Float64,Symbol,Symbol}}

"""
Reusable arrays for a complete exact convex CCCP-bound solve.

`newton_trace` is cache-owned and is overwritten by the next call.  Consumers
that must retain it across calls should copy it after the solve.
"""
mutable struct FastMomentNewtonBoundWorkspace
    graph::BetheGraph
    kernel::FastMomentNewtonWorkspace
    gradient::Vector{Float64}
    trial_gradient::Vector{Float64}
    exact_gradient::Vector{Float64}
    trial::Vector{Float64}
    newton_trace::Vector{FastMomentNewtonTraceEntry}
end

function FastMomentNewtonBoundWorkspace(graph::BetheGraph)
    edges = length(graph.edge_bits)
    trace = FastMomentNewtonTraceEntry[]
    sizehint!(trace,80)
    FastMomentNewtonBoundWorkspace(graph,FastMomentNewtonWorkspace(graph),
        zeros(edges),zeros(edges),zeros(edges),zeros(edges),trace)
end

@inline function _fast_bound_value_gradient!(gradient,lambda,base_field,
        graph::BetheGraph,workspace::DualWorkspace,
        moments::FastParityMomentWorkspace,reference::Nothing)
    fast_analytic_dual_value_gradient!(gradient,lambda,base_field,graph,
                                       workspace,moments)
end

@inline function _fast_bound_value_gradient!(gradient,lambda,base_field,
        graph::BetheGraph,workspace::DualWorkspace,
        moments::FastParityMomentWorkspace,reference)
    fast_analytic_centered_dual_value_gradient!(gradient,lambda,base_field,
                                                graph,workspace,moments,reference)
end

"""
Minimize one unchanged convex CCCP dual bound with exact fast parity moments,
direct flat Hessian assembly, fixed bit:check = 8:1 additive-Schwarz PCG, and
the retained Armijo and final legacy-pattern acceptance oracles.

The objective, `1e-4` Armijo constant, 60-backtrack cap, PCG forcing rule,
gradient threshold, candidate-acceptance threshold, and 80-Newton-step cap are
the same as `analytic_sp_newton_bound!`.
"""
function fast_moment_newton_bound!(lambda,base_field,graph::BetheGraph,
                                   workspace::DualWorkspace;
                                   max_inner,history,gradient_tol,deadline,
                                   accept_candidate=nothing,
                                   acceptance_gradient_limit=0.0,
                                   dual_evaluator=dual_value_gradient!,
                                   analytic_reference=nothing,
                                   fast_moment_cache=nothing,
                                   warm_coordinate_sweeps::Int=0)
    length(lambda) == length(graph.edge_bits) ||
        throw(DimensionMismatch("multiplier length"))
    length(base_field) == graph.n || throw(DimensionMismatch("field length"))
    max_inner >= 0 && history > 0 || throw(ArgumentError("invalid solver budgets"))
    isfinite(gradient_tol) && gradient_tol > 0 && !isnan(deadline) &&
        isfinite(acceptance_gradient_limit) && acceptance_gradient_limit >= 0 ||
        throw(ArgumentError("invalid solver tolerances"))
    0 <= warm_coordinate_sweeps <= 8 ||
        throw(ArgumentError("warm coordinate sweep count must lie in 0:8"))
    checked_reference = analytic_reference === nothing ? nothing :
        checked_dual_reference(analytic_reference,graph)
    if checked_reference === nothing
        dual_evaluator === dual_value_gradient! ||
            throw(ArgumentError("analytic reference required for a centered dual evaluator"))
    else
        dual_evaluator === dual_value_gradient! &&
            throw(ArgumentError("centered legacy evaluator required with analytic reference"))
    end

    cache = fast_moment_cache === nothing ?
        FastMomentNewtonBoundWorkspace(graph) : fast_moment_cache
    cache isa FastMomentNewtonBoundWorkspace && cache.graph === graph ||
        throw(ArgumentError("fast-moment solver cache belongs to another graph"))
    kernel = cache.kernel
    moments = kernel.moments
    gradient = cache.gradient
    trial_gradient = cache.trial_gradient
    exact_gradient = cache.exact_gradient
    trial = cache.trial
    trace = cache.newton_trace
    empty!(trace)

    warm_root_iterations = 0
    warm_check_messages = 0
    completed_warm_sweeps = 0
    if warm_coordinate_sweeps > 0
        # Safe-product evaluations intentionally do not maintain the retained
        # coordinate trees.  Synchronize once per bound, not once per value or
        # Hessian evaluation, before invoking the exact warm sweep.
        reset_coordinate_workspace!(moments.coordinate,graph,lambda) ||
            return (;status=:nonfinite,iterations=0,evaluations=0,
                analytic_evaluations=0,pattern_evaluations=0,
                gradient_norm=Inf,value=Inf,cg_iterations=0,
                hessian_products=0,newton_trace=trace,coordinate_sweeps=0,
                coordinate_root_iterations=0,coordinate_check_messages=0,
                warm_coordinate_sweeps=0,warm_coordinate_root_iterations=0,
                warm_coordinate_check_messages=0,analytic_check_messages=0,
                analytic_hessian_builds=0,materialized_at_lambda=false,
                final_gradient=gradient,fast_moment_safe_checks=0,
                fast_moment_fallback_checks=0,line_search_backtracks=0)
    end
    for _ in 1:warm_coordinate_sweeps
        sweep = coordinate_sweep!(lambda,base_field,graph,workspace.bit_diagonal,
                                  moments.coordinate;deadline)
        warm_root_iterations += sweep.root_iterations
        warm_check_messages += sweep.check_messages
        sweep.completed || break
        completed_warm_sweeps += 1
    end

    value = _fast_bound_value_gradient!(gradient,lambda,base_field,graph,
                                         workspace,moments,checked_reference)
    analytic_evaluations = 1
    pattern_evaluations = 0
    cg_iterations = 0
    hessian_products = 0
    line_search_backtracks = 0
    fast_moment_safe_checks = moments.safe_checks
    fast_moment_fallback_checks = moments.fallback_checks
    reported_value = value
    materialized_at_lambda = false
    result(status,iterations) = (;status,iterations,
        evaluations=analytic_evaluations+pattern_evaluations,
        analytic_evaluations,pattern_evaluations,
        gradient_norm=maximum(abs,gradient),value=reported_value,
        cg_iterations,hessian_products,newton_trace=trace,
        coordinate_sweeps=0,coordinate_root_iterations=0,
        coordinate_check_messages=0,
        warm_coordinate_sweeps=completed_warm_sweeps,
        warm_coordinate_root_iterations=warm_root_iterations,
        warm_coordinate_check_messages=warm_check_messages,
        analytic_check_messages=analytic_evaluations*length(lambda),
        analytic_hessian_builds=length(trace),materialized_at_lambda,
        final_gradient=gradient,fast_moment_safe_checks,
        fast_moment_fallback_checks,line_search_backtracks)
    (!isfinite(value) || !all(isfinite,gradient)) &&
        return result(:nonfinite,0)

    function materialize!()
        reported_value = dual_evaluator(exact_gradient,lambda,base_field,graph,
                                        workspace)
        pattern_evaluations += 1
        copyto!(gradient,exact_gradient)
        materialized_at_lambda = true
        reported_value
    end

    for iteration in 0:min(max_inner,80)
        norm_inf = maximum(abs,gradient)
        time() >= deadline && return result(:time_limit,iteration)
        threshold = max(gradient_tol,acceptance_gradient_limit)
        if norm_inf <= threshold
            materialize!()
            norm_inf = maximum(abs,gradient)
            (!isfinite(reported_value) || !all(isfinite,gradient)) &&
                return result(:nonfinite,iteration)
            norm_inf <= gradient_tol && return result(:converged,iteration)
            if accept_candidate !== nothing &&
               norm_inf <= acceptance_gradient_limit &&
               accept_candidate(workspace)
                return result(time() < deadline ? :sufficient_decrease :
                              :time_limit,iteration)
            end
        end
        iteration == min(max_inner,80) &&
            return result(:iteration_limit,iteration)

        update_fast_moment_newton_hessian!(kernel,workspace) ||
            return result(:linear_solve_failed,iteration)
        cg = flat_schwarz_pcg_newton_direction!(kernel.pcg,gradient,graph,
                                                kernel.schwarz;deadline)
        cg_iterations += cg.iterations
        hessian_products += cg.products
        if !(cg.status in (:converged,:iteration_limit))
            push!(trace,(iteration=iteration+1,value=value,
                gradient_norm=norm_inf,shift=kernel.hessian.shift,step=0.0,
                cg_iterations=cg.iterations,hessian_products=cg.products,
                linear_residual=cg.residual_norm,
                linear_tolerance=cg.relative_tolerance,cg_status=cg.status,
                status=cg.status))
            return result(cg.status,iteration)
        end
        direction = kernel.pcg.direction
        slope = dot(gradient,direction)
        all(isfinite,direction) && isfinite(slope) && slope < 0 ||
            return result(:linear_solve_failed,iteration)

        step = 1.0
        accepted = false
        trial_value = Inf
        for backtrack in 0:59
            time() >= deadline && return result(:time_limit,iteration)
            @. trial = lambda+step*direction
            trial_value = _fast_bound_value_gradient!(trial_gradient,trial,
                base_field,graph,workspace,moments,checked_reference)
            analytic_evaluations += 1
            fast_moment_safe_checks += moments.safe_checks
            fast_moment_fallback_checks += moments.fallback_checks
            rounding = 8eps(Float64)*(1+abs(value))
            if isfinite(trial_value) && all(isfinite,trial_gradient) &&
               trial_value <= value+1e-4*step*slope+rounding
                accepted = true
                break
            end
            line_search_backtracks += 1
            step *= 0.5
        end
        if !accepted
            value = _fast_bound_value_gradient!(gradient,lambda,base_field,
                graph,workspace,moments,checked_reference)
            analytic_evaluations += 1
            fast_moment_safe_checks += moments.safe_checks
            fast_moment_fallback_checks += moments.fallback_checks
            return result(:line_search_failed,iteration)
        end

        copyto!(lambda,trial)
        copyto!(gradient,trial_gradient)
        materialized_at_lambda = false
        value = trial_value
        reported_value = value
        push!(trace,(iteration=iteration+1,value=value,
            gradient_norm=maximum(abs,gradient),shift=kernel.hessian.shift,
            step=step,cg_iterations=cg.iterations,
            hessian_products=cg.products,linear_residual=cg.residual_norm,
            linear_tolerance=cg.relative_tolerance,cg_status=cg.status,
            status=:accepted))
    end
    error("unreachable fast-moment Newton exit")
end
