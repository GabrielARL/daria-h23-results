module PhaseBBitChecks

using LinearAlgebra
using Statistics

export robust_data_objective, true_robust_data_gradient,
       validate_bit_gradient, truth_alignment_report,
       parity_mismatch_topology, run_fixture_tests

const ROOT_TWO = sqrt(2.0)
const INV_ROOT_TWO = inv(ROOT_TWO)

@inline _pm(bit::Bool) = bit ? -1.0 : 1.0

function _config_value(config, name::Symbol)
    hasproperty(config, name) || throw(ArgumentError(
        "configuration has no $name field"))
    Float64(getproperty(config, name))
end

function _validate_inputs(problem, config, b, C)
    length(b) == problem.nbits == length(problem.fixed) ==
        length(problem.fixed_bits) || throw(DimensionMismatch(
            "bit state differs from the problem"))
    size(C) == size(problem.C0) || throw(DimensionMismatch(
        "channel state differs from C0"))
    size(problem.y, 2) == length(problem.locals) ==
        length(problem.variances) == size(C, 3) ||
        throw(DimensionMismatch("symbol dimensions differ"))
    all(isfinite, b) && all(value -> 0.0 <= value <= 1.0, b) ||
        throw(ArgumentError("bit state must be finite and in [0,1]"))
    all(isfinite, C) || throw(ArgumentError("channel must be finite"))
    all(value -> isfinite(value) && value > 0.0, problem.variances) ||
        throw(ArgumentError("observation variances must be finite and positive"))
    delta = _config_value(config, :delta)
    (isinf(delta) || isfinite(delta)) && delta > 0.0 ||
        throw(ArgumentError("robust scale must be positive"))
    expected_weight = _config_value(config, :expected_variance_weight)
    isfinite(expected_weight) && expected_weight >= 0.0 ||
        throw(ArgumentError("expected-variance weight must be nonnegative"))
    nothing
end

function _manual_symbols(problem, local_problem, b)
    symbols = ComplexF64.(local_problem.fixed_symbols)
    length(local_problem.data_idx) == size(local_problem.bit_indices, 2) ||
        throw(DimensionMismatch("data tones and bit-index columns differ"))
    @inbounds for (tone, carrier) in enumerate(local_problem.data_idx)
        i_bit = Int(local_problem.bit_indices[1, tone])
        j_bit = Int(local_problem.bit_indices[2, tone])
        i_bit > 0 || error("I-coordinate bit index must be positive")
        i_value = problem.fixed[i_bit] ? _pm(problem.fixed_bits[i_bit]) :
            1.0 - 2.0 * Float64(b[i_bit])
        q_value = j_bit == 0 ? 1.0 :
            problem.fixed[j_bit] ? _pm(problem.fixed_bits[j_bit]) :
            1.0 - 2.0 * Float64(b[j_bit])
        symbols[carrier] = complex(i_value, q_value) * INV_ROOT_TWO
    end
    symbols
end

@inline function _robust_value_weight(energy::Float64, delta::Float64)
    energy >= 0.0 && isfinite(energy) || error(
        "observation energy must be finite and nonnegative")
    if isinf(delta)
        return energy, 1.0
    end
    root = sqrt(1.0 + energy / delta^2)
    # This rational form is algebraically identical to
    # 2*delta^2*(sqrt(1+energy/delta^2)-1) and is stable near zero.
    2.0 * energy / (1.0 + root), inv(root)
end

"""
Independently evaluate only the true nonlinear robust observation term at fixed
`C` and `b`. No anchor, temporal, frequency, binary, parity, replica, dual, or
ADMM-augmentation term is included.
"""
function robust_data_objective(problem, config, b, C)
    evaluated = _data_value_gradient(problem, config, b, C; gradient=false)
    evaluated.value
end

