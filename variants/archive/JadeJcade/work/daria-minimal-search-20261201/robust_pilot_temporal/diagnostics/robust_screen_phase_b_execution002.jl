#!/usr/bin/env julia

module RobustPilotTemporalScreenPhaseB

using Dates
using FFTW
using LinearAlgebra
using Serialization
using SHA
using SparseArrays
using Statistics
using TOML
using JadeJcade

const ATTEMPT_ID =
    "DARIA-ROBUST-PILOT-TEMPORAL-SCREEN-ENDPOINT-DIAGNOSTIC-001"
const PHASE_A_ATTEMPT_ID =
    "DARIA-ROBUST-PILOT-TEMPORAL-SCREEN-CACHE-001"
const CASE_ID = "p025-snr12-red1-h1-f42"
const CARD = joinpath(
    @__DIR__, "EXPERIMENT_CARD_phase_b_execution002.md")
const CARD_SHA256 =
    "98f2611d89b18393d8b044a5fde15f3e3564c8fc63199b9538d3b92e7521ef6c"
const CANDIDATE = normpath(joinpath(
    @__DIR__, "..", "robust_pilot_temporal_parity_admm.jl"))
const CANDIDATE_SHA256 =
    "ea74cf2fa57bf2d2fc4b3ac12b7e01c7ec4958a03052d148c79a44a9bb730ce2"
const ADAPTER_SHA256 =
    "afb982566c93f000362b6d0bdde2ae9c62031ce0bf7807f3099e251e857cd687"
const BIT_CHECKS = joinpath(
    @__DIR__, "phase_b_bit_checks_execution002.jl")
const BIT_CHECKS_SHA256 =
    "f279ea9efb80824b2523f5936748ee0620591a70814e4fcdeb642a5026993d08"
const PHASE_A_SOURCE_SHA256 =
    "e6d878b45ba59d9115c139600720dd4ff62f8205b61ed3bcfbfcea70891771dd"
const FROZEN_FACADE = normpath(joinpath(
    @__DIR__, "..", "..", "..", "..", "usb_transfer",
    "R3-LS-PARITY-ADMM-RED-H1-REPEAT-001", "campaign", "frozen",
    "daria", "runtime", "src", "CAJODE.jl"))
const FROZEN_FACADE_SHA256 =
    "c96c0baaff636420ca88503af1483165154a5cc5486271e2d78a69d192cb6993"
const FROZEN_INCLUDED_SOURCES = Dict(
    joinpath("current_routemap", "joint_cbz_coordinate_admm.jl") =>
        "23115d0aef0ddb73a231e8428906f14c754e5790d04d1c1efcbd884b16d5ab84",
    joinpath("current_routemap", "joint_cbz_robust_admm.jl") =>
        "14fa3762e0f124d998b5a268ee069948aa9dc2835695b04a5e84ff522d7590a0",
    joinpath("current_routemap", "joint_cbz_temporal_admm.jl") =>
        "10b30829be4cc0673dfa3ac5a9ce98ab2ea863f545bed17658fd88547558bea8",
    joinpath("current_routemap", "joint_cbz_temporal_receiver.jl") =>
        "47f94e61203c48a9ebb9f3b72308a992fc6333e198006621f6e28ab5668dc35c",
    joinpath("current_routemap", "joint_cbz_temporal_speed_s1.jl") =>
        "eae91e2f745e8b443a90774d00566898b078a59c84576aac1a431a860b147caa",
    joinpath("current_routemap", "joint_cbz_temporal_speed_s2.jl") =>
        "f936ab65bffb2e6ad70f0713fbb61a3be72db9715a8c8965e0bcf0ffabd33cdd",
    joinpath("jade_red12", "joint_parity_admm.jl") =>
        "37e98816939f4d9724c9795c04bc148cc4fc17b343645fa9aa3e70c75f299d02",
)
const PINNED_JULIA =
    "/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia"
const PINNED_ENVIRONMENT =
    "/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/" *
    "rebecca-fast-full-red-h1-curve-001-a3/frozen/environment/Project.toml"
const DELTA = 0.926
const FREQUENCY_WEIGHT = 0.2
const PROFILE_MAX_REFRESHES = 100
const PROFILE_CHANGE_TOLERANCE = 1e-12
const PROFILE_KKT_TOLERANCE = 1e-10
const LINEAR_KKT_TOLERANCE = 1e-10
const DIRECT_COMPARISON_RTOL = 1e-10

sha_file(path::AbstractString) = bytes2hex(open(SHA.sha256, path))

function require_hash(path, expected, label)
    isfile(path) || error("missing $label: $path")
    actual = sha_file(path)
    actual == lowercase(String(expected)) || error(
        "$label SHA-256 mismatch: $actual != $expected")
    actual
end

require_equal(actual, expected, label) = actual == expected ? actual :
    error("$label changed: $actual != $expected")

function dget(value, key::AbstractString)
    value isa AbstractDict || error("expected dictionary while reading $key")
    haskey(value, key) && return value[key]
    symbol = Symbol(key)
    haskey(value, symbol) && return value[symbol]
    error("missing cache field $key")
end

function dmaybe(value, key::AbstractString, default=nothing)
    value isa AbstractDict || return default
    haskey(value, key) && return value[key]
    symbol = Symbol(key)
    haskey(value, symbol) && return value[symbol]
    default
end

function array_sha256(values::AbstractArray{<:Number})
    owned = Array(values)
    bytes2hex(SHA.sha256(reinterpret(UInt8, vec(owned))))
end

bits_sha256(bits) = bytes2hex(SHA.sha256(Vector{UInt8}(BitVector(bits))))

function tomlify(value)
    value === nothing && return "none"
    value isa Symbol && return String(value)
    value isa NamedTuple && return Dict(String(key) => tomlify(item)
        for (key, item) in pairs(value))
    value isa AbstractDict && return Dict(String(key) => tomlify(item)
        for (key, item) in value)
    value isa Tuple && return [tomlify(item) for item in value]
    value isa AbstractVector && return [tomlify(item) for item in value]
    value isa AbstractMatrix && return [
        [tomlify(value[row, column]) for column in axes(value, 2)]
        for row in axes(value, 1)]
    value isa Complex && return Dict(
        "real" => Float64(real(value)), "imag" => Float64(imag(value)))
    value
end

function atomic_toml(path, value)
    mkpath(dirname(path))
    temporary = path * ".staging-$(getpid())-$(time_ns())"
    open(temporary, "w") do io
        TOML.print(io, value; sorted=true)
        flush(io)
        ccall(:fsync, Cint, (Cint,), fd(io)) == 0 || error(
            "fsync failed for $temporary")
    end
    ispath(path) && error("refusing to replace existing output: $path")
    mv(temporary, path)
    path
end

function atomic_serialize(path, value)
    mkpath(dirname(path))
    temporary = path * ".staging-$(getpid())-$(time_ns())"
    open(temporary, "w") do io
        serialize(io, value)
        flush(io)
        ccall(:fsync, Cint, (Cint,), fd(io)) == 0 || error(
            "fsync failed for $temporary")
    end
    ispath(path) && error("refusing to replace existing output: $path")
    mv(temporary, path)
    path
end

function atomic_text(path, content::AbstractString)
    mkpath(dirname(path))
    temporary = path * ".staging-$(getpid())-$(time_ns())"
    open(temporary, "w") do io
        write(io, content)
        flush(io)
        ccall(:fsync, Cint, (Cint,), fd(io)) == 0 || error(
            "fsync failed for $temporary")
    end
    ispath(path) && error("refusing to replace existing output: $path")
    mv(temporary, path)
    path
end

function flatten_record!(target::Dict{String,Any}, prefix::String, value)
    if value isa NamedTuple || value isa AbstractDict
        for (key, item) in pairs(value)
            name = isempty(prefix) ? String(key) : "$(prefix).$(key)"
            flatten_record!(target, name, item)
        end
    elseif value isa Tuple || value isa AbstractArray
        target[prefix] = join(string.(collect(value)), ";")
    else
        target[prefix] = value
    end
    target
end

function csv_escape(value)
    text = value === nothing ? "" : string(value)
    occursin(r"[,\"\n\r]", text) || return text
    "\"" * replace(text, "\"" => "\"\"") * "\""
end

function csv_text(rows)
    flattened = Dict{String,Any}[]
    columns = Set{String}()
    for row in rows
        flat = flatten_record!(Dict{String,Any}(), "", row)
        push!(flattened, flat)
        union!(columns, keys(flat))
    end
    ordered = sort!(collect(columns))
    io = IOBuffer()
    println(io, join(csv_escape.(ordered), ","))
    for row in flattened
        println(io, join((csv_escape(get(row, column, ""))
                          for column in ordered), ","))
    end
    String(take!(io))
end

function deserialize_file(path)
    open(path, "r") do io
        deserialize(io)
    end
end

function numeric_finite(value)
    value isa AbstractFloat && return isfinite(value)
    value isa Complex && return isfinite(value)
    value isa AbstractDict && return all(numeric_finite, values(value))
    value isa NamedTuple && return all(numeric_finite, values(value))
    value isa Tuple && return all(numeric_finite, value)
    value isa AbstractArray && return all(numeric_finite, value)
    true
end

function summary(values::AbstractVector{<:Real})
    data = Float64.(values)
    isempty(data) && return Dict{String,Any}(
        "count" => 0, "minimum" => 0.0, "median" => 0.0,
        "mean" => 0.0, "maximum" => 0.0, "sum" => 0.0,
        "rms" => 0.0)
    Dict{String,Any}(
        "count" => length(data),
        "minimum" => minimum(data),
        "median" => median(data),
        "mean" => mean(data),
        "maximum" => maximum(data),
        "sum" => sum(data),
        "rms" => sqrt(mean(abs2, data)),
    )
end

function _validated_frozen_coordinate()
    facade = getfield(Main, :CAJODE)
    getfield(facade, :SOURCE_SHA256).coordinate_admm ==
        "23115d0aef0ddb73a231e8428906f14c754e5790d04d1c1efcbd884b16d5ab84" ||
        error("frozen coordinate source identity changed")
    getfield(facade, :CoordinateADMM)
end

