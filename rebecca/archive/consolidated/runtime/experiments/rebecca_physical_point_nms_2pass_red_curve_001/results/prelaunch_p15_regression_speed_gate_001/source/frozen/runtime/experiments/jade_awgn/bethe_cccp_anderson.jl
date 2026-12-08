# Included inside BetheCCCP after bethe_cccp_coordinate.jl and
# bethe_cccp_analytic_newton.jl.  This is the preregistered exact inner solver
# R3-REBECCA-KKT-AA-SPEED-001.  It changes only how one unchanged convex CCCP
# tangent is solved.

const KKT_ANDERSON_DEPTH = 5
const KKT_PRODUCT_MIN_ABS_T = 0x1.0p-20
const KKT_PRODUCT_MIN_COMPLEMENT = 0x1.0p-30
# Direct atanh loses absolute accuracy as its argument approaches +/-1.
# The aggregate fallback is cheap for these concentrated checks and preserves
# the retained unclipped log-phi arithmetic.
const KKT_PRODUCT_MIN_CAVITY_COMPLEMENT = 0x1.0p-14

"""Reusable storage for the exact simultaneous KKT map and depth-five Anderson."""
mutable struct AndersonKKTWorkspace
    graph::BetheGraph
    prefix::Vector{CheckAggregate}
    suffix::Vector{CheckAggregate}
    theta::Vector{Float64}
    tanh_half::Vector{Float64}
    messages::Vector{Float64}
    bit_message_sums::Vector{Float64}
    bit_beliefs::Vector{Float64}
    mapped_theta::Vector{Float64}
    residual::Vector{Float64}
    proposal_theta::Vector{Float64}
    trial_theta::Vector{Float64}
    trial_lambda::Vector{Float64}
    saved_lambda::Vector{Float64}
    gradient::Vector{Float64}
    trial_gradient::Vector{Float64}
    exact_gradient::Vector{Float64}
    theta_history::Matrix{Float64}
    mapped_history::Matrix{Float64}
    residual_history::Matrix{Float64}
    coefficients::Vector{Float64}
    small_matrix::Matrix{Float64}
    small_rhs::Vector{Float64}
    analytic_cache::AnalyticSolverCache
    fast_moments::FastParityMomentWorkspace
    history_size::Int
end

function AndersonKKTWorkspace(graph::BetheGraph, lambda)
    edges = length(graph.edge_bits)
    length(lambda) == edges || throw(DimensionMismatch("multiplier length"))
    all(isfinite, lambda) || throw(ArgumentError("finite multipliers required"))
    history = KKT_ANDERSON_DEPTH
    AndersonKKTWorkspace(
        graph,
        fill(EMPTY_CHECK_AGGREGATE, edges),
        fill(EMPTY_CHECK_AGGREGATE, edges),
        zeros(edges), zeros(edges), zeros(edges), zeros(graph.n), zeros(graph.n),
        zeros(edges), zeros(edges), zeros(edges), zeros(edges),
        zeros(edges), zeros(edges), zeros(edges), zeros(edges), zeros(edges),
        zeros(edges, history), zeros(edges, history), zeros(edges, history),
        zeros(history), zeros(history + 1, history + 1), zeros(history + 1),
        AnalyticSolverCache(graph, lambda), FastParityMomentWorkspace(graph), 0)
end

@inline function _valid_check_aggregate(aggregate::CheckAggregate)
    aggregate.zeros >= 0 && aggregate.sign in (Int8(-1), Int8(1)) &&
        ((aggregate.scaled_sum == 0 && aggregate.max_logphi == -Inf) ||
         (isfinite(aggregate.max_logphi) && isfinite(aggregate.scaled_sum) &&
          aggregate.scaled_sum > 0))
end

@inline function _message_from_aggregate(aggregate::CheckAggregate,
                                         parity_sign::Int8)
    _valid_check_aggregate(aggregate) || return NaN
    aggregate.zeros > 0 && return 0.0
    log_sum = aggregate.max_logphi + log(aggregate.scaled_sum)
    magnitude = inverse_phi_from_logsum(log_sum)
    sign = Int(parity_sign) * Int(aggregate.sign)
    isfinite(magnitude) ? copysign(magnitude, sign) : NaN
end

