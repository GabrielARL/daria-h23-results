module CheckLocalParityAWGN

using LinearAlgebra

export CHECK_DEGREE,
       TannerPlan,
       prepare_plan,
       AbstractSignalModel,
       AWGNLLRSignal,
       signal_dimension,
       signal_coefficients,
       signal_value,
       signal_initialize!,
       signal_primal_update!,
       signal_primal_pullback!,
       signal_initialization_pullback!,
       signal_gradient_storage,
       signal_gradient_result,
       FixedSchedule,
       ProjectionWorkspace,
       ProjectionBranch,
       project_even!,
       projection_vjp!,
       parity_polytope_contains,
       objective_terms,
       constrained_feasible,
       InferenceWorkspace,
       WorkCounts,
       TransitionCounts,
       SoftOutput,
       ForwardTape,
       forward_step,
       forward!,
       forward,
       backward,
       terminal_mse_and_gradient,
       hard_decision,
       syndrome_weight,
       consensus_residuals

const CHECK_DEGREE = 6
const DEFAULT_TRANSITION_TOLERANCE = 256.0 * eps(Float64)

# ---------------------------------------------------------------------------
# Sparse graph and signal-model boundary
# ---------------------------------------------------------------------------

"""Flat check-major and variable-major incidence for degree-six checks."""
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

"""
    prepare_plan(check_variables, nbits)

Create a fixed sparse execution plan. Every check must contain six distinct
variables. Every bit must occur in at least one check; variable degree need not
be constant.
"""
function prepare_plan(check_variables, nbits::Integer)
    n = Int(nbits)
    n > 0 || throw(ArgumentError("codeword length must be positive"))
    checks = [Int.(collect(check)) for check in check_variables]
    isempty(checks) && throw(ArgumentError("at least one parity check is required"))

    edge_bits = Int[]
    check_offsets = Vector{Int}(undef, length(checks) + 1)
    check_offsets[1] = 1
    for (check_index, check) in enumerate(checks)
        length(check) == CHECK_DEGREE || throw(ArgumentError(
            "every parity check must have degree six"))
        length(unique(check)) == CHECK_DEGREE || throw(ArgumentError(
            "a parity check contains a repeated variable"))
        for bit in check
            1 <= bit <= n || throw(ArgumentError(
                "a parity variable lies outside the codeword"))
            push!(edge_bits, bit)
        end
        check_offsets[check_index + 1] = length(edge_bits) + 1
    end

    variable_degrees = zeros(Int, n)
    for bit in edge_bits
        variable_degrees[bit] += 1
    end
    all(>(0), variable_degrees) || throw(ArgumentError(
        "every bit must occur in at least one parity check"))

    variable_offsets = Vector{Int}(undef, n + 1)
    variable_offsets[1] = 1
    for bit in 1:n
        variable_offsets[bit + 1] = variable_offsets[bit] + variable_degrees[bit]
    end
    variable_edges = Vector{Int}(undef, length(edge_bits))
    next_slot = copy(variable_offsets[1:n])
    for (edge, bit) in enumerate(edge_bits)
        variable_edges[next_slot[bit]] = edge
        next_slot[bit] += 1
    end

    TannerPlan(n, length(checks), length(edge_bits), check_offsets, edge_bits,
               variable_offsets, variable_edges, variable_degrees)
end

"""
Interface for a fixed observation model. A concrete model owns its signal
value, initialization, primal-bit subproblem, and both corresponding pullbacks.
"""
abstract type AbstractSignalModel end

"""
AWGN signal term `dot(llr, b)`. The sign convention is supplied by the caller;
the registered use has a positive LLR favouring bit zero (`b=0`).
"""
struct AWGNLLRSignal <: AbstractSignalModel
    llr::Vector{Float64}
    function AWGNLLRSignal(llr::AbstractVector{<:Real})
        values = Float64.(llr)
        !isempty(values) || throw(ArgumentError("at least one LLR is required"))
        all(isfinite, values) || throw(ArgumentError("LLRs must be finite"))
        new(values)
    end
end

signal_coefficients(signal::AWGNLLRSignal) = signal.llr
signal_value(signal::AWGNLLRSignal,
             bits::AbstractVector{<:Real}) = dot(signal.llr, bits)
signal_dimension(signal::AWGNLLRSignal) = length(signal.llr)
signal_gradient_storage(signal::AWGNLLRSignal) = zeros(Float64, length(signal.llr))
signal_gradient_result(::AWGNLLRSignal, gradient::Vector{Float64}) =
    (llr=gradient,)

"""Fixed-depth solver schedule for one fixed constrained objective."""
struct FixedSchedule
    rho::Vector{Float64}
    gamma::Vector{Float64}
    tau::Float64
    alpha::Float64
    function FixedSchedule(rho::AbstractVector{<:Real},
                           gamma::AbstractVector{<:Real};
                           tau::Real=1.0, alpha::Real=0.8)
        rho_values = Float64.(rho)
        gamma_values = Float64.(gamma)
        length(rho_values) == length(gamma_values) || throw(DimensionMismatch(
            "rho and gamma need one value per update"))
        !isempty(rho_values) || throw(ArgumentError(
            "the fixed schedule must contain at least one update"))
        all(value -> isfinite(value) && value > 0.0, rho_values) ||
            throw(ArgumentError("rho must be finite and positive"))
        all(value -> isfinite(value) && 0.0 < value < 2.0, gamma_values) ||
            throw(ArgumentError("gamma must be finite and strictly between zero and two"))
        tau_value = Float64(tau)
        alpha_value = Float64(alpha)
        isfinite(tau_value) && tau_value > 0.0 || throw(ArgumentError(
            "tau must be finite and positive"))
        isfinite(alpha_value) && alpha_value >= 0.0 || throw(ArgumentError(
            "alpha must be finite and nonnegative"))
        new(rho_values, gamma_values, tau_value, alpha_value)
    end
end

Base.length(schedule::FixedSchedule) = length(schedule.rho)

@inline function _sigmoid(value::Float64)
    if value >= 0.0
        inverse = exp(-value)
        return 1.0 / (1.0 + inverse)
    end
    exponential = exp(value)
    exponential / (1.0 + exponential)
end

