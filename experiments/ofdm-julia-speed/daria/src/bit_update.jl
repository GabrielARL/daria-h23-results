# The objective and its fixed-weight surrogate use identical received-signal,
# channel-penalty and consensus moments at a given state. Keep their native
# scalar reductions and association, but share the expensive moment evaluation.
function _bit_objective_and_surrogate(problem::WorkspaceProblem, state::JC.State,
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

function S2.majorized_bit_block!(problem::WorkspaceProblem, state::JC.State,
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
    update = S2.RX.bit_update!(state.b, scratch.b0, scratch.g, major.h,
        plan, state.parity, problem.fixed, problem.fixed_bits;
        rho=robust.jc.rho, beta=robust.jc.beta)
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
