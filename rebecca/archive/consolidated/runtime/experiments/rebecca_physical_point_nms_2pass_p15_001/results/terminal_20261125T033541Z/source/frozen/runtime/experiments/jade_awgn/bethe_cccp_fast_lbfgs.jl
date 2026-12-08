# Included inside BetheCCCP after the exact coordinate, analytic-moment, and
# fast-moment implementations.  This is the exact inner solver registered as
# R3-REBECCA-FAST-LBFGS-SPEED-001.  It changes only the numerical method used
# to minimize one unchanged convex CCCP tangent.

const FAST_LBFGS_HISTORY = 10

"""Reusable, allocation-stable storage for exact fast-moment L-BFGS."""
mutable struct FastLBFGSWorkspace
    graph::BetheGraph
    fast_moments::FastParityMomentWorkspace
    coordinate::CoordinateWorkspace
    gradient::Vector{Float64}
    trial_gradient::Vector{Float64}
    exact_gradient::Vector{Float64}
    trial::Vector{Float64}
    direction::Vector{Float64}
    s_history::Matrix{Float64}
    y_history::Matrix{Float64}
    rho::Vector{Float64}
    alpha::Vector{Float64}
    slots::Vector{Int}
    history_size::Int
end

function FastLBFGSWorkspace(graph::BetheGraph, lambda)
    edges = length(graph.edge_bits)
    length(lambda) == edges || throw(DimensionMismatch("multiplier length"))
    all(isfinite,lambda) || throw(ArgumentError("finite multipliers required"))
    FastLBFGSWorkspace(graph,FastParityMomentWorkspace(graph),
        CoordinateWorkspace(graph,lambda),zeros(edges),zeros(edges),zeros(edges),
        zeros(edges),zeros(edges),zeros(edges,FAST_LBFGS_HISTORY),
        zeros(edges,FAST_LBFGS_HISTORY),zeros(FAST_LBFGS_HISTORY),
        zeros(FAST_LBFGS_HISTORY),collect(1:FAST_LBFGS_HISTORY),0)
end

@inline function _fast_dot_columns(matrix_a, column_a, matrix_b, column_b)
    value = 0.0
    @inbounds @simd for row in axes(matrix_a,1)
        value += matrix_a[row,column_a]*matrix_b[row,column_b]
    end
    value
end

@inline function _fast_dot_column_vector(matrix, column, vector)
    value = 0.0
    @inbounds @simd for row in axes(matrix,1)
        value += matrix[row,column]*vector[row]
    end
    value
end

@inline function _fast_dot_vectors(first,second)
    value = 0.0
    @inbounds @simd for index in eachindex(first,second)
        value += first[index]*second[index]
    end
    value
end

function _clear_fast_lbfgs_history!(cache::FastLBFGSWorkspace)
    cache.history_size=0
    @inbounds for index in eachindex(cache.slots)
        cache.slots[index]=index
    end
    nothing
end

function _store_fast_lbfgs_pair!(cache::FastLBFGSWorkspace,lambda,gradient,
                                 trial,trial_gradient)
    s_norm2=0.0
    y_norm2=0.0
    curvature=0.0
    @inbounds @simd for edge in eachindex(lambda)
        s=trial[edge]-lambda[edge]
        y=trial_gradient[edge]-gradient[edge]
        s_norm2+=s*s
        y_norm2+=y*y
        curvature+=s*y
    end
    isfinite(curvature) && curvature>1e-12*sqrt(s_norm2*y_norm2) &&
        curvature>0 || return false
    capacity=FAST_LBFGS_HISTORY
    slot=if cache.history_size<capacity
        cache.history_size+=1
        cache.slots[cache.history_size]
    else
        reused=cache.slots[1]
        @inbounds for index in 1:(capacity-1)
            cache.slots[index]=cache.slots[index+1]
        end
        cache.slots[capacity]=reused
        reused
    end
    @inbounds @simd for edge in eachindex(lambda)
        cache.s_history[edge,slot]=trial[edge]-lambda[edge]
        cache.y_history[edge,slot]=trial_gradient[edge]-gradient[edge]
    end
    cache.rho[slot]=inv(curvature)
    true
end