"""
Independently evaluate the real derivative `d sum_r H_delta(E_r) / db_i` at
fixed channel. `solver`, `plan`, and `prior` are accepted to make accidental
use of a different Phase-B context visible, but are deliberately never called
or read: this checker contains no solver update and no channel prior term.

For a row contribution with QPSK basis `A_i` and `dx/db_i=-2A_i`, it uses

    dE/db_i = (-4 Re(conj(residual)*C*A_i)
                + 4 w_ev |C|^2 Re(conj(x)*A_i)) / v_s,

then multiplies by the freshly evaluated `H_delta'(E)=1/sqrt(1+E/delta^2)`.
Repeated appearances of a bit in one received row are combined before applying
the residual term.
"""
function true_robust_data_gradient(solver, problem, plan, config, prior, b, C)
    # These bindings are intentionally unused. In particular, do not replace
    # this independent formula with candidate objective or workspace calls.
    solver
    plan
    prior
    _data_value_gradient(problem, config, b, C; gradient=true)
end

function _data_value_gradient(problem, config, b, C; gradient::Bool)
    _validate_inputs(problem, config, b, C)
    delta = _config_value(config, :delta)
    expected_weight = _config_value(config, :expected_variance_weight)
    result_gradient = zeros(Float64, problem.nbits)
    energies = zeros(Float64, length(problem.y))
    weights = ones(Float64, length(problem.y))
    active_rows = falses(length(problem.y))
    row_index = LinearIndices(problem.y)
    total = 0.0
    active_count = 0

    for (symbol_index, local_problem) in enumerate(problem.locals)
        symbols = _manual_symbols(problem, local_problem, b)
        inverse_variance = inv(Float64(problem.variances[symbol_index]))
        @inbounds for carrier in local_problem.active
            prediction = zero(ComplexF64)
            expected = 0.0
            # coefficient[bit] is sum(C*A_i) for this received row. The second
            # dictionary stores d of the expected-symbol-variance numerator.
            coefficient = Dict{Int,ComplexF64}()
            variance_derivative = Dict{Int,Float64}()
            for slot in axes(C, 1)
                neighbor = Int(local_problem.neighbor_idx[slot, carrier])
                neighbor == 0 && continue
                response = ComplexF64(C[slot, carrier, symbol_index])
                transmitted = ComplexF64(symbols[neighbor])
                prediction += response * transmitted
                tone = Int(local_problem.symbol_slots[neighbor])
                tone == 0 && continue
                symbol_variance = 1.0 - abs2(transmitted)
                # Literal roundoff can make a hard-symbol variance slightly
                # negative. Preserve the literal receiver objective here.
                expected += expected_weight * abs2(response) * symbol_variance

                i_bit = Int(local_problem.bit_indices[1, tone])
                j_bit = Int(local_problem.bit_indices[2, tone])
                if !problem.fixed[i_bit]
                    basis = ComplexF64(INV_ROOT_TWO)
                    coefficient[i_bit] = get(coefficient, i_bit, 0.0 + 0.0im) +
                        response * basis
                    contribution = 4.0 * expected_weight * abs2(response) *
                        real(conj(transmitted) * basis)
                    variance_derivative[i_bit] =
                        get(variance_derivative, i_bit, 0.0) + contribution
                end
                if j_bit > 0 && !problem.fixed[j_bit]
                    basis = ComplexF64(0.0, INV_ROOT_TWO)
                    coefficient[j_bit] = get(coefficient, j_bit, 0.0 + 0.0im) +
                        response * basis
                    contribution = 4.0 * expected_weight * abs2(response) *
                        real(conj(transmitted) * basis)
                    variance_derivative[j_bit] =
                        get(variance_derivative, j_bit, 0.0) + contribution
                end
            end
            residual = prediction - problem.y[carrier, symbol_index]
            energy = inverse_variance * (abs2(residual) + expected)
            # Within [0,1] the mathematical expected variance is nonnegative.
            # Permit only a scale-sized negative floating residue.
            energy_tolerance = 64eps(Float64) * max(
                1.0, abs2(residual), abs(expected))
            energy >= -energy_tolerance || error(
                "negative observation energy beyond roundoff")
            energy = max(0.0, Float64(energy))
            fit, weight = _robust_value_weight(energy, delta)
            total += fit
            linear = row_index[carrier, symbol_index]
            energies[linear] = energy
            weights[linear] = weight
            active_rows[linear] = true
            active_count += 1

            if gradient
                for (bit, row_coefficient) in coefficient
                    physical_derivative = -4.0 * real(
                        conj(residual) * row_coefficient)
                    expected_derivative = get(
                        variance_derivative, bit, 0.0)
                    result_gradient[bit] += weight * inverse_variance *
                        (physical_derivative + expected_derivative)
                end
            end
        end
    end
    active_count > 0 || error("problem contains no active observations")
    all(isfinite, result_gradient) && isfinite(total) || error(
        "independent robust data evaluation is nonfinite")
    @inbounds for bit in eachindex(result_gradient)
        problem.fixed[bit] && (result_gradient[bit] = 0.0)
    end
    (; value=total, gradient=result_gradient, energies, weights, active_rows,
       active_row_count=active_count,
       definition=:true_nonlinear_robust_observation_only,
       fixed_channel=true, augmented=false, binary_included=false,
       anchor_included=false, temporal_included=false,
       frequency_included=false, parity_or_dual_included=false,
       solver_called=false, inputs_mutated=false)
