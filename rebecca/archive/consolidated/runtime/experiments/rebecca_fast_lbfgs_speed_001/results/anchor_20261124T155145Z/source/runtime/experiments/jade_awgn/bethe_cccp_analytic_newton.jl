# Included inside BetheCCCP after the retained Newton and exact coordinate
# implementations.  This solver keeps Newton--PCG, but replaces every ordinary
# parity-pattern evaluation by the exact sum-product partition, marginals, and
# covariance.  The legacy pattern evaluator is called only at a candidate exit
# so the unchanged outer feasibility and objective guards see their original
# representation.

function reset_coordinate_workspace!(coordinate::CoordinateWorkspace,
                                     graph::BetheGraph, lambda)
    @inbounds for c in eachindex(graph.checks)
        first_edge = graph.edge_offsets[c]
        degree = length(graph.checks[c])
        tree = coordinate.trees[c]
        base = coordinate.tree_bases[c]
        for position in 1:degree
            edge = first_edge + position - 1
            theta = -2lambda[edge]
            isfinite(theta) || return false
            coordinate.theta[edge] = theta
            tree[base + position - 1] = check_leaf(theta)
        end
        for node in (base-1):-1:1
            tree[node] = combine_check_aggregate(tree[2node], tree[2node+1])
        end
    end
    true
end

@inline function aggregate_log_phi_sum(aggregate::CheckAggregate)
    aggregate.scaled_sum == 0 && return -Inf
    aggregate.max_logphi + log(aggregate.scaled_sum)
end

# log(1 + coefficient*prod(tanh(theta/2))) from the zero-safe phi aggregate.
# coefficient is +1 or -1 and may include the conditioned parity sign.
@inline function log_one_plus_check_product(aggregate::CheckAggregate,
                                            coefficient::Int)
    coefficient in (-1,1) || throw(ArgumentError("check-product sign must be +/-1"))
    aggregate.zeros > 0 && return 0.0
    signed = coefficient * Int(aggregate.sign)
    log_sum = aggregate_log_phi_sum(aggregate)
    if log_sum == -Inf
        return signed > 0 ? LOG_TWO : -Inf
    elseif log_sum > log(746.0)
        return 0.0
    elseif log_sum < -20
        # S=sum(phi) is tiny.  The negative branch is approximately log(S),
        # which remains representable even when S itself underflows.
        S = exp(log_sum)
        return signed > 0 ? LOG_TWO - S/2 : log_sum + log1p(-S/2)
    end
    S = exp(log_sum)
    signed > 0 ? log1p(exp(-S)) : log(-expm1(-S))
end

@inline softplus(a::Float64) = max(a,0.0)+log1p(exp(-abs(a)))

@inline function logaddexp(a::Float64,b::Float64)
    largest = max(a,b)
    largest == -Inf && return -Inf
    largest == Inf && return Inf
    largest+log1p(exp(-abs(a-b)))
end

# Evaluate the raw parity-factor log partition around a parity-valid bipolar
# pivot.  The two-state log-semiring recursion sums even and odd flip sets
# relative to that pivot, so no O(abs(theta)) parity correction is subtracted
# from an O(abs(theta)) softplus term.
function raw_check_log_partition(coordinate::CoordinateWorkspace,
                                 graph::BetheGraph, check::Int)
    first_edge = graph.edge_offsets[check]
    degree = length(graph.checks[check])
    parity = Int(graph.parity_signs[check])
    sign_product = 1
    pivot_position = 1
    smallest_magnitude = Inf
    @inbounds for position in 1:degree
        theta = coordinate.theta[first_edge+position-1]
        sign_product *= signbit(theta) && theta != 0 ? -1 : 1
        magnitude = abs(theta)
        if magnitude < smallest_magnitude
            smallest_magnitude = magnitude
            pivot_position = position
        end
    end
    flip_position = sign_product == parity ? 0 : pivot_position
    pivot_score = 0.0
    log_even = 0.0
    log_odd = -Inf
    @inbounds for position in 1:degree
        theta = coordinate.theta[first_edge+position-1]
        pivot_sign = signbit(theta) && theta != 0 ? -1 : 1
        position == flip_position && (pivot_sign = -pivot_sign)
        pivot_score += pivot_sign*theta/2
        flip_score = -pivot_sign*theta
        previous_even,previous_odd = log_even,log_odd
        log_even = logaddexp(previous_even,previous_odd+flip_score)
        log_odd = logaddexp(previous_odd,previous_even+flip_score)
    end
    pivot_score+log_even