function _validate_problem(plan::TannerPlan,
                           signal::AbstractSignalModel,
                           schedule::FixedSchedule)
    signal_dimension(signal) == plan.nbits || throw(DimensionMismatch(
        "the signal model needs one coefficient per bit"))
    minimum_degree = minimum(plan.variable_degrees)
    all(rho -> rho * minimum_degree > 2.0 * schedule.alpha, schedule.rho) ||
        throw(ArgumentError(
            "every rho times the minimum variable degree must exceed 2alpha"))
    nothing
end

# These dispatch points are the fixed-observation-model seam. The parity core
# calls them but never reads a waveform, training target, or transmitted word.
function signal_initialize!(bits::AbstractVector{Float64},
                            signal::AWGNLLRSignal, tau::Float64)
    @inbounds for bit in eachindex(bits)
        bits[bit] = _sigmoid(-signal.llr[bit] / tau)
    end
    nothing
end

function signal_primal_update!(output::AbstractVector{Float64},
                               bit_clip_codes::AbstractVector{UInt8},
                               bit_clip_near::AbstractVector{Bool},
                               plan::TannerPlan,
                               signal::AWGNLLRSignal,
                               replicas::AbstractVector{Float64},
                               multipliers::AbstractVector{Float64},
                               rho::Float64, alpha::Float64,
                               transition_tolerance::Float64)
    length(output) == length(bit_clip_codes) == length(bit_clip_near) ==
        plan.nbits || throw(DimensionMismatch(
            "the signal update needs one value and branch record per bit"))
    isfinite(transition_tolerance) && transition_tolerance >= 0.0 ||
        throw(ArgumentError(
            "transition tolerance must be finite and nonnegative"))
    @inbounds for bit in 1:plan.nbits
        replica_sum = 0.0
        multiplier_sum = 0.0
        for slot in plan.variable_offsets[bit]:(plan.variable_offsets[bit + 1] - 1)
            edge = plan.variable_edges[slot]
            replica_sum += replicas[edge]
            multiplier_sum += multipliers[edge]
        end
        degree = plan.variable_degrees[bit]
        denominator = rho * degree - 2.0 * alpha
        numerator = rho * replica_sum - multiplier_sum -
                    signal.llr[bit] - alpha
        preclip = numerator / denominator
        output[bit] = clamp(preclip, 0.0, 1.0)
        bit_clip_codes[bit] = 0.0 < preclip < 1.0 ? UInt8(1) : UInt8(0)
        threshold = transition_tolerance * max(1.0, abs(preclip))
        bit_clip_near[bit] = abs(preclip) <= threshold ||
                             abs(preclip - 1.0) <= threshold
    end
    nothing
end

function signal_primal_pullback!(bar_replicas_previous::Vector{Float64},
                                 bar_multipliers_previous::Vector{Float64},
                                 gradient_signal::Vector{Float64},
                                 plan::TannerPlan,
                                 signal::AWGNLLRSignal,
                                 replicas_previous::AbstractVector{Float64},
                                 multipliers_previous::AbstractVector{Float64},
                                 rho::Float64, alpha::Float64,
                                 bit_clip_codes::AbstractVector{UInt8},
                                 bits_adjoint::AbstractVector{Float64})
    length(bit_clip_codes) == plan.nbits || throw(DimensionMismatch(
        "the pullback needs one recorded clipping branch per bit"))
    rho_contribution = 0.0
    @inbounds for bit in 1:plan.nbits
        replica_sum = 0.0
        multiplier_sum = 0.0
        for slot in plan.variable_offsets[bit]:(plan.variable_offsets[bit + 1] - 1)
            edge = plan.variable_edges[slot]
            replica_sum += replicas_previous[edge]
            multiplier_sum += multipliers_previous[edge]
        end
        degree = plan.variable_degrees[bit]
        denominator = rho * degree - 2.0 * alpha
        numerator = rho * replica_sum - multiplier_sum -
                    signal.llr[bit] - alpha
        preclip = numerator / denominator
        code = bit_clip_codes[bit]
        (code == UInt8(0) || code == UInt8(1)) || throw(ArgumentError(
            "invalid recorded clipping branch"))
        bar_preclip = code == UInt8(1) ? bits_adjoint[bit] : 0.0
        rho_contribution += bar_preclip *
                            (replica_sum - preclip * degree) / denominator
        gradient_signal[bit] -= bar_preclip / denominator
        for slot in plan.variable_offsets[bit]:(plan.variable_offsets[bit + 1] - 1)
            edge = plan.variable_edges[slot]
            bar_replicas_previous[edge] += bar_preclip * rho / denominator
            bar_multipliers_previous[edge] -= bar_preclip / denominator
        end
    end
    rho_contribution
end

function signal_initialization_pullback!(gradient_signal::Vector{Float64},
                                         signal::AWGNLLRSignal,
                                         tau::Float64,
                                         bits_initial::AbstractVector{Float64},
                                         bits_adjoint::AbstractVector{Float64})
    gradient_tau = 0.0
    @inbounds for bit in eachindex(bits_initial)
        sigmoid_derivative = bits_initial[bit] * (1.0 - bits_initial[bit])
        incoming = bits_adjoint[bit]
        gradient_signal[bit] -= incoming * sigmoid_derivative / tau
        gradient_tau += incoming * sigmoid_derivative * signal.llr[bit] /
                        (tau * tau)
    end
    gradient_tau
end

# ---------------------------------------------------------------------------
# Exact degree-six parity-polytope projection and branchwise pullback
# ---------------------------------------------------------------------------

"""Reusable allocation-free local workspace for projection and its pullback."""
mutable struct ProjectionWorkspace
    signs::Vector{Int8}
    projected::Vector{Float64}
    function ProjectionWorkspace()
        new(Vector{Int8}(undef, CHECK_DEGREE),
            Vector{Float64}(undef, CHECK_DEGREE))
    end
end

"""
Deterministic active-face description. `near_transition` marks inputs for which
the classical derivative should not be asserted; the returned pullback still
uses the declared deterministic side branch.
"""
struct ProjectionBranch
    active_facet::Bool
    sign_mask::UInt8
    free_mask::UInt8
    near_transition::Bool
end

@inline function _mask(signs::AbstractVector{Int8})
    result = UInt8(0)
    @inbounds for index in 1:CHECK_DEGREE
        signs[index] == 1 && (result |= UInt8(1) << (index - 1))
    end
    result
end

@inline function _free_mask(projected::AbstractVector{Float64})
    result = UInt8(0)
    @inbounds for index in 1:CHECK_DEGREE
        0.0 < projected[index] < 1.0 &&
            (result |= UInt8(1) << (index - 1))
    end
    result
