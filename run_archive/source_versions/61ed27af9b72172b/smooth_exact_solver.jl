module SmoothExactGBPEAWGN

using LinearAlgebra
using SHA

const CHECK_DEGREE = 6
const EVEN_PATTERN_COUNT = 1 << (CHECK_DEGREE - 1)
const FROZEN_UPDATES = 100
const FROZEN_BINARY_WEIGHT = 0.2
const FROZEN_ETA_U = 1.0 / 32.0
const FROZEN_ETA_A = 1.0 / 32.0
const FROZEN_RHO = 4.0
const FROZEN_GAMMA = 1.0 / 4.0
const LLR_CLIP = 20.0
const EXPERIMENT_ID = "RQ3-GBPE-G1-SMOOTH-EXACT-SUPPORT-AWGN-001"
const TRAJECTORY_SCHEMA = "rq3-gbpe-smooth-exact-retained-trajectory/v1"

const _EVEN_PATTERNS = let
    patterns = Matrix{Float64}(undef, CHECK_DEGREE, EVEN_PATTERN_COUNT)
    column = 0
    for mask in 0:((1 << CHECK_DEGREE) - 1)
        iseven(count_ones(mask)) || continue
        column += 1
        for local_index in 1:CHECK_DEGREE
            patterns[local_index, column] =
                ((mask >> (local_index - 1)) & 1) == 0 ? 1.0 : -1.0
        end
    end
    @assert column == EVEN_PATTERN_COUNT
    patterns
end

export Arm, TannerPlan, FrozenSchedule, DecodeResult,
       arm_from_label, arm_label, prepare_plan, frozen_schedule,
       initialize_local_parameters, augmented_gradient,
       even_patterns, local_even_statistics, production_local_statistics,
       parity_polytope_max_violation, one_update, decode_soft_depth,
       decode, decode_jvp, decode_jvp_depth, hard_decision, syndrome_weight,
       scientific_state, scientific_sha256,
       CHECK_DEGREE, EVEN_PATTERN_COUNT, FROZEN_UPDATES,
       FROZEN_BINARY_WEIGHT, FROZEN_ETA_U, FROZEN_ETA_A,
       FROZEN_RHO, FROZEN_GAMMA, LLR_CLIP, EXPERIMENT_ID,
       TRAJECTORY_SCHEMA

"""The four supported cells are ordered `G,B,P,E`, with `G=E=1`."""
struct Arm
    binary_attraction::Bool
    persistent_state::Bool
end

function arm_from_label(label::AbstractString)
    label in ("1001", "1011", "1101", "1111") || throw(ArgumentError(
        "smooth exact-support arm must be 1001, 1011, 1101, or 1111"))
    Arm(label[2] == '1', label[3] == '1')
end

arm_label(arm::Arm) = string('1', Int(arm.binary_attraction),
                             Int(arm.persistent_state), '1')

"""Check-major and variable-major traversal for a regular (3,6) graph."""
struct TannerPlan
    nbits::Int
    nchecks::Int
    edge_count::Int
    check_offsets::Vector{Int}
    edge_bits::Vector{Int}
    variable_offsets::Vector{Int}
    variable_edges::Vector{Int}
    variable_degrees::Vector{Int}
end

function prepare_plan(check_vars, nbits::Integer; require_regular_3_6::Bool=true)
    n = Int(nbits)
    n > 0 || throw(ArgumentError("nbits must be positive"))
    checks = [Int.(collect(check)) for check in check_vars]
    isempty(checks) && throw(ArgumentError("at least one check is required"))

    degrees = zeros(Int, n)
    offsets = Vector{Int}(undef, length(checks) + 1)
    offsets[1] = 1
    edge_bits = Int[]
    for (check_index, check) in enumerate(checks)
        length(check) == CHECK_DEGREE || throw(ArgumentError(
            "the smooth exact-support map requires check degree six"))
        length(unique(check)) == length(check) || throw(ArgumentError(
            "a check cannot contain one bit more than once"))
        for bit in check
            1 <= bit <= n || throw(ArgumentError(
                "bit index $bit is outside 1:$n"))
            degrees[bit] += 1
            push!(edge_bits, bit)
        end
        offsets[check_index + 1] = length(edge_bits) + 1
    end
    all(>(0), degrees) || throw(ArgumentError("isolated bits are unsupported"))
    require_regular_3_6 && any(!=(3), degrees) && throw(ArgumentError(
        "the registered graph requires variable degree three"))

    variable_offsets = Vector{Int}(undef, n + 1)
    variable_offsets[1] = 1
    for bit in 1:n
        variable_offsets[bit + 1] = variable_offsets[bit] + degrees[bit]
    end
    variable_edges = Vector{Int}(undef, length(edge_bits))
    cursor = copy(variable_offsets[1:end-1])
    for edge in eachindex(edge_bits)
        bit = edge_bits[edge]
        variable_edges[cursor[bit]] = edge
        cursor[bit] += 1
    end

    TannerPlan(n, length(checks), length(edge_bits), offsets, edge_bits,
               variable_offsets, variable_edges, degrees)
end

"""Closed schedule; an experiment runner cannot retune it."""
struct FrozenSchedule
    updates::Int
    binary_weight::Float64
    eta_u::Float64
    eta_a::Float64
    rho::Float64
    gamma::Float64
    initialization_scale::Float64
    function FrozenSchedule()
        new(FROZEN_UPDATES, FROZEN_BINARY_WEIGHT, FROZEN_ETA_U,
            FROZEN_ETA_A, FROZEN_RHO, FROZEN_GAMMA, 0.5)
    end
end

frozen_schedule() = FrozenSchedule()

function _validated_llr(plan::TannerPlan, llr_input)
    llr = Float64.(collect(llr_input))
    length(llr) == plan.nbits || throw(DimensionMismatch(
        "one channel LLR is required per coded bit"))
    all(isfinite, llr) || throw(ArgumentError("channel LLRs must be finite"))
    maximum(abs, llr) <= LLR_CLIP || throw(ArgumentError(
        "channel LLRs must already lie in [-20,20]"))
    llr
