module SmoothMetricGBPEAWGN

using LinearAlgebra
using SHA

const CHECK_DEGREE = 6
const FROZEN_UPDATES = 100
const FROZEN_BINARY_WEIGHT = 0.2
const FROZEN_ETA_U = 1.0 / 32.0
const FROZEN_ETA_A = 1.0 / 32.0
const FROZEN_RHO = 4.0
const FROZEN_GAMMA = 1.0 / 4.0
const INITIALIZATION_SCALE = 0.5
const LLR_CLIP = 20.0
const EXPERIMENT_ID = "RQ3-GBPE-SMOOTH-METRIC-ABLATION-001"
const TRAJECTORY_SCHEMA = "rq3-gbpe-smooth-metric-trajectory/v1"

export MetricArm, MetricSchedule, TannerPlan, DecodeResult, ForwardTape,
       arm_from_label, arm_label, prepare_plan, decode, decode_soft_depth,
       decode_with_tape, decode_jvp_depth, decode_vjp_depth,
       frozen_schedule,
       even_parity_statistics_linear, hard_decision, syndrome_weight,
       scientific_state, scientific_sha256,
       CHECK_DEGREE, FROZEN_UPDATES, FROZEN_BINARY_WEIGHT,
       FROZEN_ETA_U, FROZEN_ETA_A, FROZEN_RHO, FROZEN_GAMMA,
       INITIALIZATION_SCALE, LLR_CLIP, EXPERIMENT_ID, TRAJECTORY_SCHEMA

struct MetricSchedule
    updates::Int
    binary_weight::Float64
    eta_u::Float64
    eta_a::Float64
    rho::Float64
    gamma::Float64
    initialization_scale::Float64
    function MetricSchedule(updates::Integer=FROZEN_UPDATES,
                            binary_weight::Real=FROZEN_BINARY_WEIGHT,
                            eta_u::Real=FROZEN_ETA_U,
                            eta_a::Real=FROZEN_ETA_A,
                            rho::Real=FROZEN_RHO,
                            gamma::Real=FROZEN_GAMMA,
                            initialization_scale::Real=INITIALIZATION_SCALE)
        depth = Int(updates)
        values = Float64.((binary_weight, eta_u, eta_a, rho, gamma,
                           initialization_scale))
        depth >= 0 || throw(ArgumentError("updates must be nonnegative"))
        all(isfinite, values) || throw(ArgumentError(
            "schedule parameters must be finite"))
        values[2] >= 0.0 && values[3] >= 0.0 && values[5] >= 0.0 ||
            throw(ArgumentError("step sizes must be nonnegative"))
        values[4] > 0.0 || throw(ArgumentError("rho must be positive"))
        new(depth, values...)
    end
end

frozen_schedule() = MetricSchedule()

"""
Metric switch for the fixed smooth `G=B=P=E=1` map.

The first label character selects the shared-coordinate metric and the second
selects the local-coordinate metric. `E` applies the retained Euclidean
partial derivative. `N` removes one coordinate-Jacobian factor: the shared
update uses the bracket before multiplication by `1-x^2`, and the local update
uses `q=y+Sx-z` before multiplication by the local covariance.
"""
struct MetricArm
    shared_metric::Symbol
    local_metric::Symbol
    function MetricArm(shared_metric::Symbol, local_metric::Symbol)
        shared_metric in (:euclidean, :desaturated) || throw(ArgumentError(
            "shared metric must be :euclidean or :desaturated"))
        local_metric in (:euclidean, :natural) || throw(ArgumentError(
            "local metric must be :euclidean or :natural"))
        new(shared_metric, local_metric)
    end
end

function arm_from_label(label::AbstractString)
    uppercase_label = uppercase(String(label))
    uppercase_label in ("EE", "NE", "EN", "NN") || throw(ArgumentError(
        "metric arm must be EE, NE, EN, or NN"))
    MetricArm(uppercase_label[1] == 'E' ? :euclidean : :desaturated,
              uppercase_label[2] == 'E' ? :euclidean : :natural)
end

arm_label(arm::MetricArm) = string(
    arm.shared_metric == :euclidean ? 'E' : 'N',
    arm.local_metric == :euclidean ? 'E' : 'N')

struct TannerPlan
    nbits::Int
    nchecks::Int
    edge_count::Int
    check_offsets::Vector{Int}
    edge_bits::Vector{Int}
    variable_degrees::Vector{Int}
end

function prepare_plan(check_vars, nbits::Integer; require_regular_3_6::Bool=true)
    n = Int(nbits)
    n > 0 || throw(ArgumentError("nbits must be positive"))
    checks = [Int.(collect(check)) for check in check_vars]
    isempty(checks) && throw(ArgumentError("at least one check is required"))
    offsets = Vector{Int}(undef, length(checks) + 1)
    offsets[1] = 1
    edge_bits = Int[]
    degrees = zeros(Int, n)
    for (check_index, check) in enumerate(checks)
        length(check) == CHECK_DEGREE || throw(ArgumentError(
            "the registered map requires check degree six"))
        length(unique(check)) == CHECK_DEGREE || throw(ArgumentError(
            "a check cannot contain one bit more than once"))
        for bit in check
            1 <= bit <= n || throw(ArgumentError(
                "bit index $bit is outside 1:$n"))
            push!(edge_bits, bit)
            degrees[bit] += 1
        end
        offsets[check_index + 1] = length(edge_bits) + 1
    end
    all(>(0), degrees) || throw(ArgumentError("isolated bits are unsupported"))
    require_regular_3_6 && any(!=(3), degrees) && throw(ArgumentError(
        "the registered graph requires variable degree three"))
    TannerPlan(n, length(checks), length(edge_bits), offsets, edge_bits, degrees)
end