end

@inline _branch_code(branch::ProjectionBranch) =
    UInt16(branch.active_facet ? 1 : 0) |
    (UInt16(branch.sign_mask) << 1) |
    (UInt16(branch.free_mask) << 7)

@inline function _validate_projection_vectors(out::AbstractVector{Float64},
                                              input::AbstractVector{Float64})
    length(out) == CHECK_DEGREE == length(input) || throw(DimensionMismatch(
        "degree-six projection vectors are required"))
    all(isfinite, input) || throw(ArgumentError(
        "projection input must be finite"))
    nothing
end

@inline function _violated_even_facet!(out::AbstractVector{Float64},
                                       input::AbstractVector{Float64},
                                       signs::AbstractVector{Int8})
    positive = 0
    closest = 1
    closest_distance = Inf
    @inbounds for index in 1:CHECK_DEGREE
        value = clamp(input[index], 0.0, 1.0)
        out[index] = value
        signs[index] = value > 0.5 ? Int8(1) : Int8(-1)
        positive += signs[index] == 1
        distance = abs(value - 0.5)
        if distance < closest_distance
            closest_distance = distance
            closest = index
        end
    end
    if iseven(positive)
        signs[closest] = -signs[closest]
        positive += signs[closest] == 1 ? 1 : -1
    end
    bound = positive - 1
    violation = -Float64(bound)
    @inbounds for index in 1:CHECK_DEGREE
        violation += signs[index] * out[index]
    end
    bound, violation
end

@inline function _facet_residual(input::AbstractVector{Float64},
                                 signs::AbstractVector{Int8}, bound::Int,
                                 multiplier::Float64)
    residual = -Float64(bound)
    @inbounds for index in 1:CHECK_DEGREE
        residual += signs[index] *
                    clamp(input[index] - multiplier * signs[index], 0.0, 1.0)
    end
    residual
end

@inline function _right_active_count(input::AbstractVector{Float64},
                                     signs::AbstractVector{Int8},
                                     multiplier::Float64)
    active = 0
    @inbounds for index in 1:CHECK_DEGREE
        sign = signs[index]
        shifted = input[index] - multiplier * sign
        active += sign == 1 ? (0.0 < shifted <= 1.0) :
                              (0.0 <= shifted < 1.0)
    end
    active
end

@inline function _projection_breakpoint(input::AbstractVector{Float64},
                                        signs::AbstractVector{Int8}, event::Int)
    index = (event + 1) >>> 1
    first = isodd(event)
    @inbounds if signs[index] == 1
        first ? input[index] - 1.0 : input[index]
    else
        first ? -input[index] : 1.0 - input[index]
    end
end

function _project_bisection!(out::AbstractVector{Float64},
                             input::AbstractVector{Float64},
                             signs::AbstractVector{Int8}, bound::Int)
    low = 0.0
    high = maximum(abs, input) + 1.0
    for _ in 1:64
        multiplier = (low + high) / 2.0
        if _facet_residual(input, signs, bound, multiplier) > 0.0
            low = multiplier
        else
            high = multiplier
        end
    end
    multiplier = (low + high) / 2.0
    @inbounds for index in 1:CHECK_DEGREE
        out[index] = clamp(input[index] - multiplier * signs[index], 0.0, 1.0)
    end
    multiplier
end

@inline function _near_projection_transition(input::AbstractVector{Float64},
                                             signs::AbstractVector{Int8},
                                             violation::Float64,
                                             active::Bool,
                                             multiplier::Float64,
                                             tolerance::Float64)
    scale = max(1.0, maximum(abs, input))
    threshold = tolerance * scale
    abs(violation) <= threshold && return true
    @inbounds for index in 1:CHECK_DEGREE
        value = input[index]
        shifted = active ? value - multiplier * signs[index] : value
        (abs(shifted) <= threshold || abs(shifted - 1.0) <= threshold) &&
            return true
        active && abs(clamp(value, 0.0, 1.0) - 0.5) <= threshold && return true
    end
    if active
        positive = count(index -> clamp(input[index], 0.0, 1.0) > 0.5,
                         1:CHECK_DEGREE)
        if iseven(positive)
            distances = sort([abs(clamp(input[index], 0.0, 1.0) - 0.5)
                              for index in 1:CHECK_DEGREE])
            abs(distances[1] - distances[2]) <= threshold && return true
        end
    end
    false
end

function _project_even!(out::AbstractVector{Float64},
                        input::AbstractVector{Float64},
                        workspace::ProjectionWorkspace,
                        transition_tolerance::Float64)
    signs = workspace.signs
    bound, violation = _violated_even_facet!(out, input, signs)
    if violation <= 0.0
        near = _near_projection_transition(input, signs, violation, false,
                                           0.0, transition_tolerance)
        return ProjectionBranch(false, UInt8(0), _free_mask(out), near)
    end

    multiplier = 0.0
    solved = false
    for _ in 1:(2 * CHECK_DEGREE + 1)
        residual = _facet_residual(input, signs, bound, multiplier)
        if residual <= 0.0
            solved = true
            break
        end
        next_breakpoint = Inf
        @inbounds for event in 1:(2 * CHECK_DEGREE)
            breakpoint = _projection_breakpoint(input, signs, event)
            if multiplier < breakpoint < next_breakpoint
                next_breakpoint = breakpoint
            end
        end
        active_count = _right_active_count(input, signs, multiplier)
        if active_count > 0
            root = multiplier + residual / active_count
            if root <= next_breakpoint
                multiplier = root
                solved = true
                break
            end
        end
        isfinite(next_breakpoint) || break
        multiplier = next_breakpoint
    end

    numerical_scale = max(1.0, abs(multiplier), maximum(abs, input))
    residual = _facet_residual(input, signs, bound, multiplier)
    residual_tolerance = 128.0 * eps(Float64) * numerical_scale
    if !solved || !isfinite(multiplier) || multiplier < 0.0 ||
       !isfinite(residual) || abs(residual) > residual_tolerance
        multiplier = _project_bisection!(out, input, signs, bound)
    else
        @inbounds for index in 1:CHECK_DEGREE
            out[index] = clamp(input[index] - multiplier * signs[index], 0.0, 1.0)
        end
    end
    near = _near_projection_transition(input, signs, violation, true,
                                       multiplier, transition_tolerance)
    ProjectionBranch(true, _mask(signs), _free_mask(out), near)
