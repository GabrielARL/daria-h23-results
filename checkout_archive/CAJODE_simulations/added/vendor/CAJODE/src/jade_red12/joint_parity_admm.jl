module JointParityADMM

using LinearAlgebra
using Statistics
import JadeJcade

const Core = JadeJcade.ReceiverCore

export ParityPlan, ParityState, prepare, project_even!, initialize,
       augmented_evaluate, consensus_update!, solve, candidate, payload_metrics!

"""Flat Tanner-graph storage for exact check-local parity-polytope projections."""
struct ParityPlan
    nbits::Int
    offsets::Vector{Int}
    variables::Vector{Int}
    degrees::Vector{Int}
    edge_count::Int
    max_degree::Int
end

"""Persistent scaled-dual consensus state for one CFO/temperature branch."""
mutable struct ParityState
    q::Vector{Float64}
    z::Vector{Float64}
    dual::Vector{Float64}
    projection_input::Vector{Float64}
    projection_output::Vector{Float64}
    signs::Vector{Int8}
    variable_accumulator::Vector{Float64}
    hard::BitVector
    total_updates::Int
    projection_calls::Int
    violated_facets::Int
    bisection_steps::Int
end

function prepare(checks, nbits::Integer)
    n = Int(nbits)
    n > 0 || throw(ArgumentError("codeword length must be positive"))
    offsets = Vector{Int}(undef, length(checks) + 1)
    offsets[1] = 1
    variables = Int[]
    degrees = zeros(Int, n)
    max_degree = 0
    for (check_index, check) in enumerate(checks)
        isempty(check) && throw(ArgumentError("parity checks must not be empty"))
        length(unique(check)) == length(check) ||
            throw(ArgumentError("a parity check contains a repeated variable"))
        max_degree = max(max_degree, length(check))
        for source_bit in check
            bit = Int(source_bit)
            1 <= bit <= n ||
                throw(ArgumentError("parity variable lies outside the codeword"))
            push!(variables, bit)
            degrees[bit] += 1
        end
        offsets[check_index + 1] = length(variables) + 1
    end
    all(>(0), degrees) ||
        throw(ArgumentError("every code bit must participate in a parity check"))
    ParityPlan(n, offsets, variables, degrees, length(variables), max_degree)
end

function _project_even_segment!(out, input, signs, first_edge::Int,
                                last_edge::Int)
    degree = last_edge - first_edge + 1
    degree > 0 || throw(DimensionMismatch("parity checks must not be empty"))
    positive = 0
    closest_edge = first_edge
    closest_distance = Inf
    @inbounds for edge in first_edge:last_edge
        value = input[edge]
        isfinite(value) || throw(ArgumentError("finite projection input required"))
        clipped = clamp(value, 0.0, 1.0)
        out[edge] = clipped
        signs[edge] = clipped > 0.5 ? Int8(1) : Int8(-1)
        positive += signs[edge] == 1
        distance = abs(clipped - 0.5)
        if distance < closest_distance
            closest_distance = distance
            closest_edge = edge
        end
    end
    if degree == 1
        out[first_edge] = 0.0
        return (violated=false, bisection_steps=0)
    end

    # The cut-search theorem for the parity polytope reduces Euclidean
    # projection to the single odd-cardinality forbidden-set inequality
    # selected by the clipped point.
    if iseven(positive)
        signs[closest_edge] = -signs[closest_edge]
        positive += signs[closest_edge] == 1 ? 1 : -1
    end
    bound = positive - 1
    violation = -Float64(bound)
    @inbounds for edge in first_edge:last_edge
        violation += signs[edge] * out[edge]
    end
    violation <= 0.0 && return (violated=false, bisection_steps=0)

    low = 0.0
    high = 1.0
    while true
        residual = -Float64(bound)
        @inbounds for edge in first_edge:last_edge
            residual += signs[edge] *
                clamp(input[edge] - high * signs[edge], 0.0, 1.0)
        end
        residual <= 0.0 && break
        high *= 2
        isfinite(high) || throw(ArgumentError("projection multiplier overflow"))
    end
    for _ in 1:52
        multiplier = (low + high) / 2
        residual = -Float64(bound)
        @inbounds for edge in first_edge:last_edge
            residual += signs[edge] *
                clamp(input[edge] - multiplier * signs[edge], 0.0, 1.0)
        end
        if residual > 0.0
            low = multiplier
        else
            high = multiplier
        end
    end
    multiplier = (low + high) / 2
    @inbounds for edge in first_edge:last_edge
        out[edge] = clamp(input[edge] - multiplier * signs[edge], 0.0, 1.0)
    end
    (violated=true, bisection_steps=52)
