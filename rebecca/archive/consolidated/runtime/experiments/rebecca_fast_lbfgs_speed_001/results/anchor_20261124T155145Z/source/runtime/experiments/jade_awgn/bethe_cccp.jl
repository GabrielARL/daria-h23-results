module BetheCCCP

using LinearAlgebra

export BetheGraph, prepare_bethe_cccp, decode_bethe_cccp,
       even_patterns, dual_value_gradient, bethe_objective, upper_bound,
       belief_diagnostics, pattern_beliefs, coordinate_sp_bound!,
       coordinate_check_messages, analytic_sp_newton_bound!,
       analytic_dual_value_gradient!, analytic_centered_dual_value_gradient!,
       fast_analytic_dual_value_gradient!,
       fast_analytic_centered_dual_value_gradient!, fast_lbfgs_bound!,
       anderson_kkt_bound!

"""Even-parity bipolar patterns, one pattern per column; +1 denotes bit zero."""
function even_patterns(d::Integer)
    2 <= d <= 16 || throw(ArgumentError("check degree must be between 2 and 16"))
    patterns = Matrix{Int8}(undef, d, 1 << (d - 1))
    for word in 0:((1 << (d - 1)) - 1)
        parity = Int8(1)
        for j in 1:(d - 1)
            value = ((word >> (j - 1)) & 1) == 0 ? Int8(1) : Int8(-1)
            patterns[j, word + 1] = value
            parity *= value
        end
        patterns[d, word + 1] = parity
    end
    patterns
end

struct BetheGraph
    n::Int
    checks::Vector{Vector{Int}}
    degrees::Vector{Int}
    edge_bits::Vector{Int}
    edge_offsets::Vector{Int}
    probability_offsets::Vector{Int}
    patterns::Vector{Matrix{Int8}}
    parity_signs::Vector{Int8}
end

function prepare_bethe_cccp(checks, n::Integer; parity_signs=nothing)
    n > 0 || throw(ArgumentError("the number of bits must be positive"))
    local_checks = [Int.(collect(c)) for c in checks]
    isempty(local_checks) && throw(ArgumentError("at least one check is required"))
    degrees = zeros(Int, n)
    edge_bits = Int[]
    edge_offsets = [1]
    probability_offsets = [1]
    signs = parity_signs === nothing ? ones(Int8, length(local_checks)) : collect(parity_signs)
    length(signs) == length(local_checks) || throw(DimensionMismatch("parity sign length"))
    all(s -> s isa Real && !(s isa Bool) && s in (-1, 1), signs) ||
        throw(ArgumentError("parity signs must be +1 or -1"))
    signs = Int8.(signs)
    pattern_cache = Dict{Tuple{Int,Int8},Matrix{Int8}}()
    patterns = Matrix{Int8}[]
    for (c, check) in enumerate(local_checks)
        length(unique(check)) == length(check) ||
            throw(ArgumentError("a check contains a repeated bit"))
        all(i -> 1 <= i <= n, check) || throw(ArgumentError("invalid check bit index"))
        p = get!(pattern_cache, (length(check), signs[c])) do
            local_patterns = even_patterns(length(check))
            signs[c] == -1 && (local_patterns[end, :] .*= -1)
            local_patterns
        end
        push!(patterns, p)
        append!(edge_bits, check)
        degrees[check] .+= 1
        push!(edge_offsets, length(edge_bits) + 1)
        push!(probability_offsets, last(probability_offsets) + size(p, 2))
    end
    BetheGraph(Int(n), local_checks, degrees, edge_bits, edge_offsets,
               probability_offsets, patterns, signs)
end

mutable struct DualWorkspace
    fields::Vector{Float64}
    means::Vector{Float64}
    log_plus::Vector{Float64}
    log_minus::Vector{Float64}
    probabilities::Vector{Float64}
    check_means::Vector{Float64}
    scratch::Vector{Float64}
    bit_diagonal::Vector{Float64}
end

function DualWorkspace(g::BetheGraph; bit_diagonal=zeros(g.n))
    length(bit_diagonal) == g.n || throw(DimensionMismatch("bit diagonal length"))
    eltype(bit_diagonal) <: Real && all(d -> isfinite(d) && d >= 0, bit_diagonal) ||
        throw(ArgumentError("bit diagonal must be finite and nonnegative"))
    converted_diagonal = Float64.(bit_diagonal)
    all(isfinite,converted_diagonal) || throw(ArgumentError("bit diagonal exceeds Float64 range"))
    DualWorkspace(zeros(g.n), zeros(g.n), zeros(g.n), zeros(g.n),
                  zeros(last(g.probability_offsets) - 1),
                  zeros(length(g.edge_bits)),
                  zeros(maximum(size(p, 2) for p in g.patterns)), converted_diagonal)
