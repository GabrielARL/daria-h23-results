module SmoothProductGBPEAWGN

using LinearAlgebra
using SHA

const FROZEN_UPDATES = 100
const FROZEN_PARITY_WEIGHT = 2.0
const FROZEN_BINARY_WEIGHT = 0.2
const FROZEN_ETA_U = 1.0 / 32.0
const FROZEN_ETA_V = 1.0 / 32.0
const FROZEN_RHO = 4.0
const FROZEN_GAMMA = 1.0 / 4.0
const LLR_CLIP = 20.0

export Arm, TannerPlan, FrozenSchedule, DecodeResult,
       arm_from_label, arm_label, prepare_plan, frozen_schedule,
       p0_objective_gradient, p1_augmented_gradient,
       decode, decode_jvp, hard_decision, syndrome_weight,
       scientific_state, scientific_sha256,
       FROZEN_UPDATES, FROZEN_PARITY_WEIGHT, FROZEN_BINARY_WEIGHT,
       FROZEN_ETA_U, FROZEN_ETA_V, FROZEN_RHO, FROZEN_GAMMA, LLR_CLIP

"""The four supported cells are ordered `G,B,P,E`, with `G=1` and `E=0`."""
struct Arm
    binary_attraction::Bool
    persistent_state::Bool
end

function arm_from_label(label::AbstractString)
    label in ("1000", "1010", "1100", "1110") || throw(ArgumentError(
        "smooth-product arm must be one of 1000, 1010, 1100, or 1110"))
    Arm(label[2] == '1', label[3] == '1')
end

arm_label(arm::Arm) = string('1', Int(arm.binary_attraction),
                             Int(arm.persistent_state), '0')

"""A Tanner-graph traversal plan with both check-major and variable-major edges."""
struct TannerPlan
    nbits::Int
    nchecks::Int
    edge_count::Int
    check_offsets::Vector{Int}
    edge_bits::Vector{Int}
    variable_offsets::Vector{Int}
    variable_edges::Vector{Int}
    variable_degrees::Vector{Int}
    maximum_check_degree::Int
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
    maximum_degree = 0
    for (check_index, check) in enumerate(checks)
        isempty(check) && throw(ArgumentError("empty checks are unsupported"))
        length(unique(check)) == length(check) || throw(ArgumentError(
            "a check cannot contain one bit more than once"))
        require_regular_3_6 && length(check) != 6 && throw(ArgumentError(
            "the registered graph requires check degree six"))
        for bit in check
            1 <= bit <= n || throw(ArgumentError(
                "bit index $bit is outside 1:$n"))
            degrees[bit] += 1
            push!(edge_bits, bit)
        end
        maximum_degree = max(maximum_degree, length(check))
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
               variable_offsets, variable_edges, degrees, maximum_degree)
end

"""The schedule is deliberately closed: evaluation code cannot retune it."""
struct FrozenSchedule
    updates::Int
    parity_weight::Float64
    binary_weight::Float64
    eta_u::Float64
    eta_v::Float64
    rho::Float64
    gamma::Float64
    initialization_scale::Float64
    function FrozenSchedule()
        new(FROZEN_UPDATES, FROZEN_PARITY_WEIGHT, FROZEN_BINARY_WEIGHT,
            FROZEN_ETA_U, FROZEN_ETA_V, FROZEN_RHO, FROZEN_GAMMA, 0.5)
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

mutable struct P0Workspace
    x::Vector{Float64}
    scaled_gradient_u::Vector{Float64}
    prefix::Vector{Float64}
    suffix::Vector{Float64}
end

P0Workspace(plan::TannerPlan) = P0Workspace(
    zeros(plan.nbits), zeros(plan.nbits),
    zeros(plan.maximum_check_degree + 1),
    zeros(plan.maximum_check_degree + 1))

mutable struct P1Workspace
    x::Vector{Float64}
    z::Vector{Float64}
    residual::Vector{Float64}
    scaled_gradient_u::Vector{Float64}
    scaled_gradient_v::Vector{Float64}
    prefix::Vector{Float64}
    suffix::Vector{Float64}
end

P1Workspace(plan::TannerPlan) = P1Workspace(
    zeros(plan.nbits), zeros(plan.edge_count), zeros(plan.edge_count),
    zeros(plan.nbits), zeros(plan.edge_count),
    zeros(plan.maximum_check_degree + 1),
    zeros(plan.maximum_check_degree + 1))