function _validated_llr(plan::TannerPlan, values)
    llr = Float64.(collect(values))
    length(llr) == plan.nbits || throw(DimensionMismatch(
        "one channel LLR is required per coded bit"))
    all(isfinite, llr) || throw(ArgumentError("channel LLRs must be finite"))
    maximum(abs, llr) <= LLR_CLIP || throw(ArgumentError(
        "channel LLRs must already lie in [-20,20]"))
    llr
end

function _validated_state(values, expected::Int, name::AbstractString)
    result = Float64.(collect(values))
    length(result) == expected || throw(DimensionMismatch(
        "$name has length $(length(result)); expected $expected"))
    all(isfinite, result) || throw(ArgumentError("$name must be finite"))
    result
end

@inline function _logaddexp(x::Float64, y::Float64)
    x == -Inf && return y
    y == -Inf && return x
    maximum_value = max(x, y)
    maximum_value + log(exp(x - maximum_value) + exp(y - maximum_value))
end

@inline function _logadd_direction(x::Float64, y::Float64,
                                   dx::Float64, dy::Float64)
    x == -Inf && return dy
    y == -Inf && return dx
    maximum_value = max(x, y)
    weight_x = exp(x - maximum_value)
    weight_y = exp(y - maximum_value)
    (weight_x * dx + weight_y * dy) / (weight_x + weight_y)
end

mutable struct ParityWorkspace
    prefix_plus::Vector{Float64}
    prefix_minus::Vector{Float64}
    suffix_plus::Vector{Float64}
    suffix_minus::Vector{Float64}
    prefix_plus_direction::Vector{Float64}
    prefix_minus_direction::Vector{Float64}
    suffix_plus_direction::Vector{Float64}
    suffix_minus_direction::Vector{Float64}
    z::Vector{Float64}
    covariance_action::Vector{Float64}
end

ParityWorkspace() = ParityWorkspace(
    zeros(CHECK_DEGREE + 1), zeros(CHECK_DEGREE + 1),
    zeros(CHECK_DEGREE + 1), zeros(CHECK_DEGREE + 1),
    zeros(CHECK_DEGREE + 1), zeros(CHECK_DEGREE + 1),
    zeros(CHECK_DEGREE + 1), zeros(CHECK_DEGREE + 1),
    zeros(CHECK_DEGREE), zeros(CHECK_DEGREE))

"""
Fill exact even-parity-conditioned means in `O(d_c)` using two parity states.

The calculation is in the log domain. It does not enumerate the
`2^(d_c-1)` even patterns and remains finite when the natural parameters are
large enough that ordinary products of `tanh(a_i)` would round to `-1`.
"""
function _local_mean!(workspace::ParityWorkspace, a::Vector{Float64},
                      first_edge::Int)
    d = CHECK_DEGREE
    workspace.prefix_plus[1] = 0.0
    workspace.prefix_minus[1] = -Inf
    @inbounds for local_index in 1:d
        parameter = a[first_edge + local_index - 1]
        plus_previous = workspace.prefix_plus[local_index]
        minus_previous = workspace.prefix_minus[local_index]
        workspace.prefix_plus[local_index + 1] = _logaddexp(
            plus_previous + parameter, minus_previous - parameter)
        workspace.prefix_minus[local_index + 1] = _logaddexp(
            plus_previous - parameter, minus_previous + parameter)
    end
    workspace.suffix_plus[d + 1] = 0.0
    workspace.suffix_minus[d + 1] = -Inf
    @inbounds for local_index in d:-1:1
        parameter = a[first_edge + local_index - 1]
        plus_next = workspace.suffix_plus[local_index + 1]
        minus_next = workspace.suffix_minus[local_index + 1]
        workspace.suffix_plus[local_index] = _logaddexp(
            parameter + plus_next, -parameter + minus_next)
        workspace.suffix_minus[local_index] = _logaddexp(
            parameter + minus_next, -parameter + plus_next)
    end
    @inbounds for local_index in 1:d
        parameter = a[first_edge + local_index - 1]
        log_positive = _logaddexp(
            workspace.prefix_plus[local_index] + parameter +
                workspace.suffix_plus[local_index + 1],
            workspace.prefix_minus[local_index] + parameter +
                workspace.suffix_minus[local_index + 1])
        log_negative = _logaddexp(
            workspace.prefix_plus[local_index] - parameter +
                workspace.suffix_minus[local_index + 1],
            workspace.prefix_minus[local_index] - parameter +
                workspace.suffix_plus[local_index + 1])
        workspace.z[local_index] = tanh(0.5 * (log_positive - log_negative))
    end
    workspace.z
end