function _validated_loaded_solver(backend, coordinate, receiver_core)
    solver = getfield(backend, :LeastSquaresParityADMM)
    getfield(solver, :Coordinate) === coordinate || error(
        "candidate did not reuse the frozen coordinate module")
    getfield(solver, :Core) === receiver_core || error(
        "candidate did not reuse the loaded ReceiverCore")
    solver
end

function load_frozen_solver()
    require_hash(CARD, CARD_SHA256, "diagnostic card")
    require_hash(CANDIDATE, CANDIDATE_SHA256, "candidate source")
    require_hash(FROZEN_FACADE, FROZEN_FACADE_SHA256, "frozen CAJODE facade")
    frozen_source_root = dirname(FROZEN_FACADE)
    for (relative, expected) in FROZEN_INCLUDED_SOURCES
        require_hash(joinpath(frozen_source_root, relative), expected,
            "frozen included source $relative")
    end
    if !isdefined(Main, :CAJODE)
        Base.include(Main, FROZEN_FACADE)
    end
    coordinate = Base.invokelatest(_validated_frozen_coordinate)
    backend = Module(:RobustScreenPhaseBBackend)
    Core.eval(backend, :(const CoordinateADMM = $coordinate))
    Base.include(backend, CANDIDATE)
    Base.invokelatest(_validated_loaded_solver, backend, coordinate,
        JadeJcade.ReceiverCore)
end

_loaded_bit_checks() = getfield(@__MODULE__, :PhaseBBitChecks)

function load_bit_checks()
    require_hash(BIT_CHECKS, BIT_CHECKS_SHA256, "Phase-B bit checks")
    if !isdefined(@__MODULE__, :PhaseBBitChecks)
        Base.include(@__MODULE__, BIT_CHECKS)
    end
    Base.invokelatest(_loaded_bit_checks)
end

function verify_frozen_sources_after()
    require_hash(CARD, CARD_SHA256, "post-diagnostic card")
    require_hash(CANDIDATE, CANDIDATE_SHA256, "post-diagnostic candidate")
    require_hash(BIT_CHECKS, BIT_CHECKS_SHA256,
        "post-diagnostic Phase-B bit checks")
    require_hash(FROZEN_FACADE, FROZEN_FACADE_SHA256,
        "post-diagnostic frozen facade")
    frozen_source_root = dirname(FROZEN_FACADE)
    for (relative, expected) in FROZEN_INCLUDED_SOURCES
        require_hash(joinpath(frozen_source_root, relative), expected,
            "post-diagnostic frozen source $relative")
    end
    true
end

function smooth_edges(raw)
    Tuple{Int,Int}[(Int(edge[1]), Int(edge[2])) for edge in raw]
end

function problem_from_cache(cache)
    stored = dget(cache, "problem")
    code_data = dget(cache, "code")
    layouts = dget(cache, "layouts")
    fixed = BitVector(dget(stored, "fixed"))
    fixed_bits = BitVector(dget(stored, "fixed_bits"))
    nbits = Int(dget(stored, "nbits"))
    length(fixed) == length(fixed_bits) == nbits || error(
        "cached fixed-bit arrays differ from nbits")
    check_vars = [Int.(check) for check in dget(code_data, "check_vars")]
    code = (; check_vars)
    local_data = dget(stored, "locals")
    length(local_data) == length(layouts) || error(
        "cached local/layout symbol counts differ")
    locals = Any[]
    sizehint!(locals, length(local_data))
    for symbol in eachindex(local_data)
        item = local_data[symbol]
        layout = layouts[symbol]
        data_idx = dmaybe(item, "data_idx", dget(layout, "data_idx"))
        push!(locals, (;
            active=Int.(dget(item, "active")),
            neighbor_idx=Matrix{Int}(dget(item, "neighbor_idx")),
            symbol_slots=Int.(dget(item, "symbol_slots")),
            smooth_edges=smooth_edges(dget(item, "smooth_edges")),
            pilot_idx=Int.(dget(item, "pilot_idx")),
            ici_half_width=Int(dget(item, "ici_half_width")),
            fixed_symbols=ComplexF64.(dget(item, "fixed_symbols")),
            bit_indices=Matrix{Int}(dget(item, "bit_indices")),
            data_idx=Int.(data_idx),
            inner_mask=copy(fixed),
            inner_bits=copy(fixed_bits),
        ))
    end
    problem = (;
        code,
        locals,
        y=ComplexF64.(dget(stored, "y")),
        C0=ComplexF64.(dget(stored, "C0")),
        variances=Float64.(dget(stored, "variances")),
        scales=Float64.(dget(stored, "scales")),
        fixed,
        fixed_bits,
        nbits,
    )
    size(problem.y, 2) == length(locals) == length(problem.variances) ==
        length(problem.scales) || error("cached problem symbol counts differ")
    size(problem.C0, 3) == length(locals) || error(
        "cached channel symbol count differs")
    all(isfinite, problem.y) && all(isfinite, problem.C0) &&
        all(value -> isfinite(value) && value > 0.0, problem.variances) &&
        all(value -> isfinite(value) && value > 0.0, problem.scales) ||
        error("cached problem contains invalid numerical data")
    problem
end

function active_channel_mask(problem)
    mask = falses(size(problem.C0))
    for (symbol, local_problem) in enumerate(problem.locals)
        for carrier in local_problem.active, slot in axes(problem.C0, 1)
            local_problem.neighbor_idx[slot, carrier] == 0 && continue
            mask[slot, carrier, symbol] = true
        end
    end
    mask
end

function state_for(solver, problem, plan, C, b)
    Base.invokelatest(getfield(solver, :initialize),
        problem, ComplexF64.(C), Float64.(b); plan)
end

@inline independent_pm(bit::Bool) = bit ? -1.0 : 1.0

function independent_symbols(problem, local_problem, b)
    symbols = ComplexF64.(local_problem.fixed_symbols)
    root_two = sqrt(2.0)
    for (tone, carrier) in enumerate(local_problem.data_idx)
        i_bit = Int(local_problem.bit_indices[1, tone])
        q_bit = Int(local_problem.bit_indices[2, tone])
        i_value = problem.fixed[i_bit] ?
            independent_pm(problem.fixed_bits[i_bit]) :
            1.0 - 2.0 * Float64(b[i_bit])
        q_value = q_bit == 0 ? 1.0 : problem.fixed[q_bit] ?
            independent_pm(problem.fixed_bits[q_bit]) :
            1.0 - 2.0 * Float64(b[q_bit])
        symbols[carrier] = complex(i_value, q_value) / root_two
    end
    symbols
end

function temporal_value_gradient(problem, C, prior)
    gradient = zeros(ComplexF64, size(C))
    per_pair = Float64[]
    counts = Int[]
    for symbol in eachindex(prior.gain)
        gain = ComplexF64(prior.gain[symbol])
        precision = Float64(prior.precision[symbol])
        this = problem.locals[symbol]
        next = problem.locals[symbol + 1]
        next_active = Set(Int.(next.active))
        value = 0.0
        count = 0
        for carrier in this.active
            carrier in next_active || continue
            for slot in axes(C, 1)
                this.neighbor_idx[slot, carrier] == 0 && continue
                next.neighbor_idx[slot, carrier] == 0 && continue
                innovation = C[slot, carrier, symbol + 1] -
                    gain * C[slot, carrier, symbol]
                value += precision * abs2(innovation)
                gradient[slot, carrier, symbol] -=
                    precision * conj(gain) * innovation
                gradient[slot, carrier, symbol + 1] +=
                    precision * innovation
                count += 1
            end
        end
        push!(per_pair, value)
        push!(counts, count)
    end
    (; value=sum(per_pair), per_pair, counts, gradient)
end

function frequency_value_gradient(problem, C; weight=FREQUENCY_WEIGHT)
    gradient = zeros(ComplexF64, size(C))
    per_symbol = Float64[]
    used = 0
    skipped = 0
    for (symbol, local_problem) in enumerate(problem.locals)
        inverse_variance = inv(Float64(problem.variances[symbol]))
        value = 0.0
        for (left_slot, right_slot) in local_problem.smooth_edges
            left = local_problem.active[left_slot]
            right = local_problem.active[right_slot]
            for slot in axes(C, 1)
                if local_problem.neighbor_idx[slot, left] == 0 ||
                        local_problem.neighbor_idx[slot, right] == 0
                    skipped += 1
                    continue
                end
                difference =
                    (C[slot, right, symbol] - problem.C0[slot, right, symbol]) -
                    (C[slot, left, symbol] - problem.C0[slot, left, symbol])
                scale = Float64(weight) * inverse_variance
                value += scale * abs2(difference)
                gradient[slot, left, symbol] -= scale * difference
                gradient[slot, right, symbol] += scale * difference
                used += 1
            end
        end
        push!(per_symbol, value)
    end
    (; value=sum(per_symbol), per_symbol, gradient, used, skipped)
end