end

@inline logtwo_cosh(x::Float64) = abs(x) + log1p(exp(-2abs(x)))
@inline entropy_component(p::Float64) = p == 0 ? 0.0 : p * log(p)

# The opt-in quadratic bit bound has conjugate derivative tanh(z), where
# z + diagonal*tanh(z) = field. Solve in z, not atanh(m), so concentrated
# probabilities retain finite logarithms. The zero-diagonal branch preserves
# the original AWGN arithmetic exactly.
function quadratic_bit_response(field::Float64, diagonal::Float64)
    isfinite(field) && isfinite(diagonal) && diagonal >= 0 ||
        throw(ArgumentError("finite field and nonnegative finite diagonal required"))
    diagonal == 0 && return (z=field, mean=tanh(field))
    target = abs(field)
    target == 0 && return (z=0.0, mean=0.0)
    lower = max(0.0, target-diagonal)
    upper = target
    z = if target >= diagonal
        logarithmic_start = diagonal > 1 ? (log(diagonal)+log(2.0))/2 : log1p(2diagonal)/2
        logarithmic_start -= log(max(logarithmic_start,1.0))/2
        min(upper,max(lower,logarithmic_start))
    else
        min(upper,atanh(min(target/diagonal,prevfloat(1.0))))
    end
    for _ in 1:128
        mean = tanh(z)
        # When field is close to diagonal, subtracting two saturated terms
        # would lose z and give inaccurate log probabilities. Use the
        # negative-state probability to evaluate the same equation instead.
        tail_probability = exp(-2z)/(1+exp(-2z))
        tail = diagonal*(2tail_probability)
        residual = z > 0.5 ? (z+(diagonal-target))-tail : (z-target)+diagonal*mean
        scale = z > 0.5 ? max(1.0,abs(z),abs(diagonal-target),tail) : max(1.0,target)
        abs(residual) <= 8eps(Float64)*scale &&
            return (z=copysign(z,field), mean=copysign(mean,field))
        residual > 0 ? (upper=z) : (lower=z)
        upper-lower <= 8eps(Float64)*max(1.0,abs(z)) &&
            return (z=copysign(z,field), mean=copysign(mean,field))
        log_normalizer = logtwo_cosh(z)
        variance = 4exp(-2log_normalizer)
        trial = z-residual/(1+diagonal*variance)
        trial == z && return (z=copysign(z,field), mean=copysign(mean,field))
        if !(lower < trial < upper) || !isfinite(trial)
            trial = lower+(upper-lower)/2
        end
        trial == z && return (z=copysign(z,field), mean=copysign(mean,field))
        z = trial
    end
    error("quadratic bit conjugate root did not converge")
end

function checked_penalty_beta(beta::Real)
    isfinite(beta) && beta >= 0 ||
        throw(ArgumentError("penalty_beta must be finite and nonnegative"))
    converted = Float64(beta)
    isfinite(converted) || throw(ArgumentError("penalty_beta exceeds Float64 range"))
    converted
end

penalty_value(bits::AbstractMatrix, beta::Float64) =
    beta == 0 ? 0.0 : beta * sum(p -> p * (1 - p), @view(bits[:, 2]))

