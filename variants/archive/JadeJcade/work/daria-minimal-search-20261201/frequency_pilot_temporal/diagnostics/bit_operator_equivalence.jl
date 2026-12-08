module DARIAFrequencyBitOperatorEquivalence

using SparseArrays

export compare_bit_operator

const DELTA = 0.926
const EXPECTED_VARIANCE_WEIGHT = 1.0
const ANCHOR_WEIGHT = 4.0
const FREQUENCY_WEIGHT = 0.2
const BETA = 0.8
const RHO = 3.0
const TEMPORAL_WEIGHT = 1.0

function _maxabs(values)
    maximum_value = 0.0
    @inbounds for value in values
        maximum_value = max(maximum_value, abs(value))
    end
    maximum_value
end

function _array_report(left, right, tolerance::Float64)
    same_axes = axes(left) == axes(right)
    if !same_axes
        return (; same_axes=false, length_left=length(left),
            length_right=length(right), exact=false, numerator=Inf,
            scale=Inf, normalized_error=Inf, passed=false)
    end
    numerator = 0.0
    @inbounds for index in eachindex(left, right)
        numerator = max(numerator, abs(left[index] - right[index]))
    end
    scale = max(1.0, _maxabs(left), _maxabs(right))
    normalized_error = numerator / scale
    (; same_axes=true, length_left=length(left), length_right=length(right),
       exact=left == right, numerator, scale, normalized_error,
       passed=isfinite(normalized_error) && normalized_error <= tolerance)
end

function _sparse_report(left::SparseMatrixCSC, right::SparseMatrixCSC,
                        tolerance::Float64)
    same_size = size(left) == size(right)
    same_colptr = same_size && left.colptr == right.colptr
    same_rowval = same_size && left.rowval == right.rowval
    same_pattern = same_colptr && same_rowval
    if !same_size
        return (; same_size=false, rows_left=size(left, 1),
            columns_left=size(left, 2), rows_right=size(right, 1),
            columns_right=size(right, 2), nnz_left=nnz(left),
            nnz_right=nnz(right), same_colptr=false, same_rowval=false,
            same_pattern=false, values_exact=false, logical_numerator=Inf,
            scale=Inf, normalized_error=Inf, passed=false)
    end
    difference = left - right
    logical_numerator = _maxabs(nonzeros(difference))
    scale = max(1.0, _maxabs(nonzeros(left)), _maxabs(nonzeros(right)))
    normalized_error = logical_numerator / scale
    values_exact = same_pattern && nonzeros(left) == nonzeros(right)
    (; same_size=true, rows_left=size(left, 1), columns_left=size(left, 2),
       rows_right=size(right, 1), columns_right=size(right, 2),
       nnz_left=nnz(left), nnz_right=nnz(right), same_colptr, same_rowval,
       same_pattern, values_exact, logical_numerator, scale, normalized_error,
       passed=same_pattern && isfinite(normalized_error) &&
           normalized_error <= tolerance)
end

function _proposal(state, plan, gradient, curvature, fixed, fixed_bits;
                   rho::Float64, beta::Float64)
    nbits = length(state.b)
    consensus = zeros(Float64, nbits)
    denominator = zeros(Float64, nbits)
    numerator = zeros(Float64, nbits)
    unclipped = zeros(Float64, nbits)
    clipped = zeros(Float64, nbits)
    @inbounds for bit in 1:nbits
        if fixed[bit]
            value = Float64(fixed_bits[bit])
            consensus[bit] = value
            denominator[bit] = 1.0
            numerator[bit] = value
            unclipped[bit] = value
            clipped[bit] = value
            continue
        end
        edge_sum = 0.0
        edges = plan.variable_edges[bit]
        for edge in edges
            edge_sum += state.parity.z[edge] - state.parity.dual[edge]
        end
        local_denominator = rho * length(edges) - 2.0 * beta + curvature[bit]
        isfinite(local_denominator) && local_denominator > 0.0 || error(
            "nonpositive diagnostic bit denominator at bit $bit")
        local_numerator = rho * edge_sum - gradient[bit] - beta +
            curvature[bit] * state.b[bit]
        raw = local_numerator / local_denominator
        isfinite(raw) || error("nonfinite diagnostic bit proposal at bit $bit")
        consensus[bit] = edge_sum
        denominator[bit] = local_denominator
        numerator[bit] = local_numerator
        unclipped[bit] = raw
        clipped[bit] = clamp(raw, 0.0, 1.0)
    end
    (; consensus, denominator, numerator, unclipped, clipped)