end

function _validated_state(values, expected::Int, name::AbstractString)
    converted = Float64.(collect(values))
    length(converted) == expected || throw(DimensionMismatch(
        "$name has length $(length(converted)); expected $expected"))
    all(isfinite, converted) || throw(ArgumentError("$name must be finite"))
    converted
end

even_patterns() = copy(_EVEN_PATTERNS)

"""
Return exact even-pattern exponential-family statistics for one degree-six
check. The mean lies in the relative interior of the closed parity polytope.
"""
function local_even_statistics(a_input)
    a = _validated_state(a_input, CHECK_DEGREE, "local natural parameters")
    scores = Vector{Float64}(undef, EVEN_PATTERN_COUNT)
    maximum_score = -Inf
    @inbounds for pattern in 1:EVEN_PATTERN_COUNT
        score = 0.0
        for local_index in 1:CHECK_DEGREE
            score += _EVEN_PATTERNS[local_index, pattern] * a[local_index]
        end
        scores[pattern] = score
        maximum_score = max(maximum_score, score)
    end
    probabilities = similar(scores)
    normalizer = 0.0
    @inbounds for pattern in 1:EVEN_PATTERN_COUNT
        weight = exp(scores[pattern] - maximum_score)
        probabilities[pattern] = weight
        normalizer += weight
    end
    probabilities ./= normalizer
    z = _EVEN_PATTERNS * probabilities
    entropy = 0.0
    @inbounds for probability in probabilities
        probability > 0.0 && (entropy -= probability * log(probability))
    end
    covariance = zeros(Float64, CHECK_DEGREE, CHECK_DEGREE)
    @inbounds for pattern in 1:EVEN_PATTERN_COUNT
        probability = probabilities[pattern]
        for row in 1:CHECK_DEGREE
            centered_row = _EVEN_PATTERNS[row, pattern] - z[row]
            for column in 1:CHECK_DEGREE
                covariance[row, column] += probability * centered_row *
                    (_EVEN_PATTERNS[column, pattern] - z[column])
            end
        end
    end
    (; z, covariance, probabilities,
       weight_sum_error=abs(sum(probabilities) - 1.0),
       minimum_even_weight=minimum(probabilities),
       maximum_even_weight=maximum(probabilities), entropy)
end

"""Maximum odd-set-inequality violation after mapping signs to bits."""
function parity_polytope_max_violation(z_input)
    z = _validated_state(z_input, CHECK_DEGREE, "local parity mean")
    b = 0.5 .* (1.0 .- z)
    maximum_violation = -Inf
    @inbounds for mask in 0:((1 << CHECK_DEGREE) - 1)
        cardinality = count_ones(mask)
        isodd(cardinality) || continue
        lhs = 0.0
        for local_index in 1:CHECK_DEGREE
            in_set = ((mask >> (local_index - 1)) & 1) == 1
            lhs += in_set ? b[local_index] : -b[local_index]
        end
        maximum_violation = max(maximum_violation,
                                lhs - (cardinality - 1))
    end
    maximum_violation
end

"""Channel-conditioned natural parameters, one temporary scalar per edge."""
function initialize_local_parameters(plan::TannerPlan, u_input)
    u = _validated_state(u_input, plan.nbits, "u")
    a = Vector{Float64}(undef, plan.edge_count)
    @inbounds for edge in 1:plan.edge_count
        a[edge] = u[plan.edge_bits[edge]]
    end
    a
end

@inline _binary_weight(arm::Arm, schedule::FrozenSchedule) =
    arm.binary_attraction ? schedule.binary_weight : 0.0

mutable struct OperatorWorkspace
    x::Vector{Float64}
    z::Vector{Float64}
    residual::Vector{Float64}
    scaled_gradient_u::Vector{Float64}
    scaled_gradient_a::Vector{Float64}
    scores::Vector{Float64}
    probabilities::Vector{Float64}
    local_z::Vector{Float64}
    local_q::Vector{Float64}
    covariance_action::Vector{Float64}
end

OperatorWorkspace(plan::TannerPlan) = OperatorWorkspace(
    zeros(plan.nbits), zeros(plan.edge_count), zeros(plan.edge_count),
    zeros(plan.nbits), zeros(plan.edge_count),
    zeros(EVEN_PATTERN_COUNT), zeros(EVEN_PATTERN_COUNT),
    zeros(CHECK_DEGREE), zeros(CHECK_DEGREE), zeros(CHECK_DEGREE))

function _local_mean!(workspace::OperatorWorkspace, a::Vector{Float64},
                      first_edge::Int)
    maximum_score = -Inf
    @inbounds for pattern in 1:EVEN_PATTERN_COUNT
        score = 0.0
        for local_index in 1:CHECK_DEGREE
            score += _EVEN_PATTERNS[local_index, pattern] *
                     a[first_edge + local_index - 1]
        end
        workspace.scores[pattern] = score
        maximum_score = max(maximum_score, score)
    end
    normalizer = 0.0
    @inbounds for pattern in 1:EVEN_PATTERN_COUNT
        probability = exp(workspace.scores[pattern] - maximum_score)
        workspace.probabilities[pattern] = probability
        normalizer += probability
    end
    fill!(workspace.local_z, 0.0)
    minimum_probability = Inf
    maximum_probability = 0.0
    probability_sum = 0.0
    entropy = 0.0
    @inbounds for pattern in 1:EVEN_PATTERN_COUNT
        probability = workspace.probabilities[pattern] / normalizer
        workspace.probabilities[pattern] = probability
        minimum_probability = min(minimum_probability, probability)
        maximum_probability = max(maximum_probability, probability)
        probability_sum += probability
        probability > 0.0 && (entropy -= probability * log(probability))
        for local_index in 1:CHECK_DEGREE
            workspace.local_z[local_index] +=
                probability * _EVEN_PATTERNS[local_index, pattern]
        end
    end
    (; minimum_probability, maximum_probability, entropy,
       probability_sum_error=abs(probability_sum - 1.0))
end