end

function _finite_difference(problem, config, b, C, bit;
                            base_step=cbrt(eps(Float64)))
    value = Float64(b[bit])
    scale = max(1.0, abs(value))
    minimum_step = 256eps(Float64) * scale
    nominal_step = Float64(base_step) * scale
    value_at(offset) = begin
        trial = Float64.(b)
        trial[bit] += offset
        robust_data_objective(problem, config, trial, C)
    end

    left_room = value
    right_room = 1.0 - value
    if min(left_room, right_room) > 4minimum_step
        scheme = :centered
        step = min(nominal_step, 0.25 * min(left_room, right_room))
        step > minimum_step || throw(ArgumentError(
            "selected bit $bit has insufficient room for finite differences"))
        f_plus = value_at(step)
        f_minus = value_at(-step)
        f_plus_half = value_at(0.5step)
        f_minus_half = value_at(-0.5step)
        coarse = (f_plus - f_minus) / (2.0step)
        fine = (f_plus_half - f_minus_half) / step
        sampled_values = (f_plus, f_minus, f_plus_half, f_minus_half)
    elseif right_room >= left_room
        scheme = :forward
        step = min(nominal_step, 0.25 * right_room)
        step > minimum_step || throw(ArgumentError(
            "selected bit $bit has insufficient forward room for finite differences"))
        f_zero = value_at(0.0)
        f_one = value_at(step)
        f_two = value_at(2.0step)
        f_half = value_at(0.5step)
        coarse = (-3.0f_zero + 4.0f_one - f_two) / (2.0step)
        fine = (-3.0f_zero + 4.0f_half - f_one) / step
        sampled_values = (f_zero, f_one, f_two, f_half)
    else
        scheme = :backward
        step = min(nominal_step, 0.25 * left_room)
        step > minimum_step || throw(ArgumentError(
            "selected bit $bit has insufficient backward room for finite differences"))
        f_zero = value_at(0.0)
        f_one = value_at(-step)
        f_two = value_at(-2.0step)
        f_half = value_at(-0.5step)
        coarse = (3.0f_zero - 4.0f_one + f_two) / (2.0step)
        fine = (3.0f_zero - 4.0f_half + f_one) / step
        sampled_values = (f_zero, f_one, f_two, f_half)
    end
    richardson = (4.0fine - coarse) / 3.0
    truncation_estimate = abs(richardson - fine)
    roundoff_estimate = 24eps(Float64) * sum(abs, sampled_values) / step
    (; scheme, step, coarse, fine, richardson, truncation_estimate,
       roundoff_estimate, values=sampled_values)
