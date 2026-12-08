# Included inside BetheCCCP after the exact coordinate and fast parity-moment
# implementations.  This is the development-only inner solver registered as
# R3-REBECCA-CYCLIC-NGMRES-DIAGNOSTIC-001.  It changes only the numerical
# method used to minimize one unchanged convex CCCP tangent.

const CYCLIC_NGMRES_HISTORY = 5

"""Reusable storage for exact cyclic-coordinate nonlinear GMRES."""
mutable struct CyclicNGMRESWorkspace
    graph::BetheGraph
    fast_moments::FastParityMomentWorkspace
    coordinate::CoordinateWorkspace
    gradient::Vector{Float64}
    preconditioned_gradient::Vector{Float64}
    trial_gradient::Vector{Float64}
    exact_gradient::Vector{Float64}
    saved_lambda::Vector{Float64}
    trial_lambda::Vector{Float64}
    direction::Vector{Float64}
    lambda_history::Matrix{Float64}
    gradient_history::Matrix{Float64}
    slots::Vector{Int}
    coefficients::Vector{Float64}
    small_matrix::Matrix{Float64}
    small_rhs::Vector{Float64}
    history_size::Int
end

function CyclicNGMRESWorkspace(graph::BetheGraph,lambda)
    edges=length(graph.edge_bits)
    length(lambda)==edges || throw(DimensionMismatch("multiplier length"))
    all(isfinite,lambda) || throw(ArgumentError("finite multipliers required"))
    history=CYCLIC_NGMRES_HISTORY
    CyclicNGMRESWorkspace(graph,FastParityMomentWorkspace(graph),
        CoordinateWorkspace(graph,lambda),zeros(edges),zeros(edges),zeros(edges),
        zeros(edges),zeros(edges),zeros(edges),zeros(edges),
        zeros(edges,history),zeros(edges,history),collect(1:history),
        zeros(history),zeros(history,history),zeros(history),0)
end

function _clear_cyclic_ngmres_history!(cache::CyclicNGMRESWorkspace)
    cache.history_size=0
    @inbounds for index in eachindex(cache.slots)
        cache.slots[index]=index
    end
    nothing
end

function _store_cyclic_ngmres_state!(cache::CyclicNGMRESWorkspace,lambda,gradient)
    capacity=CYCLIC_NGMRES_HISTORY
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
        cache.lambda_history[edge,slot]=lambda[edge]
        cache.gradient_history[edge,slot]=gradient[edge]
    end
    nothing
end

# Partial-pivot elimination for the at-most 5-by-5 regularized normal system.
# This local implementation keeps the solver independent of include order.
function _cyclic_ngmres_small_solve!(matrix,rhs,dimension::Int)
    scale=0.0
    @inbounds for row in 1:dimension, column in 1:dimension
        scale=max(scale,abs(matrix[row,column]))
    end
    isfinite(scale) && scale>0 || return false
    threshold=64eps(Float64)*scale
    @inbounds for column in 1:dimension
        pivot=column
        pivot_value=abs(matrix[column,column])
        for row in (column+1):dimension
            candidate=abs(matrix[row,column])
            if candidate>pivot_value
                pivot,pivot_value=row,candidate
            end
        end
        isfinite(pivot_value) && pivot_value>threshold || return false
        if pivot!=column
            for index in column:dimension
                matrix[column,index],matrix[pivot,index]=
                    matrix[pivot,index],matrix[column,index]
            end
            rhs[column],rhs[pivot]=rhs[pivot],rhs[column]
        end
        diagonal=matrix[column,column]
        for row in (column+1):dimension
            multiplier=matrix[row,column]/diagonal
            matrix[row,column]=0.0
            for index in (column+1):dimension
                matrix[row,index]-=multiplier*matrix[column,index]
            end
            rhs[row]-=multiplier*rhs[column]
        end
    end
    @inbounds for row in dimension:-1:1
        value=rhs[row]
        for column in (row+1):dimension
            value-=matrix[row,column]*rhs[column]
        end
        rhs[row]=value/matrix[row,row]
        isfinite(rhs[row]) || return false
    end
    true
end