"""Expose the production local kernel for an independent source gate."""
function production_local_statistics(a_input, q_input)
    a = _validated_state(a_input, CHECK_DEGREE, "local natural parameters")
    q = _validated_state(q_input, CHECK_DEGREE, "local covariance direction")
    # A one-check nonregular plan is sufficient for workspace sizing; the
    # production local kernel itself depends only on the six contiguous fields.
    plan = prepare_plan([collect(1:CHECK_DEGREE)], CHECK_DEGREE;
                        require_regular_3_6=false)
    workspace = OperatorWorkspace(plan)
    stats = _local_mean!(workspace, a, 1)
    fill!(workspace.covariance_action, 0.0)
    z_dot_q = dot(workspace.local_z, q)
    @inbounds for pattern in 1:EVEN_PATTERN_COUNT
        pattern_dot_q = 0.0
        for local_index in 1:CHECK_DEGREE
            pattern_dot_q += _EVEN_PATTERNS[local_index, pattern] *
                             q[local_index]
        end
        probability = workspace.probabilities[pattern]
        for local_index in 1:CHECK_DEGREE
            workspace.covariance_action[local_index] +=
                probability * _EVEN_PATTERNS[local_index, pattern] *
                pattern_dot_q
        end
    end
    covariance_action = copy(workspace.covariance_action)
    @inbounds for local_index in 1:CHECK_DEGREE
        covariance_action[local_index] -=
            workspace.local_z[local_index] * z_dot_q
    end
    (; z=copy(workspace.local_z),
       probabilities=copy(workspace.probabilities), covariance_action,
       minimum_even_weight=stats.minimum_probability,
       maximum_even_weight=stats.maximum_probability,
       entropy=stats.entropy,
       weight_sum_error=stats.probability_sum_error)
end

"""
Evaluate the fixed normalized scaled augmented Lagrangian

    A = H_B + (rho/n) sum_e [y_e r_e + r_e^2/2],

where each local mean is a convex mixture of even sign patterns.
"""
function _operator!(workspace::OperatorWorkspace, plan::TannerPlan,
                    llr::Vector{Float64}, u::Vector{Float64},
                    a::Vector{Float64}, y::Vector{Float64}, arm::Arm,
                    schedule::FrozenSchedule;
                    collect_diagnostics::Bool=false)
    n = plan.nbits
    wb = _binary_weight(arm, schedule)
    rho = schedule.rho
    channel_numerator = 0.0
    binary_numerator = 0.0
    @inbounds for bit in 1:n
        x = tanh(u[bit])
        workspace.x[bit] = x
        s = 1.0 - x * x
        channel_numerator -= 0.5 * llr[bit] * x
        binary_numerator += wb * s * s
        workspace.scaled_gradient_u[bit] =
            s * (-0.5 * llr[bit] - 4.0 * wb * x * s)
    end

    consensus_linear_numerator = 0.0
    consensus_quadratic_numerator = 0.0
    maximum_support_violation = -Inf
    maximum_weight_sum_error = 0.0
    minimum_even_weight = Inf
    maximum_even_weight = 0.0
    minimum_local_entropy = Inf
    maximum_local_entropy = -Inf
    entropy_sum = 0.0
    minimum_covariance_trace = Inf

    @inbounds for check in 1:plan.nchecks
        first_edge = plan.check_offsets[check]
        local_stats = _local_mean!(workspace, a, first_edge)
        maximum_weight_sum_error = max(maximum_weight_sum_error,
                                       local_stats.probability_sum_error)
        minimum_even_weight = min(minimum_even_weight,
                                  local_stats.minimum_probability)
        maximum_even_weight = max(maximum_even_weight,
                                  local_stats.maximum_probability)
        minimum_local_entropy = min(minimum_local_entropy,
                                    local_stats.entropy)
        maximum_local_entropy = max(maximum_local_entropy,
                                    local_stats.entropy)
        entropy_sum += local_stats.entropy
        if collect_diagnostics
            maximum_support_violation = max(maximum_support_violation,
                parity_polytope_max_violation(workspace.local_z))
        else
            # Exact membership follows analytically from the convex mixture.
            # Odd-set scans are reserved for terminal diagnostic evaluations.
            maximum_support_violation = 0.0
        end
        covariance_trace = 0.0
        for local_index in 1:CHECK_DEGREE
            edge = first_edge + local_index - 1
            bit = plan.edge_bits[edge]
            z = workspace.local_z[local_index]
            workspace.z[edge] = z
            residual = workspace.x[bit] - z
            workspace.residual[edge] = residual
            q = y[edge] + residual
            workspace.local_q[local_index] = q
            workspace.scaled_gradient_u[bit] +=
                (1.0 - workspace.x[bit]^2) * rho * q
            consensus_linear_numerator += rho * y[edge] * residual
            consensus_quadratic_numerator += 0.5 * rho * residual * residual
            covariance_trace += 1.0 - z * z
        end
        minimum_covariance_trace = min(minimum_covariance_trace,
                                       covariance_trace)

        fill!(workspace.covariance_action, 0.0)
        z_dot_q = dot(workspace.local_z, workspace.local_q)
        for pattern in 1:EVEN_PATTERN_COUNT
            pattern_dot_q = 0.0
            for local_index in 1:CHECK_DEGREE
                pattern_dot_q += _EVEN_PATTERNS[local_index, pattern] *
                                 workspace.local_q[local_index]
            end
            probability = workspace.probabilities[pattern]
            for local_index in 1:CHECK_DEGREE
                workspace.covariance_action[local_index] +=
                    probability * _EVEN_PATTERNS[local_index, pattern] *
                    pattern_dot_q
            end
        end
        for local_index in 1:CHECK_DEGREE
            edge = first_edge + local_index - 1
            covariance_q = workspace.covariance_action[local_index] -
                           workspace.local_z[local_index] * z_dot_q
            workspace.scaled_gradient_a[edge] = -rho * covariance_q
        end
    end

    terms = (channel=channel_numerator / n,
             binary=binary_numerator / n)
    consensus_terms = (linear=consensus_linear_numerator / n,
                       quadratic=consensus_quadratic_numerator / n)
    objective = terms.channel + terms.binary
    augmented_objective = objective + consensus_terms.linear +
                          consensus_terms.quadratic
    all(isfinite, (objective, augmented_objective,
                   maximum_support_violation, maximum_weight_sum_error,
                   minimum_even_weight, maximum_even_weight,
                   minimum_local_entropy, maximum_local_entropy,
                   entropy_sum, minimum_covariance_trace)) ||
        error("smooth exact-support operator became nonfinite")
    all(isfinite, workspace.scaled_gradient_u) ||
        error("shared direction became nonfinite")
    all(isfinite, workspace.scaled_gradient_a) ||
        error("local direction became nonfinite")
    (; objective, augmented_objective, terms, consensus_terms,
       exact_support_max_violation=maximum_support_violation,
       local_weight_sum_error=maximum_weight_sum_error,
       minimum_even_weight, maximum_even_weight,
       minimum_local_entropy, maximum_local_entropy,
       mean_local_entropy=entropy_sum / plan.nchecks,
       minimum_covariance_trace)