"""Apply the exact local covariance to one direction in `O(d_c)`."""
function _local_covariance_action!(workspace::ParityWorkspace,
                                   a::Vector{Float64}, first_edge::Int,
                                   direction::AbstractVector{<:Real},
                                   direction_first::Int=1)
    d = CHECK_DEGREE
    fill!(workspace.prefix_plus_direction, 0.0)
    fill!(workspace.prefix_minus_direction, 0.0)
    @inbounds for local_index in 1:d
        parameter = a[first_edge + local_index - 1]
        parameter_direction = Float64(direction[direction_first + local_index - 1])
        plus_previous = workspace.prefix_plus[local_index]
        minus_previous = workspace.prefix_minus[local_index]
        workspace.prefix_plus_direction[local_index + 1] = _logadd_direction(
            plus_previous + parameter, minus_previous - parameter,
            workspace.prefix_plus_direction[local_index] + parameter_direction,
            workspace.prefix_minus_direction[local_index] - parameter_direction)
        workspace.prefix_minus_direction[local_index + 1] = _logadd_direction(
            plus_previous - parameter, minus_previous + parameter,
            workspace.prefix_plus_direction[local_index] - parameter_direction,
            workspace.prefix_minus_direction[local_index] + parameter_direction)
    end
    fill!(workspace.suffix_plus_direction, 0.0)
    fill!(workspace.suffix_minus_direction, 0.0)
    @inbounds for local_index in d:-1:1
        parameter = a[first_edge + local_index - 1]
        parameter_direction = Float64(direction[direction_first + local_index - 1])
        plus_next = workspace.suffix_plus[local_index + 1]
        minus_next = workspace.suffix_minus[local_index + 1]
        workspace.suffix_plus_direction[local_index] = _logadd_direction(
            parameter + plus_next, -parameter + minus_next,
            parameter_direction + workspace.suffix_plus_direction[local_index + 1],
            -parameter_direction + workspace.suffix_minus_direction[local_index + 1])
        workspace.suffix_minus_direction[local_index] = _logadd_direction(
            parameter + minus_next, -parameter + plus_next,
            parameter_direction + workspace.suffix_minus_direction[local_index + 1],
            -parameter_direction + workspace.suffix_plus_direction[local_index + 1])
    end
    @inbounds for local_index in 1:d
        parameter = a[first_edge + local_index - 1]
        parameter_direction = Float64(direction[direction_first + local_index - 1])
        positive_first = workspace.prefix_plus[local_index] + parameter +
                         workspace.suffix_plus[local_index + 1]
        positive_second = workspace.prefix_minus[local_index] + parameter +
                          workspace.suffix_minus[local_index + 1]
        negative_first = workspace.prefix_plus[local_index] - parameter +
                         workspace.suffix_minus[local_index + 1]
        negative_second = workspace.prefix_minus[local_index] - parameter +
                          workspace.suffix_plus[local_index + 1]
        positive_direction = _logadd_direction(
            positive_first, positive_second,
            workspace.prefix_plus_direction[local_index] + parameter_direction +
                workspace.suffix_plus_direction[local_index + 1],
            workspace.prefix_minus_direction[local_index] + parameter_direction +
                workspace.suffix_minus_direction[local_index + 1])
        negative_direction = _logadd_direction(
            negative_first, negative_second,
            workspace.prefix_plus_direction[local_index] - parameter_direction +
                workspace.suffix_minus_direction[local_index + 1],
            workspace.prefix_minus_direction[local_index] - parameter_direction +
                workspace.suffix_plus_direction[local_index + 1])
        z = workspace.z[local_index]
        workspace.covariance_action[local_index] =
            0.5 * (1.0 - z * z) *
            (positive_direction - negative_direction)
    end
    workspace.covariance_action
end

function even_parity_statistics_linear(a_input, direction_input=zeros(CHECK_DEGREE))
    a = _validated_state(a_input, CHECK_DEGREE, "local natural parameters")
    direction = _validated_state(direction_input, CHECK_DEGREE,
                                 "local covariance direction")
    workspace = ParityWorkspace()
    _local_mean!(workspace, a, 1)
    _local_covariance_action!(workspace, a, 1, direction)
    (; z=copy(workspace.z),
       covariance_action=copy(workspace.covariance_action),
       covariance_trace=sum(1.0 - value * value for value in workspace.z))
end

function _parity_polytope_max_violation(z::AbstractVector{<:Real})
    maximum_violation = -Inf
    @inbounds for mask in 0:((1 << CHECK_DEGREE) - 1)
        cardinality = count_ones(mask)
        isodd(cardinality) || continue
        lhs = 0.0
        for local_index in 1:CHECK_DEGREE
            bit_value = 0.5 * (1.0 - Float64(z[local_index]))
            lhs += ((mask >> (local_index - 1)) & 1) == 1 ? bit_value : -bit_value
        end
        maximum_violation = max(maximum_violation, lhs - (cardinality - 1))
    end
    maximum_violation
end

mutable struct OperatorWorkspace
    parity::ParityWorkspace
    x::Vector{Float64}
    s::Vector{Float64}
    z::Vector{Float64}
    residual::Vector{Float64}
    q::Vector{Float64}
    bracket_u::Vector{Float64}
    shared_direction::Vector{Float64}
    local_direction::Vector{Float64}
    local_q::Vector{Float64}
end

OperatorWorkspace(plan::TannerPlan) = OperatorWorkspace(
    ParityWorkspace(), zeros(plan.nbits), zeros(plan.nbits),
    zeros(plan.edge_count), zeros(plan.edge_count), zeros(plan.edge_count),
    zeros(plan.nbits), zeros(plan.nbits), zeros(plan.edge_count),
    zeros(CHECK_DEGREE))