# This is the negative concave dual of the entropy-regularized convex bound.
# lambda_e multiplies E_check[x_i] - E_bit[x_i]. Its gradient is the
# disagreement E_bit[x_i] - E_check[x_i], not a BP update.
function dual_value_gradient!(gradient, lambda, base_field, g::BetheGraph,
                              w::DualWorkspace)
    copyto!(w.fields, base_field)
    @inbounds for e in eachindex(lambda)
        w.fields[g.edge_bits[e]] += lambda[e]
    end
    value = 0.0
    @inbounds for i in 1:g.n
        t = w.fields[i]
        diagonal = w.bit_diagonal[i]
        if diagonal == 0
            z = logtwo_cosh(t)
            w.means[i] = tanh(t)
            w.log_plus[i] = t - z
            w.log_minus[i] = -t - z
            value += z
        else
            if !isfinite(t)
                fill!(gradient,NaN)
                return Inf
            end
            response = quadratic_bit_response(t,diagonal)
            z = logtwo_cosh(response.z)
            w.means[i] = response.mean
            w.log_plus[i] = response.z-z
            w.log_minus[i] = -response.z-z
            value += z + (diagonal/2)*response.mean^2
        end
    end
    @inbounds for c in eachindex(g.checks)
        patterns = g.patterns[c]
        first_edge = g.edge_offsets[c]
        first_p = g.probability_offsets[c]
        d, states = size(patterns)
        largest = -Inf
        for k in 1:states
            a = 0.0
            for j in 1:d
                a -= lambda[first_edge + j - 1] * patterns[j, k]
            end
            w.scratch[k] = a
            largest = max(largest, a)
        end
        normalizer = 0.0
        for k in 1:states
            p = exp(w.scratch[k] - largest)
            w.scratch[k] = p
            normalizer += p
        end
        value += largest + log(normalizer)
        for k in 1:states
            w.probabilities[first_p + k - 1] = w.scratch[k] / normalizer
        end
        for j in 1:d
            mean = 0.0
            for k in 1:states
                mean += patterns[j, k] * w.probabilities[first_p + k - 1]
            end
            edge = first_edge + j - 1
            w.check_means[edge] = mean
            gradient[edge] = w.means[g.edge_bits[edge]] - mean
        end
    end
    value
end

function checked_dual_reference(reference, g::BetheGraph)
    length(reference) == g.n || throw(DimensionMismatch("dual reference length"))
    all(r -> r isa Real && !(r isa Bool) && r in (-1,1),reference) ||
        throw(ArgumentError("dual reference entries must be +1 or -1"))
    Int8.(reference)
end

# Exactly raw_dual - dot(reference,base_field) + sum(D)/2.
# The reference is fixed during an inner solve. Its lambda-dependent affine
# offsets cancel between the bit and check terms before summation.
function _centered_dual_value_gradient!(gradient,lambda,base_field,g::BetheGraph,
                                        w::DualWorkspace,reference)
    copyto!(w.fields,base_field)
    @inbounds for e in eachindex(lambda)
        w.fields[g.edge_bits[e]] += lambda[e]
    end
    value = 0.0
    @inbounds for i in 1:g.n
        field,diagonal = w.fields[i],w.bit_diagonal[i]
        if !isfinite(field)
            fill!(gradient,NaN)
            return Inf
        end
        response = quadratic_bit_response(field,diagonal)
        z,mean = response.z,response.mean
        normalizer = logtwo_cosh(z)
        w.means[i] = mean
        w.log_plus[i] = z-normalizer
        w.log_minus[i] = -z-normalizer
        a = -2reference[i]*z
        softplus = max(a,0.0)+log1p(exp(-abs(a)))
        opposite_probability = a >= 0 ? inv(1+exp(-a)) : exp(a)/(1+exp(a))
        value += softplus+(diagonal*opposite_probability)*(2opposite_probability)
    end
    @inbounds for c in eachindex(g.checks)
        patterns = g.patterns[c]
        first_edge,first_p = g.edge_offsets[c],g.probability_offsets[c]
        d,states = size(patterns)
        largest,pivot = -Inf,1
        for k in 1:states
            score = 0.0
            for j in 1:d
                edge = first_edge+j-1
                score -= lambda[edge]*(patterns[j,k]-reference[g.edge_bits[edge]])
            end
            w.scratch[k] = score
            if score > largest
                largest,pivot = score,k
            end
        end
        tail = 0.0
        for k in 1:states
            probability = exp(w.scratch[k]-largest)
            w.scratch[k] = probability
            k == pivot || (tail += probability)
        end
        value += largest+log1p(tail)
        normalizer = 1+tail
        for k in 1:states
            w.probabilities[first_p+k-1] = w.scratch[k]/normalizer
        end
        for j in 1:d
            mean = 0.0
            for k in 1:states
                mean += patterns[j,k]*w.probabilities[first_p+k-1]
            end
            edge = first_edge+j-1
            w.check_means[edge] = mean
            gradient[edge] = w.means[g.edge_bits[edge]]-mean
        end
    end
    value
end

"""Centered evaluation of the same dual for a fixed +/-1 reference vector."""
function centered_dual_value_gradient!(gradient,lambda,base_field,g::BetheGraph,
                                       w::DualWorkspace,reference)
    checked = checked_dual_reference(reference,g)
    _centered_dual_value_gradient!(gradient,lambda,base_field,g,w,checked)