end

# The centered check term is the same two-state recursion relative to the fixed
# bit reference.  If that reference violates the conditioned parity, the odd
# rather than the even flip class is selected.  This is exactly
# raw_check-log(dot(reference,theta)/2), without a large affine subtraction.
function centered_check_log_partition(coordinate::CoordinateWorkspace,
                                      graph::BetheGraph, check::Int, reference)
    first_edge = graph.edge_offsets[check]
    degree = length(graph.checks[check])
    reference_product = 1
    log_even = 0.0
    log_odd = -Inf
    @inbounds for position in 1:degree
        edge = first_edge+position-1
        reference_sign = Int(reference[graph.edge_bits[edge]])
        reference_product *= reference_sign
        flip_score = -reference_sign*coordinate.theta[edge]
        previous_even,previous_odd = log_even,log_odd
        log_even = logaddexp(previous_even,previous_odd+flip_score)
        log_odd = logaddexp(previous_odd,previous_even+flip_score)
    end
    target_product = Int(graph.parity_signs[check])*reference_product
    target_product > 0 ? log_even : log_odd
end

# The ordinary product identity is materially cheaper than the two-state
# recursion on the moderate fields seen in the receiver.  Its only hazard is
# subtracting two huge terms when a concentrated parity factor disagrees with
# the chosen reference.  Use it unless that cancellation would discard more
# than roughly ten decimal digits; the pivot recursion remains the exact
# fallback for those rare checks.
function direct_check_log_partition(coordinate::CoordinateWorkspace,
                                    graph::BetheGraph,check::Int,reference)
    first_edge = graph.edge_offsets[check]
    degree = length(graph.checks[check])
    aggregate = coordinate.trees[check][1]
    parity = Int(graph.parity_signs[check])
    leading = 0.0
    @inbounds for position in 1:degree
        edge = first_edge+position-1
        theta = coordinate.theta[edge]
        leading += reference === nothing ? logtwo_cosh(theta/2) :
            softplus(-reference[graph.edge_bits[edge]]*theta)
    end
    correction = -LOG_TWO+log_one_plus_check_product(aggregate,parity)
    value = leading+correction
    scale = abs(leading)+abs(correction)
    safe = isfinite(value) && scale <= 1e6*(1+abs(value))
    safe ? value : reference === nothing ?
        raw_check_log_partition(coordinate,graph,check) :
        centered_check_log_partition(coordinate,graph,check,reference)
end

@inline function aggregate_phi_sum(aggregate::CheckAggregate)
    aggregate.scaled_sum == 0 && return 0.0
    exp(aggregate.max_logphi)*aggregate.scaled_sum
end

@inline function leaf_log_weight(theta::Float64, aggregate::CheckAggregate)
    # Keep the large common log-phi offset out of the subtraction.  In
    # particular, equal theta=1e16 leaves retain weight 1/d rather than losing
    # log(d) at the scale of the common offset.
    (log_phi_abs(abs(theta))-aggregate.max_logphi)-log(aggregate.scaled_sum)
end

@inline function log_sinh_positive(x::Float64)
    x > 0 || throw(ArgumentError("positive sinh argument required"))
    x < 20 ? log(sinh(x)) : x-LOG_TWO+log1p(-exp(-2x))
end