function _evaluate!(workspace::OperatorWorkspace, plan::TannerPlan,
                    llr::Vector{Float64}, u::Vector{Float64},
                    a::Vector{Float64}, y::Vector{Float64}, arm::MetricArm,
                    schedule::MetricSchedule;
                    collect_support::Bool=false)
    channel_numerator = 0.0
    binary_numerator = 0.0
    @inbounds for bit in 1:plan.nbits
        x = tanh(u[bit])
        s = 1.0 - x * x
        workspace.x[bit] = x
        workspace.s[bit] = s
        channel_numerator -= 0.5 * llr[bit] * x
        binary_numerator += schedule.binary_weight * s * s
        workspace.bracket_u[bit] = -0.5 * llr[bit] -
            4.0 * schedule.binary_weight * x * s
    end

    linear_numerator = 0.0
    quadratic_numerator = 0.0
    covariance_action_squared = 0.0
    q_squared = 0.0
    minimum_covariance_trace = Inf
    maximum_support_violation = 0.0
    @inbounds for check in 1:plan.nchecks
        first_edge = plan.check_offsets[check]
        _local_mean!(workspace.parity, a, first_edge)
        covariance_trace = 0.0
        for local_index in 1:CHECK_DEGREE
            edge = first_edge + local_index - 1
            bit = plan.edge_bits[edge]
            z = workspace.parity.z[local_index]
            residual = workspace.x[bit] - z
            q = y[edge] + residual
            workspace.z[edge] = z
            workspace.residual[edge] = residual
            workspace.q[edge] = q
            workspace.local_q[local_index] = q
            workspace.bracket_u[bit] += schedule.rho * q
            linear_numerator += schedule.rho * y[edge] * residual
            quadratic_numerator += 0.5 * schedule.rho * residual * residual
            q_squared += q * q
            covariance_trace += 1.0 - z * z
        end
        minimum_covariance_trace = min(minimum_covariance_trace,
                                       covariance_trace)
        collect_support && (maximum_support_violation = max(
            maximum_support_violation,
            _parity_polytope_max_violation(workspace.parity.z)))
        _local_covariance_action!(workspace.parity, a, first_edge,
                                  workspace.local_q)
        for local_index in 1:CHECK_DEGREE
            edge = first_edge + local_index - 1
            covariance_q = workspace.parity.covariance_action[local_index]
            covariance_action_squared += covariance_q * covariance_q
            workspace.local_direction[edge] = schedule.rho *
                (arm.local_metric == :euclidean ? covariance_q :
                                                  workspace.local_q[local_index])
        end
    end
    @inbounds for bit in 1:plan.nbits
        workspace.shared_direction[bit] =
            arm.shared_metric == :euclidean ?
                workspace.s[bit] * workspace.bracket_u[bit] :
                workspace.bracket_u[bit]
    end
    objective = (channel_numerator + binary_numerator) / plan.nbits
    augmented_objective = objective +
        (linear_numerator + quadratic_numerator) / plan.nbits
    covariance_ratio = q_squared == 0.0 ? 0.0 :
        sqrt(covariance_action_squared / q_squared)
    all(isfinite, workspace.shared_direction) ||
        error("shared direction became nonfinite")
    all(isfinite, workspace.local_direction) ||
        error("local direction became nonfinite")
    (; objective, augmented_objective,
       channel=channel_numerator / plan.nbits,
       binary=binary_numerator / plan.nbits,
       consensus_linear=linear_numerator / plan.nbits,
       consensus_quadratic=quadratic_numerator / plan.nbits,
       minimum_shared_s=minimum(workspace.s), minimum_covariance_trace,
       covariance_attenuation_norm_ratio=covariance_ratio,
       exact_support_max_violation=maximum_support_violation)
end

function _initial_local_parameters(plan::TannerPlan, u::Vector{Float64})
    a = Vector{Float64}(undef, plan.edge_count)
    @inbounds for edge in 1:plan.edge_count
        a[edge] = u[plan.edge_bits[edge]]
    end
    a
end

function _one_update!(workspace::OperatorWorkspace, plan::TannerPlan,
                      llr::Vector{Float64}, arm::MetricArm,
                      u::Vector{Float64}, a::Vector{Float64}, y::Vector{Float64},
                      u_hat::Vector{Float64}, a_hat::Vector{Float64},
                      y_hat::Vector{Float64}, schedule::MetricSchedule)
    _evaluate!(workspace, plan, llr, u, a, y, arm, schedule)
    @inbounds for bit in 1:plan.nbits
        u_hat[bit] = u[bit] - schedule.eta_u * workspace.shared_direction[bit]
    end
    @inbounds for edge in 1:plan.edge_count
        a_hat[edge] = a[edge] + schedule.eta_a * workspace.local_direction[edge]
        y_hat[edge] = y[edge] + schedule.gamma * workspace.residual[edge]
    end
    _evaluate!(workspace, plan, llr, u_hat, a_hat, y_hat, arm, schedule)
    @inbounds for bit in 1:plan.nbits
        u[bit] -= schedule.eta_u * workspace.shared_direction[bit]
    end
    @inbounds for edge in 1:plan.edge_count
        a[edge] += schedule.eta_a * workspace.local_direction[edge]
        y[edge] += schedule.gamma * workspace.residual[edge]
    end
    nothing
end

hard_decision(x::AbstractVector{<:Real}) =
    BitVector(Float64(value) < 0.0 for value in x)

function syndrome_weight(plan::TannerPlan, bits::AbstractVector{Bool})
    length(bits) == plan.nbits || throw(DimensionMismatch(
        "hard-decision estimate length differs from graph"))
    weight = 0
    @inbounds for check in 1:plan.nchecks
        parity = false
        for edge in plan.check_offsets[check]:(plan.check_offsets[check + 1] - 1)
            parity = xor(parity, bits[plan.edge_bits[edge]])
        end
        weight += parity
    end
    weight
end

mutable struct _TrajectoryHasher
    context::SHA.SHA2_256_CTX
    buffer::Vector{UInt8}
end

function _put_u64_be!(buffer::Vector{UInt8}, offset::Int, value::UInt64)
    @inbounds for byte_index in 0:7
        shift = 56 - 8byte_index
        buffer[offset + byte_index] = UInt8((value >> shift) & 0xff)
    end
end

function _hash_string!(hasher::_TrajectoryHasher, value::AbstractString)
    bytes = collect(codeunits(value))
    _put_u64_be!(hasher.buffer, 1, UInt64(length(bytes)))
    SHA.update!(hasher.context, view(hasher.buffer, 1:8))
    SHA.update!(hasher.context, bytes)
end

function _hash_vector!(hasher::_TrajectoryHasher, values::Vector{Float64})
    _put_u64_be!(hasher.buffer, 1, UInt64(length(values)))
    SHA.update!(hasher.context, view(hasher.buffer, 1:8))
    for value in values
        _put_u64_be!(hasher.buffer, 1, reinterpret(UInt64, value))
        SHA.update!(hasher.context, view(hasher.buffer, 1:8))
    end
end

function _trajectory_hasher(arm::MetricArm)
    hasher = _TrajectoryHasher(SHA.SHA2_256_CTX(), zeros(UInt8, 8))
    _hash_string!(hasher, TRAJECTORY_SCHEMA)
    _hash_string!(hasher, EXPERIMENT_ID)
    _hash_string!(hasher, arm_label(arm))
    hasher
end