function _fast_lbfgs_direction!(cache::FastLBFGSWorkspace,gradient,
                                maximum_degree::Int)
    direction=cache.direction
    copyto!(direction,gradient)
    count=cache.history_size
    @inbounds for ordinal in count:-1:1
        slot=cache.slots[ordinal]
        coefficient=cache.rho[slot]*
            _fast_dot_column_vector(cache.s_history,slot,direction)
        cache.alpha[slot]=coefficient
        @simd for edge in eachindex(direction)
            direction[edge]-=coefficient*cache.y_history[edge,slot]
        end
    end
    scale=if count==0
        inv(maximum_degree)
    else
        newest=cache.slots[count]
        sy=inv(cache.rho[newest])
        yy=_fast_dot_columns(cache.y_history,newest,cache.y_history,newest)
        clamp(sy/yy,1e-8,1e8)
    end
    @inbounds @simd for edge in eachindex(direction)
        direction[edge]*=scale
    end
    @inbounds for ordinal in 1:count
        slot=cache.slots[ordinal]
        beta=cache.rho[slot]*
            _fast_dot_column_vector(cache.y_history,slot,direction)
        coefficient=cache.alpha[slot]-beta
        @simd for edge in eachindex(direction)
            direction[edge]+=coefficient*cache.s_history[edge,slot]
        end
    end
    @inbounds @simd for edge in eachindex(direction)
        direction[edge]=-direction[edge]
    end
    slope=_fast_dot_vectors(gradient,direction)
    if !(isfinite(slope) && slope<0)
        reset_scale=inv(maximum_degree)
        @inbounds @simd for edge in eachindex(direction)
            direction[edge]=-reset_scale*gradient[edge]
        end
        _clear_fast_lbfgs_history!(cache)
        slope=_fast_dot_vectors(gradient,direction)
        return (;slope,reset=true)
    end
    (;slope,reset=false)
end