function manual_evaluation(solver, problem, plan, C, b, config, prior;
                           frozen_weights=nothing,
                           frequency_weight=0.0)
    state = state_for(solver, problem, plan, C, b)
    active = active_channel_mask(problem)
    data_gradient = zeros(ComplexF64, size(C))
    energies = zeros(Float64, length(problem.y))
    weights = ones(Float64, length(problem.y))
    robust_values = Float64[]
    physical = 0.0
    expected_variance = 0.0
    minimum_symbol_variance = Inf
    maximum_symbol_variance = -Inf
    row = LinearIndices(problem.y)
    for (symbol, local_problem) in enumerate(problem.locals)
        symbols = independent_symbols(problem, local_problem, b)
        inverse_variance = inv(Float64(problem.variances[symbol]))
        for carrier in local_problem.active
            prediction = zero(ComplexF64)
            row_expected = 0.0
            variances = zeros(Float64, size(C, 1))
            for slot in axes(C, 1)
                neighbor = local_problem.neighbor_idx[slot, carrier]
                neighbor == 0 && continue
                prediction += C[slot, carrier, symbol] * symbols[neighbor]
                if local_problem.symbol_slots[neighbor] > 0
                    variance = Float64(config.expected_variance_weight) *
                        (1.0 - abs2(symbols[neighbor]))
                    variances[slot] = variance
                    minimum_symbol_variance = min(
                        minimum_symbol_variance, variance)
                    maximum_symbol_variance = max(
                        maximum_symbol_variance, variance)
                    row_expected += abs2(C[slot, carrier, symbol]) * variance
                end
            end
            residual = prediction - problem.y[carrier, symbol]
            row_physical = inverse_variance * abs2(residual)
            row_variance = inverse_variance * row_expected
            energy = row_physical + row_variance
            isfinite(energy) && energy >= 0.0 || error(
                "manual observation energy is invalid")
            index = row[carrier, symbol]
            energies[index] = energy
            physical += row_physical
            expected_variance += row_variance
            weight = frozen_weights === nothing ?
                solver.huber_weight(energy, config.delta) :
                Float64(frozen_weights[index])
            isfinite(weight) && 0.0 < weight <= 1.0 || error(
                "manual observation weight is invalid")
            weights[index] = weight
            fit = frozen_weights === nothing ?
                solver.huber_fit(energy, config.delta) :
                weight * energy + solver.huber_dual(weight, config.delta)
            push!(robust_values, fit)
            for slot in axes(C, 1)
                neighbor = local_problem.neighbor_idx[slot, carrier]
                neighbor == 0 && continue
                data_gradient[slot, carrier, symbol] += weight *
                    inverse_variance * (
                        conj(symbols[neighbor]) * residual +
                        variances[slot] * C[slot, carrier, symbol])
            end
        end
    end
    isempty(robust_values) && error("manual objective has no active rows")
    anchor_gradient = zeros(ComplexF64, size(C))
    anchor = 0.0
    for symbol in axes(C, 3)
        scale = Float64(config.lambda) / Float64(problem.variances[symbol])
        correction = (@view C[:, :, symbol]) .-
            (@view problem.C0[:, :, symbol])
        anchor += scale * sum(abs2, correction)
        anchor_gradient[:, :, symbol] .= scale .* correction
    end
    binary = 0.0
    for bit in eachindex(b)
        problem.fixed[bit] && continue
        binary += Float64(config.beta) * Float64(b[bit]) *
            (1.0 - Float64(b[bit]))
    end
    temporal = temporal_value_gradient(problem, C, prior)
    frequency = frequency_weight == 0.0 ?
        (; value=0.0, per_symbol=zeros(Float64, length(problem.locals)),
           gradient=zeros(ComplexF64, size(C)), used=0, skipped=0) :
        frequency_value_gradient(problem, C; weight=frequency_weight)
    fit = sum(robust_values)
    loss = fit + anchor + binary + temporal.value + frequency.value
    gradient = data_gradient .+ anchor_gradient .+
        temporal.gradient .+ frequency.gradient
    active_values = gradient[active]
    denominator = max(1.0,
        maximum(abs, data_gradient[active]; init=0.0) +
        maximum(abs, anchor_gradient[active]; init=0.0) +
        maximum(abs, temporal.gradient[active]; init=0.0) +
        maximum(abs, frequency.gradient[active]; init=0.0))
    relative_kkt = maximum(abs, active_values; init=0.0) / denominator
    term_count = length(robust_values) + length(C) +
        sum(temporal.counts) + count(!, problem.fixed) + frequency.used
    gamma = term_count * eps(Float64) /
        max(eps(Float64), 1.0 - term_count * eps(Float64))
    absolute_sum = sum(abs, robust_values) + abs(anchor) + abs(binary) +
        abs(temporal.value) + abs(frequency.value)
    arithmetic_error_bound = gamma * absolute_sum +
        64eps(Float64) * max(1.0, absolute_sum)
    if !isfinite(minimum_symbol_variance)
        minimum_symbol_variance = 0.0
        maximum_symbol_variance = 0.0
    end
    (; loss, fit, physical, expected_variance, anchor, binary,
       temporal=temporal.value, frequency=frequency.value,
       energies, weights, gradient, data_gradient, anchor_gradient,
       temporal_gradient=temporal.gradient,
       frequency_gradient=frequency.gradient,
       active_mask=active, relative_kkt, denominator,
       minimum_symbol_variance, maximum_symbol_variance,
       arithmetic_error_bound, term_count, absolute_sum,
       temporal_per_pair=temporal.per_pair,
       frequency_per_symbol=frequency.per_symbol,
       frequency_used_slots=frequency.used,
       frequency_skipped_slots=frequency.skipped,
       state)
end

function candidate_objective(solver, problem, state, plan, config, workspace)
    Base.invokelatest(getfield(solver, :objective), problem, state, plan;
        config, augmented=false, workspace)
end

function evaluation_agreement(candidate, manual)
    difference = abs(Float64(candidate.loss) - Float64(manual.loss))
    tolerance = manual.arithmetic_error_bound +
        DIRECT_COMPARISON_RTOL * max(1.0, abs(candidate.loss), abs(manual.loss))
    (; difference, tolerance, passed=difference <= tolerance)
end

function independent_frozen_kkt(solver, problem, plan, C, b, config, prior,
                                weights; frequency_weight=0.0)
    evaluated = manual_evaluation(solver, problem, plan, C, b, config, prior;
        frozen_weights=weights, frequency_weight)
    (; relative_kkt=evaluated.relative_kkt,
       maximum_absolute=maximum(abs,
           evaluated.gradient[evaluated.active_mask]; init=0.0),
       tolerance=LINEAR_KKT_TOLERANCE,
       passed=evaluated.relative_kkt <= LINEAR_KKT_TOLERANCE,
       evaluated)
end

function profile_gap_bound(problem, evaluated, config)
    minimum_anchor = minimum(Float64(config.lambda) ./ problem.variances)
    literal_variance_nonnegative =
        evaluated.minimum_symbol_variance >= 0.0
    gradient_squared = sum(abs2,
        evaluated.gradient[evaluated.active_mask])
    bound = literal_variance_nonnegative ?
        gradient_squared / minimum_anchor : 0.0
    (; available=literal_variance_nonnegative,
       reason=literal_variance_nonnegative ?
           "nonnegative literal symbol variances; pseudo-Huber residual norm convex; full anchor strongly convex" :
           "negative literal symbol-variance roundoff prevents the registered convexity bound",
       minimum_anchor_coefficient=minimum_anchor,
       minimum_literal_symbol_variance=evaluated.minimum_symbol_variance,
       wirtinger_gradient_squared=gradient_squared,
       upper_bound=bound)
end

function nonlinear_profile(solver, problem, plan, config, prior, b, C_start,
                           start_name)
    state = state_for(solver, problem, plan, C_start, b)
    workspace = solver.prepare_workspace(problem)
    history = Dict{String,Any}[]
    converged = false
    all_certified = true
    for iteration in 1:PROFILE_MAX_REFRESHES
        before_C = copy(state.C)
        before_candidate = candidate_objective(
            solver, problem, state, plan, config, workspace)
        before_manual = manual_evaluation(
            solver, problem, plan, state.C, state.b, config, prior)
        before_agreement = evaluation_agreement(before_candidate, before_manual)
        weights = copy(before_manual.weights)
        candidate_energies = zeros(Float64, length(problem.y))
        solver.observation_energies!(candidate_energies, problem, state;
            config, workspace)
        energy_error = maximum(abs,
            candidate_energies .- before_manual.energies)
        energy_tolerance = DIRECT_COMPARISON_RTOL * max(1.0,
            maximum(abs, candidate_energies; init=0.0),
            maximum(abs, before_manual.energies; init=0.0))
        q_before = solver.surrogate(
            problem, state, plan, weights; config, augmented=false, workspace)
        touch_tolerance = before_manual.arithmetic_error_bound +
            DIRECT_COMPARISON_RTOL * max(1.0, abs(q_before),
                abs(before_manual.loss))
        touch = abs(q_before - before_manual.loss) <= touch_tolerance
        certificate = solver.channel_update!(problem, state;
            config, kkt_tolerance=LINEAR_KKT_TOLERANCE,
            workspace, weights)
        Bool(certificate.mutation_performed) || error(
            "profile channel solve refused mutation")
        after_candidate = candidate_objective(
            solver, problem, state, plan, config, workspace)
        after_manual = manual_evaluation(
            solver, problem, plan, state.C, state.b, config, prior)
        after_agreement = evaluation_agreement(after_candidate, after_manual)
        q_after = solver.surrogate(
            problem, state, plan, weights; config, augmented=false, workspace)
        frozen = independent_frozen_kkt(solver, problem, plan, state.C,
            state.b, config, prior, weights)
        objective_tolerance = before_manual.arithmetic_error_bound +
            after_manual.arithmetic_error_bound +
            DIRECT_COMPARISON_RTOL * max(1.0, abs(before_manual.loss))
        surrogate_tolerance = DIRECT_COMPARISON_RTOL *
            max(1.0, abs(q_before), abs(q_after))
        actual_nonincrease =
            after_manual.loss <= before_manual.loss + objective_tolerance
        surrogate_nonincrease = q_after <= q_before + surrogate_tolerance
        majorization = after_manual.loss <= q_after + objective_tolerance
        channel_change = norm(state.C .- before_C) / max(1.0, norm(before_C))
        weight_change = maximum(abs,
            after_manual.weights .- weights)
        padding_exact = all(
            state.C[.!after_manual.active_mask] .==
            problem.C0[.!after_manual.active_mask])
        iteration_valid = before_agreement.passed && after_agreement.passed &&
            energy_error <= energy_tolerance && touch &&
            Bool(certificate.stationarity_passed) &&
            Bool(certificate.conditional_surrogate_exact) &&
            frozen.passed && actual_nonincrease && surrogate_nonincrease &&
            majorization && padding_exact
        all_certified &= iteration_valid
        push!(history, Dict{String,Any}(
            "iteration" => iteration,
            "objective_before" => before_manual.loss,
            "objective_after" => after_manual.loss,
            "objective_change" => after_manual.loss - before_manual.loss,
            "surrogate_before" => q_before,
            "surrogate_after" => q_after,
            "channel_relative_change" => channel_change,
            "maximum_weight_change" => weight_change,
            "true_relative_kkt" => after_manual.relative_kkt,
            "frozen_relative_kkt" => frozen.relative_kkt,
            "candidate_maximum_relative_kkt" =>
                Float64(certificate.maximum_relative_kkt),
            "touch_passed" => touch,
            "surrogate_nonincrease" => surrogate_nonincrease,
            "actual_nonincrease" => actual_nonincrease,
            "majorization_passed" => majorization,
            "padding_exactly_C0" => padding_exact,
            "candidate_objective_agreement_before" =>
                tomlify(before_agreement),
            "candidate_objective_agreement_after" =>
                tomlify(after_agreement),
            "energy_maximum_absolute_error" => energy_error,
            "energy_tolerance" => energy_tolerance,
            "iteration_valid" => iteration_valid,
        ))
        if channel_change <= PROFILE_CHANGE_TOLERANCE &&
                weight_change <= PROFILE_CHANGE_TOLERANCE &&
                after_manual.relative_kkt <= PROFILE_KKT_TOLERANCE
            converged = true
            break
        end
    end
    final = manual_evaluation(
        solver, problem, plan, state.C, state.b, config, prior)
    gap = profile_gap_bound(problem, final, config)
    valid = converged && all_certified &&
        final.relative_kkt <= PROFILE_KKT_TOLERANCE
    report = Dict{String,Any}(
        "start" => String(start_name),
        "converged" => converged,
        "valid" => valid,
        "refreshes" => length(history),
        "maximum_refreshes" => PROFILE_MAX_REFRESHES,
        "change_tolerance" => PROFILE_CHANGE_TOLERANCE,
        "true_kkt_tolerance" => PROFILE_KKT_TOLERANCE,
        "final_objective" => final.loss,
        "final_relative_kkt" => final.relative_kkt,
        "profile_gap_bound" => tomlify(gap),
        "channel_sha256" => array_sha256(state.C),
        "history" => history,
    )
    (; C=copy(state.C), state, final, gap, report, valid)
