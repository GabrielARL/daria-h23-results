# Included inside BetheCCCP.  This is an exact block-coordinate solver for
# the same convex CCCP tangent problem used by the retained Newton--PCG path.
# The production multiplier lambda_e and the paper's variable-to-check LLR
# theta_e obey theta_e = -2lambda_e.

struct CheckAggregate
    zeros::Int
    sign::Int8
    max_logphi::Float64
    scaled_sum::Float64
end

const EMPTY_CHECK_AGGREGATE = CheckAggregate(0, Int8(1), -Inf, 0.0)
const LOG_TWO = log(2.0)

@inline function combine_check_aggregate(a::CheckAggregate, b::CheckAggregate)
    sign = Int8(a.sign * b.sign)
    zeros = a.zeros + b.zeros
    if a.scaled_sum == 0
        return CheckAggregate(zeros, sign, b.max_logphi, b.scaled_sum)
    elseif b.scaled_sum == 0
        return CheckAggregate(zeros, sign, a.max_logphi, a.scaled_sum)
    end
    largest = max(a.max_logphi, b.max_logphi)
    scaled = a.scaled_sum * exp(a.max_logphi - largest) +
             b.scaled_sum * exp(b.max_logphi - largest)
    CheckAggregate(zeros, sign, largest, scaled)
end

# phi(x) = -log(tanh(x/2)).  Returning log(phi(x)) avoids underflow when a
# finite incoming LLR is much larger than the usual decoder clipping range.
@inline function log_phi_abs(x::Float64)
    isfinite(x) && x > 0 || throw(ArgumentError("positive finite LLR magnitude required"))
    if x < 1e-4
        phi = LOG_TWO - log(x) + x*x/12
        return log(phi)
    elseif x < 50
        return log(log1p(2 / expm1(x)))
    end
    # log(phi(x)) = log(2)-x + O(exp(-x)).
    LOG_TWO - x
end

@inline function check_leaf(theta::Float64)
    isfinite(theta) || throw(ArgumentError("finite coordinate multiplier required"))
    theta == 0 && return CheckAggregate(1, Int8(1), -Inf, 0.0)
    CheckAggregate(0, signbit(theta) ? Int8(-1) : Int8(1),
                   log_phi_abs(abs(theta)), 1.0)
end

@inline function phi_abs(x::Float64)
    x >= 0 && isfinite(x) || throw(ArgumentError("finite nonnegative phi argument required"))
    x == 0 && return Inf
    if x < 1e-4
        return LOG_TWO - log(x) + x*x/12
    elseif x < 50
        return log1p(2 / expm1(x))
    end
    2exp(-x)
end

# Given log(S), return phi(S) without first forming S when S is tiny.  This
# is the magnitude of the exact box-plus/check message.
@inline function inverse_phi_from_logsum(log_sum::Float64)
    log_sum == Inf && return 0.0
    log_sum == -Inf && return Inf
    log_sum < -20 && return LOG_TWO - log_sum
    # phi(S) is below the smallest Float64 once S is larger than about 745.
    log_sum > log(746.0) && return 0.0
    phi_abs(exp(log_sum))
end

mutable struct CoordinateWorkspace
    bit_edges::Vector{Vector{Int}}
    edge_checks::Vector{Int}
    edge_positions::Vector{Int}
    tree_bases::Vector{Int}
    trees::Vector{Vector{CheckAggregate}}
    theta::Vector{Float64}
    edge_messages::Vector{Float64}
    bit_fields::Vector{Float64}
    bit_means::Vector{Float64}
end

function CoordinateWorkspace(graph::BetheGraph, lambda)
    length(lambda) == length(graph.edge_bits) || throw(DimensionMismatch("multiplier length"))
    all(isfinite, lambda) || throw(ArgumentError("finite multipliers required"))
    bit_edges = [Int[] for _ in 1:graph.n]
    edge_checks = zeros(Int, length(lambda))
    edge_positions = zeros(Int, length(lambda))
    tree_bases = Vector{Int}(undef, length(graph.checks))
    trees = Vector{Vector{CheckAggregate}}(undef, length(graph.checks))
    theta = -2 .* Float64.(lambda)
    for c in eachindex(graph.checks)
        first_edge = graph.edge_offsets[c]
        degree = length(graph.checks[c])
        base = nextpow(2, degree)
        tree = fill(EMPTY_CHECK_AGGREGATE, 2base)
        for position in 1:degree
            edge = first_edge + position - 1
            bit = graph.edge_bits[edge]
            push!(bit_edges[bit], edge)
            edge_checks[edge] = c
            edge_positions[edge] = position
            tree[base + position - 1] = check_leaf(theta[edge])
        end
        for node in (base-1):-1:1
            tree[node] = combine_check_aggregate(tree[2node], tree[2node+1])
        end
        tree_bases[c] = base
        trees[c] = tree
    end
    CoordinateWorkspace(bit_edges, edge_checks, edge_positions, tree_bases,
        trees, theta, zeros(length(lambda)), zeros(graph.n), zeros(graph.n))