end

"""Project a vector exactly onto the convex hull of even-parity binary words."""
function project_even!(out::AbstractVector{Float64},
                       input::AbstractVector{Float64},
                       signs::AbstractVector{Int8})
    length(input) == length(out) == length(signs) && !isempty(input) ||
        throw(DimensionMismatch("projection workspace dimensions differ"))
    Base.mightalias(out, input) &&
        throw(ArgumentError("projection input and output must not alias"))
    _project_even_segment!(out, input, signs, firstindex(input), lastindex(input))
    out
end

function _set_q!(state::ParityState, x, fixed_mask, fixed_bits)
    length(x) == length(state.q) == length(fixed_mask) == length(fixed_bits) ||
        throw(DimensionMismatch("bit and fixed-coordinate vectors differ"))
    @inbounds for bit in eachindex(state.q)
        state.q[bit] = fixed_mask[bit] ? Float64(fixed_bits[bit]) :
            clamp((1.0 - Float64(x[bit])) / 2, 0.0, 1.0)
        state.hard[bit] = state.q[bit] > 0.5
        fixed_mask[bit] && (state.hard[bit] = fixed_bits[bit])
    end
    state
end

function initialize(plan::ParityPlan, x, fixed_mask=falses(plan.nbits),
                    fixed_bits=falses(plan.nbits))
    length(x) == plan.nbits ||
        throw(DimensionMismatch("initial bit state differs from the code"))
    length(fixed_mask) == plan.nbits == length(fixed_bits) ||
        throw(DimensionMismatch("fixed-bit vectors differ from the code"))
    @inbounds for check in 1:length(plan.offsets)-1
        all_fixed = true
        parity = false
        for edge in plan.offsets[check]:plan.offsets[check + 1]-1
            bit = plan.variables[edge]
            all_fixed &= fixed_mask[bit]
            fixed_mask[bit] && (parity = xor(parity, fixed_bits[bit]))
        end
        all_fixed && parity && throw(ArgumentError(
            "fixed bits violate parity check $check"))
    end
    state = ParityState(
        zeros(Float64, plan.nbits),
        zeros(Float64, plan.edge_count),
        zeros(Float64, plan.edge_count),
        zeros(Float64, plan.edge_count),
        zeros(Float64, plan.edge_count),
        zeros(Int8, plan.edge_count),
        zeros(Float64, plan.nbits),
        falses(plan.nbits), 0, 0, 0, 0)
    _set_q!(state, x, fixed_mask, fixed_bits)
    @inbounds for check in 1:length(plan.offsets)-1
        first_edge = plan.offsets[check]
        last_edge = plan.offsets[check + 1] - 1
        for edge in first_edge:last_edge
            state.projection_input[edge] = state.q[plan.variables[edge]]
        end
        projection = _project_even_segment!(state.z, state.projection_input,
            state.signs, first_edge, last_edge)
        state.projection_calls += 1
        state.violated_facets += projection.violated
        state.bisection_steps += projection.bisection_steps
    end
    state
end