end

"""Validate selected free coordinates by boundary-aware differences and Richardson refinement."""
function validate_bit_gradient(solver, problem, plan, config, prior, b, C;
                               indices,
                               base_step=cbrt(eps(Float64)),
                               relative_tolerance=5e-7,
                               absolute_tolerance=1e-9)
    before_b = copy(b)
    before_C = copy(C)
    analytic = true_robust_data_gradient(
        solver, problem, plan, config, prior, b, C)
    selected = sort!(unique!(Int.(collect(indices))))
    isempty(selected) && throw(ArgumentError(
        "at least one finite-difference coordinate is required"))
    records = NamedTuple[]
    all_passed = true
    for bit in selected
        1 <= bit <= problem.nbits || throw(BoundsError(b, bit))
        problem.fixed[bit] && throw(ArgumentError(
            "finite-difference coordinate $bit is fixed"))
        numerical = _finite_difference(problem, config, b, C, bit;
            base_step)
        exact = analytic.gradient[bit]
        error = abs(exact - numerical.richardson)
        derivative_scale = max(1.0, abs(exact), abs(numerical.richardson))
        tolerance = Float64(absolute_tolerance) +
            Float64(relative_tolerance) * derivative_scale +
            2.0 * numerical.truncation_estimate +
            numerical.roundoff_estimate
        passed = isfinite(error) && error <= tolerance
        all_passed &= passed
        push!(records, (; bit, analytic=exact,
            numerical=numerical.richardson,
            coarse=numerical.coarse, fine=numerical.fine,
            scheme=numerical.scheme, step=numerical.step,
            absolute_error=error, tolerance,
            truncation_estimate=numerical.truncation_estimate,
            roundoff_estimate=numerical.roundoff_estimate, passed))
    end
    isequal(before_b, b) && isequal(before_C, C) || error(
        "gradient validation mutated its inputs")
    (; passed=all_passed, records, selected,
       relative_tolerance=Float64(relative_tolerance),
       absolute_tolerance=Float64(absolute_tolerance),
       boundary_aware=true, richardson_refined=true,
       objective_definition=analytic.definition,
       solver_called=false, inputs_mutated=false)
end

function _statistics(values)
    data = Float64.(collect(values))
    isempty(data) && return (count=0, minimum=0.0, median=0.0,
        mean=0.0, maximum=0.0, sum=0.0, absolute_sum=0.0, rms=0.0,
        positive=0, negative=0, zero=0)
    (; count=length(data), minimum=minimum(data), median=median(data),
       mean=mean(data), maximum=maximum(data), sum=sum(data),
       absolute_sum=sum(abs, data), rms=sqrt(mean(abs2, data)),
       positive=count(>(0.0), data), negative=count(<(0.0), data),
       zero=count(iszero, data))
end

function _canonical_hard(problem, b)
    hard = BitVector(undef, problem.nbits)
    @inbounds for bit in eachindex(hard)
        hard[bit] = problem.fixed[bit] ? problem.fixed_bits[bit] :
            Float64(b[bit]) >= 0.5
    end
    hard
end