end

"""Copy-returning fixed-cost value and exact analytical partial derivatives."""
function augmented_gradient(plan::TannerPlan, llr_input, u_input, a_input,
                            y_input, arm::Arm)
    llr = _validated_llr(plan, llr_input)
    u = _validated_state(u_input, plan.nbits, "u")
    a = _validated_state(a_input, plan.edge_count, "local parameters")
    y = _validated_state(y_input, plan.edge_count, "scaled multipliers")
    schedule = frozen_schedule()
    workspace = OperatorWorkspace(plan)
    evaluated = _operator!(workspace, plan, llr, u, a, y, arm, schedule;
                           collect_diagnostics=true)
    scaled_u = copy(workspace.scaled_gradient_u)
    scaled_a = copy(workspace.scaled_gradient_a)
    residual = copy(workspace.residual)
    (; evaluated.objective, evaluated.augmented_objective, evaluated.terms,
       evaluated.consensus_terms, evaluated.exact_support_max_violation,
       evaluated.local_weight_sum_error, evaluated.minimum_even_weight,
       evaluated.maximum_even_weight, evaluated.minimum_local_entropy,
       evaluated.maximum_local_entropy, evaluated.mean_local_entropy,
       evaluated.minimum_covariance_trace,
       x=copy(workspace.x), z=copy(workspace.z), residual,
       gradient_u=scaled_u ./ plan.nbits,
       gradient_a=scaled_a ./ plan.nbits,
       gradient_y=(schedule.rho / plan.nbits) .* residual,
       scaled_gradient_u=scaled_u, scaled_gradient_a=scaled_a,
       scaled_dual_residual=residual)
end

"""
Apply one production predictor-corrector update from an explicit shared state.
For P=0, supplied prior local state is deliberately ignored and reconstructed;
for P=1, supplied local state is carried. This helper is used by source gates
and does not alter the frozen 100-update `decode` entry point.
"""
function one_update(plan::TannerPlan, llr_input, u_input, arm::Arm;
                    local_parameters=nothing, scaled_multipliers=nothing)
    llr = _validated_llr(plan, llr_input)
    u = _validated_state(u_input, plan.nbits, "u")
    schedule = frozen_schedule()
    if arm.persistent_state
        a = local_parameters === nothing ?
            initialize_local_parameters(plan, u) :
            _validated_state(local_parameters, plan.edge_count,
                             "local parameters")
        y = scaled_multipliers === nothing ? zeros(Float64, plan.edge_count) :
            _validated_state(scaled_multipliers, plan.edge_count,
                             "scaled multipliers")
    else
        a = initialize_local_parameters(plan, u)
        y = zeros(Float64, plan.edge_count)
    end
    workspace = OperatorWorkspace(plan)
    _operator!(workspace, plan, llr, u, a, y, arm, schedule)
    u_hat = u .- schedule.eta_u .* workspace.scaled_gradient_u
    a_hat = a .- schedule.eta_a .* workspace.scaled_gradient_a
    y_hat = y .+ schedule.gamma .* workspace.residual
    _operator!(workspace, plan, llr, u_hat, a_hat, y_hat, arm, schedule)
    u_plus = u .- schedule.eta_u .* workspace.scaled_gradient_u
    a_plus = a .- schedule.eta_a .* workspace.scaled_gradient_a
    y_plus = y .+ schedule.gamma .* workspace.residual
    if arm.persistent_state
        return (; u=u_plus, local_parameters=a_plus,
                scaled_multipliers=y_plus,
                predictor=(u=u_hat, local_parameters=a_hat,
                           scaled_multipliers=y_hat))
    end
    (; u=u_plus, local_parameters=Float64[], scaled_multipliers=Float64[],
       predictor=(u=u_hat, local_parameters=a_hat,
                  scaled_multipliers=y_hat))
end

"""Soft output after an explicit test depth, using the production update."""
function decode_soft_depth(plan::TannerPlan, llr_input, arm::Arm,
                           updates::Integer)
    depth = Int(updates)
    depth >= 0 || throw(ArgumentError("updates must be nonnegative"))
    llr = _validated_llr(plan, llr_input)
    schedule = frozen_schedule()
    u = schedule.initialization_scale .* llr
    a = arm.persistent_state ? initialize_local_parameters(plan, u) :
        Float64[]
    y = arm.persistent_state ? zeros(Float64, plan.edge_count) : Float64[]
    for _ in 1:depth
        advanced = one_update(plan, llr, u, arm;
            local_parameters=arm.persistent_state ? a : nothing,
            scaled_multipliers=arm.persistent_state ? y : nothing)
        u = advanced.u
        if arm.persistent_state
            a = advanced.local_parameters
            y = advanced.scaled_multipliers
        end
    end
    tanh.(u)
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

struct DecodeResult{D,W}
    arm::Arm
    soft_output::Vector{Float64}
    u::Vector{Float64}
    local_parameters::Vector{Float64}
    scaled_multipliers::Vector{Float64}
    trajectory_sha256::String
    diagnostics::D
    work::W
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
    nothing
