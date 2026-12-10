# The objective and its fixed-weight surrogate use identical received-signal,
# channel-penalty and consensus moments at a given state. Keep their native
# scalar reductions and association, but share the expensive moment evaluation.
function _bit_objective_and_surrogate(problem::SCProblem, state::JC.State,
                                      plan::JC.Plan, w::AbstractVector{<:Real};
                                      config::JT.TemporalConfig)
    evaluation = JT.objective(problem, state, plan; config)
    fit = 0.0
    E = problem.energy
    active = problem.active
    @inbounds for row in eachindex(E)
        active[row] || continue
        fit += w[row] * E[row] + JR.huber_dual(w[row], config.robust.delta)
    end
    terms = evaluation.terms
    surrogate = fit + terms.anchor + terms.smoothness + terms.binary +
        terms.consensus
    if JT.active_prior(config.prior)
        surrogate += terms.temporal
    end
    (; objective=evaluation.loss, surrogate)
end

function S2.majorized_bit_block!(problem::SCProblem, state::JC.State,
                                 plan::JC.Plan, w::AbstractVector{<:Real},
                                 cache::S2.SolveCache;
                                 config::JT.TemporalConfig)
    robust = config.robust
    workspace = S2.bit_workspace!(cache, problem, state, w; config=robust)
    initial = _bit_objective_and_surrogate(problem, state, plan, w; config)
    before = initial.objective
    surrogate_before = initial.surrogate
    scratch = cache.bit::S2.BitWorkspaceCache
    major = S2.majorizer!(scratch, workspace.K,
        workspace.variance_concavity, problem.fixed)
    @inbounds for bit in eachindex(scratch.g)
        scratch.g[bit] = -2.0 * (workspace.q[bit] + workspace.Kx[bit])
    end
    copyto!(scratch.b0, state.b)
    graph = problem.parity_graph
    update = if graph === nothing
        S2.RX.bit_update!(state.b, scratch.b0, scratch.g, major.h,
            plan, state.parity, problem.fixed, problem.fixed_bits;
            rho=robust.jc.rho, beta=robust.jc.beta)
    else
        _daria_bit_update!(state.b, scratch.b0, scratch.g, major.h,
            graph, state.parity, problem.fixed, problem.fixed_bits;
            rho=robust.jc.rho, beta=robust.jc.beta)
    end
    @inbounds for bit in eachindex(state.b)
        state.x[bit] = 1.0 - 2.0 * state.b[bit]
    end
    final = _bit_objective_and_surrogate(problem, state, plan, w; config)
    surrogate_after = final.surrogate
    after = final.objective
    free = 0
    @inbounds for bit in eachindex(major.h)
        problem.fixed[bit] && continue
        free += 1
        scratch.free_curvatures[free] = major.h[bit]
    end
    free == length(scratch.free_curvatures) || error(
        "the SPEED-S2 free-bit mask changed during a solve")
    (; before, after, surrogate_before, surrogate_after,
       surrogate_change=surrogate_after - surrogate_before,
       majorization_gap=surrogate_after - after,
       curvature_max=free == 0 ? 0.0 : maximum(scratch.free_curvatures),
       curvature_mean=free == 0 ? 0.0 : mean(scratch.free_curvatures),
       curvature_zeroed=major.zeroed_curvatures,
       update.changed_coordinates, update.clipped_coordinates)
end

# The native Jacobi formula, with each bit's existing edge order stored in one
# compact array instead of a vector of vectors. The native plan remains the
# authority for initialization, sparse objectives and solve diagnostics.
function _daria_bit_update!(b, b0, g, h, graph::IrisBPGraph, parity,
                            fixed, fixed_bits; rho::Real, beta::Real)
    n = length(b)
    n == length(b0) == length(g) == length(h) == length(fixed) == length(fixed_bits) ||
        throw(DimensionMismatch("bit update vectors differ"))
    length(graph.variable_offsets) == n + 1 ||
        throw(DimensionMismatch("compact parity incidence differs from the bit state"))
    rho64 = Float64(rho)
    beta64 = Float64(beta)
    changed = 0
    clipped = 0
    offsets = graph.variable_offsets
    edges = graph.variable_edges
    @inbounds for bit in 1:n
        if fixed[bit]
            b[bit] = Float64(fixed_bits[bit])
            continue
        end
        consensus = 0.0
        first_edge = Int(offsets[bit])
        last_edge = Int(offsets[bit + 1]) - 1
        for position in first_edge:last_edge
            edge = edges[position]
            consensus += parity.z[edge] - parity.dual[edge]
        end
        degree = last_edge - first_edge + 1
        denominator = rho64 * degree - 2beta64 + h[bit]
        denominator > 0 || error("nonconvex bit subproblem at bit $bit")
        unclipped = (rho64 * consensus - g[bit] - beta64 + h[bit] * b0[bit]) / denominator
        value = clamp(unclipped, 0.0, 1.0)
        clipped += value != unclipped
        changed += value != b0[bit]
        b[bit] = value
    end
    (; changed_coordinates=changed, clipped_coordinates=clipped)