end

"""
    project_even!(out, input, workspace=ProjectionWorkspace(); ...)

Exact Euclidean projection from `R^6` onto the convex hull of the even binary
vertices. Returns the deterministic active-face description and writes the
projection to `out`.
"""
function project_even!(out::AbstractVector{Float64},
                       input::AbstractVector{Float64},
                       workspace::ProjectionWorkspace=ProjectionWorkspace();
                       transition_tolerance::Real=DEFAULT_TRANSITION_TOLERANCE)
    _validate_projection_vectors(out, input)
    tolerance = Float64(transition_tolerance)
    isfinite(tolerance) && tolerance >= 0.0 || throw(ArgumentError(
        "transition tolerance must be finite and nonnegative"))
    _project_even!(out, input, workspace, tolerance)
end

"""
Apply the exact vector-Jacobian product on the selected affine face. At a
transition, strict interior tests choose the deterministic side derivative and
`branch.near_transition` is true.
"""
function projection_vjp!(input_adjoint::AbstractVector{Float64},
                         input::AbstractVector{Float64},
                         output_adjoint::AbstractVector{Float64},
                         workspace::ProjectionWorkspace=ProjectionWorkspace();
                         transition_tolerance::Real=DEFAULT_TRANSITION_TOLERANCE)
    _validate_projection_vectors(input_adjoint, input)
    length(output_adjoint) == CHECK_DEGREE || throw(DimensionMismatch(
        "degree-six projection adjoints are required"))
    all(isfinite, output_adjoint) || throw(ArgumentError(
        "projection adjoint must be finite"))
    projected = workspace.projected
    branch = project_even!(projected, input, workspace;
                           transition_tolerance=transition_tolerance)
    fill!(input_adjoint, 0.0)
    if !branch.active_facet
        @inbounds for index in 1:CHECK_DEGREE
            if 0.0 < input[index] < 1.0
                input_adjoint[index] = output_adjoint[index]
            end
        end
        return branch
    end

    signed_sum = 0.0
    free_count = 0
    @inbounds for index in 1:CHECK_DEGREE
        if 0.0 < projected[index] < 1.0
            signed_sum += workspace.signs[index] * output_adjoint[index]
            free_count += 1
        end
    end
    if free_count > 0
        correction = signed_sum / free_count
        @inbounds for index in 1:CHECK_DEGREE
            if 0.0 < projected[index] < 1.0
                input_adjoint[index] = output_adjoint[index] -
                                       workspace.signs[index] * correction
            end
        end
    end
    branch
end

function _recorded_projection_vjp!(input_adjoint::AbstractVector{Float64},
                                   output_adjoint::AbstractVector{Float64},
                                   code::UInt16)
    fill!(input_adjoint, 0.0)
    active = (code & UInt16(1)) == UInt16(1)
    sign_mask = UInt8((code >> 1) & UInt16(0x3f))
    free_mask = UInt8((code >> 7) & UInt16(0x3f))
    if !active
        @inbounds for index in 1:CHECK_DEGREE
            ((free_mask >> (index - 1)) & UInt8(1)) == UInt8(1) &&
                (input_adjoint[index] = output_adjoint[index])
        end
        return input_adjoint
    end

    signed_sum = 0.0
    free_count = 0
    @inbounds for index in 1:CHECK_DEGREE
        if ((free_mask >> (index - 1)) & UInt8(1)) == UInt8(1)
            sign = ((sign_mask >> (index - 1)) & UInt8(1)) == UInt8(1) ?
                   1.0 : -1.0
            signed_sum += sign * output_adjoint[index]
            free_count += 1
        end
    end
    free_count == 0 && return input_adjoint
    correction = signed_sum / free_count
    @inbounds for index in 1:CHECK_DEGREE
        if ((free_mask >> (index - 1)) & UInt8(1)) == UInt8(1)
            sign = ((sign_mask >> (index - 1)) & UInt8(1)) == UInt8(1) ?
                   1.0 : -1.0
            input_adjoint[index] = output_adjoint[index] - sign * correction
        end
    end
    input_adjoint
end

"""Check the box and all odd-set inequalities of the degree-six polytope."""
function parity_polytope_contains(value::AbstractVector{<:Real};
                                  atol::Real=1.0e-10)
    length(value) == CHECK_DEGREE || return false
    tolerance = Float64(atol)
    isfinite(tolerance) && tolerance >= 0.0 || return false
    all(entry -> isfinite(entry) && -tolerance <= entry <= 1.0 + tolerance,
        value) || return false
    for mask in 1:(2^CHECK_DEGREE - 1)
        isodd(count_ones(mask)) || continue
        lhs = 0.0
        cardinality = 0
        @inbounds for index in 1:CHECK_DEGREE
            if ((mask >>> (index - 1)) & 1) == 1
                lhs += value[index]
                cardinality += 1
            else
                lhs -= value[index]
            end
        end
        lhs <= cardinality - 1 + tolerance || return false
    end
    true
end

# ---------------------------------------------------------------------------
# Objective, state, trace, and work accounting
# ---------------------------------------------------------------------------

"""Finite part of the fixed objective, excluding constraint indicators."""
function objective_terms(signal::AbstractSignalModel,
                         bits::AbstractVector{<:Real}, alpha::Real)
    length(bits) == signal_dimension(signal) || throw(DimensionMismatch(
        "soft state and signal model differ"))
    all(isfinite, bits) || throw(ArgumentError("soft state must be finite"))
    alpha_value = Float64(alpha)
    isfinite(alpha_value) && alpha_value >= 0.0 || throw(ArgumentError(
        "alpha must be finite and nonnegative"))
    signal_term = signal_value(signal, bits)
    binary_preference = -alpha_value *
                        sum((Float64(value) - 0.5)^2 for value in bits)
    total = signal_term + binary_preference
    (total=total,
     normalized_total=total / length(bits),
     signal=signal_term,
     normalized_signal=signal_term / length(bits),
     binary_preference=binary_preference,
     normalized_binary_preference=binary_preference / length(bits))
end

