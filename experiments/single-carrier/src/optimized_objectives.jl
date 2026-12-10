# Allocation-specialized methods for this package's solve-owned problem type.
# Numerical loops are adapted from vendor/daria/runtime/src/current_routemap/
# joint_cbz_coordinate_admm.jl and joint_cbz_robust_admm.jl. The copied upstream
# files remain unchanged. Scratch storage belongs to one decode invocation.
struct SCProblem{P<:NamedTuple}
    raw::P
    symbols::Vector{Vector{ComplexF64}}
    energy::Vector{Float64}
    active::BitVector
    temporal_pairs::Vector{Vector{Tuple{Int,Int}}}
    channel_solution::Vector{ComplexF64}
    channel_residual::Vector{ComplexF64}
    bit_pattern::Base.RefValue{Union{Nothing,BitPatternCache}}
    channel_numeric::Base.RefValue{Any}
    causal_geometry::Base.RefValue{Bool}
    parity_graph::Union{Nothing,IrisBPGraphStorage}
    daria_weights::Vector{Float64}
end

@inline function Base.getproperty(problem::SCProblem, name::Symbol)
    if name === :raw || name === :symbols || name === :energy ||
       name === :active || name === :temporal_pairs ||
       name === :channel_solution || name === :channel_residual || name === :bit_pattern ||
       name === :channel_numeric || name === :causal_geometry ||
       name === :parity_graph || name === :daria_weights
        return getfield(problem, name)
    end
    getproperty(getfield(problem, :raw), name)
end

Base.propertynames(problem::SCProblem, private::Bool=false) =
    (fieldnames(typeof(problem))..., propertynames(getfield(problem, :raw), private)...)

function optimized_problem(raw::NamedTuple; parity_graph=nothing)
    symbols = [similar(local_problem.fixed_symbols) for local_problem in raw.locals]
    energy = zeros(Float64, JR.rows_count(raw))
    active = JR.active_rows(raw)
    temporal_pairs = [JT.coupled_indices(raw, s) for s in 1:JT.pair_count(raw)]
    SCProblem(raw, symbols, energy, active, temporal_pairs,
        ComplexF64[], ComplexF64[],Ref{Union{Nothing,BitPatternCache}}(nothing),
        Ref{Any}(nothing), Ref(false), parity_graph, Float64[])
end

# These index lists are fixed by the observation map and consumed read-only by
# the native temporal objective and channel cache.
JT.coupled_indices(problem::SCProblem, s::Int) = problem.temporal_pairs[s]