# This is deliberately independent of the prefix/suffix result.  It is the
# exact, unclipped O(d) fallback for a numerically invalid cavity aggregate.
function _direct_frozen_check_message(theta, graph::BetheGraph, check::Int,
                                      omitted_position::Int)
    first_edge = graph.edge_offsets[check]
    degree = length(graph.checks[check])
    aggregate = EMPTY_CHECK_AGGREGATE
    @inbounds for position in 1:degree
        position == omitted_position && continue
        aggregate = combine_check_aggregate(
            aggregate, check_leaf(theta[first_edge + position - 1]))
    end
    message = _message_from_aggregate(aggregate, graph.parity_signs[check])
    isfinite(message) || error("exact signed check message is not representable")
    message
end

"""
Compute the exact frozen-iterate KKT map `F(theta)` in O(E) Tanner-edge work.

The check messages use stable signed prefix/suffix aggregates and are never
clipped.  Each bit response is the exact scalar root of the quadratic CCCP
conjugate.  The returned residual is `F(theta)-theta`.
"""
function exact_kkt_map!(workspace::AndersonKKTWorkspace, theta, base_field,
                        graph::BetheGraph, diagonal)
    workspace.graph === graph || throw(ArgumentError("Anderson workspace belongs to another graph"))
    edges = length(graph.edge_bits)
    length(theta) == edges || throw(DimensionMismatch("theta length"))
    length(base_field) == graph.n || throw(DimensionMismatch("field length"))
    length(diagonal) == graph.n || throw(DimensionMismatch("bit diagonal length"))
    all(isfinite, theta) && all(isfinite, base_field) &&
        all(d -> isfinite(d) && d >= 0, diagonal) ||
        throw(ArgumentError("finite KKT-map data and nonnegative diagonal required"))

    copyto!(workspace.theta, theta)
    fill!(workspace.bit_message_sums, 0.0)
    fallback_messages = 0
    check_messages = 0
    product_messages = 0
    aggregate_fallback_checks = 0

    @inbounds for check in eachindex(graph.checks)
        first_edge = graph.edge_offsets[check]
        degree = length(graph.checks[check])
        product = 1.0
        product_safe = true
        for position in 1:degree
            edge = first_edge + position - 1
            t = tanh(theta[edge]/2)
            complement = (1-t)*(1+t)
            workspace.tanh_half[edge] = t
            product *= t
            product_safe &= isfinite(t) && abs(t) >= KKT_PRODUCT_MIN_ABS_T &&
                complement >= KKT_PRODUCT_MIN_COMPLEMENT
        end
        product_safe &= isfinite(product)
        if product_safe
            parity = Int(graph.parity_signs[check])
            for position in 1:degree
                edge = first_edge + position - 1
                cavity = parity*product/workspace.tanh_half[edge]
                product_safe &= isfinite(cavity) && abs(cavity) < 1 &&
                    1-abs(cavity) >= KKT_PRODUCT_MIN_CAVITY_COMPLEMENT
            end
        end

        if product_safe
            parity = Int(graph.parity_signs[check])
            for position in 1:degree
                edge = first_edge + position - 1
                cavity = parity*product/workspace.tanh_half[edge]
                message = 2atanh(cavity)
                workspace.messages[edge] = message
                workspace.bit_message_sums[graph.edge_bits[edge]] += message
                check_messages += 1
                product_messages += 1
            end
        else
            aggregate_fallback_checks += 1
            aggregate = EMPTY_CHECK_AGGREGATE
            for position in 1:degree
                edge = first_edge + position - 1
                workspace.prefix[edge] = aggregate
                aggregate = combine_check_aggregate(aggregate, check_leaf(theta[edge]))
            end
            aggregate = EMPTY_CHECK_AGGREGATE
            for position in degree:-1:1
                edge = first_edge + position - 1
                workspace.suffix[edge] = aggregate
                aggregate = combine_check_aggregate(check_leaf(theta[edge]), aggregate)
            end
            for position in 1:degree
                edge = first_edge + position - 1
                cavity = combine_check_aggregate(workspace.prefix[edge],
                                                 workspace.suffix[edge])
                message = _message_from_aggregate(cavity, graph.parity_signs[check])
                if !isfinite(message)
                    message = _direct_frozen_check_message(theta, graph, check, position)
                    fallback_messages += 1
                end
                workspace.messages[edge] = message
                workspace.bit_message_sums[graph.edge_bits[edge]] += message
                check_messages += 1
            end
        end
    end

    root_iterations = 0
    @inbounds for bit in 1:graph.n
        root = coordinate_bit_root(2base_field[bit] +
            workspace.bit_message_sums[bit], graph.degrees[bit], diagonal[bit])
        workspace.bit_beliefs[bit] = root.belief
        root_iterations += root.iterations
    end
    residual_norm = 0.0
    @inbounds for edge in 1:edges
        mapped = workspace.bit_beliefs[graph.edge_bits[edge]] -
            workspace.messages[edge]
        workspace.mapped_theta[edge] = mapped
        residual = mapped - theta[edge]
        workspace.residual[edge] = residual
        residual_norm = max(residual_norm, abs(residual))
    end
    (; residual_norm, root_iterations, check_messages, product_messages,
       aggregate_fallback_checks, fallback_messages)