"""
Compare the independently evaluated robust observation gradients at a control
channel and a frequency-counterfactual channel. `A_i>0` means the channel shift
makes the local first-order data-objective derivative toward truth more negative.
"""
function truth_alignment_report(solver, problem, plan, config, prior,
                                b_terminal, C_control, C_frequency,
                                truth_word, mismatch_indices, control_indices;
                                finite_difference_indices=nothing,
                                finite_difference_kwargs...)
    length(truth_word) == problem.nbits || throw(DimensionMismatch(
        "truth word differs from nbits"))
    truth = BitVector(truth_word)
    hard = _canonical_hard(problem, b_terminal)
    actual_mismatch = findall(hard .!= truth)
    supplied_mismatch = sort!(unique!(Int.(collect(mismatch_indices))))
    supplied_mismatch == actual_mismatch || error(
        "supplied mismatch indices do not equal the terminal hard/truth mismatch")
    free = findall(!, problem.fixed)
    controls = Int.(collect(control_indices))
    length(unique(controls)) == length(controls) || throw(ArgumentError(
        "truth-blind control indices contain duplicates"))
    all(bit -> bit in free, controls) || throw(ArgumentError(
        "truth-blind control set contains a fixed coordinate"))
    expected_controls = sort(free; by=bit ->
        (abs(Float64(b_terminal[bit]) - 0.5), bit))[1:length(controls)]
    controls == expected_controls || error(
        "control indices are not ordered by margin then index as registered")

    control = true_robust_data_gradient(
        solver, problem, plan, config, prior, b_terminal, C_control)
    frequency = true_robust_data_gradient(
        solver, problem, plan, config, prior, b_terminal, C_frequency)
    direction = Float64.(truth) .- Float64.(b_terminal)
    gradient_change = frequency.gradient .- control.gradient
    alignment = .-gradient_change .* direction
    all(isfinite, alignment) || error("truth-alignment values are nonfinite")

    selected_fd = finite_difference_indices === nothing ?
        sort!(unique!(vcat(supplied_mismatch, controls))) :
        sort!(unique!(Int.(collect(finite_difference_indices))))
    fd_control = validate_bit_gradient(solver, problem, plan, config, prior,
        b_terminal, C_control; indices=selected_fd,
        finite_difference_kwargs...)
    fd_frequency = validate_bit_gradient(solver, problem, plan, config, prior,
        b_terminal, C_frequency; indices=selected_fd,
        finite_difference_kwargs...)

    function record(bit)
        (; bit, fixed=Bool(problem.fixed[bit]),
           terminal_b=Float64(b_terminal[bit]),
           terminal_hard=Bool(hard[bit]), truth=Bool(truth[bit]),
           distance_from_half=abs(Float64(b_terminal[bit]) - 0.5),
           truth_direction=direction[bit],
           control_data_gradient=control.gradient[bit],
           frequency_data_gradient=frequency.gradient[bit],
           gradient_change=gradient_change[bit],
           truth_alignment=alignment[bit])
    end
    mismatch_records = [record(bit) for bit in supplied_mismatch]
    control_records = [record(bit) for bit in controls]
    (; definition=:frequency_channel_shift_true_robust_data_gradient_alignment,
       formula="A_i=-(g_frequency_i-g_control_i)*(truth_i-b_terminal_i)",
       positive_interpretation=
           "frequency-induced channel change strengthens local data-objective drive toward truth",
       mismatch_records, control_records,
       mismatch_summary=_statistics(alignment[supplied_mismatch]),
       all_free_summary=_statistics(alignment[free]),
       control_summary=_statistics(alignment[controls]),
       free_count=length(free), mismatch_count=length(supplied_mismatch),
       control_count=length(controls),
       control_gradient=control.gradient,
       frequency_gradient=frequency.gradient,
       gradient_change, truth_direction=direction, alignment,
       control_objective=control.value,
       frequency_objective=frequency.value,
       finite_difference_control=fd_control,
       finite_difference_frequency=fd_frequency,
       finite_difference_passed=fd_control.passed && fd_frequency.passed,
       binary_gradient_included=false, augmented_forces_included=false,
       parity_or_dual_forces_available=false, inputs_mutated=false)
end

function _role(roles, bit)
    roles === nothing && return :unavailable
    if roles isa AbstractVector
        length(roles) >= bit || throw(DimensionMismatch(
            "role vector is shorter than nbits"))
        return roles[bit]
    end
    if roles isa AbstractDict
        haskey(roles, bit) && return roles[bit]
        haskey(roles, string(bit)) && return roles[string(bit)]
        haskey(roles, Symbol(string(bit))) && return roles[Symbol(string(bit))]
        return :unavailable
    end
    roles isa Function && return roles(bit)
    throw(ArgumentError("roles must be nothing, a vector, dictionary, or function"))