end

function _parity_unchanged(before, after)
    before.q == after.q && before.z == after.z &&
        before.dual == after.dual &&
        before.projection_input == after.projection_input &&
        before.projection_output == after.projection_output &&
        before.signs == after.signs &&
        before.variable_accumulator == after.variable_accumulator &&
        before.hard == after.hard &&
        before.total_updates == after.total_updates &&
        before.projection_calls == after.projection_calls &&
        before.violated_facets == after.violated_facets &&
        before.bisection_steps == after.bisection_steps
end

function _module_contract(solver)
    coordinate = getfield(solver, :Coordinate)
    robust = getfield(solver, :FrozenRobust)
    temporal = getfield(solver, :FrozenTemporal)
    receiver = parentmodule(temporal)
    core = getfield(solver, :Core)
    identities = (;
        robust_owns_coordinate=getfield(robust, :JC) === coordinate,
        temporal_owns_coordinate=getfield(temporal, :JC) === coordinate,
        temporal_owns_robust=getfield(temporal, :JR) === robust,
        receiver_owns_temporal=getfield(receiver, :JT) === temporal,
        receiver_owns_robust=getfield(receiver, :JR) === robust,
        receiver_owns_coordinate=getfield(receiver, :JC) === coordinate,
        candidate_core_identity=getfield(temporal, :Core) === core,
        robust_core_identity=getfield(robust, :Core) === core,
        receiver_core_identity=getfield(receiver, :Core) === core,
        state_type_identity=getfield(solver, :State) ===
            getfield(coordinate, :State),
        plan_type_identity=getfield(solver, :Plan) ===
            getfield(coordinate, :Plan))
    all(values(identities)) || error(
        "candidate and historical bit operators do not share one frozen type universe")
    modules = (;
        candidate=string(solver), coordinate=string(coordinate),
        robust=string(robust), temporal=string(temporal),
        receiver=string(receiver), core=string(core))
    (; coordinate, robust, temporal, receiver, core, identities, modules)
end