@inline _binary_weight(arm::Arm, schedule::FrozenSchedule) =
    arm.binary_attraction ? schedule.binary_weight : 0.0

"""
Evaluate the normalized P=0 objective and its block-size-normalized direction.
The state-advancing direction is `n * gradient_u`; both are exposed publicly.
"""
function _p0_operator!(workspace::P0Workspace, plan::TannerPlan,
                       llr::Vector{Float64}, u::Vector{Float64}, arm::Arm,
                       schedule::FrozenSchedule)
    n = plan.nbits
    wb = _binary_weight(arm, schedule)
    wp = schedule.parity_weight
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

    parity_numerator = 0.0
    @inbounds for check in 1:plan.nchecks
        first_edge = plan.check_offsets[check]
        last_edge = plan.check_offsets[check + 1] - 1
        degree = last_edge - first_edge + 1
        workspace.prefix[1] = 1.0
        for local_index in 1:degree
            edge = first_edge + local_index - 1
            bit = plan.edge_bits[edge]
            workspace.prefix[local_index + 1] =
                workspace.prefix[local_index] * workspace.x[bit]
        end
        workspace.suffix[degree + 1] = 1.0
        for local_index in degree:-1:1
            edge = first_edge + local_index - 1
            bit = plan.edge_bits[edge]
            workspace.suffix[local_index] =
                workspace.x[bit] * workspace.suffix[local_index + 1]
        end
        parity_numerator += wp * (1.0 - workspace.prefix[degree + 1])
        for local_index in 1:degree
            edge = first_edge + local_index - 1
            bit = plan.edge_bits[edge]
            leave_one_out = workspace.prefix[local_index] *
                            workspace.suffix[local_index + 1]
            s = 1.0 - workspace.x[bit]^2
            workspace.scaled_gradient_u[bit] -= s * wp * leave_one_out
        end
    end

    terms = (channel=channel_numerator / n,
             parity=parity_numerator / n,
             binary=binary_numerator / n)
    objective = terms.channel + terms.parity + terms.binary
    isfinite(objective) || error("P=0 objective became nonfinite")
    all(isfinite, workspace.scaled_gradient_u) ||
        error("P=0 direction became nonfinite")
    (; objective, terms)
end

"""Copy-returning exact normalized objective and partial derivatives for P=0."""
function p0_objective_gradient(plan::TannerPlan, llr_input, u_input,
                               arm::Arm)
    arm.persistent_state && throw(ArgumentError("P=0 evaluation needs P=0 arm"))
    llr = _validated_llr(plan, llr_input)
    u = _validated_state(u_input, plan.nbits, "u")
    schedule = frozen_schedule()
    workspace = P0Workspace(plan)
    evaluated = _p0_operator!(workspace, plan, llr, u, arm, schedule)
    scaled = copy(workspace.scaled_gradient_u)
    (; evaluated.objective, evaluated.terms, x=copy(workspace.x),
       gradient_u=scaled ./ plan.nbits, scaled_gradient_u=scaled)
end