end

function hard_expected_variance_bound(solver, problem, plan, config, prior,
                                      b, C)
    all(bit -> bit == 0.0 || bit == 1.0, b) || error(
        "expected-variance roundoff bound requires a hard vector")
    evaluated = manual_evaluation(
        solver, problem, plan, C, b, config, prior)
    state = evaluated.state
    maximum_literal_variance = 0.0
    weighted_coefficient_sum = 0.0
    products = 0
    for (symbol, local_problem) in enumerate(problem.locals)
        symbols = independent_symbols(problem, local_problem, b)
        inverse_variance = inv(Float64(problem.variances[symbol]))
        for carrier in local_problem.active, slot in axes(C, 1)
            neighbor = local_problem.neighbor_idx[slot, carrier]
            neighbor == 0 && continue
            local_problem.symbol_slots[neighbor] > 0 || continue
            literal = Float64(config.expected_variance_weight) *
                (1.0 - abs2(symbols[neighbor]))
            maximum_literal_variance = max(
                maximum_literal_variance, abs(literal))
            weighted_coefficient_sum +=
                inverse_variance * abs2(C[slot, carrier, symbol])
            products += 1
        end
    end
    product_bound = maximum_literal_variance * weighted_coefficient_sum
    gamma = products * eps(Float64) /
        max(eps(Float64), 1.0 - products * eps(Float64))
    summation_bound = gamma * product_bound
    upper_bound = product_bound + summation_bound
    tolerance = upper_bound + 64eps(Float64) * max(1.0, upper_bound)
    measured = abs(evaluated.expected_variance)
    (; measured, maximum_literal_variance, weighted_coefficient_sum,
       products, product_bound, summation_gamma=gamma, summation_bound,
       upper_bound, tolerance, passed=measured <= tolerance)
end

function objective_difference(left, right; left_gap=0.0, right_gap=0.0,
                              gap_available=true)
    value = Float64(left.loss) - Float64(right.loss)
    numerical = Float64(left.arithmetic_error_bound) +
        Float64(right.arithmetic_error_bound)
    profile = gap_available ? Float64(left_gap) + Float64(right_gap) : 0.0
    total = numerical + profile
    (; value, numerical_error_bound=numerical,
       profile_suboptimality_bound=profile,
       profile_bound_available=gap_available,
       propagated_bound=gap_available ? total : nothing,
       sign_certified=gap_available && abs(value) > total,
       favored=!gap_available ? "unavailable_without_profile_bound" :
           abs(value) <= total ? "numerically unresolved" :
           (value > 0 ? "right" : "left"))
end

function evaluation_record(evaluated)
    Dict{String,Any}(
        "loss" => evaluated.loss,
        "fit" => evaluated.fit,
        "physical" => evaluated.physical,
        "expected_variance" => evaluated.expected_variance,
        "anchor" => evaluated.anchor,
        "binary" => evaluated.binary,
        "temporal" => evaluated.temporal,
        "frequency" => evaluated.frequency,
        "relative_channel_kkt" => evaluated.relative_kkt,
        "channel_kkt_denominator" => evaluated.denominator,
        "arithmetic_error_bound" => evaluated.arithmetic_error_bound,
        "absolute_term_sum" => evaluated.absolute_sum,
        "minimum_literal_symbol_variance" =>
            evaluated.minimum_symbol_variance,
        "maximum_literal_symbol_variance" =>
            evaluated.maximum_symbol_variance,
        "temporal_per_pair" => evaluated.temporal_per_pair,
        "frequency_per_symbol" => evaluated.frequency_per_symbol,
    )
end

function fixed_evaluation_record(solver, problem, plan, config, prior, C, b)
    evaluated = manual_evaluation(
        solver, problem, plan, C, b, config, prior)
    workspace = solver.prepare_workspace(problem)
    candidate = candidate_objective(
        solver, problem, evaluated.state, plan, config, workspace)
    agreement = evaluation_agreement(candidate, evaluated)
    agreement.passed || error(
        "independent and candidate objectives disagree at a fixed channel")
    record = evaluation_record(evaluated)
    record["candidate_loss"] = Float64(candidate.loss)
    record["candidate_agreement"] = tomlify(agreement)
    record
end

function profile_grid(solver, problem, plan, config, prior, terminal_b,
                      returned, truth, terminal_C)
    vectors = Dict(
        "terminal_relaxed" => Float64.(terminal_b),
        "returned_hard" => Float64.(returned),
        "truth_hard" => Float64.(truth),
    )
    starts = Dict(
        "C0" => copy(problem.C0),
        "stored_terminal" => copy(terminal_C),
    )
    fixed = Dict{String,Any}()
    profiles = Dict{String,Any}()
    all_valid = true
    for (name, b) in sort!(collect(vectors); by=first)
        fixed[name] = Dict(
            "C0" => fixed_evaluation_record(
                solver, problem, plan, config, prior, problem.C0, b),
            "stored_terminal" => fixed_evaluation_record(
                solver, problem, plan, config, prior, terminal_C, b),
        )
        per_start = Dict{String,Any}()
        solved = Dict{String,Any}()
        for (start_name, C_start) in sort!(collect(starts); by=first)
            profile = nonlinear_profile(solver, problem, plan, config, prior,
                b, C_start, start_name)
            per_start[start_name] = profile.report
            solved[start_name] = profile
            all_valid &= profile.valid
        end
        first_profile = solved["C0"]
        second_profile = solved["stored_terminal"]
        relative_channel = norm(first_profile.C .- second_profile.C) /
            max(1.0, norm(first_profile.C), norm(second_profile.C))
        objective_difference_between_starts = abs(
            first_profile.final.loss - second_profile.final.loss)
        objective_tolerance = first_profile.final.arithmetic_error_bound +
            second_profile.final.arithmetic_error_bound +
            1e-8 * max(1.0, abs(first_profile.final.loss),
                abs(second_profile.final.loss))
        locally_ambiguous = relative_channel > 1e-8 ||
            objective_difference_between_starts > objective_tolerance
        per_start["start_comparison"] = Dict(
            "relative_channel_difference" => relative_channel,
            "objective_absolute_difference" =>
                objective_difference_between_starts,
            "objective_tolerance" => objective_tolerance,
            "locally_ambiguous" => locally_ambiguous,
        )
        profiles[name] = (; solved, report=per_start,
            locally_ambiguous)
    end
    comparisons = Dict{String,Any}()
    terminal_returned = manual_evaluation(solver, problem, plan, terminal_C,
        vectors["returned_hard"], config, prior)
    terminal_truth = manual_evaluation(solver, problem, plan, terminal_C,
        vectors["truth_hard"], config, prior)
    comparisons["stored_terminal_channel_returned_minus_truth"] = tomlify(
        objective_difference(terminal_returned, terminal_truth))
    for start_name in keys(starts)
        returned_profile = profiles["returned_hard"].solved[start_name]
        truth_profile = profiles["truth_hard"].solved[start_name]
        gap_available = returned_profile.gap.available &&
            truth_profile.gap.available
        comparisons["own_stationary_channels_$(start_name)_returned_minus_truth"] =
            tomlify(objective_difference(
                returned_profile.final, truth_profile.final;
                left_gap=returned_profile.gap.upper_bound,
                right_gap=truth_profile.gap.upper_bound,
                gap_available))
    end
    hard_bounds = Dict{String,Any}()
    for name in ("returned_hard", "truth_hard")
        hard_bounds[name] = Dict{String,Any}()
        for (channel_name, C) in (("C0", problem.C0),
                                  ("stored_terminal", terminal_C))
            hard_bounds[name][channel_name] = tomlify(
                hard_expected_variance_bound(solver, problem, plan, config,
                    prior, vectors[name], C))
        end
        for start_name in keys(starts)
            profile = profiles[name].solved[start_name]
            hard_bounds[name]["profile_$(start_name)"] = tomlify(
                hard_expected_variance_bound(solver, problem, plan, config,
                    prior, vectors[name], profile.C))
        end
    end
    all_bounds = all(values(hard_bounds)) do by_channel
        all(record -> Bool(record["passed"]), values(by_channel))
    end
    (; vectors, fixed, profiles, comparisons, hard_bounds,
       valid=all_valid && all_bounds)
end

