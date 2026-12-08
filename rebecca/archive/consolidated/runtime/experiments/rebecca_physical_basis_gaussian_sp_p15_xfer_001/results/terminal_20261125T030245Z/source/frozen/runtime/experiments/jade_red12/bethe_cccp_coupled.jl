module CoupledBetheCCCP

using LinearAlgebra
using SparseArrays
include(joinpath(@__DIR__, "..", "jade_awgn", "bethe_cccp.jl"))
const BC = BetheCCCP

export BC, CoupledState, initialize_state, objective, upper_bound, step!

mutable struct CoupledState
    graph::BC.BetheGraph
    beta::Float64
    bit_probabilities::Matrix{Float64}
    check_probabilities::Vector{Vector{Float64}}
    log_probabilities::Matrix{Float64}
    means::Vector{Float64}
    multipliers::Vector{Float64}
    accepted_outer::Int
end

function initialize_state(graph::BC.BetheGraph; beta::Real=0.8)
    penalty = BC.checked_penalty_beta(beta)
    CoupledState(graph, penalty, fill(0.5,graph.n,2),
        [fill(inv(size(p,2)),size(p,2)) for p in graph.patterns],
        fill(-log(2.0),graph.n,2), zeros(graph.n),
        zeros(length(graph.edge_bits)), 0)
end

function validate_energy(q, K, n, constant)
    length(q) == n && size(K) == (n,n) || throw(DimensionMismatch("coupled energy dimensions"))
    eltype(q) <: Real && eltype(K) <: Real || throw(ArgumentError("real bit energy required"))
    all(isfinite,q) && all(isfinite,K) && constant isa Real && isfinite(constant) ||
        throw(ArgumentError("finite coupled energy required"))
    issymmetric(K) || throw(ArgumentError("coupled energy Hessian must be symmetric"))
    all(iszero,diag(K)) || throw(ArgumentError("expected-fit bit Hessian must have zero diagonal"))
    nothing
end

function state_objective(bits, checks, means, graph, beta, q, K, constant;
                         physical_value=nothing)
    if physical_value === nothing
        return BC.bethe_objective(-2 .* q,bits,checks,graph;penalty_beta=beta) +
            0.5dot(means,K*means) + constant
    end
    physical = physical_value(means)
    physical isa Real || throw(ArgumentError("physical_value must return a real objective value"))
    BC.bethe_objective(zeros(graph.n),bits,checks,graph;penalty_beta=beta) + physical
end

function objective(state::CoupledState, q, K; constant::Real=0.0,
                   physical_value=nothing)
    validate_energy(q,K,state.graph.n,constant)
    state_objective(state.bit_probabilities,state.check_probabilities,state.means,
        state.graph,state.beta,q,K,constant;physical_value)
end

function quadratic_bound_gap(delta, K::SparseMatrixCSC)
    result = 0.0
    rows, values = rowvals(K), nonzeros(K)
    for j in axes(K,2), position in nzrange(K,j)
        i = rows[position]
        i < j || continue
        coefficient = values[position]
        result += (abs(coefficient)/2)*(delta[i]-sign(coefficient)*delta[j])^2
    end
    result
end

function quadratic_bound_gap(delta, K::AbstractMatrix)
    result = 0.0
    for j in axes(K,2), i in 1:(j-1)
        coefficient = K[i,j]
        result += (abs(coefficient)/2)*(delta[i]-sign(coefficient)*delta[j])^2
    end
    result
end

function stable_bound_gap(bits, means, state, K)
    result = quadratic_bound_gap(means-state.means,K)
    for i in 1:state.graph.n
        # An unchanged probability row has exactly zero divergence. This also
        # covers probabilities that underflow to zero while their stored log
        # probabilities remain finite. Zero-weight logarithms are never read.
        if bits[i,1] != state.bit_probabilities[i,1] ||
           bits[i,2] != state.bit_probabilities[i,2]
            kl = 0.0
            for coordinate in 1:2
                p = bits[i,coordinate]
                p == 0 || (kl += p*(log(p)-state.log_probabilities[i,coordinate]))
            end
            result += state.graph.degrees[i]*kl
        end
        if state.beta != 0
            result += state.beta*(bits[i,2]-exp(state.log_probabilities[i,2]))^2
        end
    end
    result