"""
Evaluate the consistently normalized scaled augmented Lagrangian

    A = F_B + (rho/n) sum_e [y_e r_e + r_e^2/2],

where `y` is the scaled multiplier and `r_e=x_i-z_e`.
"""
function _p1_operator!(workspace::P1Workspace, plan::TannerPlan,
                       llr::Vector{Float64}, u::Vector{Float64},
                       v::Vector{Float64}, y::Vector{Float64}, arm::Arm,
                       schedule::FrozenSchedule)
    n = plan.nbits
    wb = _binary_weight(arm, schedule)
    wp = schedule.parity_weight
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
    @inbounds for edge in 1:plan.edge_count
        bit = plan.edge_bits[edge]
        z = tanh(v[edge])
        workspace.z[edge] = z
        residual = workspace.x[bit] - z
        workspace.residual[edge] = residual
        q = rho * (y[edge] + residual)
        s = 1.0 - workspace.x[bit]^2
        t = 1.0 - z * z
        workspace.scaled_gradient_u[bit] += s * q
        workspace.scaled_gradient_v[edge] = -t * q
        consensus_linear_numerator += rho * y[edge] * residual
        consensus_quadratic_numerator += 0.5 * rho * residual * residual
    end

    parity_numerator = 0.0
    @inbounds for check in 1:plan.nchecks
        first_edge = plan.check_offsets[check]
        last_edge = plan.check_offsets[check + 1] - 1
        degree = last_edge - first_edge + 1
        workspace.prefix[1] = 1.0
        for local_index in 1:degree
            edge = first_edge + local_index - 1
            workspace.prefix[local_index + 1] =
                workspace.prefix[local_index] * workspace.z[edge]
        end
        workspace.suffix[degree + 1] = 1.0
        for local_index in degree:-1:1
            edge = first_edge + local_index - 1
            workspace.suffix[local_index] =
                workspace.z[edge] * workspace.suffix[local_index + 1]
        end
        parity_numerator += wp * (1.0 - workspace.prefix[degree + 1])
        for local_index in 1:degree
            edge = first_edge + local_index - 1
            leave_one_out = workspace.prefix[local_index] *
                            workspace.suffix[local_index + 1]
            t = 1.0 - workspace.z[edge]^2
            workspace.scaled_gradient_v[edge] -= t * wp * leave_one_out
        end
    end

    primal_terms = (channel=channel_numerator / n,
                    parity=parity_numerator / n,
                    binary=binary_numerator / n)
    consensus_terms = (linear=consensus_linear_numerator / n,
                       quadratic=consensus_quadratic_numerator / n)
    primal_objective = primal_terms.channel + primal_terms.parity +
                       primal_terms.binary
    augmented_objective = primal_objective + consensus_terms.linear +
                          consensus_terms.quadratic
    all(isfinite, (primal_objective, augmented_objective)) ||
        error("P=1 objective became nonfinite")
    all(isfinite, workspace.scaled_gradient_u) ||
        error("P=1 shared direction became nonfinite")
    all(isfinite, workspace.scaled_gradient_v) ||
        error("P=1 replica direction became nonfinite")
    (; primal_objective, augmented_objective, primal_terms, consensus_terms)
end

"""Copy-returning exact normalized augmented-Lagrangian derivatives for P=1."""
function p1_augmented_gradient(plan::TannerPlan, llr_input, u_input,
                               v_input, y_input, arm::Arm)
    arm.persistent_state || throw(ArgumentError("P=1 evaluation needs P=1 arm"))
    llr = _validated_llr(plan, llr_input)
    u = _validated_state(u_input, plan.nbits, "u")
    v = _validated_state(v_input, plan.edge_count, "v")
    y = _validated_state(y_input, plan.edge_count, "y")
    schedule = frozen_schedule()
    workspace = P1Workspace(plan)
    evaluated = _p1_operator!(workspace, plan, llr, u, v, y, arm, schedule)
    scaled_u = copy(workspace.scaled_gradient_u)
    scaled_v = copy(workspace.scaled_gradient_v)
    residual = copy(workspace.residual)
    (; evaluated.primal_objective, evaluated.augmented_objective,
       evaluated.primal_terms, evaluated.consensus_terms,
       x=copy(workspace.x), z=copy(workspace.z), residual,
       gradient_u=scaled_u ./ plan.nbits,
       gradient_v=scaled_v ./ plan.nbits,
       gradient_y=(schedule.rho / plan.nbits) .* residual,
       scaled_gradient_u=scaled_u, scaled_gradient_v=scaled_v,
       scaled_dual_residual=residual)
end

hard_decision(x::AbstractVector{<:Real}) =
    BitVector(Float64(value) < 0.0 for value in x)

function syndrome_weight(plan::TannerPlan, bits::AbstractVector{Bool})
    length(bits) == plan.nbits || throw(DimensionMismatch(
        "hard-decision estimate length differs from the graph"))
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
    v::Vector{Float64}
    scaled_multipliers::Vector{Float64}
    diagnostics::D
    work::W
end