"""Check the box, exact local polytopes, and edge consensus."""
function constrained_feasible(plan::TannerPlan,
                              bits::AbstractVector{<:Real},
                              replicas::AbstractVector{<:Real};
                              atol::Real=1.0e-10)
    length(bits) == plan.nbits || return false
    length(replicas) == plan.edge_count || return false
    tolerance = Float64(atol)
    isfinite(tolerance) && tolerance >= 0.0 || return false
    all(value -> isfinite(value) && -tolerance <= value <= 1.0 + tolerance,
        bits) || return false
    local_values = Vector{Float64}(undef, CHECK_DEGREE)
    @inbounds for check in 1:plan.nchecks
        edge_start = plan.check_offsets[check]
        for local_index in 1:CHECK_DEGREE
            edge = edge_start + local_index - 1
            value = Float64(replicas[edge])
            local_values[local_index] = value
            abs(Float64(bits[plan.edge_bits[edge]]) - value) <= tolerance ||
                return false
        end
        parity_polytope_contains(local_values; atol=tolerance) || return false
    end
    true
end

"""Declared structure-level work counts; each field is linear in `N` or `E`."""
struct WorkCounts
    initialization_bits::Int
    bit_updates::Int
    edge_accumulations::Int
    projection_calls::Int
    projection_coordinates::Int
    multiplier_updates::Int
end

Base.:(==)(left::WorkCounts, right::WorkCounts) =
    all(getfield(left, field) == getfield(right, field)
        for field in fieldnames(WorkCounts))

"""Projection and clipped-bit branch telemetry; it never changes execution."""
struct TransitionCounts
    projection_calls::Int
    near_transition_calls::Int
    active_face_changes::Int
    bit_clip_calls::Int
    bit_clip_near_transition_calls::Int
end

Base.:(==)(left::TransitionCounts, right::TransitionCounts) =
    all(getfield(left, field) == getfield(right, field)
        for field in fieldnames(TransitionCounts))

"""Terminal soft state, deliberately separate from any hard decision."""
struct SoftOutput
    values::Vector{Float64}
    replicas::Vector{Float64}
    multipliers::Vector{Float64}
    work::WorkCounts
    transitions::TransitionCounts
end

"""Complete fixed-depth trace used only by the offline manual reverse pass."""
struct ForwardTape
    bits::Matrix{Float64}
    replicas::Matrix{Float64}
    multipliers::Matrix{Float64}
    projection_codes::Matrix{UInt16}
    projection_near::BitMatrix
    bit_clip_codes::Matrix{UInt8}
    bit_clip_near::BitMatrix
end

"""Preallocated `O(E)` forward state. The offline tape is allocated separately."""
mutable struct InferenceWorkspace
    bits::Vector{Float64}
    next_bits::Vector{Float64}
    replicas::Vector{Float64}
    next_replicas::Vector{Float64}
    multipliers::Vector{Float64}
    next_multipliers::Vector{Float64}
    projection_input::Vector{Float64}
    projection_output::Vector{Float64}
    projection_workspace::ProjectionWorkspace
    projection_codes::Vector{UInt16}
    projection_near::BitVector
    bit_clip_codes::Vector{UInt8}
    bit_clip_near::BitVector
end

function InferenceWorkspace(plan::TannerPlan)
    InferenceWorkspace(
        Vector{Float64}(undef, plan.nbits),
        Vector{Float64}(undef, plan.nbits),
        Vector{Float64}(undef, plan.edge_count),
        Vector{Float64}(undef, plan.edge_count),
        Vector{Float64}(undef, plan.edge_count),
        Vector{Float64}(undef, plan.edge_count),
        Vector{Float64}(undef, CHECK_DEGREE),
        Vector{Float64}(undef, CHECK_DEGREE),
        ProjectionWorkspace(),
        zeros(UInt16, plan.nchecks),
        falses(plan.nchecks),
        zeros(UInt8, plan.nbits),
        falses(plan.nbits),
    )
end

function _validate_workspace(workspace::InferenceWorkspace, plan::TannerPlan)
    length(workspace.bits) == length(workspace.next_bits) == plan.nbits ||
        throw(DimensionMismatch("bit workspace differs from the plan"))
    length(workspace.replicas) == length(workspace.next_replicas) ==
        length(workspace.multipliers) == length(workspace.next_multipliers) ==
        plan.edge_count || throw(DimensionMismatch(
            "edge workspace differs from the plan"))
    length(workspace.projection_codes) == plan.nchecks || throw(DimensionMismatch(
        "projection-code workspace differs from the plan"))
    length(workspace.projection_near) == plan.nchecks || throw(DimensionMismatch(
        "projection-transition workspace differs from the plan"))
    length(workspace.bit_clip_codes) == plan.nbits || throw(DimensionMismatch(
        "bit-clipping code workspace differs from the plan"))
    length(workspace.bit_clip_near) == plan.nbits || throw(DimensionMismatch(
        "bit-clipping transition workspace differs from the plan"))
    nothing
end

function _allocate_tape(plan::TannerPlan, depth::Int)
    ForwardTape(
        Matrix{Float64}(undef, plan.nbits, depth + 1),
        Matrix{Float64}(undef, plan.edge_count, depth + 1),
        Matrix{Float64}(undef, plan.edge_count, depth + 1),
        Matrix{UInt16}(undef, plan.nchecks, depth + 1),
        falses(plan.nchecks, depth + 1),
        Matrix{UInt8}(undef, plan.nbits, depth),
        falses(plan.nbits, depth),
    )
end

function _initialize!(workspace::InferenceWorkspace,
                      plan::TannerPlan,
                      signal::AbstractSignalModel,
                      tau::Float64,
                      transition_tolerance::Float64)
    signal_initialize!(workspace.bits, signal, tau)
    fill!(workspace.multipliers, 0.0)
    fill!(workspace.bit_clip_codes, UInt8(0))
    fill!(workspace.bit_clip_near, false)

    calls = 0
    near_calls = 0
    @inbounds for check in 1:plan.nchecks
        edge_start = plan.check_offsets[check]
        for local_index in 1:CHECK_DEGREE
            edge = edge_start + local_index - 1
            workspace.projection_input[local_index] =
                workspace.bits[plan.edge_bits[edge]]
        end
        branch = project_even!(workspace.projection_output,
                               workspace.projection_input,
                               workspace.projection_workspace;
                               transition_tolerance=transition_tolerance)
        calls += 1
        near_calls += branch.near_transition
        workspace.projection_codes[check] = _branch_code(branch)
        workspace.projection_near[check] = branch.near_transition
        for local_index in 1:CHECK_DEGREE
            workspace.replicas[edge_start + local_index - 1] =
                workspace.projection_output[local_index]
        end
    end
    calls, near_calls