function _hash_state!(hasher::_TrajectoryHasher, update::Int,
                      u::Vector{Float64}, a::Vector{Float64}, y::Vector{Float64})
    _put_u64_be!(hasher.buffer, 1, UInt64(update))
    SHA.update!(hasher.context, view(hasher.buffer, 1:8))
    _hash_vector!(hasher, u)
    _hash_vector!(hasher, a)
    _hash_vector!(hasher, y)
end

struct DecodeResult{D,W}
    arm::MetricArm
    soft_output::Vector{Float64}
    u::Vector{Float64}
    local_parameters::Vector{Float64}
    scaled_multipliers::Vector{Float64}
    trajectory_sha256::String
    diagnostics::D
    work::W
end

function _work_counts(plan::TannerPlan, updates::Int)
    operator_evaluations = 2updates
    core_check_evaluations = operator_evaluations * plan.nchecks
    diagnostic_check_evaluations = plan.nchecks
    check_evaluations = core_check_evaluations + diagnostic_check_evaluations
    core_consensus_edge_visits = operator_evaluations * plan.edge_count
    diagnostic_consensus_edge_visits = plan.edge_count
    consensus_edge_visits = core_consensus_edge_visits +
                            diagnostic_consensus_edge_visits
    core_bit_coordinate_evaluations = operator_evaluations * plan.nbits
    diagnostic_bit_coordinate_evaluations = plan.nbits
    bit_coordinate_evaluations = core_bit_coordinate_evaluations +
                                 diagnostic_bit_coordinate_evaluations
    (; operator_evaluations, diagnostic_evaluations=1,
       check_evaluations, core_check_evaluations,
       diagnostic_check_evaluations,
       pairwise_logadd_calls=12 * CHECK_DEGREE * check_evaluations,
       parity_branch_contributions=24 * CHECK_DEGREE * check_evaluations,
       enumerated_pattern_evaluations=0,
       consensus_edge_visits, core_consensus_edge_visits,
       diagnostic_consensus_edge_visits,
       bit_coordinate_evaluations, core_bit_coordinate_evaluations,
       diagnostic_bit_coordinate_evaluations,
       scalar_state_updates=2updates *
           (plan.nbits + 2plan.edge_count))
end

function _terminal_result(plan::TannerPlan, llr::Vector{Float64},
                          arm::MetricArm, u::Vector{Float64},
                          a::Vector{Float64}, y::Vector{Float64},
                          trajectory_sha256::String, updates::Int,
                          schedule::MetricSchedule)
    workspace = OperatorWorkspace(plan)
    terminal = _evaluate!(workspace, plan, llr, u, a, y, arm, schedule;
                          collect_support=true)
    soft_output = copy(workspace.x)
    residual_l2 = norm(workspace.residual)
    diagnostics = (
        updates=updates,
        finite=all(isfinite, u) && all(isfinite, a) && all(isfinite, y) &&
               all(isfinite, soft_output),
        shared_metric=arm.shared_metric,
        local_metric=arm.local_metric,
        objective=terminal.objective,
        augmented_objective=terminal.augmented_objective,
        syndrome_weight=syndrome_weight(plan, hard_decision(soft_output)),
        hard_weight=count(hard_decision(soft_output)),
        consensus_residual_inf=maximum(abs, workspace.residual),
        consensus_residual_rms=residual_l2 / sqrt(plan.edge_count),
        residual_inf=maximum(abs, workspace.residual),
        residual_l2,
        minimum_shared_s=terminal.minimum_shared_s,
        minimum_covariance_trace=terminal.minimum_covariance_trace,
        covariance_attenuation_norm_ratio=
            terminal.covariance_attenuation_norm_ratio,
        exact_support_max_violation=terminal.exact_support_max_violation,
        max_abs_u=maximum(abs, u),
        max_abs_local_parameter=maximum(abs, a),
        max_abs_scaled_multiplier=maximum(abs, y))
    DecodeResult(arm, soft_output, copy(u), copy(a), copy(y),
                 trajectory_sha256, diagnostics, _work_counts(plan, updates))
end

function decode_soft_depth(plan::TannerPlan, llr_input, arm::MetricArm,
                           updates::Integer;
                           schedule::MetricSchedule=frozen_schedule())
    depth = Int(updates)
    depth >= 0 || throw(ArgumentError("updates must be nonnegative"))
    llr = _validated_llr(plan, llr_input)
    u = schedule.initialization_scale .* llr
    a = _initial_local_parameters(plan, u)
    y = zeros(Float64, plan.edge_count)
    u_hat = similar(u)
    a_hat = similar(a)
    y_hat = similar(y)
    workspace = OperatorWorkspace(plan)
    for _ in 1:depth
        _one_update!(workspace, plan, llr, arm, u, a, y,
                     u_hat, a_hat, y_hat, schedule)
    end
    tanh.(u)
end

function decode(plan::TannerPlan, llr_input, arm::MetricArm)
    schedule = frozen_schedule()
    llr = _validated_llr(plan, llr_input)
    u = schedule.initialization_scale .* llr
    a = _initial_local_parameters(plan, u)
    y = zeros(Float64, plan.edge_count)
    u_hat = similar(u)
    a_hat = similar(a)
    y_hat = similar(y)
    workspace = OperatorWorkspace(plan)
    hasher = _trajectory_hasher(arm)
    _hash_state!(hasher, 0, u, a, y)
    for update in 1:schedule.updates
        _one_update!(workspace, plan, llr, arm, u, a, y,
                     u_hat, a_hat, y_hat, schedule)
        _hash_state!(hasher, update, u, a, y)
    end
    trajectory_sha256 = bytes2hex(SHA.digest!(hasher.context))
    _terminal_result(plan, llr, arm, u, a, y, trajectory_sha256,
                     schedule.updates, schedule)
end