end

function _trajectory_u64!(hasher::_TrajectoryHasher, value::UInt64)
    _put_u64_be!(hasher.buffer, 1, value)
    SHA.update!(hasher.context, view(hasher.buffer, 1:8))
    nothing
end

function _trajectory_string!(hasher::_TrajectoryHasher,
                             value::AbstractString)
    bytes = collect(codeunits(value))
    _trajectory_u64!(hasher, UInt64(length(bytes)))
    SHA.update!(hasher.context, bytes)
    nothing
end

function _trajectory_vector!(hasher::_TrajectoryHasher,
                             values::Vector{Float64})
    _trajectory_u64!(hasher, UInt64(length(values)))
    capacity = length(hasher.buffer) ÷ 8
    first_value = 1
    while first_value <= length(values)
        count = min(capacity, length(values) - first_value + 1)
        @inbounds for local_index in 1:count
            bits = reinterpret(UInt64, values[first_value + local_index - 1])
            _put_u64_be!(hasher.buffer, 8(local_index - 1) + 1, bits)
        end
        SHA.update!(hasher.context, view(hasher.buffer, 1:(8count)))
        first_value += count
    end
    nothing
end

function _trajectory_hasher(arm::Arm)
    hasher = _TrajectoryHasher(SHA.SHA2_256_CTX(), zeros(UInt8, 65536))
    _trajectory_string!(hasher, TRAJECTORY_SCHEMA)
    _trajectory_string!(hasher, EXPERIMENT_ID)
    _trajectory_string!(hasher, arm_label(arm))
    hasher
end

function _trajectory_initial!(hasher::_TrajectoryHasher, u,
                              a::Union{Nothing,Vector{Float64}},
                              y::Union{Nothing,Vector{Float64}})
    _trajectory_u64!(hasher, UInt64(0))
    _trajectory_vector!(hasher, u)
    if a !== nothing
        _trajectory_vector!(hasher, a)
        _trajectory_vector!(hasher, y::Vector{Float64})
    end
    nothing
end

function _trajectory_update!(hasher::_TrajectoryHasher, update::Int, u,
                             a::Union{Nothing,Vector{Float64}},
                             y::Union{Nothing,Vector{Float64}})
    _trajectory_u64!(hasher, UInt64(update))
    _trajectory_vector!(hasher, u)
    if a !== nothing
        _trajectory_vector!(hasher, a)
        _trajectory_vector!(hasher, y::Vector{Float64})
    end
    nothing
end

_trajectory_finish!(hasher::_TrajectoryHasher) =
    bytes2hex(SHA.digest!(hasher.context))

function _work_counts(plan::TannerPlan, arm::Arm,
                      schedule::FrozenSchedule)
    operator_evaluations = 2 * schedule.updates
    pattern_score_evaluations = operator_evaluations * plan.nchecks *
                                EVEN_PATTERN_COUNT
    pattern_coordinate_visits = pattern_score_evaluations * CHECK_DEGREE
    consensus_edge_visits = operator_evaluations * plan.edge_count
    covariance_action_coordinate_visits = pattern_coordinate_visits
    bit_coordinate_evaluations = operator_evaluations * plan.nbits
    edge_coordinate_evaluations = operator_evaluations * plan.edge_count
    check_evaluations = operator_evaluations * plan.nchecks
    even_pattern_evaluations = pattern_score_evaluations
    softmax_exponential_evaluations = pattern_score_evaluations
    softmax_normalizations = check_evaluations
    scalar_state_updates = arm.persistent_state ?
        2 * schedule.updates * (plan.nbits + 2plan.edge_count) :
        2 * schedule.updates * plan.nbits
    (; operator_evaluations, diagnostic_evaluations=1,
       pattern_count=EVEN_PATTERN_COUNT, pattern_score_evaluations,
       pattern_coordinate_visits, consensus_edge_visits,
       covariance_action_coordinate_visits,
       bit_coordinate_evaluations, edge_coordinate_evaluations,
       check_evaluations, even_pattern_evaluations,
       softmax_exponential_evaluations, softmax_normalizations,
       diagnostic_bit_coordinate_evaluations=plan.nbits,
       diagnostic_edge_coordinate_evaluations=plan.edge_count,
       diagnostic_check_evaluations=plan.nchecks,
       diagnostic_even_pattern_evaluations=
           plan.nchecks * EVEN_PATTERN_COUNT,
       scalar_state_updates)
end

_maximum_abs(values::Vector{Float64}) =
    isempty(values) ? 0.0 : maximum(abs, values)

function _diagnostics(plan::TannerPlan, arm::Arm, u, a, y,
                      workspace::OperatorWorkspace, terminal,
                      schedule::FrozenSchedule; state_retained::Bool)
    soft = copy(workspace.x)
    residual = workspace.residual
    bits = hard_decision(soft)
    diagnostics = (
        updates=schedule.updates,
        objective=terminal.objective,
        augmented_objective=terminal.augmented_objective,
        terms=terminal.terms,
        consensus_terms=terminal.consensus_terms,
        syndrome_weight=syndrome_weight(plan, bits),
        hard_weight=count(bits),
        residual_inf=maximum(abs, residual),
        residual_l2=norm(residual),
        max_abs_u=_maximum_abs(u),
        max_abs_local_parameter=state_retained ? _maximum_abs(a) : nothing,
        max_abs_scaled_multiplier=state_retained ? _maximum_abs(y) : nothing,
        exact_support_max_violation=terminal.exact_support_max_violation,
        local_weight_sum_error=terminal.local_weight_sum_error,
        minimum_even_weight=terminal.minimum_even_weight,
        maximum_even_weight=terminal.maximum_even_weight,
        minimum_local_entropy=terminal.minimum_local_entropy,
        maximum_local_entropy=terminal.maximum_local_entropy,
        mean_local_entropy=terminal.mean_local_entropy,
        minimum_covariance_trace=terminal.minimum_covariance_trace,
        finite=all(isfinite, u) && all(isfinite, soft) &&
               all(isfinite, a) && all(isfinite, y))
    soft, diagnostics