end

@inline function tree_range(tree, base::Int, first_position::Int, last_position::Int)
    first_position > last_position && return EMPTY_CHECK_AGGREGATE
    left = base + first_position - 1
    right = base + last_position - 1
    left_result = EMPTY_CHECK_AGGREGATE
    right_result = EMPTY_CHECK_AGGREGATE
    while left <= right
        if isodd(left)
            left_result = combine_check_aggregate(left_result, tree[left])
            left += 1
        end
        if iseven(right)
            right_result = combine_check_aggregate(tree[right], right_result)
            right -= 1
        end
        left >>= 1
        right >>= 1
    end
    combine_check_aggregate(left_result, right_result)
end

@inline function excluded_aggregate(workspace::CoordinateWorkspace,
                                    graph::BetheGraph, edge::Int)
    c = workspace.edge_checks[edge]
    position = workspace.edge_positions[edge]
    degree = length(graph.checks[c])
    tree = workspace.trees[c]
    base = workspace.tree_bases[c]
    combine_check_aggregate(tree_range(tree, base, 1, position-1),
                            tree_range(tree, base, position+1, degree))
end

@inline function coordinate_check_message(workspace::CoordinateWorkspace,
                                          graph::BetheGraph, edge::Int)
    aggregate = excluded_aggregate(workspace, graph, edge)
    aggregate.zeros > 0 && return 0.0
    log_sum = aggregate.max_logphi + log(aggregate.scaled_sum)
    magnitude = inverse_phi_from_logsum(log_sum)
    sign = Int(graph.parity_signs[workspace.edge_checks[edge]]) * Int(aggregate.sign)
    copysign(magnitude, sign)
end

function update_coordinate_edge!(workspace::CoordinateWorkspace, edge::Int,
                                 theta::Float64)
    isfinite(theta) || throw(ArgumentError("coordinate update produced a nonfinite multiplier"))
    c = workspace.edge_checks[edge]
    tree = workspace.trees[c]
    node = workspace.tree_bases[c] + workspace.edge_positions[edge] - 1
    workspace.theta[edge] = theta
    tree[node] = check_leaf(theta)
    node >>= 1
    while node >= 1
        tree[node] = combine_check_aggregate(tree[2node], tree[2node+1])
        node >>= 1
    end
    theta
end

"""All exact signed check-to-bit LLRs for a supplied theta vector."""
function coordinate_check_messages(theta, graph::BetheGraph)
    length(theta) == length(graph.edge_bits) || throw(DimensionMismatch("theta length"))
    workspace = CoordinateWorkspace(graph, -Float64.(theta) ./ 2)
    [coordinate_check_message(workspace, graph, edge) for edge in eachindex(theta)]
end

# Solve (1+d)B + 2D*tanh(B/2) = target.  The bracket follows immediately
# from tanh(B/2) in [-1,1].
function coordinate_bit_root(target::Float64, degree::Int, diagonal::Float64)
    isfinite(target) && degree >= 0 && isfinite(diagonal) && diagonal >= 0 ||
        throw(ArgumentError("invalid coordinate root data"))
    scale = 1 + degree
    diagonal == 0 && return (belief=target/scale, iterations=0)
    lower = (target - 2diagonal) / scale
    upper = (target + 2diagonal) / scale
    belief = clamp(target/scale, lower, upper)
    for iteration in 1:80
        mean = tanh(belief/2)
        residual = scale*belief + 2diagonal*mean - target
        tolerance = 16eps(Float64) *
            max(1.0, abs(target), abs(scale*belief), abs(2diagonal*mean))
        abs(residual) <= tolerance && return (; belief, iterations=iteration)
        residual > 0 ? (upper = belief) : (lower = belief)
        derivative = scale + diagonal*(1-mean*mean)
        trial = belief - residual/derivative
        if !(lower < trial < upper) || !isfinite(trial)
            trial = lower + (upper-lower)/2
        end
        trial == belief && return (; belief, iterations=iteration)
        belief = trial
    end
    error("coordinate scalar root did not converge")
end

function coordinate_sweep!(lambda, base_field, graph::BetheGraph,
                           diagonal, coordinate::CoordinateWorkspace;
                           deadline=Inf)
    root_iterations = 0
    check_messages = 0
    max_theta_change = 0.0
    @inbounds for bit in 1:graph.n
        bit % 256 == 0 && time() >= deadline &&
            return (; completed=false, root_iterations, check_messages, max_theta_change)
        edges = coordinate.bit_edges[bit]
        sum_messages = 0.0
        for edge in edges
            message = coordinate_check_message(coordinate, graph, edge)
            coordinate.edge_messages[edge] = message
            sum_messages += message
            check_messages += 1
        end
        root = coordinate_bit_root(2base_field[bit] + sum_messages,
                                   length(edges), diagonal[bit])
        root_iterations += root.iterations
        belief = root.belief
        for edge in edges
            # All edges incident on one bit belong to distinct parity checks,
            # so none of these exclusion messages changes while this bit block
            # is written.  Reusing it removes one tree query per Tanner edge.
            message = coordinate.edge_messages[edge]
            new_theta = belief - message
            max_theta_change = max(max_theta_change,
                                   abs(new_theta-coordinate.theta[edge]))
            lambda[edge] = -new_theta/2
            update_coordinate_edge!(coordinate, edge, new_theta)
        end
    end
    (; completed=true, root_iterations, check_messages, max_theta_change)