function frozen_temporal_config(solver, config, prior;
                                frequency_weight=0.0)
    coordinate = solver.Coordinate.Config(
        expected_variance_weight=config.expected_variance_weight,
        channel_anchor_weight=config.lambda,
        channel_smoothness_weight=Float64(frequency_weight),
        beta=config.beta,
        rho=config.rho)
    robust = solver.FrozenRobust.RobustConfig(coordinate, config.delta)
    solver.FrozenTemporal.TemporalConfig(robust, prior)
end

function solve_frozen_system(solver, problem, plan, config, prior, b,
                             weights; frequency_weight=0.0)
    state = state_for(solver, problem, plan, problem.C0, b)
    temporal_config = frozen_temporal_config(solver, config, prior;
        frequency_weight)
    system = solver.FrozenTemporal.coupled_system(
        problem, state, weights; config=temporal_config)
    system.variable_count > 0 || error("empty frozen channel system")
    factor = cholesky(Hermitian(system.normal); check=true)
    solution = factor \ system.rhs
    all(isfinite, solution) || error("nonfinite frozen system solution")
    residual = Hermitian(system.normal) * solution - system.rhs
    rhs_norm = norm(system.rhs)
    relative_kkt = norm(residual) / max(1.0, rhs_norm)
    C = copy(problem.C0)
    for (local_index, global_index) in enumerate(system.global_indices)
        C[global_index] = solution[local_index]
    end
    independent = independent_frozen_kkt(solver, problem, plan, C, b,
        config, prior, weights; frequency_weight)
    relative_kkt <= LINEAR_KKT_TOLERANCE || error(
        "assembled system failed relative KKT: $relative_kkt")
    independent.passed || error(
        "independent frozen system failed relative KKT")
    padding = .!active_channel_mask(problem)
    padding_exact = all(C[padding] .== problem.C0[padding])
    padding_exact || error("frozen system changed inactive padding")
    (; C, system, solution, factor, relative_kkt, rhs_norm,
       independent, temporal_config, padding_exact)
end

function cache_equivalence(solver, problem, plan, config, prior, b, state,
                           weights, temporal_config, fresh;
                           frequency_weight=0.0)
    cache = Main.CAJODE.build_channel_cache(
        problem, state, weights; config=temporal_config)
    cached = Main.CAJODE.Implementation.S1.cached_system(cache)
    cached_solution = cache.factor \ cached.rhs
    cached_C = copy(problem.C0)
    for (local_index, global_index) in enumerate(cached.global_indices)
        cached_C[global_index] = cached_solution[local_index]
    end
    matrix_structure_equal = cached.normal.colptr == fresh.system.normal.colptr &&
        rowvals(cached.normal) == rowvals(fresh.system.normal)
    matrix_values_equal = isequal(
        nonzeros(cached.normal), nonzeros(fresh.system.normal))
    rhs_equal = isequal(cached.rhs, fresh.system.rhs)
    global_indices_equal = cached.global_indices == fresh.system.global_indices
    offsets_equal = cached.offsets == fresh.system.offsets
    symbol_counts_equal = cached.symbol_counts == fresh.system.symbol_counts
    coupled_entries_equal =
        cached.coupled_entries == fresh.system.coupled_entries
    permutation_equal = cache.factor.p == fresh.factor.p
    solution_relative_error = norm(cached_solution .- fresh.solution) /
        max(1.0, norm(fresh.solution))
    channel_relative_error = norm(cached_C .- fresh.C) /
        max(1.0, norm(fresh.C))
    cached_objective = manual_evaluation(solver, problem, plan, cached_C, b,
        config, prior; frozen_weights=weights, frequency_weight)
    fresh_objective = manual_evaluation(solver, problem, plan, fresh.C, b,
        config, prior; frozen_weights=weights, frequency_weight)
    objective_relative_error = abs(
        cached_objective.loss - fresh_objective.loss) /
        max(1.0, abs(fresh_objective.loss))
    matrix_relative_error = norm(cached.normal - fresh.system.normal) /
        max(1.0, norm(fresh.system.normal))
    rhs_relative_error = norm(cached.rhs .- fresh.system.rhs) /
        max(1.0, norm(fresh.system.rhs))
    solution_passed = solution_relative_error <= DIRECT_COMPARISON_RTOL
    passed = matrix_structure_equal &&
        matrix_relative_error <= DIRECT_COMPARISON_RTOL &&
        rhs_relative_error <= DIRECT_COMPARISON_RTOL &&
        global_indices_equal && offsets_equal && symbol_counts_equal &&
        coupled_entries_equal && solution_passed &&
        channel_relative_error <= DIRECT_COMPARISON_RTOL &&
        objective_relative_error <= DIRECT_COMPARISON_RTOL
    (; matrix_structure_equal, matrix_values_equal, rhs_equal,
       global_indices_equal, offsets_equal, symbol_counts_equal,
       coupled_entries_equal, permutation_equal, matrix_relative_error,
       rhs_relative_error, solution_relative_error, channel_relative_error,
       objective_relative_error,
       tolerance=DIRECT_COMPARISON_RTOL, passed)
end

function frequency_counterfactual(solver, problem, plan, config, prior,
                                  terminal_b, terminal_C)
    terminal = manual_evaluation(solver, problem, plan, terminal_C,
        terminal_b, config, prior)
    weights = copy(terminal.weights)
    control = solve_frozen_system(solver, problem, plan, config, prior,
        terminal_b, weights; frequency_weight=0.0)
    frequency = solve_frozen_system(solver, problem, plan, config, prior,
        terminal_b, weights; frequency_weight=FREQUENCY_WEIGHT)
    q0_control = manual_evaluation(solver, problem, plan, control.C,
        terminal_b, config, prior; frozen_weights=weights)
    q0_frequency = manual_evaluation(solver, problem, plan, frequency.C,
        terminal_b, config, prior; frozen_weights=weights)
    qf_control = manual_evaluation(solver, problem, plan, control.C,
        terminal_b, config, prior; frozen_weights=weights,
        frequency_weight=FREQUENCY_WEIGHT)
    qf_frequency = manual_evaluation(solver, problem, plan, frequency.C,
        terminal_b, config, prior; frozen_weights=weights,
        frequency_weight=FREQUENCY_WEIGHT)
    q0_stored = manual_evaluation(solver, problem, plan, terminal_C,
        terminal_b, config, prior; frozen_weights=weights)
    qf_stored = manual_evaluation(solver, problem, plan, terminal_C,
        terminal_b, config, prior; frozen_weights=weights,
        frequency_weight=FREQUENCY_WEIGHT)
    tolerance = DIRECT_COMPARISON_RTOL * maximum((1.0, abs(q0_control.loss),
        abs(q0_frequency.loss), abs(qf_control.loss), abs(qf_frequency.loss),
        abs(q0_stored.loss), abs(qf_stored.loss)))
    descent = Dict(
        "Q0_control_le_stored" => q0_control.loss <= q0_stored.loss + tolerance,
        "Q0_control_le_frequency" =>
            q0_control.loss <= q0_frequency.loss + tolerance,
        "QF_frequency_le_stored" =>
            qf_frequency.loss <= qf_stored.loss + tolerance,
        "QF_frequency_le_control" =>
            qf_frequency.loss <= qf_control.loss + tolerance,
    )
    state = state_for(solver, problem, plan, problem.C0, terminal_b)
    cache_control = cache_equivalence(solver, problem, plan, config, prior,
        terminal_b, state, weights, control.temporal_config, control;
        frequency_weight=0.0)
    cache_frequency = cache_equivalence(solver, problem, plan, config, prior,
        terminal_b, state, weights, frequency.temporal_config, frequency;
        frequency_weight=FREQUENCY_WEIGHT)
    true_j0_control = manual_evaluation(solver, problem, plan, control.C,
        terminal_b, config, prior)
    true_j0_frequency = manual_evaluation(solver, problem, plan, frequency.C,
        terminal_b, config, prior)
    true_jf_control = manual_evaluation(solver, problem, plan, control.C,
        terminal_b, config, prior; frequency_weight=FREQUENCY_WEIGHT)
    true_jf_frequency = manual_evaluation(solver, problem, plan, frequency.C,
        terminal_b, config, prior; frequency_weight=FREQUENCY_WEIGHT)
    valid = all(values(descent)) && cache_control.passed &&
        cache_frequency.passed && control.independent.passed &&
        frequency.independent.passed
    report = Dict{String,Any}(
        "weights_sha256" => array_sha256(weights),
        "active_weights" => tomlify(summary(
            weights[solver._active_observation_rows(problem)])),
        "frozen_weight_count" => length(weights),
        "two_by_two" => Dict(
            "Q0_at_control" => q0_control.loss,
            "Q0_at_frequency" => q0_frequency.loss,
            "QF_at_control" => qf_control.loss,
            "QF_at_frequency" => qf_frequency.loss,
        ),
        "stored_references" => Dict(
            "Q0_at_stored" => q0_stored.loss,
            "QF_at_stored" => qf_stored.loss,
        ),
        "descent_tolerance" => tolerance,
        "descent_certificates" => descent,
        "control_relative_kkt" => control.relative_kkt,
        "frequency_relative_kkt" => frequency.relative_kkt,
        "control_independent_relative_kkt" =>
            control.independent.relative_kkt,
        "frequency_independent_relative_kkt" =>
            frequency.independent.relative_kkt,
        "stored_to_control_relative_channel" =>
            norm(control.C .- terminal_C) / max(1.0, norm(terminal_C)),
        "control_to_frequency_relative_channel" =>
            norm(frequency.C .- control.C) / max(1.0, norm(control.C)),
        "true_two_by_two" => Dict(
            "J0_at_control" => true_j0_control.loss,
            "J0_at_frequency" => true_j0_frequency.loss,
            "JF_at_control" => true_jf_control.loss,
            "JF_at_frequency" => true_jf_frequency.loss,
        ),
        "frequency_energy_at_control" => qf_control.frequency,
        "frequency_energy_at_frequency" => qf_frequency.frequency,
        "cache_control" => tomlify(cache_control),
        "cache_frequency" => tomlify(cache_frequency),
        "valid" => valid,
    )
    (; control_C=control.C, frequency_C=frequency.C, weights,
       report, valid)
end

function incident_checks(check_vars, bit::Int)
    [check for (check, variables) in enumerate(check_vars) if bit in variables]
