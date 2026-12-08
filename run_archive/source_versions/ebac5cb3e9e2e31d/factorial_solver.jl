module CheckLocalFactorialAWGN

using LinearAlgebra

const BP_GD_ROOT = realpath(joinpath(@__DIR__, "..", ".."))
include(joinpath(BP_GD_ROOT, "implementation", "check_local_parity_awgn",
                 "src", "CheckLocalParityAWGN.jl"))
using .CheckLocalParityAWGN

const CLP = CheckLocalParityAWGN
const FINITE_PARITY_WEIGHT = 48.0

export Arm, arm_from_label, arm_label, scaled_schedule, decode,
       terminal_diagnostics, CLP, FINITE_PARITY_WEIGHT

"""The three switches are ordered as binary attraction, persistence, exactness."""
struct Arm
    binary_attraction::Bool
    persistent_state::Bool
    exact_local_support::Bool
end

function arm_from_label(label::AbstractString)
    length(label) == 3 || throw(ArgumentError("arm label must have three bits"))
    all(character -> character == '0' || character == '1', label) ||
        throw(ArgumentError("arm label must contain only zero and one"))
    Arm(label[1] == '1', label[2] == '1', label[3] == '1')
end

arm_label(arm::Arm) = string(Int(arm.binary_attraction),
                             Int(arm.persistent_state),
                             Int(arm.exact_local_support))

function scaled_schedule(rho::AbstractVector{<:Real},
                         gamma::AbstractVector{<:Real}, tau::Real,
                         arm::Arm; rho_scale::Real=1.0,
                         gamma_scale::Real=1.0, tau_scale::Real=1.0)
    scaled_rho = Float64(rho_scale) .* Float64.(rho)
    scaled_gamma = Float64(gamma_scale) .* Float64.(gamma)
    scaled_tau = Float64(tau_scale) * Float64(tau)
    alpha = arm.binary_attraction ? 0.8 : 0.0
    CLP.FixedSchedule(scaled_rho, scaled_gamma; tau=scaled_tau, alpha=alpha)
end

@inline function _sigmoid(value::Float64)
    if value >= 0.0
        inverse = exp(-value)
        return 1.0 / (1.0 + inverse)
    end
    exponential = exp(value)
    exponential / (1.0 + exponential)
end

function _initialize_bits!(bits::Vector{Float64}, llr::Vector{Float64},
                           tau::Float64)
    @inbounds for bit in eachindex(bits)
        bits[bit] = _sigmoid(-llr[bit] / tau)
    end
    nothing
end

function _bit_update!(output::Vector{Float64}, plan::CLP.TannerPlan,
                      llr::Vector{Float64}, replicas::Vector{Float64},
                      multipliers::Vector{Float64}, rho::Float64,
                      alpha::Float64)
    @inbounds for bit in 1:plan.nbits
        replica_sum = 0.0
        multiplier_sum = 0.0
        for slot in plan.variable_offsets[bit]:(plan.variable_offsets[bit + 1] - 1)
            edge = plan.variable_edges[slot]
            replica_sum += replicas[edge]
            multiplier_sum += multipliers[edge]
        end
        denominator = rho * plan.variable_degrees[bit] - 2.0 * alpha
        numerator = rho * replica_sum - multiplier_sum - llr[bit] - alpha
        output[bit] = clamp(numerator / denominator, 0.0, 1.0)
    end
    nothing
end

"""Apply either exact projection or the finite squared-distance proximal map."""
function _local_map!(replicas::Vector{Float64}, plan::CLP.TannerPlan,
                     source::Vector{Float64}, multipliers::Vector{Float64},
                     rho::Float64, exact::Bool, parity_weight::Float64,
                     projection_input::Vector{Float64},
                     projection_output::Vector{Float64},
                     projection_workspace::CLP.ProjectionWorkspace;
                     include_multiplier::Bool)
    mixture_denominator = rho + 2.0 * parity_weight
    @inbounds for check in 1:plan.nchecks
        edge_start = plan.check_offsets[check]
        for local_index in 1:CLP.CHECK_DEGREE
            edge = edge_start + local_index - 1
            value = source[plan.edge_bits[edge]]
            include_multiplier && (value += multipliers[edge] / rho)
            projection_input[local_index] = value
        end
        CLP.project_even!(projection_output, projection_input,
                          projection_workspace)
        for local_index in 1:CLP.CHECK_DEGREE
            edge = edge_start + local_index - 1
            replicas[edge] = exact ? projection_output[local_index] :
                (rho * projection_input[local_index] +
                 2.0 * parity_weight * projection_output[local_index]) /
                mixture_denominator
        end
    end
    nothing
end