struct ForwardTape
    llr::Vector{Float64}
    arm::MetricArm
    schedule::MetricSchedule
    u_states::Matrix{Float64}
    a_states::Matrix{Float64}
    y_states::Matrix{Float64}
    soft_output::Vector{Float64}
end

function decode_with_tape(plan::TannerPlan, llr_input, arm::MetricArm,
                          updates::Integer=FROZEN_UPDATES;
                          schedule::MetricSchedule=frozen_schedule())
    arm.local_metric == :natural || throw(ArgumentError(
        "the fixed-execution reverse calculation currently supports EN and NN"))
    depth = Int(updates)
    depth >= 0 || throw(ArgumentError("updates must be nonnegative"))
    llr = _validated_llr(plan, llr_input)
    u_states = Matrix{Float64}(undef, plan.nbits, depth + 1)
    a_states = Matrix{Float64}(undef, plan.edge_count, depth + 1)
    y_states = Matrix{Float64}(undef, plan.edge_count, depth + 1)
    u = schedule.initialization_scale .* llr
    a = _initial_local_parameters(plan, u)
    y = zeros(Float64, plan.edge_count)
    u_states[:, 1] = u
    a_states[:, 1] = a
    y_states[:, 1] = y
    u_hat, a_hat, y_hat = similar(u), similar(a), similar(y)
    workspace = OperatorWorkspace(plan)
    for update in 1:depth
        _one_update!(workspace, plan, llr, arm, u, a, y,
                     u_hat, a_hat, y_hat, schedule)
        u_states[:, update + 1] = u
        a_states[:, update + 1] = a
        y_states[:, update + 1] = y
    end
    ForwardTape(llr, arm, schedule, u_states, a_states, y_states, tanh.(u))
end

# ---------------------------------------------------------------------------
# Analytical fixed-execution derivatives for the natural-local arms EN/NN.
# The Euclidean local arm contains d(Cq)/da, a contracted third cumulant, and
# is intentionally outside this first reverse implementation.

mutable struct DirectionWorkspace
    primal::OperatorWorkspace
    dx::Vector{Float64}
    ds::Vector{Float64}
    dz::Vector{Float64}
    dr::Vector{Float64}
    dq::Vector{Float64}
    dh::Vector{Float64}
    dshared::Vector{Float64}
end

DirectionWorkspace(plan::TannerPlan) = DirectionWorkspace(
    OperatorWorkspace(plan), zeros(plan.nbits), zeros(plan.nbits),
    zeros(plan.edge_count), zeros(plan.edge_count), zeros(plan.edge_count),
    zeros(plan.nbits), zeros(plan.nbits))

function _evaluate_jvp!(workspace::DirectionWorkspace, plan::TannerPlan,
                        llr::Vector{Float64}, dllr::Vector{Float64},
                        u::Vector{Float64}, du::Vector{Float64},
                        a::Vector{Float64}, da::Vector{Float64},
                        y::Vector{Float64}, dy::Vector{Float64}, arm::MetricArm,
                        schedule::MetricSchedule)
    arm.local_metric == :natural || throw(ArgumentError(
        "analytical JVP currently supports EN and NN"))
    primal = workspace.primal
    _evaluate!(primal, plan, llr, u, a, y, arm, schedule)
    @inbounds for bit in 1:plan.nbits
        workspace.dx[bit] = primal.s[bit] * du[bit]
        workspace.ds[bit] = -2.0 * primal.x[bit] * workspace.dx[bit]
        workspace.dh[bit] = -0.5 * dllr[bit] -
            4.0 * schedule.binary_weight *
            (workspace.dx[bit] * primal.s[bit] +
             primal.x[bit] * workspace.ds[bit])
    end
    @inbounds for check in 1:plan.nchecks
        first_edge = plan.check_offsets[check]
        _local_mean!(primal.parity, a, first_edge)
        _local_covariance_action!(primal.parity, a, first_edge, da, first_edge)
        for local_index in 1:CHECK_DEGREE
            edge = first_edge + local_index - 1
            bit = plan.edge_bits[edge]
            dz = primal.parity.covariance_action[local_index]
            dr = workspace.dx[bit] - dz
            dq = dy[edge] + dr
            workspace.dz[edge] = dz
            workspace.dr[edge] = dr
            workspace.dq[edge] = dq
            workspace.dh[bit] += schedule.rho * dq
        end
    end
    @inbounds for bit in 1:plan.nbits
        workspace.dshared[bit] = arm.shared_metric == :euclidean ?
            workspace.ds[bit] * primal.bracket_u[bit] +
                primal.s[bit] * workspace.dh[bit] : workspace.dh[bit]
    end
    nothing
end