end

"""Validate and copy the fixed reference once, then return an inner evaluator."""
function centered_dual_evaluator(g::BetheGraph,reference)
    checked = checked_dual_reference(reference,g)
    function evaluate(gradient,lambda,base_field,graph,workspace)
        graph === g || throw(ArgumentError("centered evaluator belongs to another graph"))
        _centered_dual_value_gradient!(gradient,lambda,base_field,graph,workspace,checked)
    end
end

"""Dual objective and manual derivative, exposed for independent validation."""
function dual_value_gradient(lambda, base_field, graph::BetheGraph; bit_diagonal=zeros(graph.n))
    length(lambda) == length(graph.edge_bits) || throw(DimensionMismatch("multiplier length"))
    length(base_field) == graph.n || throw(DimensionMismatch("field length"))
    w = DualWorkspace(graph; bit_diagonal)
    gradient = zeros(length(lambda))
    value = dual_value_gradient!(gradient, lambda, base_field, graph, w)
    (value=value, gradient=gradient, means=copy(w.means),
     bit_probabilities=hcat(exp.(w.log_plus), exp.(w.log_minus)),
     check_probabilities=pattern_beliefs(w.probabilities, graph),
     log_probabilities=hcat(w.log_plus, w.log_minus), fields=copy(w.fields))
end

function pattern_beliefs(flat, graph::BetheGraph)
    [copy(@view flat[graph.probability_offsets[c]:(graph.probability_offsets[c+1]-1)])
     for c in eachindex(graph.checks)]
end

function bethe_objective(llr, bits::AbstractMatrix, checks, graph::BetheGraph;
                         penalty_beta::Real=0.0)
    beta = checked_penalty_beta(penalty_beta)
    value = -0.5 * dot(llr, @view(bits[:, 1]) - @view(bits[:, 2]))
    @inbounds for probabilities in checks, p in probabilities
        value += entropy_component(p)
    end
    @inbounds for i in 1:graph.n
        value -= (graph.degrees[i] - 1) *
                 (entropy_component(bits[i, 1]) + entropy_component(bits[i, 2]))
    end
    beta == 0 ? value : value + penalty_value(bits, beta)
end

"""CCCP upper bound with reference log probabilities, with no probability clipping."""
function upper_bound(llr, bits::AbstractMatrix, checks, reference_log, graph::BetheGraph;
                     penalty_beta::Real=0.0)
    beta = checked_penalty_beta(penalty_beta)
    value = -0.5 * dot(llr, @view(bits[:, 1]) - @view(bits[:, 2]))
    @inbounds for probabilities in checks, p in probabilities
        value += entropy_component(p)
    end
    @inbounds for i in 1:graph.n
        value += entropy_component(bits[i, 1]) + entropy_component(bits[i, 2])
        value -= graph.degrees[i] * (bits[i, 1] * reference_log[i, 1] +
                                    bits[i, 2] * reference_log[i, 2])
        if beta != 0
            p_old = exp(reference_log[i, 2])
            value += beta * (p_old * (1 - p_old) +
                             (1 - 2p_old) * (bits[i, 2] - p_old))
        end
    end
    value
end

function belief_diagnostics(bits::AbstractMatrix, checks, graph::BetheGraph)
    residual = 0.0
    normalization_error = maximum(abs.(sum(bits; dims=2) .- 1))
    min_probability = minimum(bits)
    max_probability = maximum(bits)
    finite = all(isfinite, bits)
    @inbounds for c in eachindex(graph.checks)
        probabilities = checks[c]
        normalization_error = max(normalization_error, abs(sum(probabilities) - 1))
        min_probability = min(min_probability, minimum(probabilities))
        max_probability = max(max_probability, maximum(probabilities))
        finite &= all(isfinite, probabilities)
        for j in eachindex(graph.checks[c])
            plus = 0.0
            for k in eachindex(probabilities)
                gplus = graph.patterns[c][j, k] == 1
                gplus && (plus += probabilities[k])
            end
            residual = max(residual, abs(plus - bits[graph.checks[c][j], 1]))
        end
    end
    (; residual, normalization_error, min_probability, max_probability, finite)
end