end

function _step!(workspace::InferenceWorkspace,
                plan::TannerPlan,
                signal::AbstractSignalModel,
                rho::Float64,
                gamma::Float64,
                alpha::Float64,
                transition_tolerance::Float64)
    signal_primal_update!(workspace.next_bits,
                           workspace.bit_clip_codes,
                           workspace.bit_clip_near,
                           plan, signal,
                           workspace.replicas, workspace.multipliers,
                           rho, alpha, transition_tolerance)

    near_calls = 0
    face_changes = 0
    @inbounds for check in 1:plan.nchecks
        edge_start = plan.check_offsets[check]
        for local_index in 1:CHECK_DEGREE
            edge = edge_start + local_index - 1
            workspace.projection_input[local_index] =
                workspace.next_bits[plan.edge_bits[edge]] +
                workspace.multipliers[edge] / rho
        end
        branch = project_even!(workspace.projection_output,
                               workspace.projection_input,
                               workspace.projection_workspace;
                               transition_tolerance=transition_tolerance)
        code = _branch_code(branch)
        near_calls += branch.near_transition
        face_changes += code != workspace.projection_codes[check]
        workspace.projection_codes[check] = code
        workspace.projection_near[check] = branch.near_transition
        for local_index in 1:CHECK_DEGREE
            workspace.next_replicas[edge_start + local_index - 1] =
                workspace.projection_output[local_index]
        end
    end

    @inbounds for edge in 1:plan.edge_count
        residual = workspace.next_bits[plan.edge_bits[edge]] -
                   workspace.next_replicas[edge]
        workspace.next_multipliers[edge] = workspace.multipliers[edge] +
                                           gamma * rho * residual
    end

    workspace.bits, workspace.next_bits = workspace.next_bits, workspace.bits
    workspace.replicas, workspace.next_replicas =
        workspace.next_replicas, workspace.replicas
    workspace.multipliers, workspace.next_multipliers =
        workspace.next_multipliers, workspace.multipliers
    near_calls, face_changes, count(workspace.bit_clip_near)
end

function _copy_tape_column!(tape::ForwardTape,
                            column::Int,
                            workspace::InferenceWorkspace)
    tape.bits[:, column] .= workspace.bits
    tape.replicas[:, column] .= workspace.replicas
    tape.multipliers[:, column] .= workspace.multipliers
    tape.projection_codes[:, column] .= workspace.projection_codes
    tape.projection_near[:, column] .= workspace.projection_near
    nothing
end

function _copy_bit_clip_branch!(tape::ForwardTape,
                                update::Int,
                                workspace::InferenceWorkspace)
    tape.bit_clip_codes[:, update] .= workspace.bit_clip_codes
    tape.bit_clip_near[:, update] .= workspace.bit_clip_near
    nothing
end

"""One update from a supplied state, used for direct-operation verification."""
function forward_step(plan::TannerPlan,
                      signal::AbstractSignalModel,
                      replicas_previous::AbstractVector{<:Real},
                      multipliers_previous::AbstractVector{<:Real},
                      rho::Real, gamma::Real; alpha::Real=0.8,
                      transition_tolerance::Real=DEFAULT_TRANSITION_TOLERANCE)
    signal_dimension(signal) == plan.nbits || throw(DimensionMismatch(
        "signal model and plan differ"))
    length(replicas_previous) == length(multipliers_previous) ==
        plan.edge_count || throw(DimensionMismatch(
            "one replica and multiplier are required per edge"))
    all(isfinite, replicas_previous) && all(isfinite, multipliers_previous) ||
        throw(ArgumentError("supplied state must be finite"))
    rho_value = Float64(rho)
    gamma_value = Float64(gamma)
    alpha_value = Float64(alpha)
    tolerance = Float64(transition_tolerance)
    rho_value * minimum(plan.variable_degrees) > 2.0 * alpha_value ||
        throw(ArgumentError("rho times minimum degree must exceed 2alpha"))
    0.0 < gamma_value < 2.0 || throw(ArgumentError(
        "gamma must be strictly between zero and two"))
    isfinite(tolerance) && tolerance >= 0.0 || throw(ArgumentError(
        "transition tolerance must be finite and nonnegative"))

    workspace = InferenceWorkspace(plan)
    workspace.replicas .= replicas_previous
    workspace.multipliers .= multipliers_previous
    fill!(workspace.projection_codes, 0)
    _step!(workspace, plan, signal, rho_value, gamma_value, alpha_value,
           tolerance)
    (soft=copy(workspace.bits), replicas=copy(workspace.replicas),
     multipliers=copy(workspace.multipliers),
     bit_clip_codes=copy(workspace.bit_clip_codes),
     bit_clip_near=copy(workspace.bit_clip_near))
end

"""
Run the fixed-depth soft forward pass in preallocated state. Passing a tape is
an offline differentiation request; ordinary inference leaves it as `nothing`.
"""
function forward!(workspace::InferenceWorkspace,
                  plan::TannerPlan,
                  signal::AbstractSignalModel,
                  schedule::FixedSchedule;
                  tape::Union{Nothing,ForwardTape}=nothing,
                  transition_tolerance::Real=DEFAULT_TRANSITION_TOLERANCE)
    _validate_workspace(workspace, plan)
    _validate_problem(plan, signal, schedule)
    tolerance = Float64(transition_tolerance)
    isfinite(tolerance) && tolerance >= 0.0 || throw(ArgumentError(
        "transition tolerance must be finite and nonnegative"))
    if tape !== nothing
        size(tape.bits) == (plan.nbits, length(schedule) + 1) ||
            throw(DimensionMismatch("bit tape has the wrong shape"))
        size(tape.replicas) == (plan.edge_count, length(schedule) + 1) ||
            throw(DimensionMismatch("replica tape has the wrong shape"))
        size(tape.multipliers) == (plan.edge_count, length(schedule) + 1) ||
            throw(DimensionMismatch("multiplier tape has the wrong shape"))
        size(tape.projection_codes) == (plan.nchecks, length(schedule) + 1) ||
            throw(DimensionMismatch("projection-code tape has the wrong shape"))
        size(tape.projection_near) == (plan.nchecks, length(schedule) + 1) ||
            throw(DimensionMismatch("projection-transition tape has the wrong shape"))
        size(tape.bit_clip_codes) == (plan.nbits, length(schedule)) ||
            throw(DimensionMismatch("bit-clipping code tape has the wrong shape"))
        size(tape.bit_clip_near) == (plan.nbits, length(schedule)) ||
            throw(DimensionMismatch(
                "bit-clipping transition tape has the wrong shape"))
    end

    calls, near_calls = _initialize!(workspace, plan, signal,
                                     schedule.tau, tolerance)
    face_changes = 0
    bit_clip_calls = 0
    bit_clip_near_calls = 0
    tape !== nothing && _copy_tape_column!(tape, 1, workspace)

    @inbounds for update in 1:length(schedule)
        update_near, update_changes, update_bit_clip_near = _step!(
            workspace, plan, signal, schedule.rho[update],
            schedule.gamma[update], schedule.alpha, tolerance)
        calls += plan.nchecks
        near_calls += update_near
        face_changes += update_changes
        bit_clip_calls += plan.nbits
        bit_clip_near_calls += update_bit_clip_near
        if tape !== nothing
            _copy_tape_column!(tape, update + 1, workspace)
            _copy_bit_clip_branch!(tape, update, workspace)
        end
    end

    depth = length(schedule)
    work = WorkCounts(
        plan.nbits,
        depth * plan.nbits,
        2 * depth * plan.edge_count,
        calls,
        calls * CHECK_DEGREE,
        depth * plan.edge_count,
    )
    transitions = TransitionCounts(calls, near_calls, face_changes,
                                   bit_clip_calls, bit_clip_near_calls)
    SoftOutput(copy(workspace.bits), copy(workspace.replicas),
               copy(workspace.multipliers), work, transitions)