end

function _clear_anderson_history!(workspace::AndersonKKTWorkspace)
    workspace.history_size = 0
    nothing
end

function _append_anderson_history!(workspace::AndersonKKTWorkspace)
    capacity = KKT_ANDERSON_DEPTH
    if workspace.history_size == capacity
        @inbounds for column in 1:(capacity - 1), row in axes(workspace.theta_history, 1)
            workspace.theta_history[row, column] = workspace.theta_history[row, column + 1]
            workspace.mapped_history[row, column] = workspace.mapped_history[row, column + 1]
            workspace.residual_history[row, column] = workspace.residual_history[row, column + 1]
        end
        column = capacity
    else
        workspace.history_size += 1
        column = workspace.history_size
    end
    @inbounds for row in axes(workspace.theta_history, 1)
        workspace.theta_history[row, column] = workspace.theta[row]
        workspace.mapped_history[row, column] = workspace.mapped_theta[row]
        workspace.residual_history[row, column] = workspace.residual[row]
    end
    nothing
end

# Partial-pivot Gaussian elimination for the at-most 6-by-6 constrained
# least-squares system.  It reuses the workspace matrix and RHS.
function _small_linear_solve!(matrix, rhs, dimension::Int)
    scale = 0.0
    @inbounds for row in 1:dimension, column in 1:dimension
        scale = max(scale, abs(matrix[row, column]))
    end
    isfinite(scale) && scale > 0 || return false
    threshold = 64eps(Float64) * scale
    @inbounds for column in 1:dimension
        pivot = column
        pivot_value = abs(matrix[column, column])
        for row in (column + 1):dimension
            candidate = abs(matrix[row, column])
            if candidate > pivot_value
                pivot, pivot_value = row, candidate
            end
        end
        isfinite(pivot_value) && pivot_value > threshold || return false
        if pivot != column
            for j in column:dimension
                matrix[column, j], matrix[pivot, j] = matrix[pivot, j], matrix[column, j]
            end
            rhs[column], rhs[pivot] = rhs[pivot], rhs[column]
        end
        diagonal = matrix[column, column]
        for row in (column + 1):dimension
            multiplier = matrix[row, column] / diagonal
            matrix[row, column] = 0.0
            for j in (column + 1):dimension
                matrix[row, j] -= multiplier * matrix[column, j]
            end
            rhs[row] -= multiplier * rhs[column]
        end
    end
    @inbounds for row in dimension:-1:1
        value = rhs[row]
        for column in (row + 1):dimension
            value -= matrix[row, column] * rhs[column]
        end
        rhs[row] = value / matrix[row, row]
        isfinite(rhs[row]) || return false
    end
    true
end