@inline function signed_sinh_ratio(r::Float64, x::Float64)
    r == 0 && return 0.0
    # sinh(r*x)/sinh(x), including its continuous x -> 0 limit.  The series
    # avoids two underflows for saturated, parity-inconsistent fields.
    if x < 1e-4
        x2 = x*x
        r2x2 = r*r*x2
        numerator = 1+r2x2/6+r2x2*r2x2/120
        denominator = 1+x2/6+x2*x2/120
        return r*numerator/denominator
    end
    log_magnitude = log_sinh_positive(abs(r)*x)-log_sinh_positive(x)
    copysign(exp(min(0.0,log_magnitude)),r)
end

@inline function normalized_check_mean(theta::Float64,
                                       aggregate::CheckAggregate,
                                       parity::Int)
    log_weight = leaf_log_weight(theta,aggregate)
    weight = clamp(exp(min(0.0,log_weight)),0.0,1.0)
    imbalance = 1-2weight
    S = aggregate_phi_sum(aggregate)
    signed_product = parity*Int(aggregate.sign)
    magnitude = if signed_product > 0
        x = S/2
        exp(min(0.0,logtwo_cosh(abs(imbalance)*x)-logtwo_cosh(x)))
    else
        signed_sinh_ratio(imbalance,S/2)
    end
    theta_sign = signbit(theta) ? -1.0 : 1.0
    clamp(theta_sign*magnitude,-1.0,1.0)
end

@inline function log_hyperbolic_sinc(x::Float64)
    x >= 0 && isfinite(x) || throw(ArgumentError("finite nonnegative argument required"))
    x == 0 && return 0.0
    if x < 1e-4
        x2 = x*x
        return x2/6-x2*x2/180+x2*x2*x2/2835
    end
    x-LOG_TWO+log(-expm1(-2x))-log(x)
end

@inline function log_check_scale_ratio(S::Float64, signed_product::Int)
    # log(S/(1+q*exp(-S))).  The q=-1 ratio tends to one as S -> 0.
    if signed_product > 0
        S == 0 && return -Inf
        return log(S)-log1p(exp(-S))
    end
    S == 0 && return 0.0
    S < 1e-4 && return S/2-S*S/24+S^4/2880
    log(S)-log(-expm1(-S))
end

@inline function stable_variance_from_mean(mean::Float64)
    max(0.0,(1-mean)*(1+mean))
end

@inline function unconstrained_spin_variance(theta::Float64)
    tail = exp(-abs(theta))
    4tail/(1+tail)^2
end

# A conditioned-parity covariance is diagonal plus one signed rank-one term
# whenever no incoming field is exactly zero.  Retaining that structure makes
# every PCG Hessian product and block-preconditioner solve O(d), rather than
# materializing an O(d^2) multiply for each degree-d check on every PCG step.
# Dense blocks remain as an exact fallback for the measure-zero zero-field
# cases and as an independent representation for numerical tests.
mutable struct AnalyticDualHessianWorkspace
    bit_variances::Vector{Float64}
    bit_sums::Vector{Float64}
    covariances::Vector{Matrix{Float64}}
    diagonal_corrections::Vector{Vector{Float64}}
    rank_vectors::Vector{Vector{Float64}}
    rank_signs::Vector{Int8}
    structured::BitVector
    inverse_diagonals::Vector{Vector{Float64}}
    scaled_vectors::Vector{Vector{Float64}}
    preconditioner_denominators::Vector{Float64}
    dense_preconditioner::BitVector
    preconditioners::Vector{Cholesky{Float64,Matrix{Float64}}}
    shift::Float64
end