function lbfgs_bound!(lambda, base_field, graph, workspace;
                      max_inner, history, gradient_tol, deadline,
                      accept_candidate=nothing, acceptance_gradient_limit=0.0)
    dimension = length(lambda)
    grad = zeros(dimension)
    trial_grad = similar(grad)
    trial = similar(lambda)
    direction = similar(lambda)
    s_hist = Vector{Vector{Float64}}()
    y_hist = Vector{Vector{Float64}}()
    rho_hist = Float64[]
    alphas = zeros(history)
    value = dual_value_gradient!(grad, lambda, base_field, graph, workspace)
    evaluations = 1
    !isfinite(value) && return (; status=:nonfinite, iterations=0, evaluations,
                                gradient_norm=Inf, value)
    for iteration in 0:max_inner
        norm_inf = maximum(abs, grad)
        time() >= deadline &&
            return (; status=:time_limit, iterations=iteration, evaluations,
                      gradient_norm=norm_inf, value)
        norm_inf <= gradient_tol &&
            return (; status=:converged, iterations=iteration, evaluations,
                      gradient_norm=norm_inf, value)
        # The dual gradient equals twice the probability-marginal disagreement.
        # Only retained iterates enter this callback, never line-search trials.
        if accept_candidate !== nothing && norm_inf <= acceptance_gradient_limit &&
           accept_candidate(workspace)
            status = time() < deadline ? :sufficient_decrease : :time_limit
            return (; status, iterations=iteration, evaluations,
                      gradient_norm=norm_inf, value)
        end
        iteration == max_inner &&
            return (; status=:iteration_limit, iterations=iteration, evaluations,
                      gradient_norm=norm_inf, value)
        copyto!(direction, grad)
        count = length(s_hist)
        for h in count:-1:1
            alphas[h] = rho_hist[h] * dot(s_hist[h], direction)
            @. direction -= alphas[h] * y_hist[h]
        end
        # The initial positive inverse-curvature scale is bounded. Subsequent
        # scales use the last secant pair, as in standard limited-memory BFGS.
        scale = if count == 0
            inv(maximum(graph.degrees) + maximum(length, graph.checks))
        else
            clamp(dot(s_hist[end], y_hist[end]) / dot(y_hist[end], y_hist[end]),
                  1e-8, 1e8)
        end
        direction .*= scale
        for h in 1:count
            beta = rho_hist[h] * dot(y_hist[h], direction)
            @. direction += s_hist[h] * (alphas[h] - beta)
        end
        direction .*= -1
        slope = dot(grad, direction)
        if !isfinite(slope) || slope >= 0
            reset_scale = inv(maximum(graph.degrees) + maximum(length, graph.checks))
            @. direction = -grad * reset_scale
            slope = dot(grad, direction)
            empty!(s_hist); empty!(y_hist); empty!(rho_hist)
        end
        step = 1.0
        accepted = false
        trial_value = Inf
        for _ in 1:60
            time() >= deadline &&
                return (; status=:time_limit, iterations=iteration, evaluations,
                          gradient_norm=norm_inf, value)
            @. trial = lambda + step * direction
            trial_value = dual_value_gradient!(trial_grad, trial, base_field, graph, workspace)
            evaluations += 1
            rounding = 8eps(Float64) * (1 + abs(value))
            if isfinite(trial_value) && trial_value <= value + 1e-4 * step * slope + rounding
                accepted = true
                break
            end
            step *= 0.5
        end
        if !accepted
            dual_value_gradient!(grad, lambda, base_field, graph, workspace)
            return (; status=:line_search_failed, iterations=iteration, evaluations,
                      gradient_norm=maximum(abs, grad), value)
        end
        s = trial - lambda
        y = trial_grad - grad
        curvature = dot(s, y)
        if curvature > 1e-12 * norm(s) * norm(y) && curvature > 0
            if length(s_hist) == history
                popfirst!(s_hist); popfirst!(y_hist); popfirst!(rho_hist)
            end
            push!(s_hist, s); push!(y_hist, y); push!(rho_hist, inv(curvature))
        end
        copyto!(lambda, trial)
        copyto!(grad, trial_grad)
        value = trial_value
    end
    error("unreachable L-BFGS exit")
end

function syndrome_weight(hard_bits, graph)
    count(c -> (isodd(count(i -> hard_bits[i], graph.checks[c])) ? -1 : 1) !=
               graph.parity_signs[c], eachindex(graph.checks))
end