function _scientific_configs(contract, solver, problem)
    coordinate_config = getfield(contract.coordinate, :Config)(;
        expected_variance_weight=EXPECTED_VARIANCE_WEIGHT,
        channel_anchor_weight=ANCHOR_WEIGHT,
        channel_smoothness_weight=FREQUENCY_WEIGHT,
        beta=BETA,
        rho=RHO)
    robust_config = getfield(contract.robust, :RobustConfig)(
        coordinate_config, DELTA)
    candidate_config = getfield(solver, :Config)(;
        lambda=ANCHOR_WEIGHT,
        beta=BETA,
        expected_variance_weight=EXPECTED_VARIANCE_WEIGHT,
        rho=RHO,
        temporal_weight=TEMPORAL_WEIGHT,
        delta=DELTA,
        frequency_weight=FREQUENCY_WEIGHT)
    temporal_context = getfield(solver, :derive_pilot_temporal_prior)(problem;
        anchor_weight=ANCHOR_WEIGHT, temporal_weight=TEMPORAL_WEIGHT)
    temporal_config = getfield(contract.temporal, :TemporalConfig)(
        robust_config, temporal_context.prior)
    matched = coordinate_config.expected_variance_weight ==
            candidate_config.expected_variance_weight == EXPECTED_VARIANCE_WEIGHT &&
        coordinate_config.channel_anchor_weight == candidate_config.lambda ==
            ANCHOR_WEIGHT &&
        coordinate_config.channel_smoothness_weight ==
            candidate_config.frequency_weight == FREQUENCY_WEIGHT &&
        coordinate_config.beta == candidate_config.beta == BETA &&
        coordinate_config.rho == candidate_config.rho == RHO &&
        robust_config.delta == candidate_config.delta == DELTA &&
        candidate_config.temporal_weight == TEMPORAL_WEIGHT &&
        temporal_config.prior === temporal_context.prior
    matched || error("historical and candidate diagnostic coefficients differ")
    record = (; delta=DELTA,
        expected_variance_weight=EXPECTED_VARIANCE_WEIGHT,
        anchor_weight=ANCHOR_WEIGHT, frequency_weight=FREQUENCY_WEIGHT,
        beta=BETA, rho=RHO, temporal_weight=TEMPORAL_WEIGHT,
        temporal_pairs=length(temporal_context.prior.precision),
        temporal_precision=copy(temporal_context.prior.precision),
        temporal_gain_real=real.(temporal_context.prior.gain),
        temporal_gain_imag=imag.(temporal_context.prior.gain), matched)
    (; coordinate_config, robust_config, candidate_config, temporal_config,
       temporal_context, record)
end