function AnalyticDualHessianWorkspace(graph::BetheGraph)
    dimensions = length.(graph.checks)
    covariances = [zeros(d,d) for d in dimensions]
    diagonal_corrections = [zeros(d) for d in dimensions]
    rank_vectors = [zeros(d) for d in dimensions]
    inverse_diagonals = [zeros(d) for d in dimensions]
    scaled_vectors = [zeros(d) for d in dimensions]
    preconditioners = [cholesky(Matrix{Float64}(I,d,d)) for d in dimensions]
    AnalyticDualHessianWorkspace(zeros(graph.n),zeros(graph.n),covariances,
        diagonal_corrections,rank_vectors,ones(Int8,length(dimensions)),
        falses(length(dimensions)),inverse_diagonals,scaled_vectors,
        ones(length(dimensions)),falses(length(dimensions)),preconditioners,0.0)
end

struct AnalyticSolverCache
    graph::BetheGraph
    coordinate::CoordinateWorkspace
    hessian::AnalyticDualHessianWorkspace
end

AnalyticSolverCache(graph::BetheGraph,lambda) = AnalyticSolverCache(
    graph,CoordinateWorkspace(graph,lambda),AnalyticDualHessianWorkspace(graph))

@inline function excluded_pair_aggregate(coordinate::CoordinateWorkspace,
                                         graph::BetheGraph, check::Int,
                                         first_position::Int, second_position::Int)
    first_position < second_position || throw(ArgumentError("ordered pair required"))
    degree = length(graph.checks[check])
    tree = coordinate.trees[check]
    base = coordinate.tree_bases[check]
    combine_check_aggregate(
        combine_check_aggregate(tree_range(tree,base,1,first_position-1),
                                tree_range(tree,base,first_position+1,second_position-1)),
        tree_range(tree,base,second_position+1,degree))
end

function _analytic_dual_value_gradient!(gradient, lambda, base_field,
                                        graph::BetheGraph, workspace::DualWorkspace,
                                        coordinate::CoordinateWorkspace, reference)
    length(lambda) == length(graph.edge_bits) || throw(DimensionMismatch("multiplier length"))
    reset_coordinate_workspace!(coordinate,graph,lambda) || begin
        fill!(gradient,NaN)
        return Inf
    end
    copyto!(workspace.fields,base_field)
    @inbounds for edge in eachindex(lambda)
        workspace.fields[graph.edge_bits[edge]] += lambda[edge]
    end
    value = 0.0
    @inbounds for bit in 1:graph.n
        field = workspace.fields[bit]
        diagonal = workspace.bit_diagonal[bit]
        isfinite(field) || begin
            fill!(gradient,NaN)
            return Inf
        end
        response = diagonal == 0 ? (z=field,mean=tanh(field)) :
            quadratic_bit_response(field,diagonal)
        normalizer = logtwo_cosh(response.z)
        workspace.means[bit] = response.mean
        workspace.log_plus[bit] = response.z-normalizer
        workspace.log_minus[bit] = -response.z-normalizer
        if reference === nothing
            value += normalizer+(diagonal/2)*response.mean^2
        else
            a = -2reference[bit]*response.z
            softplus = max(a,0.0)+log1p(exp(-abs(a)))
            opposite_probability = a >= 0 ? inv(1+exp(-a)) : exp(a)/(1+exp(a))
            value += softplus+(diagonal*opposite_probability)*(2opposite_probability)
        end
    end
    @inbounds for check in eachindex(graph.checks)
        first_edge = graph.edge_offsets[check]
        degree = length(graph.checks[check])
        tree = coordinate.trees[check]
        aggregate = tree[1]
        parity = Int(graph.parity_signs[check])
        check_value = direct_check_log_partition(coordinate,graph,check,reference)
        for position in 1:degree
            edge = first_edge + position - 1
            theta = coordinate.theta[edge]
            check_mean = if aggregate.zeros == 0
                normalized_check_mean(theta,aggregate,parity)
            else
                message = coordinate_check_message(coordinate,graph,edge)
                coordinate.edge_messages[edge] = message
                tanh((theta+message)/2)
            end
            workspace.check_means[edge] = check_mean
            gradient[edge] = workspace.means[graph.edge_bits[edge]]-check_mean
        end
        value += check_value
    end
    value