include("bethe_cccp_newton.jl")
include("bethe_cccp_coordinate.jl")
include("bethe_cccp_analytic_newton.jl")
include("bethe_cccp_fast_moments.jl")
include("bethe_cccp_fast_lbfgs.jl")
include("bethe_cccp_anderson.jl")

function outer_acceptance(diag, new_value, new_bound, old_bound, value, feasibility_tol)
    allowance = 1e-10 * (1 + max(abs(value), abs(old_bound)))
    feasible = diag.finite && diag.min_probability >= 0 &&
        diag.max_probability <= 1 + 1e-12 && diag.normalization_error <= 1e-12 &&
        diag.residual <= feasibility_tol
    decreases = isfinite(new_value) && isfinite(new_bound) &&
        abs(old_bound-value) <= allowance &&
        new_value <= new_bound + allowance && new_bound <= old_bound + allowance &&
        new_value <= value + allowance
    (; feasible, decreases)
end

stationary_inner(gradient_norm, stationarity_residual, gradient_tol) =
    gradient_norm <= gradient_tol && stationarity_residual <= 1e-8

"""
Minimize the fixed Bethe free energy for known-channel bit LLRs with CCCP.

Inner L-BFGS variables are equality multipliers. Each accepted outer state
must independently pass normalization, positivity, marginal consistency, the
convex-upper-bound decrease, and fixed-Bethe-objective decrease checks. An
unfinished initial inner solve has no usable hard output, even though the
uniform initialization would hard-slice to the all-zero word.

`acceptance_mode=:feasible_decrease` permits an incomplete inner solve once
the same probability and objective checks pass. It does not change the cost
or tolerances, and does not waive strict inner accuracy for a stationary exit.

`penalty_beta` adds the fixed term beta*sum(p_i*(1-p_i)), where p_i is the
probability of bit one. CCCP linearizes this concave term at each accepted
state. The default zero value preserves the unpenalized objective.
"""
function decode_bethe_cccp(llr::AbstractVector, graph::BetheGraph;
                           max_outer::Int=80, max_inner::Int=1000,
                           history::Int=10, gradient_tol::Float64=1e-8,
                           feasibility_tol::Float64=1e-7,
                           time_limit::Float64=120.0,
                           stop_on_valid::Bool=true,
                           store_states::Bool=false,
                           acceptance_mode::Symbol=:strict,
                           penalty_beta::Real=0.0,
                           inner_solver::Symbol=:lbfgs)
    length(llr) == graph.n || throw(DimensionMismatch("LLR length"))
    all(isfinite, llr) || throw(ArgumentError("LLRs must be finite"))
    max_outer >= 0 && max_inner >= 0 && history > 0 ||
        throw(ArgumentError("invalid solver budgets"))
    gradient_tol > 0 && feasibility_tol > 0 && time_limit > 0 ||
        throw(ArgumentError("invalid solver tolerances"))
    acceptance_mode in (:strict, :feasible_decrease) ||
        throw(ArgumentError("invalid inner acceptance mode"))
    inner_solver in (:lbfgs, :newton_cg, :coordinate_sp, :analytic_sp_newton) ||
        throw(ArgumentError("invalid inner solver"))
    beta = checked_penalty_beta(penalty_beta)
    started = time()
    deadline = started + time_limit
    channel_llr = Float64.(llr)
    lambda = zeros(length(graph.edge_bits))
    workspace = DualWorkspace(graph)
    bits = fill(0.5, graph.n, 2)
    reference_log = fill(-log(2.0), graph.n, 2)
    checks = [fill(inv(size(p, 2)), size(p, 2)) for p in graph.patterns]
    means = zeros(graph.n)
    value = bethe_objective(channel_llr, bits, checks, graph; penalty_beta=beta)
    penalty = penalty_value(bits, beta)
    trace = NamedTuple[]
    states = NamedTuple[]
    push!(trace, (outer=0, accepted=true, objective=value,
                  bethe_value=value-penalty, penalty_value=penalty, upper_bound=value,
                  prior_upper_bound=value, residual=0.0, normalization_error=0.0,
                  min_probability=min(0.5, minimum(first, checks)),
                  max_probability=0.5, mean_change=0.0, gradient_norm=0.0,
                  stationarity_residual=Inf,
                  inner_iterations=0, dual_evaluations=0, inner_status=:initial,
                  cg_iterations=0, hessian_products=0,
                  coordinate_sweeps=0, coordinate_root_iterations=0,
                  coordinate_check_messages=0,
                  syndrome=-1, has_nonuniform_state=false, elapsed_s=time()-started))
    store_states && push!(states, (outer=0, means=copy(means),
        bit_probabilities=copy(bits), check_probabilities=deepcopy(checks),
        multipliers=copy(lambda)))
    accepted_outer = 0
    total_inner = 0
    total_evaluations = 0
    total_cg = 0
    total_hessian_products = 0
    total_coordinate_sweeps = 0
    total_coordinate_roots = 0
    total_coordinate_messages = 0
    nonuniform = false
    converged = false
    status = :outer_limit
    numerical_valid = false
    last_diagnostics = belief_diagnostics(bits, checks, graph)
    accepted_lambda = copy(lambda)
    for outer in 1:max_outer
        if time() >= deadline
            status = :time_limit
            break
        end
        base_field = channel_llr ./ 2 .+
            graph.degrees .* (reference_log[:, 1] .- reference_log[:, 2]) ./ 2
        if beta != 0
            # The tangent adds beta*(1-2p_old) to the effective bit LLR.
            base_field .+= beta .* (1 .- 2 .* exp.(reference_log[:, 2])) ./ 2
        end
        old_bound = upper_bound(channel_llr, bits, checks, reference_log, graph;
                                penalty_beta=beta)
        accept_candidate = if acceptance_mode == :feasible_decrease
            w -> begin
                trial_bits = hcat(exp.(w.log_plus), exp.(w.log_minus))
                trial_checks = pattern_beliefs(w.probabilities, graph)
                trial_diag = belief_diagnostics(trial_bits, trial_checks, graph)
                trial_value = bethe_objective(channel_llr, trial_bits, trial_checks, graph;
                                              penalty_beta=beta)
                trial_bound = upper_bound(channel_llr, trial_bits, trial_checks, reference_log, graph;
                                          penalty_beta=beta)
                guard = outer_acceptance(trial_diag, trial_value, trial_bound,
                    old_bound, value, feasibility_tol)
                guard.feasible && guard.decreases
            end
        else
            nothing
        end
        solve_bound! = inner_solver == :lbfgs ? lbfgs_bound! :
            inner_solver == :newton_cg ? newton_cg_bound! :
            inner_solver == :coordinate_sp ? coordinate_sp_bound! :
            analytic_sp_newton_bound!
        inner = solve_bound!(lambda, base_field, graph, workspace;
            max_inner, history, gradient_tol, deadline, accept_candidate,
            acceptance_gradient_limit=2feasibility_tol)
        total_inner += inner.iterations
        total_evaluations += inner.evaluations
        inner_cg = hasproperty(inner, :cg_iterations) ? inner.cg_iterations : 0
        inner_hvp = hasproperty(inner, :hessian_products) ? inner.hessian_products : 0
        inner_sweeps = hasproperty(inner, :coordinate_sweeps) ? inner.coordinate_sweeps : 0
        inner_roots = hasproperty(inner, :coordinate_root_iterations) ?
            inner.coordinate_root_iterations : 0
        inner_messages = hasproperty(inner, :coordinate_check_messages) ?
            inner.coordinate_check_messages : 0
        total_cg += inner_cg
        total_hessian_products += inner_hvp
        total_coordinate_sweeps += inner_sweeps
        total_coordinate_roots += inner_roots
        total_coordinate_messages += inner_messages
        # workspace may hold a rejected line-search point at a time-limit
        # exit; reconstruct only the last retained multiplier iterate.
        scratch_grad = zeros(length(lambda))
        if hasproperty(inner,:materialized_at_lambda) && inner.materialized_at_lambda
            copyto!(scratch_grad,inner.final_gradient)
        else
            dual_value_gradient!(scratch_grad, lambda, base_field, graph, workspace)
        end
        new_bits = hcat(exp.(workspace.log_plus), exp.(workspace.log_minus))
        new_checks = pattern_beliefs(workspace.probabilities, graph)
        diag = belief_diagnostics(new_bits, new_checks, graph)
        new_value = bethe_objective(channel_llr, new_bits, new_checks, graph;
                                    penalty_beta=beta)
        new_bound = upper_bound(channel_llr, new_bits, new_checks, reference_log, graph;
                                penalty_beta=beta)
        new_penalty = penalty_value(new_bits, beta)
        mean_change = maximum(abs.(workspace.means .- means))
        # A small mean change alone is not a stationarity certificate when
        # tanh is saturated. The normalized-bit KKT residual is the change
        # of the degree-weighted half-logit and penalty field in the tangent.
        tangent_change = graph.degrees .*
            ((workspace.log_plus .- workspace.log_minus) .-
             (reference_log[:, 1] .- reference_log[:, 2])) ./ 2
        if beta != 0
            tangent_change .+= beta .* (exp.(reference_log[:, 2]) .- new_bits[:, 2])
        end
        stationarity_residual = maximum(abs, tangent_change)
        feasible, decreases = outer_acceptance(diag, new_value, new_bound,
            old_bound, value, feasibility_tol)
        eligible = inner.status == :converged || (acceptance_mode == :feasible_decrease &&
            inner.status in (:sufficient_decrease, :iteration_limit))
        within_time = time() < deadline
        accepted = eligible && feasible && decreases && within_time
        state_nonuniform = maximum(abs, workspace.means) > 1e-12
        hard = BitVector(workspace.means .< 0)
        syndrome = state_nonuniform ? syndrome_weight(hard, graph) : -1
        push!(trace, (outer=outer, accepted=accepted, objective=new_value,
            bethe_value=new_value-new_penalty, penalty_value=new_penalty,
            upper_bound=new_bound, prior_upper_bound=old_bound,
            residual=diag.residual, normalization_error=diag.normalization_error,
            min_probability=diag.min_probability, max_probability=diag.max_probability,
            mean_change=mean_change, gradient_norm=maximum(abs, scratch_grad),
            stationarity_residual=stationarity_residual,
            inner_iterations=inner.iterations, dual_evaluations=inner.evaluations,
            cg_iterations=inner_cg, hessian_products=inner_hvp,
            coordinate_sweeps=inner_sweeps,
            coordinate_root_iterations=inner_roots,
            coordinate_check_messages=inner_messages,
            inner_status=inner.status, syndrome=syndrome,
            has_nonuniform_state=state_nonuniform, elapsed_s=time()-started))
        if !accepted
            status = if !within_time
                :time_limit
            elseif !eligible
                inner.status == :iteration_limit ? :inner_limit : inner.status
            elseif !feasible
                :infeasible
            else
                :nonmonotone
            end
            break
        end
        accepted_outer += 1
        nonuniform |= state_nonuniform
        numerical_valid = true
        bits = new_bits
        checks = new_checks
        means = copy(workspace.means)
        reference_log = hcat(workspace.log_plus, workspace.log_minus)
        value = new_value
        last_diagnostics = diag
        copyto!(accepted_lambda, lambda)
        store_states && push!(states, (outer=outer, means=copy(means),
            bit_probabilities=copy(bits), check_probabilities=deepcopy(checks),
            multipliers=copy(lambda)))
        if stop_on_valid && state_nonuniform && syndrome == 0
            status = :parity_valid
            break
        end
        if stationary_inner(maximum(abs, scratch_grad), stationarity_residual, gradient_tol)
            converged = true
            status = :stationary
            break
        end
    end
    usable_output = numerical_valid && nonuniform &&
        !(status in (:time_limit, :inner_limit, :line_search_failed, :nonfinite,
                      :infeasible, :nonmonotone, :linear_solve_failed))
    hard_bits = usable_output ? BitVector(means .< 0) : nothing
    (; hard_bits, means, bit_probabilities=bits, check_probabilities=checks,
       log_probabilities=reference_log, multipliers=accepted_lambda, status,
       converged, numerical_valid, usable_output,
       has_nonuniform_accepted_state=nonuniform, accepted_outer,
       inner_iterations=total_inner, dual_evaluations=total_evaluations,
       inner_solver, cg_iterations=total_cg, hessian_products=total_hessian_products,
       coordinate_sweeps=total_coordinate_sweeps,
       coordinate_root_iterations=total_coordinate_roots,
       coordinate_check_messages=total_coordinate_messages,
       objective=value, bethe_value=value-penalty_value(bits, beta),
       penalty_value=penalty_value(bits, beta), penalty_beta=beta,
       residual=last_diagnostics.residual,
       stationarity_residual=last(trace).stationarity_residual,
       normalization_error=last_diagnostics.normalization_error,
       min_probability=last_diagnostics.min_probability,
       max_probability=last_diagnostics.max_probability,
       trace, states, elapsed_s=time()-started,
       bp_calls=0, minsum_calls=0)
end

end # module