end

"""
Execute exactly 100 two-evaluation updates. P=0 reconstructs and discards the
local natural parameters and scaled multipliers on every update. P=1 carries
them between updates.
"""
function decode(plan::TannerPlan, llr_input, arm::Arm)
    llr = _validated_llr(plan, llr_input)
    schedule = frozen_schedule()
    u = schedule.initialization_scale .* llr
    u_hat = similar(u)
    a_hat = Vector{Float64}(undef, plan.edge_count)
    y_hat = Vector{Float64}(undef, plan.edge_count)
    workspace = OperatorWorkspace(plan)

    if !arm.persistent_state
        trajectory = _trajectory_hasher(arm)
        _trajectory_initial!(trajectory, u, nothing, nothing)
        for update in 1:schedule.updates
            a = initialize_local_parameters(plan, u)
            y = zeros(Float64, plan.edge_count)
            _operator!(workspace, plan, llr, u, a, y, arm, schedule)
            @inbounds for bit in 1:plan.nbits
                u_hat[bit] = u[bit] - schedule.eta_u *
                             workspace.scaled_gradient_u[bit]
            end
            @inbounds for edge in 1:plan.edge_count
                a_hat[edge] = a[edge] - schedule.eta_a *
                              workspace.scaled_gradient_a[edge]
                y_hat[edge] = schedule.gamma * workspace.residual[edge]
            end
            _operator!(workspace, plan, llr, u_hat, a_hat, y_hat,
                       arm, schedule)
            @inbounds for bit in 1:plan.nbits
                u[bit] -= schedule.eta_u *
                          workspace.scaled_gradient_u[bit]
            end
            _trajectory_update!(trajectory, update, u, nothing, nothing)
        end
        trajectory_sha = _trajectory_finish!(trajectory)
        terminal_a = initialize_local_parameters(plan, u)
        terminal_y = zeros(Float64, plan.edge_count)
        terminal = _operator!(workspace, plan, llr, u, terminal_a,
                              terminal_y, arm, schedule;
                              collect_diagnostics=true)
        soft, diagnostics = _diagnostics(
            plan, arm, u, terminal_a, terminal_y, workspace, terminal,
            schedule; state_retained=false)
        return DecodeResult(arm, soft, u, Float64[], Float64[],
                            trajectory_sha, diagnostics,
                            _work_counts(plan, arm, schedule))
    end

    a = initialize_local_parameters(plan, u)
    y = zeros(Float64, plan.edge_count)
    trajectory = _trajectory_hasher(arm)
    _trajectory_initial!(trajectory, u, a, y)
    for update in 1:schedule.updates
        _operator!(workspace, plan, llr, u, a, y, arm, schedule)
        @inbounds for bit in 1:plan.nbits
            u_hat[bit] = u[bit] - schedule.eta_u *
                         workspace.scaled_gradient_u[bit]
        end
        @inbounds for edge in 1:plan.edge_count
            a_hat[edge] = a[edge] - schedule.eta_a *
                          workspace.scaled_gradient_a[edge]
            y_hat[edge] = y[edge] + schedule.gamma *
                          workspace.residual[edge]
        end
        _operator!(workspace, plan, llr, u_hat, a_hat, y_hat, arm, schedule)
        @inbounds for bit in 1:plan.nbits
            u[bit] -= schedule.eta_u * workspace.scaled_gradient_u[bit]
        end
        @inbounds for edge in 1:plan.edge_count
            a[edge] -= schedule.eta_a * workspace.scaled_gradient_a[edge]
            y[edge] += schedule.gamma * workspace.residual[edge]
        end
        _trajectory_update!(trajectory, update, u, a, y)
    end
    trajectory_sha = _trajectory_finish!(trajectory)
    terminal = _operator!(workspace, plan, llr, u, a, y, arm, schedule;
                          collect_diagnostics=true)
    soft, diagnostics = _diagnostics(plan, arm, u, a, y, workspace, terminal,
                                     schedule; state_retained=true)
    DecodeResult(arm, soft, u, a, y, trajectory_sha, diagnostics,
                 _work_counts(plan, arm, schedule))
end

# ---------------------------------------------------------------------------
# Analytical forward directional derivative of the complete fixed execution.

mutable struct JVPWorkspace
    primal::OperatorWorkspace
    dx::Vector{Float64}
    dz::Vector{Float64}
    dresidual::Vector{Float64}
    dscaled_gradient_u::Vector{Float64}
    dscaled_gradient_a::Vector{Float64}
    bracket_u::Vector{Float64}
    dbracket_u::Vector{Float64}
    direction_scores::Vector{Float64}
    direction_probabilities::Vector{Float64}
    local_dz::Vector{Float64}
    local_dq::Vector{Float64}
    covariance_action_direction::Vector{Float64}
end

JVPWorkspace(plan::TannerPlan) = JVPWorkspace(
    OperatorWorkspace(plan), zeros(plan.nbits), zeros(plan.edge_count),
    zeros(plan.edge_count), zeros(plan.nbits), zeros(plan.edge_count),
    zeros(plan.nbits), zeros(plan.nbits), zeros(EVEN_PATTERN_COUNT),
    zeros(EVEN_PATTERN_COUNT), zeros(CHECK_DEGREE), zeros(CHECK_DEGREE),
    zeros(CHECK_DEGREE))