end

function analytic_dual_value_gradient!(gradient,lambda,base_field,
                                       graph::BetheGraph,workspace::DualWorkspace,
                                       coordinate::CoordinateWorkspace)
    _analytic_dual_value_gradient!(gradient,lambda,base_field,graph,workspace,
                                   coordinate,nothing)
end

function analytic_centered_dual_value_gradient!(gradient,lambda,base_field,
                                                graph::BetheGraph,
                                                workspace::DualWorkspace,
                                                coordinate::CoordinateWorkspace,
                                                reference)
    checked = checked_dual_reference(reference,graph)
    _analytic_dual_value_gradient!(gradient,lambda,base_field,graph,workspace,
                                   coordinate,checked)
end

function update_analytic_dual_hessian!(h::AnalyticDualHessianWorkspace,
                                       workspace::DualWorkspace,
                                       graph::BetheGraph,
                                       coordinate::CoordinateWorkspace)
    @inbounds for bit in 1:graph.n
        variance = 4exp(workspace.log_plus[bit]+workspace.log_minus[bit])
        diagonal = workspace.bit_diagonal[bit]
        h.bit_variances[bit] = diagonal == 0 ? variance : variance/(1+diagonal*variance)
    end
    largest_diagonal = 0.0
    @inbounds for check in eachindex(graph.checks)
        covariance = h.covariances[check]
        diagonal_correction = h.diagonal_corrections[check]
        rank_vector = h.rank_vectors[check]
        fill!(covariance,0.0)
        fill!(diagonal_correction,0.0)
        fill!(rank_vector,0.0)
        h.structured[check] = false
        h.dense_preconditioner[check] = false
        first_edge = graph.edge_offsets[check]
        degree = length(graph.checks[check])
        parity = Int(graph.parity_signs[check])
        aggregate = coordinate.trees[check][1]
        for position in 1:degree
            edge = first_edge+position-1
            covariance[position,position] =
                stable_variance_from_mean(workspace.check_means[edge])
        end
        if aggregate.zeros == 0
            S = aggregate_phi_sum(aggregate)
            signed_product = parity*Int(aggregate.sign)
            log_scale = log_check_scale_ratio(S,signed_product)
            h.rank_signs[check] = Int8(signed_product)
            h.structured[check] = true
            # The diagonal and the message vector are scratch until the block
            # is assembled.  Reusing them avoids two heap allocations per
            # check on every Newton step.
            for position in 1:degree
                edge = first_edge+position-1
                theta = coordinate.theta[edge]
                covariance[position,position] = leaf_log_weight(theta,aggregate)
                coordinate.edge_messages[edge] =
                    log_hyperbolic_sinc(exp(log_phi_abs(abs(theta))))
                log_magnitude = LOG_TWO-S/2+log_scale+
                    covariance[position,position]+coordinate.edge_messages[edge]
                magnitude = exp(log_magnitude)
                isfinite(magnitude) || return false
                rank_vector[position] = copysign(magnitude,theta)
            end
            for first_position in 1:(degree-1), second_position in (first_position+1):degree
                value = signed_product*rank_vector[first_position]*rank_vector[second_position]
                covariance[first_position,second_position] = value
                covariance[second_position,first_position] = value
            end
            for position in 1:degree
                edge = first_edge+position-1
                log_weight = covariance[position,position]
                excluded = excluded_aggregate(coordinate,graph,edge)
                log_rest_weight = ((excluded.max_logphi-aggregate.max_logphi)+
                                   log(excluded.scaled_sum/aggregate.scaled_sum))
                log_variance = 2LOG_TWO-S+2log_scale+log_weight+
                    log_rest_weight+coordinate.edge_messages[edge]+
                    log_hyperbolic_sinc(aggregate_phi_sum(excluded))
                variance = exp(log_variance)
                isfinite(variance) || return false
                variance = clamp(variance,0.0,1.0)
                covariance[position,position] = variance
                correction = variance-signed_product*rank_vector[position]^2
                isfinite(correction) || return false
                # For a positive rank-one term the exact diagonal remainder
                # can be negative when one field dominates.  The complete
                # covariance is still PSD; Sherman--Morrison is used only if
                # the shifted diagonal is itself positive, otherwise the
                # exact dense Cholesky fallback handles this check.
                diagonal_correction[position] = correction
            end
        else
            # With at least one zero field the full tanh product vanishes.  A
            # pair covariance is nonzero only when excluding that pair removes
            # every zero; the expression below is then exact and cancellation
            # free.
            for first_position in 1:(degree-1), second_position in (first_position+1):degree
                first_edge_index = first_edge+first_position-1
                second_edge_index = first_edge+second_position-1
                cavity = excluded_pair_aggregate(coordinate,graph,check,
                                                 first_position,second_position)
                value = 0.0
                if cavity.zeros == 0
                    magnitude = exp(-aggregate_phi_sum(cavity))*
                        unconstrained_spin_variance(coordinate.theta[first_edge_index])*
                        unconstrained_spin_variance(coordinate.theta[second_edge_index])
                    sign_value = parity*Int(cavity.sign)
                    value = copysign(magnitude,sign_value)
                end
                covariance[first_position,second_position] = value
                covariance[second_position,first_position] = value
            end
            for position in 1:degree
                diagonal_correction[position] = covariance[position,position]
            end
        end
        for position in 1:degree
            edge = first_edge+position-1
            largest_diagonal = max(largest_diagonal,
                covariance[position,position]+h.bit_variances[graph.edge_bits[edge]])
        end
    end
    h.shift = max(1e-12,1e-10*largest_diagonal)
    @inbounds for check in eachindex(graph.checks)
        first_edge = graph.edge_offsets[check]
        if h.structured[check]
            inverse_diagonal = h.inverse_diagonals[check]
            scaled_vector = h.scaled_vectors[check]
            rank_vector = h.rank_vectors[check]
            denominator = 1.0
            rank_sign = Int(h.rank_signs[check])
            valid = true
            for position in eachindex(rank_vector)
                diagonal = h.diagonal_corrections[check][position]+
                    h.bit_variances[graph.edge_bits[first_edge+position-1]]+h.shift
                if !(isfinite(diagonal) && diagonal > 0)
                    valid = false
                    break
                end
                inverse_diagonal[position] = inv(diagonal)
                scaled_vector[position] = inverse_diagonal[position]*rank_vector[position]
                denominator += rank_sign*rank_vector[position]*scaled_vector[position]
            end
            if valid && isfinite(denominator) && denominator > 64eps(Float64)
                h.preconditioner_denominators[check] = denominator
                continue
            end
            h.dense_preconditioner[check] = true
        end
        block = h.preconditioners[check].factors
        copyto!(block,h.covariances[check])
        for position in axes(block,1)
            block[position,position] +=
                h.bit_variances[graph.edge_bits[first_edge+position-1]]+h.shift
        end
        factor = cholesky!(Symmetric(block,:L);check=false)
        isposdef(factor) || return false
        h.preconditioners[check] = factor
    end
    true