end

"""
Build terminal hard/truth mismatch topology directly from the supplied parity
checks. Optional `roles` are annotations only; no systematic-code assumption is
made. Components are the bipartite graph of mismatch bits and unsatisfied checks.
"""
function parity_mismatch_topology(problem, b_terminal, truth_word; roles=nothing)
    length(truth_word) == problem.nbits || throw(DimensionMismatch(
        "truth word differs from nbits"))
    truth = BitVector(truth_word)
    hard = _canonical_hard(problem, b_terminal)
    checks = problem.code.check_vars
    incident = [Int[] for _ in 1:problem.nbits]
    unsatisfied = Int[]
    check_records = NamedTuple[]
    mismatch = findall(hard .!= truth)
    mismatch_set = Set(mismatch)
    for (check_index, variables_raw) in enumerate(checks)
        variables = Int.(variables_raw)
        all(bit -> 1 <= bit <= problem.nbits, variables) ||
            error("parity check $check_index contains an invalid bit index")
        for bit in variables
            push!(incident[bit], check_index)
        end
        returned_parity = isodd(count(bit -> hard[bit], variables))
        truth_parity = isodd(count(bit -> truth[bit], variables))
        truth_parity && error("truth word violates check $check_index")
        local_mismatch = sort!([bit for bit in variables if bit in mismatch_set])
        if returned_parity
            push!(unsatisfied, check_index)
            push!(check_records, (; check=check_index,
                degree=length(variables), returned_parity=1, truth_parity=0,
                mismatch_count=length(local_mismatch),
                mismatch_bits=local_mismatch,
                mismatch_roles=[_role(roles, bit) for bit in local_mismatch]))
        end
    end
    unsatisfied_set = Set(unsatisfied)
    bit_records = [(; bit, fixed=Bool(problem.fixed[bit]),
        role=_role(roles, bit), terminal_b=Float64(b_terminal[bit]),
        distance_from_half=abs(Float64(b_terminal[bit]) - 0.5),
        terminal_hard=Bool(hard[bit]), truth=Bool(truth[bit]),
        incident_checks=sort(copy(incident[bit])),
        unsatisfied_incident_checks=sort([
            check for check in incident[bit] if check in unsatisfied_set]))
        for bit in mismatch]

    # Bipartite connected components restricted to mismatch bits and
    # unsatisfied checks. Singleton mismatch bits are retained explicitly.
    check_to_mismatch = Dict(record.check => Int.(record.mismatch_bits)
        for record in check_records)
    visited_bits = Set{Int}()
    visited_checks = Set{Int}()
    components = NamedTuple[]
    for seed in mismatch
        seed in visited_bits && continue
        queue = Tuple{Symbol,Int}[(:bit, seed)]
        component_bits = Int[]
        component_checks = Int[]
        while !isempty(queue)
            kind, index = popfirst!(queue)
            if kind === :bit
                index in visited_bits && continue
                push!(visited_bits, index)
                push!(component_bits, index)
                for check in incident[index]
                    check in unsatisfied_set &&
                        push!(queue, (:check, check))
                end
            else
                index in visited_checks && continue
                push!(visited_checks, index)
                push!(component_checks, index)
                for bit in get(check_to_mismatch, index, Int[])
                    push!(queue, (:bit, bit))
                end
            end
        end
        sort!(component_bits)
        sort!(component_checks)
        push!(components, (; mismatch_bits=component_bits,
            unsatisfied_checks=component_checks,
            roles=[_role(roles, bit) for bit in component_bits]))
    end
    independently_recomputed_syndrome = length(unsatisfied)
    (; hard, truth, mismatch_indices=mismatch,
       mismatch_count=length(mismatch),
       unsatisfied_checks=unsatisfied,
       syndrome=independently_recomputed_syndrome,
       bit_records, check_records, components,
       component_count=length(components),
       systematic_code_assumption=false,
       continuous_replica_or_dual_topology_used=false)