function _operator_jvp!(workspace::JVPWorkspace, plan::TannerPlan,
                        llr::Vector{Float64}, dllr::Vector{Float64},
                        u::Vector{Float64}, du::Vector{Float64},
                        a::Vector{Float64}, da::Vector{Float64},
                        y::Vector{Float64}, dy::Vector{Float64}, arm::Arm,
                        schedule::FrozenSchedule)
    primal = workspace.primal
    _operator!(primal, plan, llr, u, a, y, arm, schedule)
    wb = _binary_weight(arm, schedule)
    rho = schedule.rho
    @inbounds for bit in 1:plan.nbits
        x = primal.x[bit]
        s = 1.0 - x * x
        dx = s * du[bit]
        workspace.dx[bit] = dx
        workspace.bracket_u[bit] =
            -0.5 * llr[bit] - 4.0 * wb * x * s
        workspace.dbracket_u[bit] =
            -0.5 * dllr[bit] - 4.0 * wb * (1.0 - 3.0x^2) * dx
    end

    @inbounds for check in 1:plan.nchecks
        first_edge = plan.check_offsets[check]
        _local_mean!(primal, a, first_edge)
        mean_direction_score = 0.0
        for pattern in 1:EVEN_PATTERN_COUNT
            direction_score = 0.0
            for local_index in 1:CHECK_DEGREE
                direction_score += _EVEN_PATTERNS[local_index, pattern] *
                    da[first_edge + local_index - 1]
            end
            workspace.direction_scores[pattern] = direction_score
            mean_direction_score += primal.probabilities[pattern] *
                                    direction_score
        end
        fill!(workspace.local_dz, 0.0)
        for pattern in 1:EVEN_PATTERN_COUNT
            dprobability = primal.probabilities[pattern] *
                (workspace.direction_scores[pattern] - mean_direction_score)
            workspace.direction_probabilities[pattern] = dprobability
            for local_index in 1:CHECK_DEGREE
                workspace.local_dz[local_index] += dprobability *
                    _EVEN_PATTERNS[local_index, pattern]
            end
        end

        for local_index in 1:CHECK_DEGREE
            edge = first_edge + local_index - 1
            bit = plan.edge_bits[edge]
            dz = workspace.local_dz[local_index]
            workspace.dz[edge] = dz
            dr = workspace.dx[bit] - dz
            workspace.dresidual[edge] = dr
            dq = dy[edge] + dr
            workspace.local_dq[local_index] = dq
            workspace.bracket_u[bit] +=
                rho * (y[edge] + primal.residual[edge])
            workspace.dbracket_u[bit] += rho * dq
        end

        q_dot_z = 0.0
        dq_dot_z = 0.0
        q_dot_dz = 0.0
        for local_index in 1:CHECK_DEGREE
            edge = first_edge + local_index - 1
            q = y[edge] + primal.residual[edge]
            q_dot_z += q * primal.local_z[local_index]
            dq_dot_z += workspace.local_dq[local_index] *
                        primal.local_z[local_index]
            q_dot_dz += q * workspace.local_dz[local_index]
        end
        fill!(workspace.covariance_action_direction, 0.0)
        for pattern in 1:EVEN_PATTERN_COUNT
            pattern_dot_q = 0.0
            pattern_dot_dq = 0.0
            for local_index in 1:CHECK_DEGREE
                edge = first_edge + local_index - 1
                pattern_value = _EVEN_PATTERNS[local_index, pattern]
                pattern_dot_q += pattern_value *
                                 (y[edge] + primal.residual[edge])
                pattern_dot_dq += pattern_value *
                                  workspace.local_dq[local_index]
            end
            probability = primal.probabilities[pattern]
            dprobability = workspace.direction_probabilities[pattern]
            for local_index in 1:CHECK_DEGREE
                pattern_value = _EVEN_PATTERNS[local_index, pattern]
                workspace.covariance_action_direction[local_index] +=
                    dprobability * pattern_value * pattern_dot_q +
                    probability * pattern_value * pattern_dot_dq
            end
        end
        for local_index in 1:CHECK_DEGREE
            edge = first_edge + local_index - 1
            dw = workspace.covariance_action_direction[local_index] -
                 workspace.local_dz[local_index] * q_dot_z -
                 primal.local_z[local_index] * (q_dot_dz + dq_dot_z)
            workspace.dscaled_gradient_a[edge] = -rho * dw
        end
    end

    @inbounds for bit in 1:plan.nbits
        x = primal.x[bit]
        s = 1.0 - x * x
        ds = -2.0 * x * workspace.dx[bit]
        workspace.dscaled_gradient_u[bit] =
            ds * workspace.bracket_u[bit] +
            s * workspace.dbracket_u[bit]
    end
    nothing
end