"""
Build the N-GMRES correction at the exact coordinate-preconditioned point.

For retained states `(x_j,g_j)` and preconditioned state `(xbar,gbar)`, solve

    min_alpha ||gbar + sum_j alpha_j (gbar-g_j)||_2

and return `sum_j alpha_j (xbar-x_j)`.  The caller still requires a descent
direction and an exact-dual line search, so this linearized residual model can
never bypass the unchanged objective guard.
"""
function _cyclic_ngmres_direction!(cache::CyclicNGMRESWorkspace,lambda,
                                    gradient;regularization::Float64=1e-12)
    count=cache.history_size
    count>0 || return false
    matrix=cache.small_matrix
    rhs=cache.small_rhs
    fill!(matrix,0.0)
    fill!(rhs,0.0)
    largest_diagonal=0.0
    @inbounds for first_ordinal in 1:count
        first_slot=cache.slots[first_ordinal]
        first_rhs=0.0
        for edge in eachindex(gradient)
            delta_first=gradient[edge]-cache.gradient_history[edge,first_slot]
            first_rhs-=delta_first*gradient[edge]
        end
        rhs[first_ordinal]=first_rhs
        for second_ordinal in first_ordinal:count
            second_slot=cache.slots[second_ordinal]
            value=0.0
            @simd for edge in eachindex(gradient)
                delta_first=gradient[edge]-cache.gradient_history[edge,first_slot]
                delta_second=gradient[edge]-cache.gradient_history[edge,second_slot]
                value+=delta_first*delta_second
            end
            matrix[first_ordinal,second_ordinal]=value
            matrix[second_ordinal,first_ordinal]=value
        end
        largest_diagonal=max(largest_diagonal,matrix[first_ordinal,first_ordinal])
    end
    ridge=regularization*max(1.0,largest_diagonal)
    @inbounds for index in 1:count
        matrix[index,index]+=ridge
    end
    _cyclic_ngmres_small_solve!(matrix,rhs,count) || return false
    fill!(cache.direction,0.0)
    @inbounds for ordinal in 1:count
        coefficient=rhs[ordinal]
        isfinite(coefficient) || return false
        cache.coefficients[ordinal]=coefficient
        slot=cache.slots[ordinal]
        @simd for edge in eachindex(lambda)
            cache.direction[edge]+=coefficient*
                (lambda[edge]-cache.lambda_history[edge,slot])
        end
    end
    all(isfinite,cache.direction)
end

@inline function _cyclic_ngmres_dot(first,second)
    value=0.0
    @inbounds @simd for index in eachindex(first,second)
        value+=first[index]*second[index]
    end
    value
end