function _augmented_evaluate!(problem, solver_state, parity_plan::ParityPlan,
                              parity_state::ParityState, rho::Float64,
                              workspace)
    isfinite(rho) && rho > 0 ||
        throw(ArgumentError("rho must be positive and finite"))
    length(solver_state.x) == parity_plan.nbits == problem.nbits ||
        throw(DimensionMismatch("solver state differs from the parity graph"))
    base = Core._joint_cz_objective_gradient_curvature(
        problem, solver_state, workspace)
    gx = base.gradient.x
    hx = base.curvature.x
    scale = rho / problem.nbits
    squared_residual = 0.0
    @inbounds for edge in eachindex(parity_plan.variables)
        bit = parity_plan.variables[edge]
        q = (1.0 - solver_state.x[bit]) / 2
        residual = q - parity_state.z[edge] + parity_state.dual[edge]
        squared_residual += residual * residual
        if !problem.fixed[bit]
            gx[bit] -= 0.5 * scale * residual
            hx[bit] += 0.25 * scale
        end
    end
    @inbounds for bit in eachindex(problem.fixed)
        problem.fixed[bit] && (gx[bit] = 0.0)
    end
    quadratic = 0.5 * scale * squared_residual
    terms = merge(base.terms, (; consensus_quadratic=quadratic,
        scaled_dual_constant_omitted=true))
    (; loss=base.loss + quadratic,
       gradient=(; C=base.gradient.C, x=gx),
       curvature=(; C=base.curvature.C, x=hx), terms)
end

"""Evaluate one frozen-dual augmented objective for gradient verification."""
function augmented_evaluate(problem, solver_state, parity_plan::ParityPlan,
                            parity_state::ParityState; rho::Real)
    workspace = Core._joint_cz_objective_workspace(problem, solver_state)
    _augmented_evaluate!(problem, solver_state, parity_plan, parity_state,
        Float64(rho), workspace)
end

function consensus_update!(plan::ParityPlan, state::ParityState, x,
                           fixed_mask=falses(plan.nbits),
                           fixed_bits=falses(plan.nbits); rho::Real)
    isfinite(rho) && rho > 0 ||
        throw(ArgumentError("rho must be positive and finite"))
    _set_q!(state, x, fixed_mask, fixed_bits)
    fill!(state.variable_accumulator, 0.0)
    primal_squared = 0.0
    @inbounds for check in 1:length(plan.offsets)-1
        first_edge = plan.offsets[check]
        last_edge = plan.offsets[check + 1] - 1
        for edge in first_edge:last_edge
            bit = plan.variables[edge]
            state.projection_input[edge] = state.q[bit] + state.dual[edge]
        end
        projection = _project_even_segment!(state.projection_output,
            state.projection_input, state.signs, first_edge, last_edge)
        state.projection_calls += 1
        state.violated_facets += projection.violated
        state.bisection_steps += projection.bisection_steps
        for edge in first_edge:last_edge
            bit = plan.variables[edge]
            projected = state.projection_output[edge]
            state.variable_accumulator[bit] += projected - state.z[edge]
            state.z[edge] = projected
            residual = state.q[bit] - projected
            state.dual[edge] += residual
            primal_squared += residual * residual
        end
    end
    state.total_updates += 1
    primal_rms = sqrt(primal_squared / plan.edge_count)
    dual_rms = Float64(rho) *
        sqrt(sum(abs2, state.variable_accumulator) / plan.nbits)
    free_count = count(!, fixed_mask)
    integrality_squared = 0.0
    integrality_max = 0.0
    @inbounds for bit in eachindex(state.q)
        fixed_mask[bit] && continue
        distance = min(state.q[bit], 1.0 - state.q[bit])
        integrality_squared += distance * distance
        integrality_max = max(integrality_max, distance)
    end
    integrality_rms = free_count == 0 ? 0.0 :
        sqrt(integrality_squared / free_count)
    syndrome = _syndrome_weight(plan, state.hard)
    (; primal_rms, dual_rms, integrality_rms, integrality_max, syndrome,
       fixed_bits_valid=all(state.hard[fixed_mask] .== fixed_bits[fixed_mask]))
end

function _syndrome_weight(plan::ParityPlan, hard)
    syndrome = 0
    @inbounds for check in 1:length(plan.offsets)-1
        parity = false
        for edge in plan.offsets[check]:plan.offsets[check + 1]-1
            parity = xor(parity, hard[plan.variables[edge]])
        end
        syndrome += parity
    end
    syndrome
end

function _hard_record(problem, plan, parity_state, update)
    hard = copy(parity_state.hard)
    syndrome = _syndrome_weight(plan, hard)
    known_bits_valid = all(hard[problem.fixed] .==
        problem.fixed_bits[problem.fixed])
    metrics = ifelse.(hard, 1.0, -1.0)
    score = Core._joint_cz_candidate_score(problem, metrics)
    (; update, hard, syndrome, known_bits_valid, score,
       valid=syndrome == 0 && known_bits_valid)