end

function dual_hessian_product!(result,direction,graph::BetheGraph,
                               h::AnalyticDualHessianWorkspace;
                               shifted::Bool=false)
    fill!(h.bit_sums,0.0)
    @inbounds for edge in eachindex(direction)
        h.bit_sums[graph.edge_bits[edge]] += direction[edge]
    end
    @inbounds for edge in eachindex(direction)
        bit = graph.edge_bits[edge]
        result[edge] = h.bit_variances[bit]*h.bit_sums[bit]
        shifted && (result[edge] += h.shift*direction[edge])
    end
    @inbounds for check in eachindex(graph.checks)
        first_edge = graph.edge_offsets[check]
        if h.structured[check]
            rank_vector = h.rank_vectors[check]
            rank_dot = 0.0
            for position in eachindex(rank_vector)
                rank_dot += rank_vector[position]*direction[first_edge+position-1]
            end
            rank_sign = Int(h.rank_signs[check])
            diagonal = h.diagonal_corrections[check]
            for position in eachindex(rank_vector)
                edge = first_edge+position-1
                result[edge] += diagonal[position]*direction[edge]+
                    rank_sign*rank_vector[position]*rank_dot
            end
        else
            covariance = h.covariances[check]
            for row in axes(covariance,1), column in axes(covariance,2)
                result[first_edge+row-1] +=
                    covariance[row,column]*direction[first_edge+column-1]
            end
        end
    end
    result