function _decode_custom(plan::CLP.TannerPlan, llr::Vector{Float64},
                        schedule::CLP.FixedSchedule, arm::Arm,
                        parity_weight::Float64)
    n = plan.nbits
    edges = plan.edge_count
    bits = Vector{Float64}(undef, n)
    next_bits = similar(bits)
    replicas = Vector{Float64}(undef, edges)
    next_replicas = similar(replicas)
    multipliers = zeros(Float64, edges)
    next_multipliers = similar(multipliers)
    projection_input = Vector{Float64}(undef, CLP.CHECK_DEGREE)
    projection_output = similar(projection_input)
    projection_workspace = CLP.ProjectionWorkspace()

    _initialize_bits!(bits, llr, schedule.tau)

    if arm.persistent_state
        _local_map!(replicas, plan, bits, multipliers, schedule.rho[1],
                    arm.exact_local_support, parity_weight,
                    projection_input, projection_output, projection_workspace;
                    include_multiplier=false)
        @inbounds for update in eachindex(schedule.rho)
            rho = schedule.rho[update]
            gamma = schedule.gamma[update]
            _bit_update!(next_bits, plan, llr, replicas, multipliers,
                         rho, schedule.alpha)
            _local_map!(next_replicas, plan, next_bits, multipliers, rho,
                        arm.exact_local_support, parity_weight,
                        projection_input, projection_output,
                        projection_workspace; include_multiplier=true)
            for edge in 1:edges
                residual = next_bits[plan.edge_bits[edge]] -
                           next_replicas[edge]
                next_multipliers[edge] = multipliers[edge] +
                    gamma * rho * residual
            end
            bits, next_bits = next_bits, bits
            replicas, next_replicas = next_replicas, replicas
            multipliers, next_multipliers = next_multipliers, multipliers
        end
    else
        # The state-free arm reconstructs the local state from b^t using the
        # current rho_t, sets every multiplier to zero, and discards the local
        # state after the shared-bit update.  The ordinary local and multiplier
        # equations are still evaluated; only the final ephemeral result is
        # returned for diagnostics.  No state from t-1 is carried in.
        @inbounds for update in eachindex(schedule.rho)
            rho = schedule.rho[update]
            gamma = schedule.gamma[update]
            fill!(multipliers, 0.0)
            _local_map!(replicas, plan, bits, multipliers, rho,
                        arm.exact_local_support, parity_weight,
                        projection_input, projection_output,
                        projection_workspace; include_multiplier=false)
            _bit_update!(next_bits, plan, llr, replicas, multipliers,
                         rho, schedule.alpha)
            _local_map!(next_replicas, plan, next_bits, multipliers, rho,
                        arm.exact_local_support, parity_weight,
                        projection_input, projection_output,
                        projection_workspace; include_multiplier=true)
            for edge in 1:edges
                residual = next_bits[plan.edge_bits[edge]] -
                           next_replicas[edge]
                next_multipliers[edge] = gamma * rho * residual
            end
            bits, next_bits = next_bits, bits
            if update == lastindex(schedule.rho)
                replicas, next_replicas = next_replicas, replicas
                multipliers, next_multipliers = next_multipliers, multipliers
            end
        end
    end

    (values=bits, replicas=replicas, multipliers=multipliers)
end

"""
Run one arm.  The retained 111/011 operation uses the validated source module
directly, so the scientific baseline has no wrapper-level numerical drift.
"""
function decode(plan::CLP.TannerPlan, llr_input::AbstractVector{<:Real},
                schedule::CLP.FixedSchedule, arm::Arm;
                parity_weight::Real=FINITE_PARITY_WEIGHT)
    llr = Float64.(llr_input)
    length(llr) == plan.nbits || throw(DimensionMismatch(
        "one LLR is required per coded bit"))
    all(isfinite, llr) || throw(ArgumentError("LLRs must be finite"))
    weight = Float64(parity_weight)
    isfinite(weight) && weight > 0.0 || throw(ArgumentError(
        "finite parity weight must be positive"))

    if arm.persistent_state && arm.exact_local_support
        result = CLP.forward(plan, CLP.AWGNLLRSignal(llr), schedule)
        return (values=result.output.values,
                replicas=result.output.replicas,
                multipliers=result.output.multipliers)
    end
    _decode_custom(plan, llr, schedule, arm, weight)
end

function _parity_distance(plan::CLP.TannerPlan, values::Vector{Float64};
                          values_are_edges::Bool)
    input = Vector{Float64}(undef, CLP.CHECK_DEGREE)
    projection = similar(input)
    workspace = CLP.ProjectionWorkspace()
    squared = 0.0
    @inbounds for check in 1:plan.nchecks
        edge_start = plan.check_offsets[check]
        for local_index in 1:CLP.CHECK_DEGREE
            edge = edge_start + local_index - 1
            input[local_index] = values_are_edges ? values[edge] :
                values[plan.edge_bits[edge]]
        end
        CLP.project_even!(projection, input, workspace)
        for local_index in 1:CLP.CHECK_DEGREE
            difference = input[local_index] - projection[local_index]
            squared += difference * difference
        end
    end
    sqrt(squared / plan.edge_count)
end

function terminal_diagnostics(plan::CLP.TannerPlan, llr::AbstractVector{<:Real},
                              output, schedule::CLP.FixedSchedule,
                              arm::Arm)
    bits = output.values
    replicas = output.replicas
    multipliers = output.multipliers
    hard = Bool[value > 0.5 for value in bits]
    ties = count(==(0.5), bits)
    syndrome = CLP.syndrome_weight(plan, hard)
    primal_squared = 0.0
    @inbounds for edge in 1:plan.edge_count
        difference = bits[plan.edge_bits[edge]] - replicas[edge]
        primal_squared += difference * difference
    end
    fractionality = sum(value -> 4.0 * value * (1.0 - value), bits) /
                    plan.nbits
    (;
        hard,
        tie_count=ties,
        syndrome_weight=syndrome,
        parity_valid=iszero(syndrome),
        fractionality,
        primal_rms=sqrt(primal_squared / plan.edge_count),
        soft_parity_distance=_parity_distance(plan, bits;
                                              values_are_edges=false),
        replica_parity_distance=_parity_distance(plan, replicas;
                                                 values_are_edges=true),
        multiplier_rms=norm(multipliers) / sqrt(plan.edge_count),
        channel_component=dot(Float64.(llr), bits) / plan.nbits,
        binary_component=-schedule.alpha *
            sum(value -> (value - 0.5)^2, bits) / plan.nbits,
        arm=arm_label(arm),
    )
end

end # module