function JC.objective(problem::SCProblem, state::JC.State, plan::JC.Plan=JC.prepare(problem);
                   config::JC.Config=JC.Config(), augmented::Bool=true)
    JC._validate(config)
    size(state.C) == size(problem.C0) && length(state.b) == problem.nbits ||
        throw(DimensionMismatch("state differs from the joint-CZ problem"))
    plan.parity.nbits == problem.nbits || throw(DimensionMismatch(
        "parity plan differs from the joint-CZ problem"))
    all(isfinite, state.C) && all(isfinite, state.b) ||
        throw(ArgumentError("finite channel and bit state required"))

    physical = 0.0
    expected_variance = 0.0
    anchor = 0.0
    smoothness = 0.0
    # The robust objective consumes these same observation moments. Keep its
    # unscaled variance reduction separate so both objectives retain the native
    # arithmetic order while sharing the prediction and symbol pass.
    energy = problem.energy
    fill!(energy, 0.0)
    observation_count = size(problem.y, 1)
    variance_weight = Float64(config.expected_variance_weight)
    response_count = size(state.C, 1)
    response_plane = response_count * size(state.C, 2)
    for (symbol, local_problem) in enumerate(problem.locals)
        symbols = RC._joint_cz_symbols!(problem.symbols[symbol], local_problem, state.x)
        # Keep the physical likelihood unnormalized so beta*sum(b*(1-b))
        # has the same per-bit scale as the registered AWGN objective.
        scale = 1.0 / problem.variances[symbol]
        smooth_scale = scale * config.channel_smoothness_weight
        symbol_offset = (symbol - 1) * response_plane
        @inbounds for carrier in local_problem.active
            column_offset = symbol_offset + (carrier - 1) * response_count
            neighbor_offset = (carrier - 1) * response_count
            prediction = zero(ComplexF64)
            for response_slot in axes(state.C, 1)
                neighbor = local_problem.neighbor_idx[
                    neighbor_offset + response_slot]
                neighbor == 0 || (prediction +=
                    state.C[column_offset + response_slot] * symbols[neighbor])
            end
            residual = prediction - problem.y[carrier, symbol]
            physical += scale * abs2(residual)
            variance_term = 0.0
            for response_slot in axes(state.C, 1)
                neighbor = local_problem.neighbor_idx[
                    neighbor_offset + response_slot]
                neighbor == 0 && continue
                response_index = column_offset + response_slot
                response = state.C[response_index]
                delta = response - problem.C0[response_index]
                anchor += scale * config.channel_anchor_weight * abs2(delta)
                tone = local_problem.symbol_slots[neighbor]
                if tone > 0
                    variance = RC._joint_cz_expected_qpsk_variance(
                        symbols[neighbor])
                    expected_variance += scale *
                        config.expected_variance_weight * abs2(response) *
                        variance
                    variance_term += variance_weight * abs2(response) * variance
                end
            end
            energy[JC._row_index(observation_count, symbol, carrier)] = scale *
                (abs2(residual) + variance_term)
        end
        @inbounds for (left_slot, right_slot) in local_problem.smooth_edges
            left = local_problem.active[left_slot]
            right = local_problem.active[right_slot]
            left_offset = (left - 1) * response_count
            right_offset = (right - 1) * response_count
            for response_slot in axes(state.C, 1)
                local_problem.neighbor_idx[left_offset + response_slot] > 0 &&
                    local_problem.neighbor_idx[right_offset + response_slot] > 0 ||
                    continue
                left_index = symbol_offset + left_offset + response_slot
                right_index = symbol_offset + right_offset + response_slot
                delta = (state.C[right_index] - problem.C0[right_index]) -
                        (state.C[left_index] - problem.C0[left_index])
                smoothness += smooth_scale * abs2(delta)
            end
        end
    end

    binary = 0.0
    @inbounds for bit in eachindex(state.b)
        problem.fixed[bit] ||
            (binary += config.beta * state.b[bit] * (1.0 - state.b[bit]))
    end
    consensus = 0.0
    if augmented
        @inbounds for edge in eachindex(plan.parity.variables)
            bit = plan.parity.variables[edge]
            residual = state.b[bit] - state.parity.z[edge] +
                state.parity.dual[edge]
            consensus += 0.5 * config.rho * residual^2
        end
    end
    terms = (; physical, expected_variance, anchor, smoothness, binary,
        consensus, scaled_dual_constant_omitted=augmented)
    (; loss=physical + expected_variance + anchor + smoothness + binary +
        consensus, terms)
end

function JR.observation_energies!(E::Vector{Float64}, problem::SCProblem, C, x, expected_variance_weight::Real)
    length(E) == JR.rows_count(problem) || throw(DimensionMismatch(
        "energy vector differs from the observation count"))
    size(C) == size(problem.C0) || throw(DimensionMismatch("channel shape differs"))
    fill!(E, 0.0)
    N = size(problem.y, 1)
    w_ev = Float64(expected_variance_weight)
    for (symbol, local_problem) in enumerate(problem.locals)
        symbols = RC._joint_cz_symbols!(problem.symbols[symbol], local_problem, x)
        scale = 1.0 / problem.variances[symbol]
        @inbounds for carrier in local_problem.active
            prediction = zero(ComplexF64)
            variance_term = 0.0
            for response_slot in axes(C, 1)
                neighbor = local_problem.neighbor_idx[response_slot, carrier]
                neighbor == 0 && continue
                response = C[response_slot, carrier, symbol]
                prediction += response * symbols[neighbor]
                tone = local_problem.symbol_slots[neighbor]
                tone == 0 && continue
                variance_term += w_ev * abs2(response) *
                    RC._joint_cz_expected_qpsk_variance(symbols[neighbor])
            end
            E[JC._row_index(N, symbol, carrier)] = scale *
                (abs2(prediction - problem.y[carrier, symbol]) + variance_term)
        end
    end
    E
end

# Preserve JR.weights' row order and scalar arithmetic, while objectives need
# only E and scalar statistics rather than a newly allocated weight vector.
function _objective_weight_stats!(problem::SCProblem, state::JC.State,
                                  config::JR.RobustConfig)
    JR.observation_energies!(problem.energy, problem, state.C, state.x,
        config.jc.expected_variance_weight)
    _objective_weight_stats(problem, config)
end