end

"""Small analytic fixture; performs no receiver construction or receiver update."""
function run_fixture_tests()
    fixed = falses(4)
    fixed_bits = falses(4)
    neighbor_idx = zeros(Int, 2, 3)
    neighbor_idx[:, 2] .= (1, 2)
    local_problem = (;
        active=[2], neighbor_idx,
        symbol_slots=[1, 2, 0],
        smooth_edges=[(1, 1)], pilot_idx=Int[], ici_half_width=1,
        fixed_symbols=zeros(ComplexF64, 3),
        bit_indices=[1 3; 2 4], data_idx=[1, 2],
        inner_mask=copy(fixed), inner_bits=copy(fixed_bits))
    problem = (;
        code=(; check_vars=[[1, 2, 3], [2, 3, 4]]),
        locals=[local_problem],
        y=reshape(ComplexF64[0.0 + 0.0im, 0.31 - 0.22im,
            0.0 + 0.0im], 3, 1),
        C0=zeros(ComplexF64, 2, 3, 1), variances=[0.7], scales=[1.0],
        fixed, fixed_bits, nbits=4)
    C0 = copy(problem.C0)
    C0[:, 2, 1] .= (0.73 + 0.19im, -0.27 + 0.61im)
    CF = copy(C0)
    CF[:, 2, 1] .+= (0.013 - 0.021im, -0.017 + 0.009im)
    config = (; delta=0.926, expected_variance_weight=1.0)
    b = [0.21, 0.64, 0.48, 0.91]
    before_b, before_C0, before_CF = copy(b), copy(C0), copy(CF)
    gradient = true_robust_data_gradient(
        nothing, problem, nothing, config, nothing, b, C0)
    finite = validate_bit_gradient(
        nothing, problem, nothing, config, nothing, b, C0;
        indices=1:4)
    finite.passed || error("scalar robust bit-gradient fixture failed")
    boundary_b = copy(b)
    boundary_b[1] = 0.0
    boundary_b[4] = 1.0
    boundary_finite = validate_bit_gradient(
        nothing, problem, nothing, config, nothing, boundary_b, C0;
        indices=[1, 4])
    boundary_finite.passed || error(
        "one-sided robust bit-gradient fixture failed")
    [record.scheme for record in boundary_finite.records] ==
        [:forward, :backward] || error(
        "boundary fixture did not exercise both one-sided schemes")

    truth = BitVector((false, true, true, true))
    mismatch = findall(_canonical_hard(problem, b) .!= truth)
    controls = sort(findall(!, fixed); by=bit ->
        (abs(b[bit] - 0.5), bit))[1:4]
    alignment = truth_alignment_report(nothing, problem, nothing, config,
        nothing, b, C0, CF, truth, mismatch, controls;
        finite_difference_indices=1:4)
    alignment.finite_difference_passed || error(
        "truth-alignment finite-difference fixture failed")
    topology = parity_mismatch_topology(problem, b,
        BitVector((false, false, false, false));
        roles=[:payload, :crc, :redundancy, :redundancy])
    topology.syndrome == 1 || error("topology syndrome fixture failed")
    topology.mismatch_indices == [2, 4] || error(
        "topology mismatch fixture failed")
    isequal(before_b, b) && isequal(before_C0, C0) && isequal(before_CF, CF) ||
        error("fixture mutated an input")
    (; passed=true, gradient=gradient.gradient,
       finite_difference=finite,
       boundary_finite_difference=boundary_finite,
       alignment_summary=alignment.mismatch_summary,
       topology=(; syndrome=topology.syndrome,
           mismatch_indices=topology.mismatch_indices,
           component_count=topology.component_count),
       receiver_constructed=false, receiver_update_called=false)
end

end # module PhaseBBitChecks