end

function JC.consensus_update!(problem::SCProblem, state::JC.State,
                              plan::JC.Plan=JC.prepare(problem);
                              config::JC.Config=JC.Config())
    graph = problem.parity_graph
    graph === nothing && return invoke(JC.consensus_update!,
        Tuple{Any,JC.State,JC.Plan}, problem, state, plan; config)
    JC._validate(config)
    length(graph.variables) == plan.parity.edge_count &&
        length(graph.variable_offsets) == plan.parity.nbits + 1 &&
        length(graph.check_offsets) == length(plan.parity.offsets) ||
        throw(DimensionMismatch("compact parity incidence differs from the parity plan"))
    _daria_consensus_update!(problem, state, plan, graph, config)
end

function _daria_consensus_update!(problem::SCProblem, state::JC.State,
                                  plan::JC.Plan, graph::IrisBPGraph,
                                  config::JC.Config)
    parity = state.parity
    Parity._set_q!(parity, state.x, problem.fixed, problem.fixed_bits)
    fill!(parity.variable_accumulator, 0.0)
    primal_squared = 0.0
    offsets = graph.check_offsets
    variables = graph.variables
    @inbounds for check in 1:length(offsets)-1
        first_edge = Int(offsets[check])
        last_edge = Int(offsets[check + 1]) - 1
        for edge in first_edge:last_edge
            bit = variables[edge]
            parity.projection_input[edge] = parity.q[bit] + parity.dual[edge]
        end
        projection = Parity._project_even_segment!(parity.projection_output,
            parity.projection_input, parity.signs, first_edge, last_edge)
        parity.projection_calls += 1
        parity.violated_facets += projection.violated
        parity.bisection_steps += projection.bisection_steps
        for edge in first_edge:last_edge
            bit = variables[edge]
            projected = parity.projection_output[edge]
            parity.variable_accumulator[bit] += projected - parity.z[edge]
            parity.z[edge] = projected
            residual = parity.q[bit] - projected
            parity.dual[edge] += residual
            primal_squared += residual * residual
        end
    end
    parity.total_updates += 1
    primal_rms = sqrt(primal_squared / plan.parity.edge_count)
    dual_rms = Float64(config.rho) *
        sqrt(sum(abs2, parity.variable_accumulator) / plan.parity.nbits)
    free_count = count(!, problem.fixed)
    integrality_squared = 0.0
    integrality_max = 0.0
    @inbounds for bit in eachindex(parity.q)
        problem.fixed[bit] && continue
        distance = min(parity.q[bit], 1.0 - parity.q[bit])
        integrality_squared += distance * distance
        integrality_max = max(integrality_max, distance)
    end
    integrality_rms = free_count == 0 ? 0.0 :
        sqrt(integrality_squared / free_count)
    syndrome = _iris_flat_syndrome_weight(graph, parity.hard)
    fixed_bits_valid = true
    @inbounds for bit in eachindex(parity.hard)
        if problem.fixed[bit] && parity.hard[bit] != problem.fixed_bits[bit]
            fixed_bits_valid = false
            break
        end
    end
    maximum_abs_b_minus_z = 0.0
    @inbounds for edge in eachindex(variables)
        bit = variables[edge]
        maximum_abs_b_minus_z = max(maximum_abs_b_minus_z,
            abs(state.b[bit] - parity.z[edge]))
    end
    (; primal_rms, dual_rms, integrality_rms, integrality_max, syndrome,
       fixed_bits_valid, maximum_abs_b_minus_z)
end