# Called only after the coordinate objective filled the shared energy vector.
function _objective_weight_stats(problem::SCProblem, config::JR.RobustConfig)
    E = problem.energy
    active = problem.active
    total = 0.0
    minimum_weight = 1.0
    below_half = 0
    count_active = 0
    @inbounds for row in eachindex(E)
        active[row] || continue
        weight = JR.huber_weight(E[row], config.delta)
        total += weight
        minimum_weight = min(minimum_weight, weight)
        below_half += weight < 0.5
        count_active += 1
    end
    (; E, active,
       weight_mean=count_active == 0 ? 1.0 : total / count_active,
       weight_min=minimum_weight, weights_below_half=below_half,
       active_observations=count_active)
end

# Internal stage weights own a distinct buffer from the objective's energies.
# A stage may overwrite energies while its weights remain frozen; the next
# stage replaces the weights only after the preceding stage has finished.
# Public JR.weights keeps its independently owned return values unchanged.
function _solve_weights!(problem::SCProblem, state::JC.State,
                          config::JR.RobustConfig; energy_ready::Bool=false)
    energy_ready || JR.observation_energies!(problem.energy, problem,
        state.C, state.x, config.jc.expected_variance_weight)
    E = problem.energy
    w = problem.daria_weights
    resize!(w, length(E))
    fill!(w, 1.0)
    active = problem.active
    total = 0.0
    minimum_weight = 1.0
    below_half = 0
    count_active = 0
    @inbounds for row in eachindex(E)
        active[row] || continue
        w[row] = JR.huber_weight(E[row], config.delta)
        total += w[row]
        minimum_weight = min(minimum_weight, w[row])
        below_half += w[row] < 0.5
        count_active += 1
    end
    (; w, E, active,
       weight_mean=count_active == 0 ? 1.0 : total / count_active,
       weight_min=minimum_weight, weights_below_half=below_half,
       active_observations=count_active)
end

# The eliminated weight and robust fit contain the same square root. Compute
# it once per row, while retaining each scalar reduction's original row order.
function _objective_fit_stats(problem::SCProblem, config::JR.RobustConfig,
                               quadratic_fit::Float64)
    E = problem.energy
    active = problem.active
    total = 0.0
    minimum_weight = 1.0
    below_half = 0
    count_active = 0
    robust_fit = isinf(config.delta) ? quadratic_fit : 0.0
    if isinf(config.delta)
        @inbounds for row in eachindex(E)
            active[row] || continue
            weight = 1.0
            total += weight
            minimum_weight = min(minimum_weight, weight)
            below_half += weight < 0.5
            count_active += 1
        end
    else
        delta_squared = Float64(config.delta)^2
        @inbounds for row in eachindex(E)
            active[row] || continue
            root = sqrt(1.0 + Float64(E[row]) / delta_squared)
            weight = 1.0 / root
            total += weight
            minimum_weight = min(minimum_weight, weight)
            below_half += weight < 0.5
            count_active += 1
            robust_fit += 2.0 * Float64(E[row]) / (1.0 + root)
        end
    end
    (; robust_fit,
       weight_mean=count_active == 0 ? 1.0 : total / count_active,
       weight_min=minimum_weight, weights_below_half=below_half)
end

function JR.objective(problem::SCProblem, state::JC.State, plan::JC.Plan=JC.prepare(problem);
                   config::JR.RobustConfig, augmented::Bool=true)
    base = JC.objective(problem, state, plan; config=config.jc, augmented)
    terms = base.terms
    quadratic_fit = terms.physical + terms.expected_variance
    stats = _objective_fit_stats(problem, config, quadratic_fit)
    robust_fit = stats.robust_fit
    loss = robust_fit + terms.anchor + terms.smoothness + terms.binary + terms.consensus
    (; loss, terms=merge(terms, (; robust_fit, quadratic_fit, delta=config.delta,
        weight_mean=stats.weight_mean, weight_min=stats.weight_min,
        weights_below_half=stats.weights_below_half)))
end

function JR.surrogate(problem::SCProblem, state::JC.State, plan::JC.Plan, w::AbstractVector{<:Real};
                   config::JR.RobustConfig, augmented::Bool=true)
    base = JC.objective(problem, state, plan; config=config.jc, augmented)
    E = problem.energy
    active = problem.active
    fit = 0.0
    @inbounds for row in eachindex(E)
        active[row] || continue
        fit += w[row] * E[row] + JR.huber_dual(w[row], config.delta)
    end
    fit + base.terms.anchor + base.terms.smoothness + base.terms.binary + base.terms.consensus
end