function _anderson_coefficients!(workspace::AndersonKKTWorkspace;
                                 regularization::Float64=1e-12)
    count = workspace.history_size
    count >= 2 || return false
    matrix = workspace.small_matrix
    rhs = workspace.small_rhs
    fill!(matrix, 0.0)
    fill!(rhs, 0.0)
    largest_diagonal = 0.0
    @inbounds for first in 1:count
        for second in first:count
            value = 0.0
            for edge in axes(workspace.residual_history, 1)
                value += workspace.residual_history[edge, first] *
                    workspace.residual_history[edge, second]
            end
            matrix[first, second] = value
            matrix[second, first] = value
        end
        largest_diagonal = max(largest_diagonal, matrix[first, first])
    end
    ridge = regularization * max(1.0, largest_diagonal)
    @inbounds for index in 1:count
        matrix[index, index] += ridge
        matrix[index, count + 1] = 1.0
        matrix[count + 1, index] = 1.0
    end
    rhs[count + 1] = 1.0
    _small_linear_solve!(matrix, rhs, count + 1) || return false
    coefficient_sum = 0.0
    @inbounds for index in 1:count
        coefficient = rhs[index]
        isfinite(coefficient) || return false
        workspace.coefficients[index] = coefficient
        coefficient_sum += coefficient
    end
    isfinite(coefficient_sum) && coefficient_sum != 0 || return false
    # Correct the tiny KKT-solve normalization drift without clipping any
    # coefficient or multiplier.
    @inbounds workspace.coefficients[count] += 1.0 - coefficient_sum
    true
end

function _anderson_proposal!(workspace::AndersonKKTWorkspace;
                             regularization::Float64=1e-12)
    count = workspace.history_size
    accelerated = _anderson_coefficients!(workspace; regularization)
    if accelerated
        fill!(workspace.proposal_theta, 0.0)
        @inbounds for column in 1:count
            coefficient = workspace.coefficients[column]
            for edge in axes(workspace.mapped_history, 1)
                workspace.proposal_theta[edge] +=
                    coefficient * workspace.mapped_history[edge, column]
            end
        end
        all(isfinite, workspace.proposal_theta) && return true
    end
    copyto!(workspace.proposal_theta, workspace.mapped_theta)
    false
end