function _work_counts(plan::TannerPlan, arm::Arm, schedule::FrozenSchedule)
    operator_evaluations = schedule.updates * (arm.persistent_state ? 2 : 1)
    product_prefix_edge_visits = operator_evaluations * plan.edge_count
    product_suffix_edge_visits = operator_evaluations * plan.edge_count
    leave_one_out_edge_visits = operator_evaluations * plan.edge_count
    residual_edge_visits = arm.persistent_state ?
        operator_evaluations * plan.edge_count : 0
    incidence_edge_visits = arm.persistent_state ?
        operator_evaluations * plan.edge_count : 0
    scalar_state_updates = arm.persistent_state ?
        2 * schedule.updates * (plan.nbits + 2plan.edge_count) :
        schedule.updates * plan.nbits
    total_operator_edge_visits = product_prefix_edge_visits +
        product_suffix_edge_visits + leave_one_out_edge_visits +
        residual_edge_visits + incidence_edge_visits
    (; operator_evaluations, diagnostic_evaluations=1,
       product_prefix_edge_visits, product_suffix_edge_visits,
       leave_one_out_edge_visits, residual_edge_visits,
       incidence_edge_visits, total_operator_edge_visits,
       scalar_state_updates)
end

function _maximum_abs(values::Vector{Float64})
    isempty(values) ? 0.0 : maximum(abs, values)
end

"""
Execute exactly 100 updates. P=0 uses ordinary block-size-normalized GD.
P=1 uses a two-evaluation extragradient descent/ascent update.
"""
function decode(plan::TannerPlan, llr_input, arm::Arm)
    llr = _validated_llr(plan, llr_input)
    schedule = frozen_schedule()
    u = schedule.initialization_scale .* llr

    if !arm.persistent_state
        workspace = P0Workspace(plan)
        for _ in 1:schedule.updates
            _p0_operator!(workspace, plan, llr, u, arm, schedule)
            @inbounds for bit in 1:plan.nbits
                u[bit] -= schedule.eta_u * workspace.scaled_gradient_u[bit]
            end
        end
        terminal = _p0_operator!(workspace, plan, llr, u, arm, schedule)
        soft = copy(workspace.x)
        bits = hard_decision(soft)
        diagnostics = (updates=schedule.updates,
                       objective=terminal.objective,
                       terms=terminal.terms,
                       syndrome_weight=syndrome_weight(plan, bits),
                       hard_weight=count(bits),
                       residual_inf=nothing,
                       residual_l2=nothing,
                       max_abs_u=_maximum_abs(u),
                       max_abs_v=nothing,
                       max_abs_scaled_multiplier=nothing,
                       finite=all(isfinite, u) && all(isfinite, soft))
        return DecodeResult(arm, soft, u, Float64[], Float64[], diagnostics,
                            _work_counts(plan, arm, schedule))
    end

    edges = plan.edge_count
    v = Vector{Float64}(undef, edges)
    @inbounds for edge in 1:edges
        v[edge] = u[plan.edge_bits[edge]]
    end
    y = zeros(Float64, edges)
    u_hat = similar(u)
    v_hat = similar(v)
    y_hat = similar(y)
    workspace = P1Workspace(plan)

    for _ in 1:schedule.updates
        _p1_operator!(workspace, plan, llr, u, v, y, arm, schedule)
        @inbounds for bit in 1:plan.nbits
            u_hat[bit] = u[bit] -
                         schedule.eta_u * workspace.scaled_gradient_u[bit]
        end
        @inbounds for edge in 1:edges
            v_hat[edge] = v[edge] -
                          schedule.eta_v * workspace.scaled_gradient_v[edge]
            y_hat[edge] = y[edge] + schedule.gamma * workspace.residual[edge]
        end

        _p1_operator!(workspace, plan, llr, u_hat, v_hat, y_hat, arm, schedule)
        @inbounds for bit in 1:plan.nbits
            u[bit] -= schedule.eta_u * workspace.scaled_gradient_u[bit]
        end
        @inbounds for edge in 1:edges
            v[edge] -= schedule.eta_v * workspace.scaled_gradient_v[edge]
            y[edge] += schedule.gamma * workspace.residual[edge]
        end
    end

    terminal = _p1_operator!(workspace, plan, llr, u, v, y, arm, schedule)
    soft = copy(workspace.x)
    residual = workspace.residual
    bits = hard_decision(soft)
    diagnostics = (updates=schedule.updates,
                   objective=terminal.primal_objective,
                   augmented_objective=terminal.augmented_objective,
                   terms=terminal.primal_terms,
                   consensus_terms=terminal.consensus_terms,
                   syndrome_weight=syndrome_weight(plan, bits),
                   hard_weight=count(bits),
                   residual_inf=maximum(abs, residual),
                   residual_l2=norm(residual),
                   max_abs_u=_maximum_abs(u),
                   max_abs_v=_maximum_abs(v),
                   max_abs_scaled_multiplier=_maximum_abs(y),
                   finite=all(isfinite, u) && all(isfinite, v) &&
                          all(isfinite, y) && all(isfinite, soft))
    DecodeResult(arm, soft, u, v, y, diagnostics,
                 _work_counts(plan, arm, schedule))