"""
Compare the retained historical and candidate-7 bit operators at one supplied
common `(C,b)` state. The function initializes parity once, deep-copies that
state into both arms, and executes only observation-weight assembly, bit-model
assembly, the Gershgorin majorizer and one bit proposal. It never executes a
channel, consensus, dual or outer receiver update and does not mutate `C` or
`b` supplied by the caller.
"""
function compare_bit_operator(solver, problem, C, b;
                              label::AbstractString,
                              tolerance::Real=1e-12)
    tolerance64 = Float64(tolerance)
    isfinite(tolerance64) && 0.0 <= tolerance64 <= 1e-12 || throw(
        ArgumentError("operator-equivalence tolerance must lie in [0,1e-12]"))
    size(C) == size(problem.C0) || throw(DimensionMismatch(
        "diagnostic channel shape differs from the problem"))
    length(b) == problem.nbits || throw(DimensionMismatch(
        "diagnostic bit vector differs from the problem"))
    all(isfinite, C) && all(isfinite, b) || throw(ArgumentError(
        "finite diagnostic C and b are required"))
    all(value -> 0.0 <= value <= 1.0, b) || throw(ArgumentError(
        "diagnostic b must lie in [0,1]"))

    input_C = copy(C)
    input_b = Float64.(b)
    fixed_input_valid = all(eachindex(input_b)) do bit
        !problem.fixed[bit] ||
            input_b[bit] == Float64(problem.fixed_bits[bit])
    end

    contract = _module_contract(solver)
    configs = _scientific_configs(contract, solver, problem)
    plan = getfield(solver, :prepare)(problem)
    common_state = getfield(solver, :initialize)(
        problem, input_C, input_b; plan)
    common_before = deepcopy(common_state)
    historical_state = deepcopy(common_state)
    candidate_state = deepcopy(common_state)
    historical_parity_before = deepcopy(historical_state.parity)
    candidate_parity_before = deepcopy(candidate_state.parity)

    common_state_exact = historical_state.C == candidate_state.C &&
        historical_state.b == candidate_state.b &&
        historical_state.x == candidate_state.x &&
        historical_state.parity.q == candidate_state.parity.q &&
        historical_state.parity.z == candidate_state.parity.z &&
        historical_state.parity.dual == candidate_state.parity.dual
    initialized_x_consistent = common_state.x == 1.0 .- 2.0 .* common_state.b
    initialized_fixed_valid = all(eachindex(common_state.b)) do bit
        !problem.fixed[bit] ||
            common_state.b[bit] == Float64(problem.fixed_bits[bit])
    end

    old_statistics = getfield(contract.robust, :weights)(
        problem, historical_state, configs.robust_config)
    candidate_workspace = getfield(solver, :prepare_workspace)(problem)
    candidate_refresh = getfield(solver, :refresh_observation_weights!)(
        candidate_workspace, problem, candidate_state,
        configs.candidate_config; phase=:operator_equivalence)
    candidate_energies = copy(candidate_workspace.robust_energies)
    candidate_weights = copy(candidate_workspace.temporal_observation_weights)
    candidate_active = copy(candidate_workspace.robust_active_rows)

    historical_bit = getfield(contract.robust, :bit_workspace)(
        problem, historical_state, old_statistics.w;
        config=configs.robust_config)
    candidate_bit = getfield(solver, :bit_workspace)(
        problem, candidate_state; config=configs.candidate_config,
        workspace=candidate_workspace, weights=candidate_weights)

    historical_major = getfield(contract.receiver, :majorizer)(
        historical_bit.K, historical_bit.variance_concavity, problem.fixed)
    candidate_major = getfield(solver, :majorizer)(
        candidate_bit.K, candidate_bit.variance_concavity, problem.fixed)
    historical_gradient = -2.0 .* (historical_bit.q .+ historical_bit.Kx)
    candidate_gradient = -2.0 .* (candidate_bit.q .+ candidate_bit.Kx)
    historical_proposal = _proposal(historical_state, plan,
        historical_gradient, historical_major.h, problem.fixed,
        problem.fixed_bits; rho=RHO, beta=BETA)
    candidate_proposal = _proposal(candidate_state, plan,
        candidate_gradient, candidate_major.h, problem.fixed,
        problem.fixed_bits; rho=RHO, beta=BETA)

    historical_b0 = copy(historical_state.b)
    candidate_b0 = copy(candidate_state.b)
    historical_update = getfield(contract.receiver, :bit_update!)(
        historical_state.b, historical_b0, historical_gradient,
        historical_major.h, plan, historical_state.parity,
        problem.fixed, problem.fixed_bits; rho=RHO, beta=BETA)
    candidate_update = getfield(solver, :bit_update!)(
        candidate_state.b, candidate_b0, candidate_gradient,
        candidate_major.h, plan, candidate_state.parity,
        problem.fixed, problem.fixed_bits; rho=RHO, beta=BETA)
    @inbounds for bit in eachindex(historical_state.x)
        historical_state.x[bit] = 1.0 - 2.0 * historical_state.b[bit]
        candidate_state.x[bit] = 1.0 - 2.0 * candidate_state.b[bit]
    end

    comparisons = (;
        energies=_array_report(old_statistics.E, candidate_energies,
            tolerance64),
        robust_weights=_array_report(old_statistics.w, candidate_weights,
            tolerance64),
        K=_sparse_report(historical_bit.K, candidate_bit.K, tolerance64),
        q=_array_report(historical_bit.q, candidate_bit.q, tolerance64),
        Kx=_array_report(historical_bit.Kx, candidate_bit.Kx, tolerance64),
        variance_concavity=_array_report(
            historical_bit.variance_concavity,
            candidate_bit.variance_concavity, tolerance64),
        D=_array_report(historical_major.D, candidate_major.D, tolerance64),
        h=_array_report(historical_major.h, candidate_major.h, tolerance64),
        signal_gradient=_array_report(historical_gradient,
            candidate_gradient, tolerance64),
        consensus_sum=_array_report(historical_proposal.consensus,
            candidate_proposal.consensus, tolerance64),
        proposal_denominator=_array_report(historical_proposal.denominator,
            candidate_proposal.denominator, tolerance64),
        proposal_numerator=_array_report(historical_proposal.numerator,
            candidate_proposal.numerator, tolerance64),
        proposal_unclipped=_array_report(historical_proposal.unclipped,
            candidate_proposal.unclipped, tolerance64),
        proposal_clipped=_array_report(historical_proposal.clipped,
            candidate_proposal.clipped, tolerance64),
        historical_clipped_vs_mutated_b=_array_report(
            historical_proposal.clipped, historical_state.b, tolerance64),
        candidate_clipped_vs_mutated_b=_array_report(
            candidate_proposal.clipped, candidate_state.b, tolerance64),
        mutated_b=_array_report(historical_state.b, candidate_state.b,
            tolerance64),
        mutated_x=_array_report(historical_state.x, candidate_state.x,
            tolerance64))
    numeric_passed = all(report -> report.passed, values(comparisons))

    exact = (;
        active_row_mask=old_statistics.active == candidate_active,
        fixed_mask=length(problem.fixed) == problem.nbits,
        fixed_bits=length(problem.fixed_bits) == problem.nbits,
        plan_offsets=length(plan.parity.offsets) ==
            length(problem.code.check_vars) + 1,
        plan_variables=length(plan.parity.variables) == plan.parity.edge_count,
        variable_edge_indexing=all(eachindex(plan.variable_edges)) do bit
            all(edge -> plan.parity.variables[edge] == bit,
                plan.variable_edges[bit])
        end,
        common_state_exact,
        fixed_input_valid,
        initialized_fixed_valid,
        initialized_x_consistent,
        changed_coordinates=historical_update.changed_coordinates ==
            candidate_update.changed_coordinates,
        clipped_coordinates=historical_update.clipped_coordinates ==
            candidate_update.clipped_coordinates)
    exact_passed = all(values(exact)) && all(values(contract.identities))

    side_effects = (;
        caller_C_unchanged=C == input_C,
        caller_b_unchanged=Float64.(b) == input_b,
        common_state_unchanged=common_state.C == common_before.C &&
            common_state.b == common_before.b &&
            common_state.x == common_before.x &&
            _parity_unchanged(common_before.parity, common_state.parity) &&
            common_state.steps == common_before.steps,
        historical_channel_unchanged=historical_state.C == common_before.C,
        candidate_channel_unchanged=candidate_state.C == common_before.C,
        historical_parity_unchanged=_parity_unchanged(
            historical_parity_before, historical_state.parity),
        candidate_parity_unchanged=_parity_unchanged(
            candidate_parity_before, candidate_state.parity),
        historical_steps_unchanged=historical_state.steps == common_before.steps,
        candidate_steps_unchanged=candidate_state.steps == common_before.steps)
    side_effects_passed = all(values(side_effects))

    max_normalized_error = maximum(
        report.normalized_error for report in values(comparisons))
    passed = configs.record.matched && exact_passed && numeric_passed &&
        side_effects_passed
    (; schema_version=1,
       kind="daria_common_state_bit_operator_equivalence",
       label=String(label), tolerance=tolerance64, passed,
       max_normalized_error, numeric_passed, exact_passed,
       side_effects_passed, modules=contract.modules,
       module_identities=contract.identities, scientific_config=configs.record,
       exact, side_effects, comparisons,
       historical_update=(;
           changed_coordinates=historical_update.changed_coordinates,
           clipped_coordinates=historical_update.clipped_coordinates),
       candidate_update=(;
           changed_coordinates=candidate_update.changed_coordinates,
           clipped_coordinates=candidate_update.clipped_coordinates),
       candidate_weight_refresh=(;
           phase=string(candidate_refresh.phase),
           refresh_index=candidate_refresh.refresh_index,
           active_observations=candidate_refresh.active_observations,
           weight_mean=candidate_refresh.weight_mean,
           weight_min=candidate_refresh.weight_min,
           weights_below_half=candidate_refresh.weights_below_half),
       prohibited_operations=(; channel_updates=0, consensus_updates=0,
           dual_updates=0, outer_updates=0, decoder_calls=0))
end

end # module