"""
Solve one unchanged CCCP tangent by the preregistered exact depth-five
Anderson KKT iteration.

Every accepted simultaneous proposal is finite and nonworsening under the
exact analytic parity dual.  Rejected proposals are backtracked toward the
current point.  If no trial is accepted, one exact cyclic coordinate sweep is
taken and the Anderson history is cleared.  The legacy pattern evaluator is
always the final convergence authority.
"""
function anderson_kkt_bound!(lambda, base_field, graph::BetheGraph,
                             workspace::DualWorkspace;
                             max_inner, history=KKT_ANDERSON_DEPTH,
                             gradient_tol=1e-8, deadline=Inf,
                             accept_candidate=nothing,
                             acceptance_gradient_limit=0.0,
                             dual_evaluator=dual_value_gradient!,
                             analytic_reference=nothing,
                             anderson_workspace=nothing,
                             kkt_tolerance::Float64=1e-7,
                             maximum_backtracks::Int=20,
                             regularization::Float64=1e-12)
    length(lambda) == length(graph.edge_bits) || throw(DimensionMismatch("multiplier length"))
    length(base_field) == graph.n || throw(DimensionMismatch("field length"))
    max_inner >= 0 || throw(ArgumentError("invalid solver budget"))
    history == KKT_ANDERSON_DEPTH ||
        throw(ArgumentError("R3-REBECCA-KKT-AA-SPEED-001 fixes Anderson depth at five"))
    isfinite(gradient_tol) && gradient_tol > 0 &&
        isfinite(kkt_tolerance) && kkt_tolerance > 0 &&
        isfinite(acceptance_gradient_limit) && acceptance_gradient_limit >= 0 &&
        maximum_backtracks >= 0 && isfinite(regularization) && regularization > 0 &&
        !isnan(deadline) || throw(ArgumentError("invalid solver tolerances"))
    all(isfinite, lambda) && all(isfinite, base_field) ||
        throw(ArgumentError("Anderson solver inputs must be finite"))

    checked_reference = analytic_reference === nothing ? nothing :
        checked_dual_reference(analytic_reference, graph)
    if checked_reference === nothing
        dual_evaluator === dual_value_gradient! ||
            throw(ArgumentError("analytic reference required for a centered dual evaluator"))
    else
        dual_evaluator === dual_value_gradient! &&
            throw(ArgumentError("centered legacy evaluator required with analytic reference"))
    end

    aa = anderson_workspace === nothing ? AndersonKKTWorkspace(graph, lambda) :
        anderson_workspace
    aa isa AndersonKKTWorkspace && aa.graph === graph ||
        throw(ArgumentError("Anderson workspace belongs to another graph"))
    length(aa.theta) == length(lambda) || throw(DimensionMismatch("Anderson workspace size"))
    _clear_anderson_history!(aa)
    coordinate = aa.analytic_cache.coordinate
    gradient = aa.gradient
    trial_gradient = aa.trial_gradient
    exact_gradient = aa.exact_gradient

    analytic_evaluations = 0
    pattern_evaluations = 0
    kkt_maps = 0
    root_iterations = 0
    check_messages = 0
    direct_check_fallbacks = 0
    product_check_messages = 0
    aggregate_fallback_checks = 0
    anderson_attempts = 0
    anderson_accepted = 0
    fixed_point_attempts = 0
    fixed_point_accepted = 0
    backtracks = 0
    safeguard_rejections = 0
    coefficient_failures = 0
    coordinate_sweeps = 0
    coordinate_root_iterations = 0
    coordinate_check_messages = 0
    history_resets = 0
    fast_moment_safe_checks = 0
    fast_moment_fallback_checks = 0
    materialized_at_lambda = false
    reported_value = Inf
    function fast_evaluate!(target_gradient, target_lambda)
        evaluated_value = if checked_reference === nothing
            fast_analytic_dual_value_gradient!(target_gradient,target_lambda,
                base_field,graph,workspace,aa.fast_moments)
        else
            fast_analytic_centered_dual_value_gradient!(target_gradient,
                target_lambda,base_field,graph,workspace,aa.fast_moments,
                checked_reference)
        end
        analytic_evaluations += 1
        fast_moment_safe_checks += aa.fast_moments.safe_checks
        fast_moment_fallback_checks += aa.fast_moments.fallback_checks
        evaluated_value
    end
    value = fast_evaluate!(gradient,lambda)
    kkt_residual = maximum(abs, gradient)
    trace = NamedTuple[]

    function result(status, iterations)
        (; status, iterations,
         evaluations=analytic_evaluations + pattern_evaluations,
         analytic_evaluations, pattern_evaluations,
         gradient_norm=maximum(abs, gradient), kkt_residual,
         value=reported_value,
         cg_iterations=0, hessian_products=0, newton_trace=NamedTuple[],
         coordinate_sweeps, coordinate_root_iterations,
         coordinate_check_messages,
         kkt_maps, kkt_root_iterations=root_iterations,
         kkt_check_messages=check_messages,
         product_check_messages, aggregate_fallback_checks,
         direct_check_fallbacks,
         anderson_depth=KKT_ANDERSON_DEPTH,
         anderson_attempts, anderson_accepted,
         fixed_point_attempts, fixed_point_accepted,
         anderson_backtracks=backtracks,
         safeguard_rejections, coefficient_failures,
         anderson_history_resets=history_resets,
         fast_moment_safe_checks, fast_moment_fallback_checks,
         anderson_trace=trace,
         analytic_check_messages=analytic_evaluations * length(lambda),
         materialized_at_lambda, final_gradient=gradient,
         bp_calls=0, minsum_calls=0, decoder_derivative_calls=0,
         fallback_outputs=0)
    end

    function materialize!()
        reported_value = dual_evaluator(exact_gradient, lambda, base_field,
                                        graph, workspace)
        pattern_evaluations += 1
        copyto!(gradient, exact_gradient)
        kkt_residual = maximum(abs, gradient)
        materialized_at_lambda = true
        reported_value
    end

    function finish!(status, iterations; require_kkt=false)
        if time() < deadline || require_kkt
            materialize!()
            if !isfinite(reported_value) || !all(isfinite, gradient)
                return result(:nonfinite, iterations)
            end
            if require_kkt && kkt_residual > kkt_tolerance
                return result(:kkt_failed, iterations)
            end
        else
            reported_value = value
        end
        result(status, iterations)
    end

    (!isfinite(value) || !all(isfinite, gradient)) &&
        return finish!(:nonfinite, 0)

    for iteration in 0:max_inner
        kkt_residual = maximum(abs, gradient)
        time() >= deadline && return finish!(:time_limit, iteration)
        gradient_threshold = max(gradient_tol,
            min(acceptance_gradient_limit,kkt_tolerance))
        if maximum(abs, gradient) <= gradient_threshold
            materialize!()
            (!isfinite(reported_value) || !all(isfinite, gradient)) &&
                return result(:nonfinite, iteration)
            kkt_residual <= kkt_tolerance ||
                return result(:kkt_failed, iteration)
            if maximum(abs, gradient) <= gradient_tol
                return result(:converged, iteration)
            end
            if accept_candidate !== nothing &&
               maximum(abs, gradient) <= acceptance_gradient_limit &&
               accept_candidate(workspace)
                return result(:sufficient_decrease, iteration)
            end
        end
        iteration == max_inner && return finish!(:iteration_limit, iteration)

        @inbounds for edge in eachindex(lambda)
            aa.theta[edge] = -2lambda[edge]
        end
        map_state = exact_kkt_map!(aa, aa.theta, base_field, graph,
                                   workspace.bit_diagonal)
        kkt_maps += 1
        root_iterations += map_state.root_iterations
        check_messages += map_state.check_messages
        product_check_messages += map_state.product_messages
        aggregate_fallback_checks += map_state.aggregate_fallback_checks
        direct_check_fallbacks += map_state.fallback_messages
        _append_anderson_history!(aa)
        accelerated = _anderson_proposal!(aa; regularization)
        accelerated ? (anderson_attempts += 1) : (fixed_point_attempts += 1)
        !accelerated && aa.history_size >= 2 && (coefficient_failures += 1)

        accepted = false
        accepted_step = 0.0
        trial_value = Inf
        for backtrack in 0:(maximum_backtracks - 1)
            time() >= deadline && return finish!(:time_limit, iteration)
            step = exp2(-backtrack)
            @inbounds for edge in eachindex(lambda)
                aa.trial_theta[edge] = aa.theta[edge] +
                    step * (aa.proposal_theta[edge] - aa.theta[edge])
                aa.trial_lambda[edge] = -aa.trial_theta[edge] / 2
            end
            all(isfinite, aa.trial_lambda) || begin
                backtracks += 1
                continue
            end
            trial_value = fast_evaluate!(trial_gradient,aa.trial_lambda)
            rounding = 32eps(Float64) * (1 + abs(value))
            if isfinite(trial_value) && all(isfinite, trial_gradient) &&
               trial_value <= value + rounding
                accepted = true
                accepted_step = step
                break
            end
            backtracks += 1
        end

        if accepted
            copyto!(lambda, aa.trial_lambda)
            copyto!(gradient, trial_gradient)
            value = trial_value
            reported_value = value
            materialized_at_lambda = false
            accelerated ? (anderson_accepted += 1) : (fixed_point_accepted += 1)
        else
            safeguard_rejections += 1
            copyto!(aa.saved_lambda, lambda)
            reset_coordinate_workspace!(coordinate, graph, lambda) ||
                return finish!(:nonfinite, iteration)
            sweep = coordinate_sweep!(lambda, base_field, graph,
                workspace.bit_diagonal, coordinate; deadline)
            coordinate_root_iterations += sweep.root_iterations
            coordinate_check_messages += sweep.check_messages
            if !sweep.completed
                copyto!(lambda, aa.saved_lambda)
                return finish!(:time_limit, iteration)
            end
            coordinate_sweeps += 1
            trial_value = fast_evaluate!(trial_gradient,lambda)
            rounding = 32eps(Float64) * (1 + abs(value))
            if !(isfinite(trial_value) && all(isfinite, trial_gradient) &&
                 trial_value <= value + rounding)
                copyto!(lambda, aa.saved_lambda)
                value = fast_evaluate!(gradient,lambda)
                return finish!(:coordinate_nonmonotone, iteration)
            end
            copyto!(gradient, trial_gradient)
            value = trial_value
            reported_value = value
            materialized_at_lambda = false
            _clear_anderson_history!(aa)
            history_resets += 1
        end

        kkt_residual = maximum(abs, gradient)
        push!(trace, (iteration=iteration + 1, value=value,
            kkt_residual, map_residual=map_state.residual_norm,
            accelerated, accepted, step=accepted_step,
            coordinate_fallback=!accepted,
            history_size=aa.history_size,
            product_messages=map_state.product_messages,
            aggregate_fallback_checks=map_state.aggregate_fallback_checks,
            direct_check_fallbacks=map_state.fallback_messages))
    end
    error("unreachable Anderson KKT exit")
end