end

function syndrome_vector(check_vars, word)
    Bool[isodd(count(bit -> Bool(word[bit]), variables))
         for variables in check_vars]
end

function mismatch_components(mismatches, check_vars, allowed_checks)
    mismatch_set = Set(Int.(mismatches))
    allowed = Set(Int.(allowed_checks))
    adjacency = Dict(bit => Set{Int}() for bit in mismatches)
    for (check, variables) in enumerate(check_vars)
        check in allowed || continue
        local_bits = [bit for bit in variables if bit in mismatch_set]
        for left in local_bits, right in local_bits
            left == right && continue
            push!(adjacency[left], right)
        end
    end
    remaining = Set(Int.(mismatches))
    components = Vector{Vector{Int}}()
    while !isempty(remaining)
        seed = minimum(remaining)
        delete!(remaining, seed)
        queue = [seed]
        component = Int[]
        while !isempty(queue)
            bit = popfirst!(queue)
            push!(component, bit)
            for neighbor in adjacency[bit]
                neighbor in remaining || continue
                delete!(remaining, neighbor)
                push!(queue, neighbor)
            end
        end
        push!(components, sort!(component))
    end
    sort!(components; by=first)
end

function terminal_topology(cache, problem, terminal_b, returned, truth)
    code = dget(cache, "code")
    check_vars = [Int.(check) for check in dget(code, "check_vars")]
    roles = String.(dget(code, "codeword_roles"))
    message_map = Int.(dget(code, "message_index_by_codeword"))
    payload_map = Int.(dget(code, "payload_index_by_codeword"))
    crc_map = Int.(dget(code, "crc_index_by_codeword"))
    all(length(values) == problem.nbits for values in
        (roles, message_map, payload_map, crc_map)) || error(
        "cached codeword role maps differ from nbits")
    mismatches = findall(returned .!= truth)
    unsatisfied = findall(syndrome_vector(check_vars, returned))
    truth_syndrome = findall(syndrome_vector(check_vars, truth))
    isempty(truth_syndrome) || error("authenticated truth has nonzero syndrome")
    records = Dict{String,Any}[]
    for bit in mismatches
        checks = incident_checks(check_vars, bit)
        push!(records, Dict(
            "coded_index" => bit,
            "fixed" => Bool(problem.fixed[bit]),
            "role" => roles[bit],
            "message_index" => message_map[bit],
            "payload_index" => payload_map[bit],
            "crc_index" => crc_map[bit],
            "terminal_relaxed_value" => Float64(terminal_b[bit]),
            "distance_from_half" => abs(Float64(terminal_b[bit]) - 0.5),
            "returned_bit" => Int(Bool(returned[bit])),
            "truth_bit" => Int(Bool(truth[bit])),
            "incident_checks" => checks,
            "unsatisfied_incident_checks" => intersect(checks, unsatisfied),
        ))
    end
    unsatisfied_records = Dict{String,Any}[]
    mismatch_set = Set(mismatches)
    for check in unsatisfied
        variables = check_vars[check]
        push!(unsatisfied_records, Dict(
            "check" => check,
            "degree" => length(variables),
            "mismatch_incidence" =>
                [bit for bit in variables if bit in mismatch_set],
            "variables" => variables,
        ))
    end
    components = mismatch_components(mismatches, check_vars, unsatisfied)
    valid = length(unsatisfied) == 8 &&
        all(!problem.fixed[bit] || returned[bit] == truth[bit]
            for bit in eachindex(returned))
    report = Dict{String,Any}(
        "mismatch_count" => length(mismatches),
        "mismatch_indices" => mismatches,
        "mismatches" => records,
        "unsatisfied_check_count" => length(unsatisfied),
        "unsatisfied_checks" => unsatisfied_records,
        "connected_components" => components,
        "component_count" => length(components),
        "truth_syndrome_weight" => length(truth_syndrome),
        "returned_hard_vector_is_parity_infeasible" => !isempty(unsatisfied),
        "wrong_codeword_claim_permitted" => false,
        "valid" => valid,
    )
    (; mismatches, unsatisfied, records, components, report, valid)
end

function mismatch_carriers(problem, mismatches)
    mismatch_set = Set(Int.(mismatches))
    per_symbol = Dict{Int,Vector{Int}}()
    details = Dict{String,Any}[]
    for (symbol, local_problem) in enumerate(problem.locals)
        carriers = Set{Int}()
        for tone in axes(local_problem.bit_indices, 2)
            bits = Int.(local_problem.bit_indices[:, tone])
            local_mismatches = [bit for bit in bits if bit in mismatch_set]
            isempty(local_mismatches) && continue
            carrier = Int(local_problem.data_idx[tone])
            push!(carriers, carrier)
            push!(details, Dict(
                "symbol" => symbol, "tone" => tone,
                "carrier" => carrier, "mismatch_bits" => local_mismatches))
        end
        per_symbol[symbol] = sort!(collect(carriers))
    end
    (; per_symbol, details)
end

function gradient_localization(problem, gradient, carriers)
    rows = Dict{String,Any}[]
    total_squared = sum(abs2, gradient)
    mismatch_squared = 0.0
    for symbol in eachindex(problem.locals)
        for carrier in get(carriers.per_symbol, symbol, Int[])
            row_squared = sum(
                abs2, @view(gradient[:, carrier, symbol]))
            mismatch_squared += row_squared
            push!(rows, Dict(
                "symbol" => symbol,
                "carrier" => carrier,
                "row_norm" => sqrt(row_squared),
            ))
        end
    end
    Dict{String,Any}(
        "rows" => rows,
        "mismatch_carrier_norm" => sqrt(mismatch_squared),
        "full_norm" => sqrt(total_squared),
        "mismatch_carrier_energy_fraction" =>
            total_squared == 0.0 ? 0.0 : mismatch_squared / total_squared,
    )
end

function temporal_provenance(solver, problem, config, current_context,
                             channels, mismatches)
    replay_noise_power = 0.10965974908998315
    pilot_noise = size(problem.y, 1) * replay_noise_power ./
        abs2.(problem.scales)
    expected_pilot_noise = [
        0.06615844784989844,
        0.06172191534027631,
        0.057389970797018255,
        0.050516673473354326,
        0.06111772647731944,
    ]
    expected_current = [
        5.120118442580201,
        2.8460312324946155,
        4.303541748244652,
        3.892095714740077,
    ]
    expected_oracle = [
        12.51646964889731,
        3.9577752547379865,
        7.412554585173118,
        6.446041214704495,
    ]
    array_close(actual, expected) = maximum(abs, actual .- expected) <=
        5e-13 * max(1.0, maximum(abs, expected))
    array_close(pilot_noise, expected_pilot_noise) || error(
        "oracle pilot-noise provenance differs from registered values")
    current_precision = Float64.(current_context.prior.precision)
    array_close(current_precision, expected_current) || error(
        "current pilot-only precision differs from registered values")
    oracle = solver.FrozenTemporal.derive_prior(problem;
        anchor_weight=config.lambda, pilot_noise)
    oracle_precision = Float64.(oracle.prior.precision)
    array_close(oracle_precision, expected_oracle) || error(
        "oracle temporal precision differs from registered values")
    pairs = Dict{String,Any}[]
    all_floor_inactive = true
    for pair in eachindex(current_precision)
        current_record = current_context.records[pair]
        oracle_record = oracle.records[pair]
        current_floor = Bool(current_record.floor_active)
        oracle_floor = Bool(oracle_record.floor_active)
        all_floor_inactive &= !current_floor && !oracle_floor
        push!(pairs, Dict(
            "pair" => pair,
            "gain_real" => real(current_context.prior.gain[pair]),
            "gain_imag" => imag(current_context.prior.gain[pair]),
            "raw_innovation" => Float64(current_record.raw),
            "oracle_noise_subtraction" =>
                Float64(pilot_noise[pair + 1] +
                    abs2(current_context.prior.gain[pair]) * pilot_noise[pair]),
            "anchor_floor" => Float64(current_record.floor),
            "current_floor_active" => current_floor,
            "oracle_floor_active" => oracle_floor,
            "current_precision" => current_precision[pair],
            "oracle_precision" => oracle_precision[pair],
            "oracle_to_current_precision_ratio" =>
                oracle_precision[pair] / current_precision[pair],
        ))
    end
    all_floor_inactive || error(
        "authenticated temporal floor unexpectedly active")
    carriers = mismatch_carriers(problem, mismatches)
    channel_records = Dict{String,Any}()
    for (name, C) in channels
        current = temporal_value_gradient(
            problem, C, current_context.prior)
        historical = temporal_value_gradient(problem, C, oracle.prior)
        difference = historical.gradient .- current.gradient
        channel_records[String(name)] = Dict(
            "current_energy" => current.value,
            "oracle_energy" => historical.value,
            "energy_difference" => historical.value - current.value,
            "current_gradient_norm" => norm(current.gradient),
            "oracle_gradient_norm" => norm(historical.gradient),
            "gradient_difference_norm" => norm(difference),
            "gradient_difference_localization" =>
                gradient_localization(problem, difference, carriers),
        )
    end
    report = Dict{String,Any}(
        "exact_replay_noise_power" => replay_noise_power,
        "oracle_only_not_receiver_input" => true,
        "pilot_noise" => pilot_noise,
        "pairs" => pairs,
        "all_current_and_oracle_floors_inactive" => all_floor_inactive,
        "rejected_proxy_is_not_authenticated_oracle" => true,
        "mismatch_carrier_mapping" => carriers.details,
        "channels" => channel_records,
        "valid" => true,
    )
    (; report, valid=true)
end