end

# ---------------------------------------------------------------------------
# Analytical forward derivative of the complete fixed-depth execution.

mutable struct P0JVPWorkspace
    primal::P0Workspace
    dx::Vector{Float64}
    dscaled_gradient_u::Vector{Float64}
    bracket_u::Vector{Float64}
    dbracket_u::Vector{Float64}
    prefix_direction::Vector{Float64}
    suffix_direction::Vector{Float64}
end

P0JVPWorkspace(plan::TannerPlan) = P0JVPWorkspace(
    P0Workspace(plan), zeros(plan.nbits), zeros(plan.nbits),
    zeros(plan.nbits), zeros(plan.nbits),
    zeros(plan.maximum_check_degree + 1),
    zeros(plan.maximum_check_degree + 1))

function _p0_operator_jvp!(workspace::P0JVPWorkspace, plan::TannerPlan,
                           llr::Vector{Float64}, dllr::Vector{Float64},
                           u::Vector{Float64}, du::Vector{Float64}, arm::Arm,
                           schedule::FrozenSchedule)
    primal = workspace.primal
    _p0_operator!(primal, plan, llr, u, arm, schedule)
    wb = _binary_weight(arm, schedule)
    wp = schedule.parity_weight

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
        last_edge = plan.check_offsets[check + 1] - 1
        degree = last_edge - first_edge + 1
        primal.prefix[1] = 1.0
        workspace.prefix_direction[1] = 0.0
        for local_index in 1:degree
            edge = first_edge + local_index - 1
            bit = plan.edge_bits[edge]
            x = primal.x[bit]
            dx = workspace.dx[bit]
            primal.prefix[local_index + 1] = primal.prefix[local_index] * x
            workspace.prefix_direction[local_index + 1] =
                workspace.prefix_direction[local_index] * x +
                primal.prefix[local_index] * dx
        end
        primal.suffix[degree + 1] = 1.0
        workspace.suffix_direction[degree + 1] = 0.0
        for local_index in degree:-1:1
            edge = first_edge + local_index - 1
            bit = plan.edge_bits[edge]
            x = primal.x[bit]
            dx = workspace.dx[bit]
            primal.suffix[local_index] = x * primal.suffix[local_index + 1]
            workspace.suffix_direction[local_index] =
                dx * primal.suffix[local_index + 1] +
                x * workspace.suffix_direction[local_index + 1]
        end
        for local_index in 1:degree
            edge = first_edge + local_index - 1
            bit = plan.edge_bits[edge]
            leave_one_out = primal.prefix[local_index] *
                            primal.suffix[local_index + 1]
            dleave_one_out = workspace.prefix_direction[local_index] *
                             primal.suffix[local_index + 1] +
                             primal.prefix[local_index] *
                             workspace.suffix_direction[local_index + 1]
            workspace.bracket_u[bit] -= wp * leave_one_out
            workspace.dbracket_u[bit] -= wp * dleave_one_out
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

mutable struct P1JVPWorkspace
    primal::P1Workspace
    dx::Vector{Float64}
    dz::Vector{Float64}
    dresidual::Vector{Float64}
    dscaled_gradient_u::Vector{Float64}
    dscaled_gradient_v::Vector{Float64}
    bracket_u::Vector{Float64}
    dbracket_u::Vector{Float64}
    bracket_v::Vector{Float64}
    dbracket_v::Vector{Float64}
    prefix_direction::Vector{Float64}
    suffix_direction::Vector{Float64}
end

P1JVPWorkspace(plan::TannerPlan) = P1JVPWorkspace(
    P1Workspace(plan), zeros(plan.nbits), zeros(plan.edge_count),
    zeros(plan.edge_count), zeros(plan.nbits), zeros(plan.edge_count),
    zeros(plan.nbits), zeros(plan.nbits), zeros(plan.edge_count),
    zeros(plan.edge_count), zeros(plan.maximum_check_degree + 1),
    zeros(plan.maximum_check_degree + 1))