function decode_jvp_depth(plan::TannerPlan, llr_input, dllr_input,
                          arm::MetricArm, updates::Integer;
                          schedule::MetricSchedule=frozen_schedule())
    arm.local_metric == :natural || throw(ArgumentError(
        "analytical JVP currently supports EN and NN"))
    depth = Int(updates)
    depth >= 0 || throw(ArgumentError("updates must be nonnegative"))
    llr = _validated_llr(plan, llr_input)
    dllr = _validated_state(dllr_input, plan.nbits, "LLR direction")
    u = schedule.initialization_scale .* llr
    du = schedule.initialization_scale .* dllr
    a = _initial_local_parameters(plan, u)
    da = _initial_local_parameters(plan, du)
    y = zeros(Float64, plan.edge_count)
    dy = zeros(Float64, plan.edge_count)
    u_hat, du_hat = similar(u), similar(du)
    a_hat, da_hat = similar(a), similar(da)
    y_hat, dy_hat = similar(y), similar(dy)
    workspace = DirectionWorkspace(plan)
    for _ in 1:depth
        _evaluate_jvp!(workspace, plan, llr, dllr, u, du, a, da, y, dy,
                       arm, schedule)
        @inbounds for bit in 1:plan.nbits
            u_hat[bit] = u[bit] - schedule.eta_u *
                         workspace.primal.shared_direction[bit]
            du_hat[bit] = du[bit] - schedule.eta_u * workspace.dshared[bit]
        end
        @inbounds for edge in 1:plan.edge_count
            a_hat[edge] = a[edge] + schedule.eta_a *
                         workspace.primal.local_direction[edge]
            da_hat[edge] = da[edge] + schedule.eta_a * schedule.rho *
                           workspace.dq[edge]
            y_hat[edge] = y[edge] + schedule.gamma *
                         workspace.primal.residual[edge]
            dy_hat[edge] = dy[edge] + schedule.gamma * workspace.dr[edge]
        end
        _evaluate_jvp!(workspace, plan, llr, dllr,
                       u_hat, du_hat, a_hat, da_hat, y_hat, dy_hat, arm,
                       schedule)
        @inbounds for bit in 1:plan.nbits
            u[bit] -= schedule.eta_u * workspace.primal.shared_direction[bit]
            du[bit] -= schedule.eta_u * workspace.dshared[bit]
        end
        @inbounds for edge in 1:plan.edge_count
            a[edge] += schedule.eta_a * workspace.primal.local_direction[edge]
            da[edge] += schedule.eta_a * schedule.rho * workspace.dq[edge]
            y[edge] += schedule.gamma * workspace.primal.residual[edge]
            dy[edge] += schedule.gamma * workspace.dr[edge]
        end
    end
    soft_output = tanh.(u)
    (; soft_output, tangent=(1.0 .- soft_output.^2) .* du)
end

mutable struct ReverseWorkspace
    primal::OperatorWorkspace
    bar_h::Vector{Float64}
    bar_s::Vector{Float64}
    bar_x::Vector{Float64}
    bar_z::Vector{Float64}
    bar_q::Vector{Float64}
    bar_r::Vector{Float64}
end

ReverseWorkspace(plan::TannerPlan) = ReverseWorkspace(
    OperatorWorkspace(plan), zeros(plan.nbits), zeros(plan.nbits),
    zeros(plan.nbits), zeros(plan.edge_count), zeros(plan.edge_count),
    zeros(plan.edge_count))

function _evaluate_vjp!(workspace::ReverseWorkspace, plan::TannerPlan,
                        llr::Vector{Float64}, u::Vector{Float64},
                        a::Vector{Float64}, y::Vector{Float64}, arm::MetricArm,
                        schedule::MetricSchedule,
                        bar_shared::Vector{Float64},
                        bar_local::Vector{Float64},
                        bar_residual_output::Vector{Float64})
    arm.local_metric == :natural || throw(ArgumentError(
        "analytical reverse currently supports EN and NN"))
    primal = workspace.primal
    _evaluate!(primal, plan, llr, u, a, y, arm, schedule)
    fill!(workspace.bar_h, 0.0)
    fill!(workspace.bar_s, 0.0)
    fill!(workspace.bar_x, 0.0)
    fill!(workspace.bar_z, 0.0)
    fill!(workspace.bar_q, 0.0)
    copyto!(workspace.bar_r, bar_residual_output)
    bar_llr = zeros(Float64, plan.nbits)
    bar_u = zeros(Float64, plan.nbits)
    bar_a = zeros(Float64, plan.edge_count)
    bar_y = zeros(Float64, plan.edge_count)

    @inbounds for bit in 1:plan.nbits
        if arm.shared_metric == :euclidean
            workspace.bar_h[bit] += primal.s[bit] * bar_shared[bit]
            workspace.bar_s[bit] += primal.bracket_u[bit] * bar_shared[bit]
        else
            workspace.bar_h[bit] += bar_shared[bit]
        end
        bar_llr[bit] -= 0.5 * workspace.bar_h[bit]
        workspace.bar_x[bit] -= 4.0 * schedule.binary_weight *
                                primal.s[bit] * workspace.bar_h[bit]
        workspace.bar_s[bit] -= 4.0 * schedule.binary_weight *
                                primal.x[bit] * workspace.bar_h[bit]
    end
    bar_rho = 0.0
    @inbounds for edge in 1:plan.edge_count
        bit = plan.edge_bits[edge]
        bar_rho += primal.q[edge] *
            (bar_local[edge] + workspace.bar_h[bit])
        workspace.bar_q[edge] = schedule.rho *
            (bar_local[edge] + workspace.bar_h[bit])
        bar_y[edge] += workspace.bar_q[edge]
        workspace.bar_r[edge] += workspace.bar_q[edge]
        workspace.bar_x[bit] += workspace.bar_r[edge]
        workspace.bar_z[edge] -= workspace.bar_r[edge]
    end
    @inbounds for check in 1:plan.nchecks
        first_edge = plan.check_offsets[check]
        _local_mean!(primal.parity, a, first_edge)
        _local_covariance_action!(primal.parity, a, first_edge,
                                  workspace.bar_z, first_edge)
        for local_index in 1:CHECK_DEGREE
            edge = first_edge + local_index - 1
            bar_a[edge] += primal.parity.covariance_action[local_index]
        end
    end
    @inbounds for bit in 1:plan.nbits
        workspace.bar_x[bit] -= 2.0 * primal.x[bit] * workspace.bar_s[bit]
        bar_u[bit] = primal.s[bit] * workspace.bar_x[bit]
    end
    (; bar_llr, bar_u, bar_a, bar_y, bar_rho)
end