"""
Minimize one unchanged CCCP dual with one exact cyclic bit-block sweep per
iteration followed by a safeguarded depth-five N-GMRES correction.

The coordinate sweep is an exact nonlinear preconditioner.  The accelerated
proposal is accepted only by the exact fast analytic parity dual, and the
legacy enumerated-pattern evaluator is the final convergence authority.
"""
function cyclic_ngmres_bound!(lambda,base_field,graph::BetheGraph,
                              workspace::DualWorkspace;
                              max_inner,history=CYCLIC_NGMRES_HISTORY,
                              gradient_tol=1e-8,deadline=Inf,
                              accept_candidate=nothing,
                              acceptance_gradient_limit=0.0,
                              dual_evaluator=dual_value_gradient!,
                              analytic_reference=nothing,
                              cyclic_ngmres_workspace=nothing,
                              kkt_tolerance::Float64=1e-7,
                              maximum_backtracks::Int=20,
                              regularization::Float64=1e-12,
                              armijo::Float64=1e-4)
    length(lambda)==length(graph.edge_bits) ||
        throw(DimensionMismatch("multiplier length"))
    length(base_field)==graph.n || throw(DimensionMismatch("field length"))
    max_inner>=0 && history==CYCLIC_NGMRES_HISTORY && maximum_backtracks>0 ||
        throw(ArgumentError("invalid cyclic N-GMRES budget"))
    isfinite(gradient_tol) && gradient_tol>0 && isfinite(kkt_tolerance) &&
        kkt_tolerance>0 && isfinite(acceptance_gradient_limit) &&
        acceptance_gradient_limit>=0 && isfinite(regularization) &&
        regularization>0 && isfinite(armijo) && 0<armijo<1 && !isnan(deadline) ||
        throw(ArgumentError("invalid cyclic N-GMRES tolerances"))
    all(isfinite,lambda) && all(isfinite,base_field) ||
        throw(ArgumentError("cyclic N-GMRES inputs must be finite"))

    checked_reference=analytic_reference===nothing ? nothing :
        checked_dual_reference(analytic_reference,graph)
    if checked_reference===nothing
        dual_evaluator===dual_value_gradient! ||
            throw(ArgumentError("analytic reference required for centered dual"))
    else
        dual_evaluator===dual_value_gradient! &&
            throw(ArgumentError("centered legacy evaluator required with reference"))
    end
    cache=cyclic_ngmres_workspace===nothing ?
        CyclicNGMRESWorkspace(graph,lambda) : cyclic_ngmres_workspace
    cache isa CyclicNGMRESWorkspace && cache.graph===graph ||
        throw(ArgumentError("cyclic N-GMRES workspace belongs to another graph"))
    length(cache.gradient)==length(lambda) ||
        throw(DimensionMismatch("cyclic N-GMRES workspace size"))
    _clear_cyclic_ngmres_history!(cache)
    reset_coordinate_workspace!(cache.coordinate,graph,lambda) ||
        throw(ArgumentError("nonfinite initial multiplier"))

    gradient=cache.gradient
    preconditioned_gradient=cache.preconditioned_gradient
    trial_gradient=cache.trial_gradient
    exact_gradient=cache.exact_gradient
    analytic_evaluations=0
    pattern_evaluations=0
    safe_checks=0
    fallback_checks=0
    coordinate_sweeps=0
    coordinate_root_iterations=0
    coordinate_check_messages=0
    coordinate_pattern_safeguards=0
    ngmres_attempts=0
    ngmres_accepted=0
    coefficient_failures=0
    nondescent_proposals=0
    safeguard_rejections=0
    line_search_backtracks=0
    history_resets=0
    coordinate_needs_reset=false
    reported_value=Inf
    materialized_at_lambda=false
    trace=NamedTuple[]

    function fast_evaluate!(target,target_lambda)
        evaluated=if checked_reference===nothing
            fast_analytic_dual_value_gradient!(target,target_lambda,base_field,
                graph,workspace,cache.fast_moments)
        else
            fast_analytic_centered_dual_value_gradient!(target,target_lambda,
                base_field,graph,workspace,cache.fast_moments,checked_reference)
        end
        analytic_evaluations+=1
        safe_checks+=cache.fast_moments.safe_checks
        fallback_checks+=cache.fast_moments.fallback_checks
        evaluated
    end

    value=fast_evaluate!(gradient,lambda)

    function materialize!()
        reported_value=dual_evaluator(exact_gradient,lambda,base_field,graph,workspace)
        pattern_evaluations+=1
        copyto!(gradient,exact_gradient)
        materialized_at_lambda=true
        reported_value
    end

    function result(status,iterations)
        (;status,iterations,evaluations=analytic_evaluations+pattern_evaluations,
         analytic_evaluations,pattern_evaluations,
         gradient_norm=maximum(abs,gradient),value=reported_value,
         cg_iterations=0,hessian_products=0,newton_trace=NamedTuple[],
         coordinate_sweeps,coordinate_root_iterations,coordinate_check_messages,
         coordinate_pattern_safeguards,
         ngmres_history=CYCLIC_NGMRES_HISTORY,ngmres_attempts,ngmres_accepted,
         ngmres_coefficient_failures=coefficient_failures,
         ngmres_nondescent_proposals=nondescent_proposals,
         ngmres_safeguard_rejections=safeguard_rejections,
         ngmres_line_search_backtracks=line_search_backtracks,
         ngmres_history_resets=history_resets,ngmres_trace=trace,
         fast_moment_safe_checks=safe_checks,
         fast_moment_fallback_checks=fallback_checks,
         analytic_check_messages=analytic_evaluations*length(lambda),
         analytic_hessian_builds=0,materialized_at_lambda,
         final_gradient=gradient,bp_calls=0,minsum_calls=0,
         decoder_derivative_calls=0,fallback_outputs=0)
    end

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

        _store_cyclic_ngmres_state!(cache,lambda,gradient)
        copyto!(cache.saved_lambda,lambda)
        old_value=value
        if coordinate_needs_reset
            reset_coordinate_workspace!(cache.coordinate,graph,lambda) ||
                return finish!(:nonfinite,iteration)
            coordinate_needs_reset=false
        end
        sweep=coordinate_sweep!(lambda,base_field,graph,workspace.bit_diagonal,
            cache.coordinate;deadline)
        coordinate_root_iterations+=sweep.root_iterations
        coordinate_check_messages+=sweep.check_messages
        if !sweep.completed
            copyto!(lambda,cache.saved_lambda)
            copyto!(gradient,cache.gradient)
            return finish!(:time_limit,iteration)
        end
        coordinate_sweeps+=1
        preconditioned_value=fast_evaluate!(preconditioned_gradient,lambda)
        rounding=32eps(Float64)*(1+abs(old_value))
        coordinate_exact_fallback=false
        if !(isfinite(preconditioned_value) && all(isfinite,preconditioned_gradient) &&
             preconditioned_value<=old_value+rounding)
            # Product-form and enumerated log partitions can differ by a few
            # ulps near a solved tangent.  Do not loosen the objective guard:
            # compare both endpoints with the retained pattern oracle.  A
            # pattern-confirmed coordinate point is retained without an
            # extrapolation on this iteration.
            coordinate_pattern_safeguards+=1
            old_pattern_value=dual_evaluator(exact_gradient,cache.saved_lambda,
                base_field,graph,workspace)
            candidate_pattern_value=dual_evaluator(trial_gradient,lambda,
                base_field,graph,workspace)
            pattern_evaluations+=2
            pattern_rounding=64eps(Float64)*(1+abs(old_pattern_value))
            if isfinite(old_pattern_value) && isfinite(candidate_pattern_value) &&
               all(isfinite,exact_gradient) && all(isfinite,trial_gradient) &&
               candidate_pattern_value<=old_pattern_value+pattern_rounding
                preconditioned_value=candidate_pattern_value
                copyto!(preconditioned_gradient,trial_gradient)
                coordinate_exact_fallback=true
            else
                copyto!(lambda,cache.saved_lambda)
                value=dual_evaluator(exact_gradient,lambda,base_field,graph,
                    workspace)
                pattern_evaluations+=1
                copyto!(gradient,exact_gradient)
                reported_value=value
                materialized_at_lambda=true
                return result(:coordinate_nonmonotone,iteration)
            end
        end

        !coordinate_exact_fallback && (ngmres_attempts+=1)
        proposal_ready=!coordinate_exact_fallback &&
            _cyclic_ngmres_direction!(cache,lambda,preconditioned_gradient;
                regularization)
        proposal_ready || (coefficient_failures+=1)
        slope=proposal_ready ?
            _cyclic_ngmres_dot(preconditioned_gradient,cache.direction) : Inf
        if proposal_ready && !(isfinite(slope) && slope<0)
            nondescent_proposals+=1
            proposal_ready=false
        end

        accelerated=false
        step=0.0
        backtracks_used=0
        trial_value=Inf
        if proposal_ready
            step=1.0
            for backtrack in 0:(maximum_backtracks-1)
                time()>=deadline && begin
                    copyto!(gradient,preconditioned_gradient)
                    value=preconditioned_value
                    reported_value=value
                    return finish!(:time_limit,iteration+1)
                end
                @inbounds @simd for edge in eachindex(lambda)
                    cache.trial_lambda[edge]=lambda[edge]+step*cache.direction[edge]
                end
                trial_value=fast_evaluate!(trial_gradient,cache.trial_lambda)
                trial_rounding=32eps(Float64)*(1+abs(preconditioned_value))
                if isfinite(trial_value) && all(isfinite,trial_gradient) &&
                   trial_value<=preconditioned_value+armijo*step*slope+trial_rounding
                    accelerated=true
                    break
                end
                step*=0.5
                backtracks_used+=1
            end
        end
        line_search_backtracks+=backtracks_used

        if accelerated
            copyto!(lambda,cache.trial_lambda)
            copyto!(gradient,trial_gradient)
            value=trial_value
            ngmres_accepted+=1
            coordinate_needs_reset=true
        else
            proposal_ready && (safeguard_rejections+=1)
            copyto!(gradient,preconditioned_gradient)
            value=preconditioned_value
            step=0.0
            _clear_cyclic_ngmres_history!(cache)
            history_resets+=1
            coordinate_needs_reset=false
        end
        reported_value=value
        materialized_at_lambda=false
        push!(trace,(iteration=iteration+1,value,
            gradient_norm=maximum(abs,gradient),preconditioned_value,
            preconditioned_gradient_norm=maximum(abs,preconditioned_gradient),
            accelerated,step,backtracks=backtracks_used,
            history_size=cache.history_size,
            coordinate_pattern_safeguard=coordinate_exact_fallback,
            coordinate_max_theta_change=sweep.max_theta_change))
    end
    error("unreachable cyclic N-GMRES exit")
end