function _p1_operator_jvp!(workspace::P1JVPWorkspace, plan::TannerPlan,
                           llr::Vector{Float64}, dllr::Vector{Float64},
                           u::Vector{Float64}, du::Vector{Float64},
                           v::Vector{Float64}, dv::Vector{Float64},
                           y::Vector{Float64}, dy::Vector{Float64}, arm::Arm,
                           schedule::FrozenSchedule)
    primal = workspace.primal
    _p1_operator!(primal, plan, llr, u, v, y, arm, schedule)
    wb = _binary_weight(arm, schedule)
    wp = schedule.parity_weight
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
    @inbounds for edge in 1:plan.edge_count
        bit = plan.edge_bits[edge]
        z = primal.z[edge]
        t = 1.0 - z * z
        dz = t * dv[edge]
        dr = workspace.dx[bit] - dz
        workspace.dz[edge] = dz
        workspace.dresidual[edge] = dr
        q = rho * (y[edge] + primal.residual[edge])
        dq = rho * (dy[edge] + dr)
        workspace.bracket_u[bit] += q
        workspace.dbracket_u[bit] += dq
        workspace.bracket_v[edge] = -q
        workspace.dbracket_v[edge] = -dq
    end

    @inbounds for check in 1:plan.nchecks
        first_edge = plan.check_offsets[check]
        last_edge = plan.check_offsets[check + 1] - 1
        degree = last_edge - first_edge + 1
        primal.prefix[1] = 1.0
        workspace.prefix_direction[1] = 0.0
        for local_index in 1:degree
            edge = first_edge + local_index - 1
            z = primal.z[edge]
            dz = workspace.dz[edge]
            primal.prefix[local_index + 1] = primal.prefix[local_index] * z
            workspace.prefix_direction[local_index + 1] =
                workspace.prefix_direction[local_index] * z +
                primal.prefix[local_index] * dz
        end
        primal.suffix[degree + 1] = 1.0
        workspace.suffix_direction[degree + 1] = 0.0
        for local_index in degree:-1:1
            edge = first_edge + local_index - 1
            z = primal.z[edge]
            dz = workspace.dz[edge]
            primal.suffix[local_index] = z * primal.suffix[local_index + 1]
            workspace.suffix_direction[local_index] =
                dz * primal.suffix[local_index + 1] +
                z * workspace.suffix_direction[local_index + 1]
        end
        for local_index in 1:degree
            edge = first_edge + local_index - 1
            leave_one_out = primal.prefix[local_index] *
                            primal.suffix[local_index + 1]
            dleave_one_out = workspace.prefix_direction[local_index] *
                             primal.suffix[local_index + 1] +
                             primal.prefix[local_index] *
                             workspace.suffix_direction[local_index + 1]
            workspace.bracket_v[edge] -= wp * leave_one_out
            workspace.dbracket_v[edge] -= wp * dleave_one_out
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
    @inbounds for edge in 1:plan.edge_count
        z = primal.z[edge]
        t = 1.0 - z * z
        dt = -2.0 * z * workspace.dz[edge]
        workspace.dscaled_gradient_v[edge] =
            dt * workspace.bracket_v[edge] +
            t * workspace.dbracket_v[edge]
    end
    nothing
end