end

function apply_dual_preconditioner!(result,residual,graph::BetheGraph,
                                    h::AnalyticDualHessianWorkspace)
    @inbounds for check in eachindex(graph.checks)
        first_edge = graph.edge_offsets[check]
        if h.structured[check] && !h.dense_preconditioner[check]
            inverse_diagonal = h.inverse_diagonals[check]
            scaled_vector = h.scaled_vectors[check]
            rank_vector = h.rank_vectors[check]
            projection = 0.0
            for position in eachindex(rank_vector)
                edge = first_edge+position-1
                result[edge] = inverse_diagonal[position]*residual[edge]
                projection += rank_vector[position]*result[edge]
            end
            coefficient = Int(h.rank_signs[check])*projection/
                h.preconditioner_denominators[check]
            for position in eachindex(rank_vector)
                edge = first_edge+position-1
                result[edge] -= coefficient*scaled_vector[position]
            end
        else
            range = first_edge:(graph.edge_offsets[check+1]-1)
            copyto!(@view(result[range]),@view(residual[range]))
            ldiv!(h.preconditioners[check],@view(result[range]))
        end
    end
    result
end

"""
Newton--PCG on the unchanged CCCP dual using analytic sum-product check
moments.  Pattern tables are materialized only for the legacy acceptance gate.
"""
function analytic_sp_newton_bound!(lambda,base_field,graph::BetheGraph,
                                   workspace::DualWorkspace;
                                   max_inner,history,gradient_tol,deadline,
                                   accept_candidate=nothing,
                                   acceptance_gradient_limit=0.0,
                                   dual_evaluator=dual_value_gradient!,
                                   analytic_reference=nothing,
                                   analytic_cache=nothing,
                                   warm_coordinate_sweeps::Int=0)
    length(lambda) == length(graph.edge_bits) || throw(DimensionMismatch("multiplier length"))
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
    dimension = length(lambda)
    gradient = zeros(dimension)
    trial_gradient = similar(gradient)
    exact_gradient = similar(gradient)
    trial = similar(lambda)
    direction = similar(lambda)
    residual = similar(gradient)
    preconditioned = similar(gradient)
    search = similar(gradient)
    product = similar(gradient)
    cache = analytic_cache === nothing ? AnalyticSolverCache(graph,lambda) : analytic_cache
    cache isa AnalyticSolverCache && cache.graph === graph ||
        throw(ArgumentError("analytic solver cache belongs to another graph"))
    hessian = cache.hessian
    coordinate = cache.coordinate
    warm_root_iterations = 0
    warm_check_messages = 0
    completed_warm_sweeps = 0
    for _ in 1:warm_coordinate_sweeps
        sweep = coordinate_sweep!(lambda,base_field,graph,workspace.bit_diagonal,
                                  coordinate;deadline)
        warm_root_iterations += sweep.root_iterations
        warm_check_messages += sweep.check_messages
        sweep.completed || break
        completed_warm_sweeps += 1
    end
    value = _analytic_dual_value_gradient!(gradient,lambda,base_field,graph,
                                            workspace,coordinate,checked_reference)
    analytic_evaluations = 1
    pattern_evaluations = 0
    cg_iterations = 0
    hessian_products = 0
    newton_trace = NamedTuple[]
    reported_value = value
    materialized_at_lambda = false
    result(status,iterations) = (;status,iterations,
        evaluations=analytic_evaluations+pattern_evaluations,
        analytic_evaluations,pattern_evaluations,
        gradient_norm=maximum(abs,gradient),value=reported_value,
        cg_iterations,hessian_products,newton_trace,
        coordinate_sweeps=0,coordinate_root_iterations=0,coordinate_check_messages=0,
        warm_coordinate_sweeps=completed_warm_sweeps,
        warm_coordinate_root_iterations=warm_root_iterations,
        warm_coordinate_check_messages=warm_check_messages,
        analytic_check_messages=analytic_evaluations*length(lambda),
        analytic_hessian_builds=length(newton_trace),materialized_at_lambda,
        final_gradient=gradient)
    (!isfinite(value) || !all(isfinite,gradient)) && return result(:nonfinite,0)

    function materialize!()
        reported_value = dual_evaluator(exact_gradient,lambda,base_field,graph,workspace)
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
            if accept_candidate !== nothing && norm_inf <= acceptance_gradient_limit &&
               accept_candidate(workspace)
                return result(time() < deadline ? :sufficient_decrease : :time_limit,iteration)
            end
        end
        iteration == min(max_inner,80) && return result(:iteration_limit,iteration)
        update_analytic_dual_hessian!(hessian,workspace,graph,coordinate) ||
            return result(:linear_solve_failed,iteration)
        cg = pcg_newton_direction!(direction,gradient,graph,hessian,residual,
            preconditioned,search,product;deadline)
        cg_iterations += cg.iterations
        hessian_products += cg.products
        if !(cg.status in (:converged,:iteration_limit))
            push!(newton_trace,(iteration=iteration+1,value=value,
                gradient_norm=norm_inf,shift=hessian.shift,step=0.0,
                cg_iterations=cg.iterations,hessian_products=cg.products,
                linear_residual=cg.residual_norm,linear_tolerance=cg.relative_tolerance,
                cg_status=cg.status,status=cg.status))
            return result(cg.status,iteration)
        end
        slope = dot(gradient,direction)
        all(isfinite,direction) && isfinite(slope) && slope < 0 ||
            return result(:linear_solve_failed,iteration)
        step = 1.0
        accepted = false
        trial_value = Inf
        for _ in 1:60
            time() >= deadline && return result(:time_limit,iteration)
            @. trial = lambda+step*direction
            trial_value = _analytic_dual_value_gradient!(trial_gradient,trial,base_field,
                graph,workspace,coordinate,checked_reference)
            analytic_evaluations += 1
            rounding = 8eps(Float64)*(1+abs(value))
            if isfinite(trial_value) && all(isfinite,trial_gradient) &&
               trial_value <= value+1e-4*step*slope+rounding
                accepted = true
                break
            end
            step *= 0.5
        end
        if !accepted
            value = _analytic_dual_value_gradient!(gradient,lambda,base_field,graph,
                                                    workspace,coordinate,checked_reference)
            analytic_evaluations += 1
            return result(:line_search_failed,iteration)
        end
        copyto!(lambda,trial)
        copyto!(gradient,trial_gradient)
        materialized_at_lambda = false
        value = trial_value
        reported_value = value
        push!(newton_trace,(iteration=iteration+1,value=value,
            gradient_norm=maximum(abs,gradient),shift=hessian.shift,step=step,
            cg_iterations=cg.iterations,hessian_products=cg.products,
            linear_residual=cg.residual_norm,linear_tolerance=cg.relative_tolerance,
            cg_status=cg.status,status=:accepted))
    end
    error("unreachable analytic Newton exit")
end