"""
Minimize one unchanged CCCP dual with exact fast parity moments and reusable
limited-memory BFGS storage.  One exact coordinate sweep initializes every
bound; the legacy pattern evaluator remains the final feasibility authority.
"""
function fast_lbfgs_bound!(lambda,base_field,graph::BetheGraph,
                           workspace::DualWorkspace;
                           max_inner,history=FAST_LBFGS_HISTORY,
                           gradient_tol=1e-8,deadline=Inf,
                           accept_candidate=nothing,
                           acceptance_gradient_limit=0.0,
                           dual_evaluator=dual_value_gradient!,
                           analytic_reference=nothing,
                           fast_lbfgs_workspace=nothing,
                           kkt_tolerance::Float64=1e-7,
                           warm_coordinate_sweeps::Int=1,
                           maximum_backtracks::Int=24)
    length(lambda)==length(graph.edge_bits) ||
        throw(DimensionMismatch("multiplier length"))
    length(base_field)==graph.n || throw(DimensionMismatch("field length"))
    max_inner>=0 && history==FAST_LBFGS_HISTORY &&
        0<=warm_coordinate_sweeps<=8 && maximum_backtracks>0 ||
        throw(ArgumentError("invalid fast L-BFGS budget"))
    isfinite(gradient_tol) && gradient_tol>0 && isfinite(kkt_tolerance) &&
        kkt_tolerance>0 && isfinite(acceptance_gradient_limit) &&
        acceptance_gradient_limit>=0 && !isnan(deadline) ||
        throw(ArgumentError("invalid fast L-BFGS tolerances"))
    all(isfinite,lambda) && all(isfinite,base_field) ||
        throw(ArgumentError("fast L-BFGS inputs must be finite"))

    checked_reference=analytic_reference===nothing ? nothing :
        checked_dual_reference(analytic_reference,graph)
    if checked_reference===nothing
        dual_evaluator===dual_value_gradient! ||
            throw(ArgumentError("analytic reference required for centered dual"))
    else
        dual_evaluator===dual_value_gradient! &&
            throw(ArgumentError("centered legacy evaluator required with reference"))
    end
    cache=fast_lbfgs_workspace===nothing ? FastLBFGSWorkspace(graph,lambda) :
        fast_lbfgs_workspace
    cache isa FastLBFGSWorkspace && cache.graph===graph ||
        throw(ArgumentError("fast L-BFGS workspace belongs to another graph"))
    _clear_fast_lbfgs_history!(cache)
    reset_coordinate_workspace!(cache.coordinate,graph,lambda) ||
        throw(ArgumentError("nonfinite initial multiplier"))

    warm_sweeps=0
    warm_roots=0
    warm_messages=0
    for _ in 1:warm_coordinate_sweeps
        sweep=coordinate_sweep!(lambda,base_field,graph,workspace.bit_diagonal,
            cache.coordinate;deadline)
        warm_roots+=sweep.root_iterations
        warm_messages+=sweep.check_messages
        sweep.completed || break
        warm_sweeps+=1
    end

    gradient=cache.gradient
    trial_gradient=cache.trial_gradient
    exact_gradient=cache.exact_gradient
    fast_evaluations=0
    pattern_evaluations=0
    safe_checks=0
    fallback_checks=0
    line_search_backtracks=0
    history_resets=0
    stored_pairs=0
    reported_value=Inf
    materialized_at_lambda=false
    function fast_evaluate!(target,target_lambda)
        evaluated=if checked_reference===nothing
            fast_analytic_dual_value_gradient!(target,target_lambda,base_field,
                graph,workspace,cache.fast_moments)
        else
            fast_analytic_centered_dual_value_gradient!(target,target_lambda,
                base_field,graph,workspace,cache.fast_moments,checked_reference)
        end
        fast_evaluations+=1
        safe_checks+=cache.fast_moments.safe_checks
        fallback_checks+=cache.fast_moments.fallback_checks
        evaluated
    end
    value=fast_evaluate!(gradient,lambda)
    trace=NamedTuple[]
    function materialize!()
        reported_value=dual_evaluator(exact_gradient,lambda,base_field,graph,workspace)
        pattern_evaluations+=1
        copyto!(gradient,exact_gradient)
        materialized_at_lambda=true
        reported_value
    end
    result(status,iterations)=(;status,iterations,
        evaluations=fast_evaluations+pattern_evaluations,
        analytic_evaluations=fast_evaluations,pattern_evaluations,
        gradient_norm=maximum(abs,gradient),value=reported_value,
        cg_iterations=0,hessian_products=0,newton_trace=NamedTuple[],
        coordinate_sweeps=0,coordinate_root_iterations=0,
        coordinate_check_messages=0,warm_coordinate_sweeps=warm_sweeps,
        warm_coordinate_root_iterations=warm_roots,
        warm_coordinate_check_messages=warm_messages,
        analytic_check_messages=fast_evaluations*length(lambda),
        analytic_hessian_builds=0,materialized_at_lambda,
        final_gradient=gradient,fast_moment_safe_checks=safe_checks,
        fast_moment_fallback_checks=fallback_checks,
        lbfgs_history=FAST_LBFGS_HISTORY,lbfgs_stored_pairs=stored_pairs,
        lbfgs_history_resets=history_resets,
        lbfgs_line_search_backtracks=line_search_backtracks,
        lbfgs_trace=trace,bp_calls=0,minsum_calls=0,
        decoder_derivative_calls=0,fallback_outputs=0)
    function finish!(status,iterations;require_kkt=false)
        if time()<deadline || require_kkt
            materialize!()
            (!isfinite(reported_value) || !all(isfinite,gradient)) &&
                return result(:nonfinite,iterations)
            require_kkt && maximum(abs,gradient)>kkt_tolerance &&
                return result(:kkt_failed,iterations)
        else
            reported_value=value
        end
        result(status,iterations)
    end
    (!isfinite(value) || !all(isfinite,gradient)) && return finish!(:nonfinite,0)
    maximum_degree=max(1,maximum(graph.degrees)+maximum(length,graph.checks))

    for iteration in 0:max_inner
        norm_inf=maximum(abs,gradient)
        time()>=deadline && return finish!(:time_limit,iteration)
        threshold=max(gradient_tol,min(acceptance_gradient_limit,kkt_tolerance))
        if norm_inf<=threshold
            materialize!()
            (!isfinite(reported_value) || !all(isfinite,gradient)) &&
                return result(:nonfinite,iteration)
            norm_inf=maximum(abs,gradient)
            norm_inf<=kkt_tolerance || return result(:kkt_failed,iteration)
            norm_inf<=gradient_tol && return result(:converged,iteration)
            if accept_candidate!==nothing &&
               norm_inf<=acceptance_gradient_limit && accept_candidate(workspace)
                return result(:sufficient_decrease,iteration)
            end
            value=reported_value
        end
        iteration==max_inner && return finish!(:iteration_limit,iteration)

        direction_state=_fast_lbfgs_direction!(cache,gradient,maximum_degree)
        direction_state.reset && (history_resets+=1)
        slope=direction_state.slope
        isfinite(slope) && slope<0 || return finish!(:direction_failed,iteration)
        accepted=false
        step=1.0
        trial_value=Inf
        used_backtracks=0
        for backtrack in 0:(maximum_backtracks-1)
            time()>=deadline && return finish!(:time_limit,iteration)
            @inbounds @simd for edge in eachindex(lambda)
                cache.trial[edge]=lambda[edge]+step*cache.direction[edge]
            end
            trial_value=fast_evaluate!(trial_gradient,cache.trial)
            rounding=32eps(Float64)*(1+abs(value))
            if isfinite(trial_value) && all(isfinite,trial_gradient) &&
               trial_value<=value+1e-4*step*slope+rounding
                accepted=true
                break
            end
            step*=0.5
            used_backtracks+=1
        end
        line_search_backtracks+=used_backtracks
        accepted || return finish!(:line_search_failed,iteration)
        _store_fast_lbfgs_pair!(cache,lambda,gradient,cache.trial,trial_gradient) &&
            (stored_pairs+=1)
        copyto!(lambda,cache.trial)
        copyto!(gradient,trial_gradient)
        value=trial_value
        reported_value=value
        materialized_at_lambda=false
        push!(trace,(;iteration=iteration+1,value,
            gradient_norm=maximum(abs,gradient),step,backtracks=used_backtracks,
            history_size=cache.history_size))
    end
    error("unreachable fast L-BFGS exit")
end