function candidate_bit_gradient_agreement(BitChecks, solver, problem, plan,
                                           config, prior, b, C)
    independent = BitChecks.true_robust_data_gradient(
        solver, problem, plan, config, prior, b, C)
    manual = manual_evaluation(solver, problem, plan, C, b, config, prior)
    objective_difference = abs(independent.value - manual.fit)
    objective_tolerance = manual.arithmetic_error_bound +
        DIRECT_COMPARISON_RTOL * max(1.0, abs(independent.value),
            abs(manual.fit))
    state = state_for(solver, problem, plan, C, b)
    workspace = solver.prepare_workspace(problem)
    candidate = solver.bit_workspace(problem, state;
        config, workspace, weights=independent.weights)
    candidate_b_gradient = -2.0 .* (candidate.Kx .+ candidate.q)
    free = findall(!, problem.fixed)
    maximum_error = maximum(abs,
        candidate_b_gradient[free] .- independent.gradient[free]; init=0.0)
    scale = max(1.0,
        maximum(abs, candidate_b_gradient[free]; init=0.0),
        maximum(abs, independent.gradient[free]; init=0.0))
    tolerance = DIRECT_COMPARISON_RTOL * scale
    fixed_zero = all(iszero, independent.gradient[problem.fixed])
    passed = objective_difference <= objective_tolerance &&
        maximum_error <= tolerance && fixed_zero
    (; objective_difference, objective_tolerance,
       maximum_free_gradient_error=maximum_error,
       gradient_tolerance=tolerance,
       fixed_independent_gradient_zero=fixed_zero,
       candidate_convention="dJ/db=-2*(K*x+q)",
       true_nonlinear_touching_weight_gradient=true,
       passed)
end

function parse_args(args)
    values = Dict{String,String}()
    index = 1
    while index <= length(args)
        flag = String(args[index])
        flag in ("--phase-a-root", "--out-root") || error(
            "unknown Phase-B argument: $flag")
        index < length(args) || error("missing value for $flag")
        values[flag] = String(args[index + 1])
        index += 2
    end
    all(haskey(values, flag) for flag in
        ("--phase-a-root", "--out-root")) || error(
        "usage: robust_screen_phase_b.jl --phase-a-root PATH --out-root PATH")
    (; phase_a_root=realpath(values["--phase-a-root"]),
       out_root=abspath(values["--out-root"]))
end

function verify_runtime()
    realpath(joinpath(Sys.BINDIR, Base.julia_exename())) ==
        realpath(PINNED_JULIA) || error("Phase B requires pinned Julia 1.12.6")
    Threads.nthreads() == 1 || error("Phase B requires one Julia thread")
    BLAS.get_num_threads() == 1 || error("Phase B requires one BLAS thread")
    FFTW.get_num_threads() == 1 || error("Phase B requires one FFTW thread")
    Base.active_project() !== nothing || error(
        "Phase B requires the frozen project")
    realpath(Base.active_project()) == realpath(PINNED_ENVIRONMENT) || error(
        "Phase B is not using the frozen project")
    true
end

function authenticate_phase_a(root)
    completion_path = joinpath(root, "phase_a_completion.toml")
    completion = TOML.parsefile(completion_path)
    require_equal(String(dget(completion, "status")), "complete_valid",
        "Phase-A completion status")
    require_equal(String(dget(completion, "attempt_id")), PHASE_A_ATTEMPT_ID,
        "Phase-A attempt")
    require_equal(String(dget(completion, "case_id")), CASE_ID,
        "Phase-A case")
    require_equal(Bool(dget(completion,
        "truth_accessed_after_pretruth_durable")), true,
        "Phase-A truth boundary")
    require_equal(Bool(dget(completion, "receiver_input_authorized")), false,
        "Phase-A receiver-input authorization")
    require_equal(Bool(dget(completion, "candidate_source_loaded")), false,
        "Phase-A candidate load flag")
    require_equal(Int(dget(completion, "receiver_solve_calls")), 0,
        "Phase-A receiver solve count")
    require_equal(Int(dget(completion, "outer_updates_executed")), 0,
        "Phase-A outer-update count")
    require_equal(String(dget(completion, "phase_a_source_sha256")),
        PHASE_A_SOURCE_SHA256, "Phase-A source identity")
    require_equal(String(dget(completion, "experiment_card_sha256")),
        CARD_SHA256, "Phase-A card identity")
    require_equal(String(dget(completion, "candidate_source_sha256")),
        CANDIDATE_SHA256, "Phase-A candidate identity")
    require_equal(String(dget(completion, "adapter_source_sha256")),
        ADAPTER_SHA256, "Phase-A adapter identity")
    require_equal(String(dget(completion, "frozen_facade_sha256")),
        FROZEN_FACADE_SHA256, "Phase-A facade identity")
    pinned = Dict(
        "screen_manifest_sha256" =>
            "5bf291a539ee628abe29a645f32586caf4326030bc6a0a58f7127235f81a1a45",
        "screen_completion_sha256" =>
            "2e9a0a63b6f891a3f7bf67fe6a0107bcaa7eb9ccc623d909d27121a97590a29f",
        "case_input_sha256" =>
            "6a143736a8c1c704b5200169ec36e98bea1631462dcab3ae8cd09845b32fb792",
        "case_receipt_sha256" =>
            "30edfa3954c76f4e148937e51bf2901aea20e018748d2ae65f53fe69280ff5f5",
        "repeat_completion_sha256" =>
            "e085be60a543b1b912968d0c5f21eb996a48eb81e2542326ee2a556b4e82f71a",
    )
    for (field, expected) in pinned
        require_equal(String(dget(completion, field)), expected,
            "Phase-A $field")
    end
    pretruth_path = realpath(String(dget(completion,
        "pretruth_manifest_path")))
    cache_path = realpath(String(dget(completion, "truth_cache_path")))
    pretruth_sha = require_hash(pretruth_path,
        String(dget(completion, "pretruth_manifest_sha256")),
        "Phase-A pretruth manifest")
    cache_sha = require_hash(cache_path,
        String(dget(completion, "truth_cache_sha256")),
        "Phase-A truth cache")
    require_hash(String(dget(completion, "phase_a_source_path")),
        PHASE_A_SOURCE_SHA256, "frozen Phase-A source")
    require_hash(String(dget(completion, "experiment_card_path")),
        CARD_SHA256, "frozen experiment card")
    cache = deserialize_file(cache_path)
    require_equal(Int(dget(cache, "schema_version")), 1,
        "truth-cache schema")
    require_equal(String(dget(cache, "kind")),
        "robust_pilot_temporal_screen_truth_cache", "truth-cache kind")
    require_equal(String(dget(cache, "case_id")), CASE_ID,
        "truth-cache case")
    require_equal(Bool(dget(cache, "receiver_input_authorized")), false,
        "truth-cache receiver-input authorization")
    require_equal(Bool(dget(cache, "candidate_source_loaded")), false,
        "truth-cache candidate load flag")
    require_equal(String(dget(cache, "pretruth_manifest_sha256")),
        pretruth_sha, "truth-cache pretruth link")
    (; completion_path=realpath(completion_path),
       completion_sha256=sha_file(completion_path), completion,
       pretruth_path, pretruth_sha256=pretruth_sha,
       cache_path, cache_sha256=cache_sha, cache)
end

function trajectory_report(cache)
    trajectory = dget(cache, "trajectory")
    rows = collect(dget(trajectory, "rows"))
    final_ten = collect(dget(trajectory, "final_ten"))
    length(rows) == 50 || error("Phase-A trajectory does not contain 50 rows")
    length(final_ten) == 10 || error(
        "Phase-A trajectory does not contain a ten-row tail")
    require_equal(Bool(dget(trajectory,
        "per_update_bit_vectors_available")), false,
        "trajectory bit-vector availability")
    require_equal(Bool(dget(trajectory,
        "per_update_replica_dual_snapshots_available")), false,
        "trajectory replica/dual availability")
    Dict{String,Any}(
        "row_count" => length(rows),
        "rows" => tomlify(rows),
        "final_ten" => tomlify(final_ten),
        "per_update_mismatch_topology_available" => false,
        "per_update_bit_vectors_available" => false,
        "per_update_replica_dual_snapshots_available" => false,
        "limitation" =>
            "only recorded scalar rows are reported; no bit or edge state was reconstructed",
    ), rows
end

function profile_history_rows(grid)
    rows = Dict{String,Any}[]
    for name in sort!(collect(keys(grid.profiles)))
        profile_group = grid.profiles[name]
        for start_name in ("C0", "stored_terminal")
            for row in profile_group.report[start_name]["history"]
                record = Dict{String,Any}(
                    "bit_vector" => name,
                    "start" => start_name,
                )
                merge!(record, row)
                push!(rows, record)
            end
        end
    end
    rows
end

function profile_report_only(grid)
    Dict(name => value.report for (name, value) in grid.profiles)
end

function profile_channels(grid)
    Dict(name => Dict(start => copy(profile.C)
        for (start, profile) in value.solved)
        for (name, value) in grid.profiles)
end

function alignment_report_only(alignment)
    omitted = Set((:control_gradient, :frequency_gradient,
        :gradient_change, :truth_direction, :alignment))
    Dict(String(key) => tomlify(value) for (key, value) in pairs(alignment)
         if key ∉ omitted)
end