function _reverse_one_update(plan::TannerPlan, llr::Vector{Float64},
                             arm::MetricArm, u::Vector{Float64},
                             a::Vector{Float64}, y::Vector{Float64},
                             bar_u_new::Vector{Float64},
                             bar_a_new::Vector{Float64},
                             bar_y_new::Vector{Float64},
                             workspace::ReverseWorkspace,
                             schedule::MetricSchedule)
    primal = workspace.primal
    _evaluate!(primal, plan, llr, u, a, y, arm, schedule)
    first_shared = copy(primal.shared_direction)
    first_local = copy(primal.local_direction)
    first_residual = copy(primal.residual)
    u_hat = u .- schedule.eta_u .* first_shared
    a_hat = a .+ schedule.eta_a .* first_local
    y_hat = y .+ schedule.gamma .* first_residual

    _evaluate!(primal, plan, llr, u_hat, a_hat, y_hat, arm, schedule)
    second_shared = copy(primal.shared_direction)
    second_local = copy(primal.local_direction)
    second_residual = copy(primal.residual)
    bar_eta_u = -dot(bar_u_new, second_shared)
    bar_eta_a = dot(bar_a_new, second_local)
    bar_gamma = dot(bar_y_new, second_residual)

    second = _evaluate_vjp!(workspace, plan, llr, u_hat, a_hat, y_hat, arm,
        schedule,
        -schedule.eta_u .* bar_u_new,
        schedule.eta_a .* bar_a_new,
        schedule.gamma .* bar_y_new)
    bar_u = bar_u_new .+ second.bar_u
    bar_a = bar_a_new .+ second.bar_a
    bar_y = bar_y_new .+ second.bar_y
    bar_llr = copy(second.bar_llr)

    bar_eta_u -= dot(second.bar_u, first_shared)
    bar_eta_a += dot(second.bar_a, first_local)
    bar_gamma += dot(second.bar_y, first_residual)
    first = _evaluate_vjp!(workspace, plan, llr, u, a, y, arm,
        schedule,
        -schedule.eta_u .* second.bar_u,
        schedule.eta_a .* second.bar_a,
        schedule.gamma .* second.bar_y)
    bar_u .+= first.bar_u
    bar_a .+= first.bar_a
    bar_y .+= first.bar_y
    bar_llr .+= first.bar_llr
    (; bar_llr, bar_u, bar_a, bar_y,
       bar_eta_u, bar_eta_a,
       bar_rho=first.bar_rho + second.bar_rho,
       bar_gamma)
end

"""
Return the analytical reverse derivative `J' * terminal_adjoint` of the fixed
finite execution. The hard decision and syndrome test are outside this map.
"""
function decode_vjp_depth(plan::TannerPlan, llr_input,
                          terminal_adjoint_input, arm::MetricArm,
                          updates::Integer;
                          schedule::MetricSchedule=frozen_schedule())
    arm.local_metric == :natural || throw(ArgumentError(
        "analytical reverse currently supports EN and NN"))
    depth = Int(updates)
    tape = decode_with_tape(plan, llr_input, arm, depth; schedule)
    terminal_adjoint = _validated_state(terminal_adjoint_input, plan.nbits,
                                        "terminal soft-output adjoint")
    bar_u = (1.0 .- tape.soft_output.^2) .* terminal_adjoint
    bar_a = zeros(Float64, plan.edge_count)
    bar_y = zeros(Float64, plan.edge_count)
    bar_llr = zeros(Float64, plan.nbits)
    bar_eta_u = 0.0
    bar_eta_a = 0.0
    bar_rho = 0.0
    bar_gamma = 0.0
    workspace = ReverseWorkspace(plan)
    for update in depth:-1:1
        reversed = _reverse_one_update(
            plan, tape.llr, arm,
            collect(@view tape.u_states[:, update]),
            collect(@view tape.a_states[:, update]),
            collect(@view tape.y_states[:, update]),
            bar_u, bar_a, bar_y, workspace, schedule)
        bar_llr .+= reversed.bar_llr
        bar_eta_u += reversed.bar_eta_u
        bar_eta_a += reversed.bar_eta_a
        bar_rho += reversed.bar_rho
        bar_gamma += reversed.bar_gamma
        bar_u, bar_a, bar_y = reversed.bar_u, reversed.bar_a, reversed.bar_y
    end
    @inbounds for edge in 1:plan.edge_count
        bar_u[plan.edge_bits[edge]] += bar_a[edge]
    end
    bar_llr .+= schedule.initialization_scale .* bar_u
    (; soft_output=tape.soft_output, llr_adjoint=bar_llr,
       parameter_adjoint=(eta_u=bar_eta_u, eta_a=bar_eta_a,
                          rho=bar_rho, gamma=bar_gamma))
end

function scientific_state(result::DecodeResult)
    (; schema_version="rq3-gbpe-smooth-metric-scientific-state/v1",
       arm=arm_label(result.arm), updates=result.diagnostics.updates,
       constants=(binary_weight=FROZEN_BINARY_WEIGHT, eta_u=FROZEN_ETA_U,
                  eta_a=FROZEN_ETA_A, rho=FROZEN_RHO,
                  gamma=FROZEN_GAMMA,
                  initialization_scale=INITIALIZATION_SCALE),
       soft_output=copy(result.soft_output), u=copy(result.u),
       local_parameters=copy(result.local_parameters),
       scaled_multipliers=copy(result.scaled_multipliers),
       trajectory_sha256=result.trajectory_sha256,
       consensus_residual_inf=result.diagnostics.consensus_residual_inf,
       syndrome_weight=result.diagnostics.syndrome_weight)
end

function scientific_sha256(result::DecodeResult)
    state = scientific_state(result)
    hasher = _TrajectoryHasher(SHA.SHA2_256_CTX(), zeros(UInt8, 8))
    _hash_string!(hasher, state.schema_version)
    _hash_string!(hasher, state.arm)
    _put_u64_be!(hasher.buffer, 1, UInt64(state.updates))
    SHA.update!(hasher.context, view(hasher.buffer, 1:8))
    _hash_vector!(hasher, state.soft_output)
    _hash_vector!(hasher, state.u)
    _hash_vector!(hasher, state.local_parameters)
    _hash_vector!(hasher, state.scaled_multipliers)
    _hash_string!(hasher, state.trajectory_sha256)
    bytes2hex(SHA.digest!(hasher.context))
end

end # module