end

_prefer_hard(candidate, current) =
    (!candidate.known_bits_valid, candidate.syndrome != 0,
     candidate.syndrome, candidate.score) <
    (!current.known_bits_valid, current.syndrome != 0,
     current.syndrome, current.score)

function _gradient_block!(problem, solver_state, parity_plan, parity_state,
                          rho, steps, initial_step, max_backtracks,
                          current_workspace, trial_workspace, trial_state,
                          direction, deltaC, deltax)
    current = _augmented_evaluate!(problem, solver_state, parity_plan,
        parity_state, rho, current_workspace)
    history = [current.loss]
    step_sizes = Float64[]
    directional_derivatives = Float64[]
    status = :steps_completed
    state = solver_state
    for _ in 1:steps
        Core._joint_cz_scaled_direction!(direction, current.gradient,
            current.curvature.C, current.curvature.x)
        problem.m.projected_gradient_update_response || fill!(direction.C, 0)
        problem.m.projected_gradient_update_bits || fill!(direction.x, 0)
        directional = 2real(dot(current.gradient.C, direction.C)) +
            dot(current.gradient.x, direction.x)
        if !(isfinite(directional) && directional < 0)
            status = :stationary
            break
        end
        accepted = false
        for backtrack in 0:max_backtracks
            step = initial_step * 0.5^backtrack
            Core._joint_cz_trial!(trial_state, state, direction, step)
            @inbounds for bit in eachindex(problem.fixed)
                problem.fixed[bit] &&
                    (trial_state.x[bit] = Core._pm(problem.fixed_bits[bit]))
            end
            trial = _augmented_evaluate!(problem, trial_state, parity_plan,
                parity_state, rho, trial_workspace)
            if isfinite(trial.loss) && trial.loss < current.loss
                push!(directional_derivatives,
                    Core._joint_cz_directional_derivative!(deltaC, deltax,
                        current.gradient, trial_state, state))
                push!(step_sizes, step)
                state, trial_state = trial_state, state
                current_workspace, trial_workspace =
                    trial_workspace, current_workspace
                current = trial
                push!(history, current.loss)
                accepted = true
                break
            end
        end
        if !accepted
            status = :line_search_stalled
            break
        end
    end
    (; state, trial_state, current_workspace, trial_workspace,
       trace=(; objective_history=history, step_sizes,
           directional_derivatives, accepted_steps=length(history)-1,
           steps_requested=steps, status))
end

