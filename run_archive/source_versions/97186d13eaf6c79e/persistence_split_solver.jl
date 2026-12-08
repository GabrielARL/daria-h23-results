module CheckLocalPersistenceSplitAWGN

using LinearAlgebra

const BP_GD_ROOT = realpath(joinpath(@__DIR__, "..", ".."))
include(joinpath(BP_GD_ROOT, "experiments",
                 "rq3_check_local_factorial_awgn_001",
                 "factorial_solver.jl"))
using .CheckLocalFactorialAWGN

const FAC = CheckLocalFactorialAWGN
const CLP = FAC.CLP

export SplitArm, arm_from_label, arm_label, distinct_population_labels,
       decode, decode_explicit, terminal_diagnostics, FAC, CLP

"""Independent carry switches for the check-local replica and multiplier."""
struct SplitArm
    carry_replica::Bool
    carry_multiplier::Bool
end

function arm_from_label(label::AbstractString)
    label in ("Z0L0", "Z1L0", "Z0L1", "Z1L1") ||
        throw(ArgumentError("split label must be Z0L0, Z1L0, Z0L1, or Z1L1"))
    SplitArm(label[2] == '1', label[4] == '1')
end

arm_label(arm::SplitArm) =
    "Z$(Int(arm.carry_replica))L$(Int(arm.carry_multiplier))"

distinct_population_labels() = ("Z0L0", "Z0L1", "Z1L1")

"""
Run the four-switch notation literally. `Z1L0` is retained here only as an
independent algebra/identity oracle; it is exactly equal to `Z0L0` and is not
run as a separate population arm.
"""
function decode_explicit(plan::CLP.TannerPlan,
                         llr_input::AbstractVector{<:Real},
                         schedule::CLP.FixedSchedule, arm::SplitArm;
                         capture_trace::Bool=false)
    llr = Float64.(llr_input)
    length(llr) == plan.nbits || throw(DimensionMismatch(
        "one LLR is required per coded bit"))
    all(isfinite, llr) || throw(ArgumentError("LLRs must be finite"))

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
    trace = capture_trace ? NamedTuple[] : nothing

    FAC._initialize_bits!(bits, llr, schedule.tau)
    FAC._local_map!(replicas, plan, bits, multipliers, schedule.rho[1],
                    true, FAC.FINITE_PARITY_WEIGHT,
                    projection_input, projection_output, projection_workspace;
                    include_multiplier=false)

    @inbounds for update in eachindex(schedule.rho)
        rho = schedule.rho[update]
        gamma = schedule.gamma[update]

        if !arm.carry_multiplier
            fill!(multipliers, 0.0)
        end
        if !arm.carry_replica
            FAC._local_map!(replicas, plan, bits, multipliers, rho,
                            true, FAC.FINITE_PARITY_WEIGHT,
                            projection_input, projection_output,
                            projection_workspace;
                            include_multiplier=false)
        end

        pre_bits = capture_trace ? copy(bits) : nothing
        pre_replicas = capture_trace ? copy(replicas) : nothing
        pre_multipliers = capture_trace ? copy(multipliers) : nothing

        FAC._bit_update!(next_bits, plan, llr, replicas, multipliers,
                         rho, schedule.alpha)
        FAC._local_map!(next_replicas, plan, next_bits, multipliers, rho,
                        true, FAC.FINITE_PARITY_WEIGHT,
                        projection_input, projection_output,
                        projection_workspace; include_multiplier=true)
        for edge in 1:edges
            residual = next_bits[plan.edge_bits[edge]] -
                       next_replicas[edge]
            next_multipliers[edge] = multipliers[edge] +
                gamma * rho * residual
        end

        if capture_trace
            push!(trace, (;
                update,
                pre_bits,
                pre_replicas,
                pre_multipliers,
                post_bits=copy(next_bits),
                post_replicas=copy(next_replicas),
                post_multipliers=copy(next_multipliers)))
        end

        bits, next_bits = next_bits, bits
        if arm.carry_replica || update == lastindex(schedule.rho)
            replicas, next_replicas = next_replicas, replicas
        end
        if arm.carry_multiplier || update == lastindex(schedule.rho)
            multipliers, next_multipliers = next_multipliers, multipliers
        end
    end

    output = (values=bits, replicas=replicas, multipliers=multipliers)
    capture_trace ? (; output, trace) : output
end

"""Use the frozen factorial endpoints as population oracles."""
function decode(plan::CLP.TannerPlan, llr::AbstractVector{<:Real},
                schedule::CLP.FixedSchedule, arm::SplitArm)
    label = arm_label(arm)
    if label == "Z0L0"
        return FAC.decode(plan, llr, schedule, FAC.arm_from_label("101"))
    elseif label == "Z1L1"
        return FAC.decode(plan, llr, schedule, FAC.arm_from_label("111"))
    elseif label == "Z1L0"
        # The explicit route is kept for the identity gate. Population code
        # must alias this provable duplicate to Z0L0 instead of rerunning it.
        return decode_explicit(plan, llr, schedule, arm)
    end
    decode_explicit(plan, llr, schedule, arm)
end

function terminal_diagnostics(plan::CLP.TannerPlan,
                              llr::AbstractVector{<:Real}, output,
                              schedule::CLP.FixedSchedule, arm::SplitArm)
    # B=E=1 for every cell; the old arm argument changes only its label in the
    # returned diagnostic tuple.
    base = FAC.terminal_diagnostics(plan, llr, output, schedule,
                                    FAC.arm_from_label("111"))
    merge(base, (split_arm=arm_label(arm),))
end

end # module