function run_loaded(parsed, phase_a, solver, BitChecks, source_sha)
    cache = phase_a.cache
    problem = problem_from_cache(cache)
    terminal = dget(cache, "terminal")
    truth_data = dget(cache, "truth")
    terminal_b = Float64.(dget(terminal, "b"))
    terminal_C = ComplexF64.(dget(terminal, "C"))
    returned = BitVector(dget(terminal, "hard_word"))
    truth = BitVector(dget(truth_data, "word"))
    length(terminal_b) == problem.nbits == length(returned) == length(truth) ||
        error("terminal/truth bit lengths differ from problem")
    size(terminal_C) == size(problem.C0) || error(
        "terminal channel shape differs from problem")
    all(value -> isfinite(value) && 0.0 <= value <= 1.0, terminal_b) ||
        error("terminal relaxed vector is invalid")
    all(isfinite, terminal_C) || error("terminal channel is nonfinite")
    terminal_b[problem.fixed] == Float64.(problem.fixed_bits[problem.fixed]) ||
        error("terminal relaxed vector violates fixed bits")
    require_equal(array_sha256(terminal_b),
        String(dget(terminal, "b_sha256")), "terminal b hash")
    require_equal(array_sha256(terminal_C),
        String(dget(terminal, "C_sha256")), "terminal C hash")
    require_equal(bits_sha256(returned),
        "916383cb937a0548d7cfbb4bd2fd037c93081f2a6526ac77b685e3aeb3365c03",
        "terminal hard-vector hash")
    require_equal(bits_sha256(truth),
        "5133e37b582955e72ea0badf2ff067c17690c95c6a011bbdbc1cb89310ad8496",
        "authenticated truth-word hash")
    canonical_hard = BitVector(problem.fixed[index] ?
        problem.fixed_bits[index] : terminal_b[index] >= 0.5
        for index in 1:problem.nbits)
    canonical_hard == returned || error(
        "terminal artifact differs from thresholded recovered b")

    config = solver.Config(lambda=4.0, beta=0.8,
        expected_variance_weight=1.0, rho=3.0,
        temporal_weight=1.0, delta=DELTA)
    plan = solver.prepare(problem)
    context = solver.pilot_temporal_context(problem, config)
    prior = context.prior
    fixture = BitChecks.run_fixture_tests()
    Bool(fixture.passed) || error("independent bit-check fixture failed")

    trajectory, trajectory_rows = trajectory_report(cache)
    topology = terminal_topology(
        cache, problem, terminal_b, returned, truth)
    roles = String.(dget(dget(cache, "code"), "codeword_roles"))
    independent_topology = BitChecks.parity_mismatch_topology(
        problem, terminal_b, truth; roles)
    require_equal(independent_topology.mismatch_indices,
        topology.mismatches, "independent mismatch topology")
    require_equal(independent_topology.unsatisfied_checks,
        topology.unsatisfied, "independent syndrome topology")
    require_equal(Int(independent_topology.syndrome), 8,
        "independent terminal syndrome")
    topology.report["independent_helper"] = Dict(
        "syndrome" => Int(independent_topology.syndrome),
        "mismatch_indices" => independent_topology.mismatch_indices,
        "component_count" => Int(independent_topology.component_count),
        "components" => tomlify(independent_topology.components),
        "systematic_code_assumption" => false,
    )
    grid = profile_grid(solver, problem, plan, config, prior,
        terminal_b, returned, truth, terminal_C)
    counterfactual = frequency_counterfactual(solver, problem, plan, config,
        prior, terminal_b, terminal_C)

    free = findall(!, problem.fixed)
    controls = sort(free; by=bit ->
        (abs(terminal_b[bit] - 0.5), bit))[1:min(32, length(free))]
    fd_mismatches = [bit for bit in topology.mismatches
        if 0.0 <= terminal_b[bit] <= 1.0][1:min(8, length(topology.mismatches))]
    fd_indices = sort!(unique!(vcat(fd_mismatches,
        controls[1:min(8, length(controls))])))
    alignment = BitChecks.truth_alignment_report(
        solver, problem, plan, config, prior, terminal_b,
        counterfactual.control_C, counterfactual.frequency_C,
        truth, topology.mismatches, controls;
        finite_difference_indices=fd_indices)
    control_gradient_agreement = candidate_bit_gradient_agreement(
        BitChecks, solver, problem, plan, config, prior, terminal_b,
        counterfactual.control_C)
    frequency_gradient_agreement = candidate_bit_gradient_agreement(
        BitChecks, solver, problem, plan, config, prior, terminal_b,
        counterfactual.frequency_C)

    stationary_channels = Dict{String,Any}(
        "stored_terminal" => terminal_C,
        "control_frozen_weight" => counterfactual.control_C,
        "frequency_frozen_weight" => counterfactual.frequency_C,
    )
    for (vector_name, group) in grid.profiles
        for (start, profile) in group.solved
            stationary_channels["$(vector_name)_profile_$(start)"] = profile.C
        end
    end
    temporal = temporal_provenance(solver, problem, config, context,
        stationary_channels, topology.mismatches)

    bit_valid = Bool(alignment.finite_difference_passed) &&
        control_gradient_agreement.passed &&
        frequency_gradient_agreement.passed
    valid = topology.valid && grid.valid && counterfactual.valid &&
        bit_valid && temporal.valid && numeric_finite((
            grid.comparisons, counterfactual.report,
            alignment.mismatch_summary, temporal.report))
    status = valid ? "complete_valid" : "complete_invalid"
    report = Dict{String,Any}(
        "schema_version" => 1,
        "attempt_id" => ATTEMPT_ID,
        "case_id" => CASE_ID,
        "status" => status,
        "diagnostic_not_receiver_candidate" => true,
        "receiver_input_authorized" => false,
        "receiver_solve_calls" => 0,
        "outer_updates_executed" => 0,
        "bit_replica_dual_updates_executed" => 0,
        "offline_nonlinear_channel_profiles_only" => true,
        "source_sha256" => source_sha,
        "card_sha256" => CARD_SHA256,
        "candidate_sha256" => CANDIDATE_SHA256,
        "bit_checks_sha256" => BIT_CHECKS_SHA256,
        "phase_a" => Dict(
            "completion_path" => phase_a.completion_path,
            "completion_sha256" => phase_a.completion_sha256,
            "pretruth_manifest_path" => phase_a.pretruth_path,
            "pretruth_manifest_sha256" => phase_a.pretruth_sha256,
            "truth_cache_path" => phase_a.cache_path,
            "truth_cache_sha256" => phase_a.cache_sha256,
            "truth_accessed_after_pretruth_durable" => true,
        ),
        "configuration" => Dict(
            "lambda" => 4.0, "beta" => 0.8, "rho" => 3.0,
            "expected_variance_weight" => 1.0,
            "temporal_weight" => 1.0, "pseudo_huber_delta" => DELTA,
            "frequency_counterfactual_weight" => FREQUENCY_WEIGHT,
            "outer_update_budget" => 50,
        ),
        "trajectory" => trajectory,
        "terminal_topology" => topology.report,
        "fixed_channel_objectives" => grid.fixed,
        "nonlinear_profiles" => profile_report_only(grid),
        "hard_expected_variance_bounds" => grid.hard_bounds,
        "objective_comparisons" => grid.comparisons,
        "frequency_counterfactual" => counterfactual.report,
        "frequency_bit_truth_alignment" => alignment_report_only(alignment),
        "candidate_bit_gradient_agreement" => Dict(
            "control" => tomlify(control_gradient_agreement),
            "frequency" => tomlify(frequency_gradient_agreement),
        ),
        "temporal_precision_provenance" => temporal.report,
        "independent_bit_fixture" => tomlify(fixture),
        "interpretation_limits" => Dict(
            "returned_vector_is_wrong_codeword" => false,
            "counterfactual_is_receiver_output" => false,
            "frequency_successor_selected" => false,
            "oracle_precision_is_deployable" => false,
            "extra_iterations_authorized" => false,
            "coefficient_sweep_performed" => false,
        ),
        "finished_utc" => string(now(UTC)),
    )
    numeric_finite(report) || error("Phase-B report contains nonfinite values")

    profile_rows = profile_history_rows(grid)
    mismatch_rows = topology.records
    arrays = Dict{String,Any}(
        "schema_version" => 1,
        "case_id" => CASE_ID,
        "receiver_input_authorized" => false,
        "terminal_b" => terminal_b,
        "terminal_C" => terminal_C,
        "returned_hard_word" => returned,
        "truth_word" => truth,
        "profile_channels" => profile_channels(grid),
        "control_channel" => counterfactual.control_C,
        "frequency_channel" => counterfactual.frequency_C,
        "frequency_bit_alignment" => alignment,
    )

    verify_frozen_sources_after()
    require_hash(phase_a.completion_path, phase_a.completion_sha256,
        "post-diagnostic Phase-A completion")
    require_hash(phase_a.pretruth_path, phase_a.pretruth_sha256,
        "post-diagnostic pretruth manifest")
    require_hash(phase_a.cache_path, phase_a.cache_sha256,
        "post-diagnostic truth cache")

    mkpath(parsed.out_root)
    report_path = joinpath(parsed.out_root, "phase_b_report.toml")
    arrays_path = joinpath(parsed.out_root, "phase_b_arrays.bin")
    trajectory_path = joinpath(parsed.out_root, "trajectory.csv")
    profile_path = joinpath(parsed.out_root, "profile_history.csv")
    mismatch_path = joinpath(parsed.out_root, "mismatches.csv")
    atomic_toml(report_path, tomlify(report))
    atomic_serialize(arrays_path, arrays)
    atomic_text(trajectory_path, csv_text(trajectory_rows))
    atomic_text(profile_path, csv_text(profile_rows))
    atomic_text(mismatch_path, csv_text(mismatch_rows))
    outputs = Dict(path => sha_file(path) for path in
        (report_path, arrays_path, trajectory_path, profile_path, mismatch_path))
    require_equal(sha_file(@__FILE__), source_sha,
        "Phase-B source after diagnostic")
    completion_path = joinpath(parsed.out_root, "phase_b_completion.toml")
    completion = Dict{String,Any}(
        "schema_version" => 1,
        "attempt_id" => ATTEMPT_ID,
        "case_id" => CASE_ID,
        "status" => status,
        "source_path" => realpath(@__FILE__),
        "source_sha256" => source_sha,
        "phase_a_completion_path" => phase_a.completion_path,
        "phase_a_completion_sha256" => phase_a.completion_sha256,
        "receiver_input_authorized" => false,
        "receiver_solve_calls" => 0,
        "outer_updates_executed" => 0,
        "bit_replica_dual_updates_executed" => 0,
        "all_required_checks_passed" => valid,
        "output_sha256" => outputs,
        "finished_utc" => string(now(UTC)),
    )
    atomic_toml(completion_path, completion)
    println("$ATTEMPT_ID $status")
    println("report=$report_path sha256=$(sha_file(report_path))")
    println("completion=$completion_path sha256=$(sha_file(completion_path))")
    valid ? 0 : 2
end

function main(args=ARGS)
    parsed = parse_args(args)
    verify_runtime()
    source_sha = sha_file(@__FILE__)
    phase_a = authenticate_phase_a(parsed.phase_a_root)
    solver = load_frozen_solver()
    BitChecks = load_bit_checks()
    Base.invokelatest(run_loaded, parsed, phase_a, solver, BitChecks,
        source_sha)
end

end # module RobustPilotTemporalScreenPhaseB

if abspath(PROGRAM_FILE) == @__FILE__
    exit(RobustPilotTemporalScreenPhaseB.main())
end