end

"""Allocate the `O(E)` workspace and optionally the offline fixed-depth tape."""
function forward(plan::TannerPlan,
                 signal::AbstractSignalModel,
                 schedule::FixedSchedule;
                 return_tape::Bool=false,
                 transition_tolerance::Real=DEFAULT_TRANSITION_TOLERANCE)
    workspace = InferenceWorkspace(plan)
    tape = return_tape ? _allocate_tape(plan, length(schedule)) : nothing
    output = forward!(workspace, plan, signal, schedule; tape=tape,
                      transition_tolerance=transition_tolerance)
    (output=output, tape=tape)
end

# ---------------------------------------------------------------------------
# Manual fixed-execution reverse pass
# ---------------------------------------------------------------------------

"""
Reverse the exact stored fixed execution from a supplied terminal soft-output
adjoint. Gradients are with respect to the AWGN LLR coefficients and the
materialized `rho`, `gamma`, and `tau` schedule parameters.
"""
function backward(plan::TannerPlan,
                  signal::AbstractSignalModel,
                  schedule::FixedSchedule,
                  tape::ForwardTape,
                  terminal_adjoint::AbstractVector{<:Real};
                  transition_tolerance::Real=DEFAULT_TRANSITION_TOLERANCE)
    _validate_problem(plan, signal, schedule)
    depth = length(schedule)
    size(tape.bits) == (plan.nbits, depth + 1) || throw(DimensionMismatch(
        "bit tape has the wrong shape"))
    size(tape.replicas) == (plan.edge_count, depth + 1) ||
        throw(DimensionMismatch("replica tape has the wrong shape"))
    size(tape.multipliers) == (plan.edge_count, depth + 1) ||
        throw(DimensionMismatch("multiplier tape has the wrong shape"))
    size(tape.projection_codes) == (plan.nchecks, depth + 1) ||
        throw(DimensionMismatch("projection-code tape has the wrong shape"))
    size(tape.projection_near) == (plan.nchecks, depth + 1) ||
        throw(DimensionMismatch("projection-transition tape has the wrong shape"))
    size(tape.bit_clip_codes) == (plan.nbits, depth) ||
        throw(DimensionMismatch("bit-clipping code tape has the wrong shape"))
    size(tape.bit_clip_near) == (plan.nbits, depth) ||
        throw(DimensionMismatch("bit-clipping transition tape has the wrong shape"))
    length(terminal_adjoint) == plan.nbits || throw(DimensionMismatch(
        "one terminal adjoint is required per bit"))
    all(isfinite, terminal_adjoint) || throw(ArgumentError(
        "terminal adjoint must be finite"))

    gradient_rho = zeros(Float64, depth)
    gradient_gamma = zeros(Float64, depth)
    gradient_signal = signal_gradient_storage(signal)
    bar_bits_state = Float64.(terminal_adjoint)
    bar_replicas_state = zeros(Float64, plan.edge_count)
    bar_multipliers_state = zeros(Float64, plan.edge_count)

    projection_output_adjoint = Vector{Float64}(undef, CHECK_DEGREE)
    projection_input_adjoint = Vector{Float64}(undef, CHECK_DEGREE)
    tolerance = Float64(transition_tolerance)
    isfinite(tolerance) && tolerance >= 0.0 || throw(ArgumentError(
        "transition tolerance must be finite and nonnegative"))
    near_reverse_calls = 0
    bit_clip_near_reverse_calls = 0

    for update in depth:-1:1
        rho = schedule.rho[update]
        gamma = schedule.gamma[update]
        replicas_previous = @view tape.replicas[:, update]
        multipliers_previous = @view tape.multipliers[:, update]
        bits = @view tape.bits[:, update + 1]
        replicas = @view tape.replicas[:, update + 1]

        bar_bits = copy(bar_bits_state)
        bar_replicas = copy(bar_replicas_state)
        bar_multipliers_previous = zeros(Float64, plan.edge_count)
        bar_replicas_previous = zeros(Float64, plan.edge_count)

        # lambda_t = lambda_{t-1} + gamma_t*rho_t*(S*b_t-z_t)
        @inbounds for edge in 1:plan.edge_count
            bit = plan.edge_bits[edge]
            incoming = bar_multipliers_state[edge]
            residual = bits[bit] - replicas[edge]
            bar_multipliers_previous[edge] += incoming
            bar_bits[bit] += gamma * rho * incoming
            bar_replicas[edge] -= gamma * rho * incoming
            gradient_gamma[update] += rho * residual * incoming
            gradient_rho[update] += gamma * residual * incoming
        end

        # z_t = Pi(S*b_t + lambda_{t-1}/rho_t)
        @inbounds for check in 1:plan.nchecks
            edge_start = plan.check_offsets[check]
            for local_index in 1:CHECK_DEGREE
                edge = edge_start + local_index - 1
                projection_output_adjoint[local_index] = bar_replicas[edge]
            end
            _recorded_projection_vjp!(
                projection_input_adjoint, projection_output_adjoint,
                tape.projection_codes[check, update + 1])
            near_reverse_calls += tape.projection_near[check, update + 1]
            for local_index in 1:CHECK_DEGREE
                edge = edge_start + local_index - 1
                bit = plan.edge_bits[edge]
                incoming = projection_input_adjoint[local_index]
                bar_bits[bit] += incoming
                bar_multipliers_previous[edge] += incoming / rho
                gradient_rho[update] -= incoming *
                    multipliers_previous[edge] / (rho * rho)
            end
        end

        # b_t = clip((rho*sum(z_{t-1})-sum(lambda_{t-1})-ell-alpha)
        #            /(rho*d-2alpha), 0, 1)
        gradient_rho[update] += signal_primal_pullback!(
            bar_replicas_previous, bar_multipliers_previous,
            gradient_signal, plan, signal, replicas_previous,
            multipliers_previous, rho, schedule.alpha,
            @view(tape.bit_clip_codes[:, update]), bar_bits)
        bit_clip_near_reverse_calls += count(@view tape.bit_clip_near[:, update])

        bar_bits_state = zeros(Float64, plan.nbits)
        bar_replicas_state = bar_replicas_previous
        bar_multipliers_state = bar_multipliers_previous
    end

    # z_0 = Pi(S*b_0); lambda_0 is fixed at zero.
    bits_initial = @view tape.bits[:, 1]
    @inbounds for check in 1:plan.nchecks
        edge_start = plan.check_offsets[check]
        for local_index in 1:CHECK_DEGREE
            edge = edge_start + local_index - 1
            projection_output_adjoint[local_index] = bar_replicas_state[edge]
        end
        _recorded_projection_vjp!(projection_input_adjoint,
                                  projection_output_adjoint,
                                  tape.projection_codes[check, 1])
        near_reverse_calls += tape.projection_near[check, 1]
        for local_index in 1:CHECK_DEGREE
            edge = edge_start + local_index - 1
            bar_bits_state[plan.edge_bits[edge]] +=
                projection_input_adjoint[local_index]
        end
    end

    # b_0 = sigmoid(-ell/tau)
    gradient_tau = signal_initialization_pullback!(
        gradient_signal, signal, schedule.tau, bits_initial, bar_bits_state)

    merge(signal_gradient_result(signal, gradient_signal),
          (rho=gradient_rho,
           gamma=gradient_gamma,
           tau=gradient_tau,
           reverse_near_transition_calls=near_reverse_calls,
           reverse_bit_clip_near_transition_calls=
               bit_clip_near_reverse_calls))