end

function coordinate_gradient_norm!(lambda, base_field, graph::BetheGraph,
                                   diagonal, coordinate::CoordinateWorkspace)
    copyto!(coordinate.bit_fields, base_field)
    @inbounds for edge in eachindex(lambda)
        coordinate.bit_fields[graph.edge_bits[edge]] += lambda[edge]
    end
    @inbounds for bit in 1:graph.n
        coordinate.bit_means[bit] =
            quadratic_bit_response(coordinate.bit_fields[bit], diagonal[bit]).mean
    end
    residual = 0.0
    @inbounds for edge in eachindex(lambda)
        message = coordinate_check_message(coordinate, graph, edge)
        check_mean = tanh((coordinate.theta[edge]+message)/2)
        residual = max(residual,
            abs(coordinate.bit_means[graph.edge_bits[edge]]-check_mean))
    end
    (; residual, check_messages=length(lambda))
end

"""
Minimize the unchanged convex CCCP dual by exact cyclic bit blocks.

Ordinary sweeps do not enumerate valid check patterns.  The supplied legacy
dual evaluator is invoked only at the initial point, at a candidate stopping
point, and at the final iteration limit so that the old probability/objective
guards receive their original `DualWorkspace` representation.
"""
function coordinate_sp_bound!(lambda, base_field, graph::BetheGraph,
                              workspace::DualWorkspace;
                              max_inner, history, gradient_tol, deadline,
                              accept_candidate=nothing,
                              acceptance_gradient_limit=0.0,
                              dual_evaluator=dual_value_gradient!)
    length(lambda) == length(graph.edge_bits) || throw(DimensionMismatch("multiplier length"))
    length(base_field) == graph.n || throw(DimensionMismatch("field length"))
    max_inner >= 0 && history > 0 || throw(ArgumentError("invalid solver budgets"))
    isfinite(gradient_tol) && gradient_tol > 0 && !isnan(deadline) &&
        isfinite(acceptance_gradient_limit) && acceptance_gradient_limit >= 0 ||
        throw(ArgumentError("invalid solver tolerances"))
    all(isfinite, lambda) && all(isfinite, base_field) ||
        throw(ArgumentError("coordinate solver inputs must be finite"))
    diagonal = workspace.bit_diagonal
    coordinate = CoordinateWorkspace(graph, lambda)
    exact_gradient = zeros(length(lambda))
    value = dual_evaluator(exact_gradient, lambda, base_field, graph, workspace)
    evaluations = 1
    sweeps = 0
    root_iterations = 0
    check_messages = 0
    last_max_theta_change = 0.0
    gradient_norm = maximum(abs, exact_gradient)
    result(status) = (; status, iterations=sweeps, evaluations,
        gradient_norm, value, cg_iterations=0, hessian_products=0,
        newton_trace=NamedTuple[], coordinate_sweeps=sweeps,
        coordinate_root_iterations=root_iterations,
        coordinate_check_messages=check_messages,
        coordinate_max_theta_change=last_max_theta_change)
    (!isfinite(value) || !all(isfinite, exact_gradient)) && return result(:nonfinite)

    function exact_state!()
        value = dual_evaluator(exact_gradient, lambda, base_field, graph, workspace)
        evaluations += 1
        gradient_norm = maximum(abs, exact_gradient)
        nothing
    end

    while true
        time() >= deadline && return result(:time_limit)
        gradient_norm <= gradient_tol && return result(:converged)
        if accept_candidate !== nothing &&
           gradient_norm <= acceptance_gradient_limit && accept_candidate(workspace)
            return result(time() < deadline ? :sufficient_decrease : :time_limit)
        end
        sweeps == max_inner && return result(:iteration_limit)

        sweep = coordinate_sweep!(lambda, base_field, graph, diagonal, coordinate;
                                  deadline)
        root_iterations += sweep.root_iterations
        check_messages += sweep.check_messages
        last_max_theta_change = sweep.max_theta_change
        sweep.completed || return result(:time_limit)
        sweeps += 1
        gradient = coordinate_gradient_norm!(lambda, base_field, graph,
                                             diagonal, coordinate)
        gradient_norm = gradient.residual
        check_messages += gradient.check_messages
        isfinite(gradient_norm) || return result(:nonfinite)

        # Only candidate points pay for the old pattern representation.  The
        # exact old gradient, rather than the analytic estimate, decides exit.
        threshold = max(gradient_tol, acceptance_gradient_limit)
        if gradient_norm <= threshold || sweeps == max_inner
            exact_state!()
            (!isfinite(value) || !all(isfinite, exact_gradient)) &&
                return result(:nonfinite)
        end
    end
end