"""
Run nonconvex joint received-signal/parity-polytope ADMM. The check-local
variables and scaled duals persist across every bounded consensus update.
"""
function solve(problem, initial;
               plan::ParityPlan=prepare(problem.code.check_vars, problem.nbits),
               rho::Real=problem.m.lagrangian_penalty,
               outer_steps::Integer=problem.m.iterative_refinement_rounds,
               consensus_updates_per_round::Integer=4,
               gradient_steps_per_round::Integer=problem.m.projected_gradient_steps,
               initial_step::Real=problem.m.projected_gradient_step_size,
               max_backtracks::Integer=16)
    outer_steps >= 1 || throw(ArgumentError("outer_steps must be positive"))
    consensus_updates_per_round >= 1 ||
        throw(ArgumentError("consensus_updates_per_round must be positive"))
    gradient_steps_per_round >= consensus_updates_per_round ||
        throw(ArgumentError("each consensus update requires a gradient step"))
    isfinite(rho) && rho > 0 ||
        throw(ArgumentError("rho must be positive and finite"))
    isfinite(initial_step) && initial_step > 0 ||
        throw(ArgumentError("initial_step must be positive and finite"))
    max_backtracks >= 0 ||
        throw(ArgumentError("max_backtracks must be nonnegative"))
    Core._soft_minsum_validate_state(problem, initial)
    plan.nbits == problem.nbits ||
        throw(DimensionMismatch("parity plan differs from the problem"))

    state = (C=copy(initial.C), x=clamp.(initial.x, -1.0, 1.0))
    state.x[problem.fixed] .= Core._pm.(problem.fixed_bits[problem.fixed])
    feasible_initial = (C=copy(state.C), x=copy(state.x))
    parity = initialize(plan, state.x, problem.fixed, problem.fixed_bits)
    initial_record = _hard_record(problem, plan, parity, 0)
    best_record = initial_record
    best_word = copy(initial_record.hard)

    trial_state = (C=similar(state.C), x=similar(state.x))
    current_workspace = Core._joint_cz_objective_workspace(problem, state)
    trial_workspace = Core._joint_cz_objective_workspace(problem, state)
    direction = (C=similar(state.C), x=similar(state.x))
    deltaC, deltax = similar(state.C), similar(state.x)
    update_traces = NamedTuple[]
    accepted_steps = 0
    quotient, remainder = divrem(Int(gradient_steps_per_round),
                                 Int(consensus_updates_per_round))

    for outer in 1:Int(outer_steps)
        for local_update in 1:Int(consensus_updates_per_round)
            gradient_steps = quotient + (local_update <= remainder)
            block = _gradient_block!(problem, state, plan, parity,
                Float64(rho), gradient_steps, Float64(initial_step),
                Int(max_backtracks), current_workspace, trial_workspace,
                trial_state, direction, deltaC, deltax)
            state, trial_state = block.state, block.trial_state
            current_workspace, trial_workspace =
                block.current_workspace, block.trial_workspace
            consensus = consensus_update!(plan, parity, state.x,
                problem.fixed, problem.fixed_bits; rho)
            record = _hard_record(problem, plan, parity, parity.total_updates)
            if _prefer_hard(record, best_record)
                best_record = record
                best_word = copy(record.hard)
            end
            accepted_steps += block.trace.accepted_steps
            push!(update_traces, (; outer_round=outer,
                update_in_round=local_update, gradient_steps,
                block.trace..., consensus..., hard_score=record.score,
                hard_valid=record.valid))
        end
    end

    response_change = norm(state.C - feasible_initial.C)
    bit_rms_change = sqrt(mean(abs2, state.x - feasible_initial.x))
    current_record = _hard_record(problem, plan, parity, parity.total_updates)
    trace = (; rho=Float64(rho), outer_steps_requested=Int(outer_steps),
        consensus_updates_per_round=Int(consensus_updates_per_round),
        gradient_steps_per_round=Int(gradient_steps_per_round),
        gradient_steps_requested=Int(outer_steps)*Int(gradient_steps_per_round),
        consensus_updates=parity.total_updates,
        state_initializations=1, persistent_state=true,
        projection_calls=parity.projection_calls,
        violated_facets=parity.violated_facets,
        bisection_steps=parity.bisection_steps,
        parity_checks=length(plan.offsets)-1, tanner_edges=plan.edge_count,
        accepted_steps, response_change, bit_rms_change,
        initial_hard_syndrome=initial_record.syndrome,
        current_hard_syndrome=current_record.syndrome,
        retained_hard_syndrome=best_record.syndrome,
        retained_hard_update=best_record.update,
        retained_hard_valid=best_record.valid,
        current_hard_valid=current_record.valid,
        update_traces,
        convex_lp_certificate=false,
        nonconvex_joint_received_signal_objective=true,
        exact_local_parity_projections=true)
    (; state, parity, best_word, best_record, current_record, trace)
end

function _audit_is_zero(audit)
    all(name -> name === :strategy || iszero(getfield(audit, name)),
        fieldnames(typeof(audit)))
end