end

"""Normalized terminal soft-bit MSE and its exact fixed-execution pullback."""
function terminal_mse_and_gradient(plan::TannerPlan,
                                   signal::AbstractSignalModel,
                                   schedule::FixedSchedule,
                                   target::AbstractVector{<:Real};
                                   transition_tolerance::Real=DEFAULT_TRANSITION_TOLERANCE)
    length(target) == plan.nbits || throw(DimensionMismatch(
        "one target value is required per bit"))
    all(isfinite, target) || throw(ArgumentError("target must be finite"))
    result = forward(plan, signal, schedule; return_tape=true,
                     transition_tolerance=transition_tolerance)
    terminal_adjoint = Vector{Float64}(undef, plan.nbits)
    loss = 0.0
    @inbounds for bit in 1:plan.nbits
        difference = result.output.values[bit] - target[bit]
        loss += difference * difference
        terminal_adjoint[bit] = 2.0 * difference / plan.nbits
    end
    loss /= plan.nbits
    gradient = backward(plan, signal, schedule, result.tape,
                        terminal_adjoint;
                        transition_tolerance=transition_tolerance)
    (loss=loss, gradient=gradient, output=result.output, tape=result.tape)
end

# ---------------------------------------------------------------------------
# Post-soft-output acceptance utilities
# ---------------------------------------------------------------------------

"""Syndrome weight of a binary hard-decision estimate."""
function syndrome_weight(plan::TannerPlan, hard::AbstractVector{Bool})
    length(hard) == plan.nbits || throw(DimensionMismatch(
        "hard-decision length differs from the parity plan"))
    weight = 0
    @inbounds for check in 1:plan.nchecks
        parity = false
        for edge in plan.check_offsets[check]:(plan.check_offsets[check + 1] - 1)
            parity = xor(parity, hard[plan.edge_bits[edge]])
        end
        weight += parity
    end
    weight
end

"""Threshold and test the syndrome after, and outside, the soft forward pass."""
function hard_decision(plan::TannerPlan, soft::AbstractVector{<:Real})
    length(soft) == plan.nbits || throw(DimensionMismatch(
        "soft-output length differs from the parity plan"))
    all(isfinite, soft) || throw(ArgumentError("soft output must be finite"))
    hard = Bool[value > 0.5 for value in soft]
    tie_count = count(==(0.5), soft)
    weight = syndrome_weight(plan, hard)
    (estimate=hard, tie_count=tie_count,
     syndrome_weight=weight, valid=weight == 0)
end

"""Primal and dual consensus residual norms for diagnostics."""
function consensus_residuals(plan::TannerPlan,
                             soft::AbstractVector{<:Real},
                             replicas::AbstractVector{<:Real},
                             replicas_previous::AbstractVector{<:Real},
                             rho::Real)
    length(soft) == plan.nbits || throw(DimensionMismatch(
        "soft state differs from the parity plan"))
    length(replicas) == length(replicas_previous) == plan.edge_count ||
        throw(DimensionMismatch("replica state differs from the parity plan"))
    rho_value = Float64(rho)
    isfinite(rho_value) && rho_value > 0.0 || throw(ArgumentError(
        "rho must be finite and positive"))
    primal_squared = 0.0
    dual_by_bit = zeros(Float64, plan.nbits)
    @inbounds for edge in 1:plan.edge_count
        bit = plan.edge_bits[edge]
        residual = Float64(soft[bit]) - Float64(replicas[edge])
        primal_squared += residual * residual
        dual_by_bit[bit] += rho_value *
                            (Float64(replicas[edge]) -
                             Float64(replicas_previous[edge]))
    end
    (primal=sqrt(primal_squared), dual=norm(dual_by_bit))
end

end # module