"""Analytical JVP of the fixed map at an explicit test depth."""
function decode_jvp_depth(plan::TannerPlan, llr_input, dllr_input, arm::Arm,
                          updates::Integer)
    depth = Int(updates)
    depth >= 0 || throw(ArgumentError("updates must be nonnegative"))
    llr = _validated_llr(plan, llr_input)
    dllr = _validated_state(dllr_input, plan.nbits, "LLR direction")
    schedule = frozen_schedule()
    u = schedule.initialization_scale .* llr
    du = schedule.initialization_scale .* dllr
    u_hat, du_hat = similar(u), similar(du)
    a_hat = Vector{Float64}(undef, plan.edge_count)
    da_hat = similar(a_hat)
    y_hat = similar(a_hat)
    dy_hat = similar(a_hat)
    workspace = JVPWorkspace(plan)

    if !arm.persistent_state
        for _ in 1:depth
            a = initialize_local_parameters(plan, u)
            da = Vector{Float64}(undef, plan.edge_count)
            @inbounds for edge in 1:plan.edge_count
                da[edge] = du[plan.edge_bits[edge]]
            end
            y = zeros(Float64, plan.edge_count)
            dy = zeros(Float64, plan.edge_count)
            _operator_jvp!(workspace, plan, llr, dllr, u, du, a, da, y, dy,
                           arm, schedule)
            @inbounds for bit in 1:plan.nbits
                u_hat[bit] = u[bit] - schedule.eta_u *
                             workspace.primal.scaled_gradient_u[bit]
                du_hat[bit] = du[bit] - schedule.eta_u *
                              workspace.dscaled_gradient_u[bit]
            end
            @inbounds for edge in 1:plan.edge_count
                a_hat[edge] = a[edge] - schedule.eta_a *
                              workspace.primal.scaled_gradient_a[edge]
                da_hat[edge] = da[edge] - schedule.eta_a *
                               workspace.dscaled_gradient_a[edge]
                y_hat[edge] = schedule.gamma *
                              workspace.primal.residual[edge]
                dy_hat[edge] = schedule.gamma *
                               workspace.dresidual[edge]
            end
            _operator_jvp!(workspace, plan, llr, dllr,
                           u_hat, du_hat, a_hat, da_hat, y_hat, dy_hat,
                           arm, schedule)
            @inbounds for bit in 1:plan.nbits
                u[bit] -= schedule.eta_u *
                          workspace.primal.scaled_gradient_u[bit]
                du[bit] -= schedule.eta_u *
                           workspace.dscaled_gradient_u[bit]
            end
        end
        soft = tanh.(u)
        return (; soft_output=soft,
                tangent=(1.0 .- soft.^2) .* du)
    end

    a = initialize_local_parameters(plan, u)
    da = Vector{Float64}(undef, plan.edge_count)
    @inbounds for edge in 1:plan.edge_count
        da[edge] = du[plan.edge_bits[edge]]
    end
    y = zeros(Float64, plan.edge_count)
    dy = zeros(Float64, plan.edge_count)
    for _ in 1:depth
        _operator_jvp!(workspace, plan, llr, dllr, u, du, a, da, y, dy,
                       arm, schedule)
        @inbounds for bit in 1:plan.nbits
            u_hat[bit] = u[bit] - schedule.eta_u *
                         workspace.primal.scaled_gradient_u[bit]
            du_hat[bit] = du[bit] - schedule.eta_u *
                          workspace.dscaled_gradient_u[bit]
        end
        @inbounds for edge in 1:plan.edge_count
            a_hat[edge] = a[edge] - schedule.eta_a *
                          workspace.primal.scaled_gradient_a[edge]
            da_hat[edge] = da[edge] - schedule.eta_a *
                           workspace.dscaled_gradient_a[edge]
            y_hat[edge] = y[edge] + schedule.gamma *
                          workspace.primal.residual[edge]
            dy_hat[edge] = dy[edge] + schedule.gamma *
                           workspace.dresidual[edge]
        end
        _operator_jvp!(workspace, plan, llr, dllr,
                       u_hat, du_hat, a_hat, da_hat, y_hat, dy_hat,
                       arm, schedule)
        @inbounds for bit in 1:plan.nbits
            u[bit] -= schedule.eta_u *
                      workspace.primal.scaled_gradient_u[bit]
            du[bit] -= schedule.eta_u *
                       workspace.dscaled_gradient_u[bit]
        end
        @inbounds for edge in 1:plan.edge_count
            a[edge] -= schedule.eta_a *
                       workspace.primal.scaled_gradient_a[edge]
            da[edge] -= schedule.eta_a *
                        workspace.dscaled_gradient_a[edge]
            y[edge] += schedule.gamma * workspace.primal.residual[edge]
            dy[edge] += schedule.gamma * workspace.dresidual[edge]
        end
    end
    soft = tanh.(u)
    (; soft_output=soft, tangent=(1.0 .- soft.^2) .* du)
end

"""Analytical JVP of the complete frozen map `L -> x^(100)`."""
decode_jvp(plan::TannerPlan, llr_input, dllr_input, arm::Arm) =
    decode_jvp_depth(plan, llr_input, dllr_input, arm, FROZEN_UPDATES)

# ---------------------------------------------------------------------------
# Canonical scientific state and hash. Timing and allocation are absent.

function scientific_state(result::DecodeResult)
    schedule = frozen_schedule()
    (; schema_version="rq3-gbpe-smooth-exact-scientific-state/v1",
       arm=arm_label(result.arm),
       schedule=(updates=schedule.updates,
                 binary_weight=schedule.binary_weight,
                 eta_u=schedule.eta_u, eta_a=schedule.eta_a,
                 rho=schedule.rho, gamma=schedule.gamma,
                 initialization_scale=schedule.initialization_scale,
                 pattern_count=EVEN_PATTERN_COUNT),
       soft_output=copy(result.soft_output), u=copy(result.u),
       local_parameters=copy(result.local_parameters),
       scaled_multipliers=copy(result.scaled_multipliers),
       trajectory_sha256=result.trajectory_sha256,
       objective=Float64(result.diagnostics.objective),
       augmented_objective=Float64(result.diagnostics.augmented_objective),
       syndrome_weight=Int(result.diagnostics.syndrome_weight),
       residual_inf=Float64(result.diagnostics.residual_inf),
       exact_support_max_violation=
           Float64(result.diagnostics.exact_support_max_violation))
end

function _write_u64_be(io::IO, value::UInt64)
    for shift in 56:-8:0
        write(io, UInt8((value >> shift) & 0xff))
    end
end

function _write_string(io::IO, value::AbstractString)
    bytes = codeunits(value)
    _write_u64_be(io, UInt64(length(bytes)))
    write(io, bytes)
end

_write_float(io::IO, value::Float64) =
    _write_u64_be(io, reinterpret(UInt64, value))

function _write_vector(io::IO, values::Vector{Float64})
    _write_u64_be(io, UInt64(length(values)))
    for value in values
        _write_float(io, value)
    end
end

function scientific_sha256(result::DecodeResult)
    state = scientific_state(result)
    io = IOBuffer()
    _write_string(io, state.schema_version)
    _write_string(io, state.arm)
    _write_u64_be(io, UInt64(state.schedule.updates))
    _write_float(io, state.schedule.binary_weight)
    _write_float(io, state.schedule.eta_u)
    _write_float(io, state.schedule.eta_a)
    _write_float(io, state.schedule.rho)
    _write_float(io, state.schedule.gamma)
    _write_float(io, state.schedule.initialization_scale)
    _write_u64_be(io, UInt64(state.schedule.pattern_count))
    _write_vector(io, state.soft_output)
    _write_vector(io, state.u)
    _write_vector(io, state.local_parameters)
    _write_vector(io, state.scaled_multipliers)
    _write_string(io, state.trajectory_sha256)
    _write_float(io, state.objective)
    _write_float(io, state.augmented_objective)
    _write_u64_be(io, UInt64(state.syndrome_weight))
    _write_float(io, state.residual_inf)
    _write_float(io, state.exact_support_max_violation)
    bytes2hex(sha256(take!(io)))
end

end # module