"""Run the experimental joint parity-polytope solver through matched CFO search."""
function candidate(modem, code, layouts, observations;
                   rho::Real=modem.lagrangian_penalty,
                   outer_steps::Integer=modem.iterative_refinement_rounds,
                   consensus_updates_per_round::Integer=4,
                   gradient_steps_per_round::Integer=modem.projected_gradient_steps)
    modem.mode === :joint_cz ||
        throw(ArgumentError("joint parity ADMM currently supports joint-CZ only"))
    modem.decoder_feedback_adapter === nothing ||
        throw(ArgumentError("joint parity ADMM does not use a feedback adapter"))
    !modem.terminal_bp_decode ||
        throw(ArgumentError("joint parity ADMM does not use terminal BP"))
    previous_audit = modem.decoder_audit
    previous_audit === nothing ||
        throw(ArgumentError("nested receiver decoder audits are not supported"))
    audit = Core._SolverDecoderAudit(strategy=:joint_parity_polytope_admm)
    previous_parity = modem.parity_penalty_weight
    previous_binary = modem.binary_penalty_weight
    modem.decoder_audit = audit
    # Exact check-local parity polytopes replace the old polynomial parity
    # term. They do not enforce integrality: the LDPC fundamental polytope can
    # contain fractional pseudocodewords, so retain the matched binary
    # regularizer rather than silently treating local parity as a decoder.
    modem.parity_penalty_weight = 0.0
    try
        acquisition = Core._joint_cz_candidate_acquisition(
            modem, code, layouts, observations, Core._joint_cz_problem, nothing)
        zero_index = findfirst(item -> iszero(item.cfo), acquisition)
        zero_index === nothing &&
            throw(ArgumentError("joint parity ADMM requires a zero-CFO candidate"))
        order = sortperm(acquisition;
            by=item -> (item.pilot_score, abs(item.cfo), item.cfo))
        others = filter(!=(zero_index), order)
        retained_count = Int(modem.residual_cfo_keep_count)
        retained_count <= length(acquisition) ||
            throw(ArgumentError("retained CFO count exceeds acquisition candidates"))
        chosen = [zero_index; others[1:retained_count-1]]
        Core._joint_cz_release_unretained_spectra!(acquisition, chosen)
        reference_pilot_score = acquisition[zero_index].pilot_score
        plan = prepare(code.check_vars, code.n)
        records = NamedTuple[]
        branch_traces = NamedTuple[]
        optimized_indices = Int[]
        best = nothing

        for index in chosen
            acquired = acquisition[index]
            Core._joint_cz_pilot_screen_passes(acquired.pilot_score,
                reference_pilot_score, reference_pilot_score) || continue
            push!(optimized_indices, index)
            problem = Core._joint_cz_materialize_candidate(modem, code,
                layouts, observations, Core._joint_cz_problem, acquired)
            seed = Core._joint_cz_initial_state(problem, zeros(code.n))
            applied = clamp.(Core._joint_cz_channel_llrs(problem, seed),
                -Core._LLR_CLIP, Core._LLR_CLIP)
            Core._apply_inner_clamps!(modem, code, applied)
            for temperature_value in modem.relaxed_bit_initialization_temperatures
                temperature = Float64(temperature_value)
                initial = Core._joint_cz_initial_state(problem,
                    tanh.(applied ./ (2temperature)))
                result = solve(problem, initial; plan, rho, outer_steps,
                    consensus_updates_per_round, gradient_steps_per_round)
                word = result.best_word
                metrics = ifelse.(word, 1.0, -1.0)
                record = (; cfo_subcarriers=problem.cfo,
                    kind=:joint_parity_polytope_admm,
                    temperature, round=Int(outer_steps),
                    syndrome=result.best_record.syndrome,
                    known_bits_valid=result.best_record.known_bits_valid,
                    score=result.best_record.score,
                    pilot_score=problem.pilot_score,
                    valid=result.best_record.valid,
                    response_change=result.trace.response_change,
                    bit_rms_change=result.trace.bit_rms_change,
                    accepted_steps=result.trace.accepted_steps,
                    consensus_updates=result.trace.consensus_updates,
                    projection_calls=result.trace.projection_calls,
                    admissible=true, satisfies_seed_guard=false)
                push!(records, record)
                push!(branch_traces, (; cfo_subcarriers=problem.cfo,
                    temperature, result.trace...))
                if best === nothing || Core._joint_cz_gradient_prefer_candidate(
                        record, best.record)
                    best = (; metrics, problem, record, result,
                        index=length(records))
                end
            end
        end
        best === nothing && error(
            "joint parity ADMM has no candidate passing the pilot screen")
        _audit_is_zero(audit) ||
            error("joint parity ADMM invoked a BP or min-sum decoder path")
        selected = best
        total_updates = sum(trace.consensus_updates for trace in branch_traces)
        total_projections = sum(trace.projection_calls for trace in branch_traces)
        total_edges = sum(trace.tanner_edges * trace.consensus_updates
                          for trace in branch_traces)
        trace = (; mode=:joint_cz,
            joint_cz_algorithm=:projected_gradient,
            decoding_route=:experimental_joint_parity_polytope_admm,
            ldpc_scope=modem.ldpc_scope, ofdm_symbols=length(layouts),
            codewords=1, parameterization=:continuous_bipolar_bits,
            objective=:joint_received_signal_binary_regularized_parity_polytope_augmented_lagrangian,
            likelihood=:pilot_variance, noise_model=:full_fft_diagonal,
            ici_half_width=modem.joint_cz_ici_half_width,
            decoder_calls=0, decoder_iterations=0,
            external_bp_calls=0, total_bp_calls=0, terminal_bp_calls=0,
            total_minsum_calls=0, internal_normalized_minsum_calls=0,
            internal_normalized_minsum_sweeps=0,
            bp_free=true,
            message_passing=:persistent_parity_polytope_admm_consensus,
            output_source=:best_hard_word_observed_during_joint_admm,
            output_metric_representation=:unit_hard_decision_bit1_positive,
            output_codeword_syndrome=selected.record.syndrome,
            output_codeword_valid=selected.record.valid,
            output_known_bits_valid=selected.record.known_bits_valid,
            rho=Float64(rho), alpha=0.0,
            outer_steps=Int(outer_steps),
            consensus_updates_per_round=Int(consensus_updates_per_round),
            gradient_steps_per_round=Int(gradient_steps_per_round),
            persistent_state_within_branch=true,
            state_shared_across_branches=false,
            exact_local_parity_projections=true,
            convex_lp_certificate=false,
            nonconvex_joint_received_signal_objective=true,
            selection=:pilot_screen_then_syndrome_and_fixed_response_metric,
            initialization=:conditional_channel_likelihood,
            polynomial_parity_penalty_disabled=true,
            binary_integrality_penalty_disabled=false,
            binary_integrality_penalty_weight=Float64(previous_binary),
            reference_pilot_score, fallback_used=false,
            selected_candidate=selected.index,
            selected_kind=selected.record.kind,
            selected_cfo_subcarriers=selected.problem.cfo,
            selected_response_change=selected.record.response_change,
            selected_bit_rms_change=selected.record.bit_rms_change,
            selected_accepted_steps=selected.record.accepted_steps,
            returned_cfo=:shared_acquisition_only,
            pilot_variance=selected.problem.variances .*
                selected.problem.scales.^2,
            acquisition_candidates=[(; cfo_subcarriers=item.cfo,
                pilot_score=item.pilot_score, retained=i in chosen,
                pilot_screen_passed=Core._joint_cz_pilot_screen_passes(
                    item.pilot_score, reference_pilot_score,
                    reference_pilot_score), optimized=i in optimized_indices)
                for (i, item) in enumerate(acquisition)],
            candidates=records, rounds=branch_traces,
            accepted_steps=sum(record.accepted_steps for record in records),
            solver_candidates=length(records), parity_checks=length(code.check_vars),
            consensus_updates=total_updates,
            projection_calls=total_projections,
            consensus_edge_updates=total_edges,
            decoder_audit=(; (name => getfield(audit, name)
                for name in fieldnames(typeof(audit)))...))
        modem.receiver_trace === nothing && (modem.receiver_trace = NamedTuple[])
        push!(modem.receiver_trace, trace)
        pilot_mse = mean(Core._pilot_mse(p.layout,
            Core._residual_pilot_equalize(modem, p.layout, copy(p.full_fft)))
            for p in selected.problem.locals)
        (; lpost_metric=selected.metrics,
           valid=selected.record.valid,
           syndrome=selected.record.syndrome, pilot_mse)
    finally
        modem.parity_penalty_weight = previous_parity
        modem.binary_penalty_weight = previous_binary
        modem.decoder_audit = previous_audit
    end
end

function payload_metrics!(out, modem, code, result, payload_bits)
    Core._write_payload_metrics!(
        out, 1, modem, code, result.lpost_metric, payload_bits)
end

end # module