"""Analytical JVP of the complete fixed map `L -> x^(100)`."""
function decode_jvp(plan::TannerPlan, llr_input, dllr_input, arm::Arm)
    llr = _validated_llr(plan, llr_input)
    dllr = _validated_state(dllr_input, plan.nbits, "LLR direction")
    schedule = frozen_schedule()
    u = schedule.initialization_scale .* llr
    du = schedule.initialization_scale .* dllr

    if !arm.persistent_state
        workspace = P0JVPWorkspace(plan)
        for _ in 1:schedule.updates
            _p0_operator_jvp!(workspace, plan, llr, dllr, u, du, arm, schedule)
            @inbounds for bit in 1:plan.nbits
                u[bit] -= schedule.eta_u *
                          workspace.primal.scaled_gradient_u[bit]
                du[bit] -= schedule.eta_u *
                           workspace.dscaled_gradient_u[bit]
            end
        end
        soft = tanh.(u)
        tangent = (1.0 .- soft.^2) .* du
        return (; soft_output=soft, tangent)
    end

    edges = plan.edge_count
    v = Vector{Float64}(undef, edges)
    dv = Vector{Float64}(undef, edges)
    @inbounds for edge in 1:edges
        bit = plan.edge_bits[edge]
        v[edge] = u[bit]
        dv[edge] = du[bit]
    end
    y = zeros(Float64, edges)
    dy = zeros(Float64, edges)
    u_hat, du_hat = similar(u), similar(du)
    v_hat, dv_hat = similar(v), similar(dv)
    y_hat, dy_hat = similar(y), similar(dy)
    workspace = P1JVPWorkspace(plan)

    for _ in 1:schedule.updates
        _p1_operator_jvp!(workspace, plan, llr, dllr, u, du, v, dv, y, dy,
                          arm, schedule)
        @inbounds for bit in 1:plan.nbits
            u_hat[bit] = u[bit] - schedule.eta_u *
                         workspace.primal.scaled_gradient_u[bit]
            du_hat[bit] = du[bit] - schedule.eta_u *
                          workspace.dscaled_gradient_u[bit]
        end
        @inbounds for edge in 1:edges
            v_hat[edge] = v[edge] - schedule.eta_v *
                          workspace.primal.scaled_gradient_v[edge]
            dv_hat[edge] = dv[edge] - schedule.eta_v *
                           workspace.dscaled_gradient_v[edge]
            y_hat[edge] = y[edge] + schedule.gamma *
                          workspace.primal.residual[edge]
            dy_hat[edge] = dy[edge] + schedule.gamma *
                           workspace.dresidual[edge]
        end

        _p1_operator_jvp!(workspace, plan, llr, dllr,
                          u_hat, du_hat, v_hat, dv_hat, y_hat, dy_hat,
                          arm, schedule)
        @inbounds for bit in 1:plan.nbits
            u[bit] -= schedule.eta_u *
                      workspace.primal.scaled_gradient_u[bit]
            du[bit] -= schedule.eta_u * workspace.dscaled_gradient_u[bit]
        end
        @inbounds for edge in 1:edges
            v[edge] -= schedule.eta_v *
                       workspace.primal.scaled_gradient_v[edge]
            dv[edge] -= schedule.eta_v * workspace.dscaled_gradient_v[edge]
            y[edge] += schedule.gamma * workspace.primal.residual[edge]
            dy[edge] += schedule.gamma * workspace.dresidual[edge]
        end
    end
    soft = tanh.(u)
    tangent = (1.0 .- soft.^2) .* du
    (; soft_output=soft, tangent)
end

# ---------------------------------------------------------------------------
# Canonical scientific state and hash. Timing and allocation are absent.

function scientific_state(result::DecodeResult)
    schedule = frozen_schedule()
    (; schema_version="rq3-gbpe-smooth-product-scientific-state/v1",
       arm=arm_label(result.arm),
       schedule=(updates=schedule.updates,
                 parity_weight=schedule.parity_weight,
                 binary_weight=schedule.binary_weight,
                 eta_u=schedule.eta_u, eta_v=schedule.eta_v,
                 rho=schedule.rho, gamma=schedule.gamma,
                 initialization_scale=schedule.initialization_scale),
       soft_output=copy(result.soft_output), u=copy(result.u),
       v=copy(result.v),
       scaled_multipliers=copy(result.scaled_multipliers),
       objective=Float64(result.diagnostics.objective),
       syndrome_weight=Int(result.diagnostics.syndrome_weight),
       residual_inf=result.diagnostics.residual_inf)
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
    _write_float(io, state.schedule.parity_weight)
    _write_float(io, state.schedule.binary_weight)
    _write_float(io, state.schedule.eta_u)
    _write_float(io, state.schedule.eta_v)
    _write_float(io, state.schedule.rho)
    _write_float(io, state.schedule.gamma)
    _write_float(io, state.schedule.initialization_scale)
    _write_vector(io, state.soft_output)
    _write_vector(io, state.u)
    _write_vector(io, state.v)
    _write_vector(io, state.scaled_multipliers)
    _write_float(io, state.objective)
    _write_u64_be(io, UInt64(state.syndrome_weight))
    if state.residual_inf === nothing
        write(io, UInt8(0))
    else
        write(io, UInt8(1))
        _write_float(io, Float64(state.residual_inf))
    end
    bytes2hex(sha256(take!(io)))
end

end # module