end

function state_bound(bits, checks, means, state, q, K, diagonal, constant;
                     physical_value=nothing)
    if physical_value !== nothing
        value = state_objective(bits,checks,means,state.graph,state.beta,q,K,constant;
            physical_value)
        # This is exactly the original touching bound, evaluated as the fixed
        # objective plus its nonnegative gaps. Forming E(old)+grad(E)'delta
        # would otherwise cancel large likelihood terms near a clean word.
        return value+stable_bound_gap(bits,means,state,K)
    end
    delta = means-state.means
    physical_bound = 0.5dot(state.means,K*state.means) +
        dot(K*state.means,delta) + 0.5dot(diagonal,delta.^2)
    BC.upper_bound(-2 .* q,bits,checks,state.log_probabilities,state.graph;
        penalty_beta=state.beta) + physical_bound + constant
end

function upper_bound(state::CoupledState, bits, checks, q, K; constant::Real=0.0,
                     physical_value=nothing)
    validate_energy(q,K,state.graph.n,constant)
    means = bits[:,1]-bits[:,2]
    diagonal = vec(sum(abs,K;dims=2))
    state_bound(bits,checks,means,state,q,K,diagonal,constant;physical_value)
end

# One coupled CCCP update. The caller supplies the physical channel energy and
# handles channel updates, full-word reconstruction and CRC stopping. No live
# state changes unless the probability, touching-bound and original-cost
# conditions all pass. Multipliers persist across accepted calls only.
function step!(state::CoupledState, q, K; constant::Real=0.0,
               deadline::Real=Inf, max_inner::Int=80,
               gradient_tol::Float64=1e-8, feasibility_tol::Float64=1e-7,
               physical_value=nothing, observer=nothing, centered_dual::Bool=false,
               inner_solver::Symbol=:newton_cg, analytic_cache=nothing,
               anderson_cache=nothing, fast_lbfgs_cache=nothing,
               analytic_warm_sweeps::Int=0)
    validate_energy(q,K,state.graph.n,constant)
    inner_solver in (:newton_cg,:coordinate_sp,:analytic_sp_newton,
                     :anderson_kkt,:fast_lbfgs) ||
        throw(ArgumentError("invalid coupled inner solver"))
    inner_limit = inner_solver == :coordinate_sp ? 10_000 : 80
    0 <= max_inner <= inner_limit ||
        throw(ArgumentError("inner budget must be in 0:$inner_limit"))
    0 <= analytic_warm_sweeps <= 8 ||
        throw(ArgumentError("analytic warm sweep count must lie in 0:8"))
    inner_solver in (:analytic_sp_newton,:fast_lbfgs) || analytic_warm_sweeps == 0 ||
        throw(ArgumentError("warm sweeps require an exact analytic solver"))
    isfinite(gradient_tol) && gradient_tol > 0 &&
        isfinite(feasibility_tol) && feasibility_tol > 0 && !isnan(deadline) ||
        throw(ArgumentError("invalid coupled solver tolerances"))
    graph, beta = state.graph, state.beta
    diagonal = Float64.(vec(sum(abs,K;dims=2)))
    all(isfinite,diagonal) || throw(ArgumentError("coupled curvature overflow"))
    base_field = -Float64.(q) .+
        graph.degrees .* (state.log_probabilities[:,1]-state.log_probabilities[:,2]) ./ 2
    if beta != 0
        base_field .+= beta .* (1 .- 2 .* exp.(state.log_probabilities[:,2])) ./ 2
    end
    base_field .+= diagonal .* state.means .- K*state.means
    all(isfinite,base_field) || throw(ArgumentError("nonfinite coupled tangent"))
    prior_value = objective(state,q,K;constant,physical_value)
    old_bound = state_bound(state.bit_probabilities,state.check_probabilities,
        state.means,state,q,K,diagonal,constant;physical_value)
    lambda = copy(state.multipliers)
    workspace = BC.DualWorkspace(graph;bit_diagonal=diagonal)
    dual_reference = centered_dual ? ifelse.(state.means .< 0,-1.0,1.0) : nothing
    dual_evaluator = if centered_dual
        BC.centered_dual_evaluator(graph,dual_reference)
    else
        BC.dual_value_gradient!
    end
    function evaluate(w)
        bits = hcat(exp.(w.log_plus),exp.(w.log_minus))
        checks = BC.pattern_beliefs(w.probabilities,graph)
        diag = BC.belief_diagnostics(bits,checks,graph)
        value = state_objective(bits,checks,w.means,graph,beta,q,K,constant;physical_value)
        bound = state_bound(bits,checks,w.means,state,q,K,diagonal,constant;physical_value)
        guard = BC.outer_acceptance(diag,value,bound,old_bound,prior_value,feasibility_tol)
        (;bits,checks,diag,value,bound,guard)
    end
    accept_candidate = w -> begin
        trial = evaluate(w)
        trial.guard.feasible && trial.guard.decreases
    end
    solve_bound! = inner_solver == :newton_cg ? BC.newton_cg_bound! :
        inner_solver == :coordinate_sp ? BC.coordinate_sp_bound! :
        inner_solver == :analytic_sp_newton ? BC.analytic_sp_newton_bound! :
        inner_solver == :anderson_kkt ? BC.anderson_kkt_bound! :
        BC.fast_lbfgs_bound!
    inner = if inner_solver == :analytic_sp_newton
        solve_bound!(lambda,base_field,graph,workspace;
            max_inner,history=10,gradient_tol,deadline,
            accept_candidate,acceptance_gradient_limit=2feasibility_tol,
            dual_evaluator,analytic_reference=dual_reference,analytic_cache,
            warm_coordinate_sweeps=analytic_warm_sweeps)
    elseif inner_solver == :anderson_kkt
        solve_bound!(lambda,base_field,graph,workspace;
            max_inner,history=5,gradient_tol,deadline,
            accept_candidate,acceptance_gradient_limit=2feasibility_tol,
            dual_evaluator,analytic_reference=dual_reference,
            anderson_workspace=anderson_cache,kkt_tolerance=feasibility_tol)
    elseif inner_solver == :fast_lbfgs
        solve_bound!(lambda,base_field,graph,workspace;
            max_inner,history=10,gradient_tol,deadline,
            accept_candidate,acceptance_gradient_limit=2feasibility_tol,
            dual_evaluator,analytic_reference=dual_reference,
            fast_lbfgs_workspace=fast_lbfgs_cache,kkt_tolerance=feasibility_tol,
            warm_coordinate_sweeps=analytic_warm_sweeps)
    else
        solve_bound!(lambda,base_field,graph,workspace;
            max_inner,history=10,gradient_tol,deadline,
            accept_candidate,acceptance_gradient_limit=2feasibility_tol,dual_evaluator)
    end
    gradient = zeros(length(lambda))
    materialized = hasproperty(inner,:materialized_at_lambda) && inner.materialized_at_lambda
    if materialized
        copyto!(gradient,inner.final_gradient)
    else
        dual_evaluator(gradient,lambda,base_field,graph,workspace)
    end
    trial = evaluate(workspace)
    eligible = inner.status in (:converged,:sufficient_decrease,:iteration_limit)
    within_time = time() < deadline
    accepted = eligible && trial.guard.feasible && trial.guard.decreases && within_time
    status = !within_time ? :time_limit : !eligible ? inner.status :
        !trial.guard.feasible ? :infeasible : !trial.guard.decreases ? :nonmonotone : :accepted
    mean_change = maximum(abs,workspace.means-state.means)
    has_nonuniform_state = maximum(abs,workspace.means) > 1e-12
    syndrome = has_nonuniform_state ? BC.syndrome_weight(workspace.means .< 0,graph) : -1
    # Diagnostic-only observer. It must not mutate the live solver arrays.
    # Invoke before state replacement so the exact tangent problem is retained.
    observer === nothing || observer(:inner_finished,
        (;state,lambda,base_field,diagonal,workspace,inner,trial))
    if accepted
        state.bit_probabilities = trial.bits
        state.check_probabilities = trial.checks
        state.log_probabilities = hcat(workspace.log_plus,workspace.log_minus)
        state.means = copy(workspace.means)
        state.multipliers = lambda
        state.accepted_outer += 1
    end
    (; accepted,status,objective=trial.value,prior_objective=prior_value,
       upper_bound=trial.bound,prior_upper_bound=old_bound,
       residual=trial.diag.residual,normalization_error=trial.diag.normalization_error,
       min_probability=trial.diag.min_probability,max_probability=trial.diag.max_probability,
       mean_change,has_nonuniform_state,syndrome,
       gradient_norm=maximum(abs,gradient),inner_status=inner.status,
       inner_iterations=inner.iterations,dual_evaluations=inner.evaluations,
       cg_iterations=inner.cg_iterations,hessian_products=inner.hessian_products,
       inner_solver,
       coordinate_sweeps=hasproperty(inner,:coordinate_sweeps) ?
           inner.coordinate_sweeps : 0,
       coordinate_root_iterations=hasproperty(inner,:coordinate_root_iterations) ?
           inner.coordinate_root_iterations : 0,
       coordinate_check_messages=hasproperty(inner,:coordinate_check_messages) ?
           inner.coordinate_check_messages : 0,
       warm_coordinate_sweeps=hasproperty(inner,:warm_coordinate_sweeps) ?
           inner.warm_coordinate_sweeps : 0,
       warm_coordinate_root_iterations=
           hasproperty(inner,:warm_coordinate_root_iterations) ?
           inner.warm_coordinate_root_iterations : 0,
       warm_coordinate_check_messages=
           hasproperty(inner,:warm_coordinate_check_messages) ?
           inner.warm_coordinate_check_messages : 0,
       analytic_evaluations=hasproperty(inner,:analytic_evaluations) ?
           inner.analytic_evaluations : 0,
       pattern_evaluations=hasproperty(inner,:pattern_evaluations) ?
           inner.pattern_evaluations+(materialized ? 0 : 1) : inner.evaluations,
       analytic_check_messages=hasproperty(inner,:analytic_check_messages) ?
           inner.analytic_check_messages : 0,
       analytic_hessian_builds=hasproperty(inner,:analytic_hessian_builds) ?
           inner.analytic_hessian_builds : 0,
       kkt_maps=hasproperty(inner,:kkt_maps) ? inner.kkt_maps : 0,
       kkt_root_iterations=hasproperty(inner,:kkt_root_iterations) ?
           inner.kkt_root_iterations : 0,
       kkt_check_messages=hasproperty(inner,:kkt_check_messages) ?
           inner.kkt_check_messages : 0,
       product_check_messages=hasproperty(inner,:product_check_messages) ?
           inner.product_check_messages : 0,
       aggregate_fallback_checks=hasproperty(inner,:aggregate_fallback_checks) ?
           inner.aggregate_fallback_checks : 0,
       direct_check_fallbacks=hasproperty(inner,:direct_check_fallbacks) ?
           inner.direct_check_fallbacks : 0,
       anderson_attempts=hasproperty(inner,:anderson_attempts) ?
           inner.anderson_attempts : 0,
       anderson_accepted=hasproperty(inner,:anderson_accepted) ?
           inner.anderson_accepted : 0,
       anderson_backtracks=hasproperty(inner,:anderson_backtracks) ?
           inner.anderson_backtracks : 0,
       anderson_safeguard_rejections=hasproperty(inner,:safeguard_rejections) ?
           inner.safeguard_rejections : 0,
       anderson_history_resets=hasproperty(inner,:anderson_history_resets) ?
           inner.anderson_history_resets : 0,
       fast_moment_safe_checks=hasproperty(inner,:fast_moment_safe_checks) ?
           inner.fast_moment_safe_checks : 0,
       fast_moment_fallback_checks=hasproperty(inner,:fast_moment_fallback_checks) ?
           inner.fast_moment_fallback_checks : 0,
       lbfgs_stored_pairs=hasproperty(inner,:lbfgs_stored_pairs) ?
           inner.lbfgs_stored_pairs : 0,
       lbfgs_history_resets=hasproperty(inner,:lbfgs_history_resets) ?
           inner.lbfgs_history_resets : 0,
       lbfgs_line_search_backtracks=
           hasproperty(inner,:lbfgs_line_search_backtracks) ?
           inner.lbfgs_line_search_backtracks : 0,
       accepted_outer=state.accepted_outer,bp_calls=0,minsum_calls=0)
end

end # module
