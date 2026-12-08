#!/usr/bin/env julia

module PilotTemporalEndpointDiagnostic

using Dates
using FFTW
using LinearAlgebra
using Serialization
using SHA
using Statistics
using TOML

const ATTEMPT_ID = "DARIA-PILOT-TEMPORAL-ENDPOINT-DIAGNOSTIC-001"
const ANCHOR_ATTEMPT_ID = "R3-LS-EV-PILOT-TEMPORAL-MAJOR-RED-H1-001"
const CASE_ID = "p05-snr30-red1-h1-f23"
const PINNED_JULIA =
    "/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia"
const ADAPTER_SOURCE = normpath(joinpath(
    @__DIR__, "..", "harness-snapshot", "receiver_adapter.jl"))
const EXPERIMENT_CARD = joinpath(@__DIR__, "EXPERIMENT_CARD_execution004.md")
const EXPERIMENT_CARD_SHA256 =
    "89bbc120067f78542a873daa312ddedad5793d0c906fca6b5022fe889bd79ec7"
const REFERENCE_REPORT =
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/" *
    "r3-ls-ev-scaled-anchor-major-red-h1-001/execution-001/diagnostics/" *
    "majorized-endpoint-execution-005.toml"
const REFERENCE_REPORT_SHA256 =
    "b5aed86a480c8ee285f40856831683685c7202f2dca7f1337897856ae31f30af"
const RECONSTRUCTION_CACHE = REFERENCE_REPORT * ".reconstruction.bin"
const RECONSTRUCTION_CACHE_SHA256 =
    "8643ecb81ea6053e80dc160138acdd31d9ca7a65e4210dca7289ab02f3b7914c"
const ANCHOR_MANIFEST_SHA256 =
    "323dbc3417f9f85bdcf13999fe728073b2929e39dc688e9fa9eb92dc474a489e"
const ANCHOR_COMPLETION_SHA256 =
    "df71942f39eefe94c50468740a360d95ae44c2974a93a84ceabf336c97fd8573"
const ANCHOR_CASE_RECEIPT_SHA256 =
    "cb100271654762f7baeed4b8245531180c530ed640a614c7371b05664022d521"
const HISTORICAL_SOURCE_ROOT =
    "/home/gabiel/Documents/GitHub/CAJODE_simulations-worktrees/" *
    "r3-cajode-p0-slide-009-003-20261018/vendor/CAJODE/src/current_routemap"
const HISTORICAL_SOURCE_FILES = Dict(
    "frequency" => joinpath(HISTORICAL_SOURCE_ROOT,
        "joint_cbz_coordinate_admm.jl"),
    "pseudo_huber" => joinpath(HISTORICAL_SOURCE_ROOT,
        "joint_cbz_robust_admm.jl"),
    "temporal" => joinpath(HISTORICAL_SOURCE_ROOT,
        "joint_cbz_temporal_admm.jl"),
)
const RAW_ARTIFACTS = (
    "decoder-bits.bin", "posterior.bin", "terminal-channel.bin", "trace.bin",
)
const IDENTITY_FIELDS = (
    "capture_sha256", "payload_sha256", "transmitted_sha256",
    "replayed_sha256", "noise_sha256", "received_sha256",
    "corrected_sha256", "graph_sha256",
)

include(ADAPTER_SOURCE)
const Adapter = DARIAMinimalSearchAdapter

sha_file(path::AbstractString) = bytes2hex(open(SHA.sha256, path))

function parse_args(args)
    values = Dict{String,String}()
    index = 1
    while index <= length(args)
        index == length(args) && error("missing value for $(args[index])")
        option = args[index]
        option in ("--anchor", "--out") || error(
            "usage: pilot_temporal_endpoint.jl --anchor ANCHOR_ROOT --out REPORT.toml")
        key = option[3:end]
        haskey(values, key) && error("duplicate option $option")
        values[key] = args[index + 1]
        index += 2
    end
    all(haskey(values, key) for key in ("anchor", "out")) || error(
        "usage: pilot_temporal_endpoint.jl --anchor ANCHOR_ROOT --out REPORT.toml")
    anchor = realpath(abspath(values["anchor"]))
    out = abspath(values["out"])
    isdir(anchor) || error("anchor root is not a directory: $anchor")
    ispath(out) && error("refusing to replace existing output: $out")
    isfile(EXPERIMENT_CARD) || error("registered experiment card is missing")
    (; anchor, out)
end

function verify_runtime()
    VERSION == v"1.12.6" || error("diagnostic requires Julia 1.12.6")
    Threads.nthreads() == 1 || error("diagnostic requires one Julia thread")
    executable = realpath(joinpath(Sys.BINDIR, Base.julia_exename()))
    executable == realpath(PINNED_JULIA) || error(
        "diagnostic requires the pinned Julia executable $PINNED_JULIA")
    BLAS.set_num_threads(1)
    FFTW.set_num_threads(1)
    executable
end

function deserialize_file(path)
    open(path, "r") do io
        deserialize(io)
    end
end

function require_hash(path, expected, label)
    isfile(path) || error("missing $label: $path")
    actual = sha_file(path)
    actual == lowercase(String(expected)) || error(
        "$label hash mismatch: expected $expected, got $actual")
    actual
end

function require_equal(actual, expected, label)
    actual == expected || error("$label changed: $actual != $expected")
    actual
end

function array_sha256(values::AbstractArray{<:Number})
    owned = Array(values)
    bytes2hex(SHA.sha256(reinterpret(UInt8, vec(owned))))
end

bits_sha256(bits) = bytes2hex(SHA.sha256(Vector{UInt8}(BitVector(bits))))

function tomlify(value)
    value isa Symbol && return String(value)
    value isa NamedTuple && return Dict(String(key) => tomlify(item)
        for (key, item) in pairs(value))
    value isa AbstractDict && return Dict(String(key) => tomlify(item)
        for (key, item) in value)
    value isa Tuple && return [tomlify(item) for item in value]
    value isa AbstractVector && return [tomlify(item) for item in value]
    value
end

function atomic_toml(path, value)
    mkpath(dirname(path))
    temporary = path * ".staging-$(getpid())-$(time_ns())"
    ispath(temporary) && error("temporary output already exists: $temporary")
    open(temporary, "w") do io
        TOML.print(io, value; sorted=true)
        flush(io)
        ccall(:fsync, Cint, (Cint,), fd(io)) == 0 || error(
            "fsync failed for $temporary")
    end
    chmod(temporary, 0o444)
    readonly = open(temporary, "r")
    try
        ccall(:fsync, Cint, (Cint,), fd(readonly)) == 0 || error(
            "post-chmod fsync failed for $temporary")
    finally
        close(readonly)
    end
    ispath(path) && error("refusing to replace existing output: $path")
    mv(temporary, path)
    directory = open(dirname(path), read=true)
    try
        ccall(:fsync, Cint, (Cint,), fd(directory)) == 0 || error(
            "directory fsync failed for $(dirname(path))")
    finally
        close(directory)
    end
    path
end

function atomic_serialize(path, value)
    mkpath(dirname(path))
    temporary = path * ".staging-$(getpid())-$(time_ns())"
    ispath(temporary) && error("temporary output already exists: $temporary")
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

function artifact_record(anchor, case_root, repeat_root)
    anchor_completion_path = joinpath(anchor, "completion.toml")
    case_receipt_path = joinpath(case_root, "receipt.toml")
    repeat_completion_path = joinpath(repeat_root, "completion.toml")
    anchor_completion = TOML.parsefile(anchor_completion_path)
    case_receipt = TOML.parsefile(case_receipt_path)
    repeat_completion = TOML.parsefile(repeat_completion_path)
    String(repeat_completion["status"]) == "complete" || error(
        "raw repeat is not complete")
    Bool(repeat_completion["atomic_complete"]) || error(
        "raw repeat is not atomically complete")
    hashes = Dict{String,String}()
    for name in RAW_ARTIFACTS
        path = joinpath(repeat_root, name)
        expected = String(repeat_completion["artifact_sha256"][name])
        hashes[name] = require_hash(path, expected, "raw $name")
        relative = relpath(path, case_root)
        require_equal(String(case_receipt["artifact_sha256"][relative]),
            expected, "case receipt hash for $relative")
        anchor_relative = relpath(path, anchor)
        require_equal(String(anchor_completion["artifact_sha256"][anchor_relative]),
            expected, "anchor completion hash for $anchor_relative")
    end
    require_hash(repeat_completion_path,
        case_receipt["artifact_sha256"][relpath(repeat_completion_path, case_root)],
        "repeat completion")
    (; hashes, anchor_completion, case_receipt, repeat_completion)
end

function load_and_verify_raw(anchor)
    manifest_path = joinpath(anchor, "manifest.toml")
    completion_path = joinpath(anchor, "completion.toml")
    manifest = TOML.parsefile(manifest_path)
    completion = TOML.parsefile(completion_path)
    require_hash(manifest_path, ANCHOR_MANIFEST_SHA256,
        "pinned temporal anchor manifest")
    require_hash(completion_path, ANCHOR_COMPLETION_SHA256,
        "pinned temporal anchor completion")
    require_equal(String(manifest["attempt_id"]), ANCHOR_ATTEMPT_ID,
        "anchor attempt ID")
    require_equal(String(completion["attempt_id"]), ANCHOR_ATTEMPT_ID,
        "anchor completion attempt ID")
    require_equal(String(manifest["profile"]), "anchor", "anchor profile")
    require_equal(String.(manifest["registered_case_ids"]), [CASE_ID],
        "registered anchor cases")
    require_equal(String.(completion["completed_case_ids"]), [CASE_ID],
        "completed anchor cases")
    require_equal(String(completion["status"]), "complete_rejected",
        "anchor completion status")
    require_equal(Bool(completion["source_identity_verified_after_run"]), true,
        "post-run source identity gate")
    require_equal(Bool(completion["frozen_scaffold_verified_after_run"]), true,
        "post-run frozen scaffold gate")
    for name in ("candidate", "adapter", "cases", "runner")
        source = manifest["sources"][name]
        require_hash(String(source["path"]), String(source["sha256"]),
            "anchor $name source")
    end
    require_equal(realpath(String(manifest["sources"]["adapter"]["path"])),
        realpath(ADAPTER_SOURCE), "loaded adapter source")
    require_equal(String(manifest["sources"]["adapter"]["sha256"]),
        sha_file(ADAPTER_SOURCE), "loaded adapter hash")

    case_root = joinpath(anchor, "cases", CASE_ID)
    case_receipt_path = joinpath(case_root, "receipt.toml")
    require_hash(case_receipt_path, ANCHOR_CASE_RECEIPT_SHA256,
        "pinned temporal anchor case receipt")
    input_path = joinpath(case_root, "input.toml")
    input = TOML.parsefile(input_path)
    require_equal(String(input["case_id"]), CASE_ID, "case ID")
    require_hash(input_path,
        completion["artifact_sha256"][relpath(input_path, anchor)],
        "anchor input")

    repeat_roots = [joinpath(case_root, "repeat-$repeat") for repeat in 1:2]
    records = [artifact_record(anchor, case_root, root) for root in repeat_roots]
    Bool(records[1].case_receipt[
        "truth_scored_only_after_raw_output_durable"]) || error(
        "case receipt does not certify durable raw output before truth scoring")
    require_equal(String(records[1].case_receipt["status"]),
        "complete_rejected", "case receipt status")
    require_equal(Bool(records[1].case_receipt["deterministic_output"]), true,
        "deterministic repeat gate")
    require_equal(Int.(records[1].case_receipt["payload_errors"]), [2, 2],
        "registered temporal-anchor payload errors")
    require_equal(Int.(records[1].case_receipt["syndrome"]), [11, 11],
        "registered temporal-anchor syndrome")

    # All durable candidate outputs are loaded and authenticated before any
    # transmitted codeword is reconstructed below.
    channels = [deserialize_file(joinpath(root, "terminal-channel.bin"))
                for root in repeat_roots]
    posteriors = [deserialize_file(joinpath(root, "posterior.bin"))
                  for root in repeat_roots]
    words = [BitVector(deserialize_file(joinpath(root, "decoder-bits.bin")))
             for root in repeat_roots]
    traces = [deserialize_file(joinpath(root, "trace.bin"))
              for root in repeat_roots]
    channels[1] == channels[2] || error(
        "terminal channels differ across deterministic repeats")
    posteriors[1] == posteriors[2] || error(
        "terminal posteriors differ across deterministic repeats")
    words[1] == words[2] || error(
        "returned words differ logically across deterministic repeats")
    traces[1].problem_variances == traces[2].problem_variances || error(
        "problem variances differ across deterministic repeats")
    traces[1].selected_candidate == traces[2].selected_candidate || error(
        "acquisition selection differs across deterministic repeats")
    traces[1].acquisition_candidates == traces[2].acquisition_candidates || error(
        "acquisition records differ across deterministic repeats")
    all(isfinite, channels[1]) || error("terminal channel is nonfinite")
    all(isfinite, posteriors[1]) || error("terminal posterior is nonfinite")

    result = TOML.parsefile(joinpath(repeat_roots[1], "result.toml"))
    Int(result["payload_errors"]) == 2 || error(
        "registered failed-anchor payload-error observation changed")
    Int(result["syndrome"]) == 11 || error(
        "registered failed-anchor syndrome observation changed")
    Bool(result["raw_output_durable_before_truth_scoring"]) || error(
        "repeat result does not certify raw-output durability")

    registered_config = Dict(
        "lambda" => 4.0,
        "beta" => 0.8,
        "expected_variance_weight" => 1.0,
        "rho" => 3.0,
        "temporal_weight" => 1.0,
    )
    require_equal(Dict(String(key) => Float64(value)
        for (key, value) in manifest["candidate_config"]),
        registered_config, "registered candidate config")
    require_equal(String(manifest["candidate_source_sha256"]),
        "d4740617612e63c1cfcb6953058fbbb0ddd67624bec73d1d187c45667e6613c8",
        "registered candidate source hash")

    (; manifest, completion, input, result,
       terminal_channel=ComplexF64.(channels[1]),
       posterior=Float64.(posteriors[1]),
       returned_word=words[1],
       trace=traces[1],
       raw_hashes=records[1].hashes,
       repeat2_raw_hashes=records[2].hashes,
       manifest_path, completion_path, input_path, case_root)
end

"""
Authenticate the previous truth-bearing reconstruction without opening it.

The reference TOML is read only after its pinned hash is checked.  Its public
input-identity fields are compared with the newly authenticated temporal
anchor.  Only then is the pinned cache deserialized and truth-bearing arrays
made available to this offline diagnostic.
"""
function verify_identity_then_load_cache(raw)
    reference_sha = require_hash(REFERENCE_REPORT,
        REFERENCE_REPORT_SHA256, "reference endpoint report")
    cache_sha = require_hash(RECONSTRUCTION_CACHE,
        RECONSTRUCTION_CACHE_SHA256, "truth-containing reconstruction cache")
    reference = TOML.parsefile(REFERENCE_REPORT)
    require_equal(String(reference["status"]), "complete_valid",
        "reference diagnostic status")
    require_equal(String(reference["case_id"]), CASE_ID,
        "reference diagnostic case")
    require_equal(Bool(reference[
        "truth_derived_after_raw_artifact_verification"]), true,
        "reference truth boundary")
    for field in IDENTITY_FIELDS
        require_equal(String(reference["input_identity"][field]),
            String(raw.input[field]), "cache gate identity $field")
    end
    require_equal(Float64(reference["noise_power"]),
        Float64(raw.input["noise_power"]), "cache gate noise power")
    cached_record = reference["offline_reconstruction_cache"]
    require_equal(String(cached_record["sha256"]), cache_sha,
        "reference-recorded cache hash")
    require_equal(realpath(String(cached_record["path"])),
        realpath(RECONSTRUCTION_CACHE), "reference-recorded cache path")
    require_equal(Bool(cached_record["truth_containing"]), true,
        "cache truth-bearing label")
    require_equal(Bool(cached_record["receiver_input_authorized"]), false,
        "cache receiver-input prohibition")

    reference_input_path = String(
        reference["sources"]["anchor_input"]["path"])
    reference_trace_path = joinpath(dirname(reference_input_path),
        "repeat-1", "trace.bin")
    require_hash(reference_trace_path,
        reference["raw_artifact_sha256"]["trace.bin"],
        "reference reconstruction trace")
    reference_trace = deserialize_file(reference_trace_path)
    require_equal(Float64.(reference_trace.problem_variances),
        Float64.(raw.trace.problem_variances),
        "cache-source versus temporal-anchor problem variances")
    require_equal(reference_trace.selected_candidate,
        raw.trace.selected_candidate,
        "cache-source versus temporal-anchor acquisition selection")
    require_equal(reference_trace.acquisition_candidates,
        raw.trace.acquisition_candidates,
        "cache-source versus temporal-anchor acquisition records")

    # This is the first truth-bearing read in this execution.
    cache = deserialize_file(RECONSTRUCTION_CACHE)
    require_equal(Int(cache["schema_version"]), 1, "cache schema")
    require_equal(String(cache["case_id"]), CASE_ID, "cache case")
    require_equal(String(cache["kind"]),
        "truth-containing offline diagnostic cache; never receiver input",
        "cache kind")
    for field in IDENTITY_FIELDS
        require_equal(String(cache["input_record"][field]),
            String(raw.input[field]), "deserialized cache identity $field")
    end
    require_equal(Float64(cache["input_record"]["noise_power"]),
        Float64(raw.input["noise_power"]), "deserialized cache noise power")
    truth = BitVector(cache["bit_vectors"]["truth"])
    require_equal(bits_sha256(truth),
        String(reference["reconstructed_truth_word_sha256"]),
        "cached truth logical hash")
    (; cache, reference, reference_sha, cache_sha,
       reference_trace_path,
       reference_trace_sha256=sha_file(reference_trace_path),
       truth_accessed_after_identity_gate=true)
end

function problem_from_cache(cache, context)
    stored = cache["problem"]
    fixed = BitVector(stored["fixed"])
    fixed_bits = BitVector(stored["fixed_bits"])
    code = context.plan.code
    Int(stored["nbits"]) == code.n || error(
        "cached bit count differs from authenticated configuration code")
    length(stored["locals"]) == length(context.plan.layouts) || error(
        "cached local count differs from authenticated configuration")
    locals = Any[]
    sizehint!(locals, length(stored["locals"]))
    for (symbol, item) in enumerate(stored["locals"])
        layout = context.plan.layouts[symbol]
        bit_indices = Matrix{Int}(item["bit_indices"])
        tone_count = size(bit_indices, 2)
        tone_count <= length(layout.coded_idx) || error(
            "cached data-tone count exceeds authenticated layout")
        active = collect(Int, item["active"])
        active_slots = zeros(Int, size(stored["y"], 1))
        for (slot, carrier) in enumerate(active)
            active_slots[carrier] = slot
        end
        ici_half_width = Int(item["ici_half_width"])
        push!(locals, (;
            m=context.plan.modem,
            code,
            layout,
            active,
            active_slots,
            symbol_slots=collect(Int, item["symbol_slots"]),
            fixed_symbols=ComplexF64.(item["fixed_symbols"]),
            pilot_idx=collect(Int, item["pilot_idx"]),
            data_idx=collect(Int, @view layout.coded_idx[1:tone_count]),
            bit_indices,
            inner_mask=copy(fixed),
            inner_bits=copy(fixed_bits),
            fixed_mask=copy(fixed),
            fixed_bits=copy(fixed_bits),
            ici_half_width,
            offsets=collect(-ici_half_width:ici_half_width),
            neighbor_idx=Matrix{Int}(item["neighbor_idx"]),
            smooth_edges=Tuple{Int,Int}.(item["smooth_edges"])))
    end
    problem = (;
        code,
        locals,
        y=ComplexF64.(stored["y"]),
        C0=ComplexF64.(stored["C0"]),
        variances=Float64.(stored["variances"]),
        scales=Float64.(stored["scales"]),
        fixed,
        fixed_bits,
        nbits=Int(stored["nbits"]),
    )
    all(isfinite, problem.y) && all(isfinite, problem.C0) || error(
        "cached physical arrays are nonfinite")
    problem
end

function summary(values::AbstractVector{<:Real})
    data = Float64.(values)
    isempty(data) && return Dict{String,Any}(
        "count" => 0, "sum" => 0.0, "mean" => 0.0,
        "rms_value" => 0.0, "sqrt_mean" => 0.0,
        "median" => 0.0, "p90" => 0.0, "p95" => 0.0,
        "p99" => 0.0, "maximum" => 0.0,
    )
    nonnegative = all(>=(0.0), data)
    Dict{String,Any}(
        "count" => length(data),
        "sum" => sum(data),
        "mean" => mean(data),
        "rms_value" => sqrt(mean(abs2, data)),
        "sqrt_mean" => nonnegative ? sqrt(mean(data)) : NaN,
        "median" => quantile(data, 0.5),
        "p90" => quantile(data, 0.9),
        "p95" => quantile(data, 0.95),
        "p99" => quantile(data, 0.99),
        "maximum" => maximum(data),
    )
end

function channel_structure(problem)
    categories = Dict(
        "active_diagonal" => Float64[],
        "active_offdiagonal" => Float64[],
        "active_invalid_padding" => Float64[],
        "inactive_stored" => Float64[],
    )
    for (symbol, local_problem) in enumerate(problem.locals)
        active = Set(Int.(local_problem.active))
        for carrier in axes(problem.C0, 2), slot in axes(problem.C0, 1)
            value = abs2(problem.C0[slot, carrier, symbol])
            if carrier ∉ active
                push!(categories["inactive_stored"], value)
            else
                neighbor = local_problem.neighbor_idx[slot, carrier]
                key = neighbor == 0 ? "active_invalid_padding" :
                    neighbor == carrier ? "active_diagonal" :
                    "active_offdiagonal"
                push!(categories[key], value)
            end
        end
    end
    report = Dict{String,Any}()
    for (key, values) in categories
        report[key] = merge(summary(values), Dict(
            "l2_norm" => sqrt(sum(values)),
            "maximum_magnitude" => isempty(values) ? 0.0 : sqrt(maximum(values)),
            "exactly_zero" => all(iszero, values),
        ))
    end
    report["c0_array_sha256"] = array_sha256(problem.C0)
    report
end

function state_for(solver, problem, plan, C, b)
    Base.invokelatest(getfield(solver, :initialize), problem, C, b; plan)
end

function evaluate_objective(solver, problem, state, plan, config, workspace)
    Base.invokelatest(getfield(solver, :objective), problem, state, plan;
        config, augmented=false, workspace)
end

"""
Evaluate dJ/dconj(C) directly from the five registered channel terms.

This deliberately does not call the frozen temporal `coupled_system` or its
residual helper.  It is an independent equation-level check of the channel
returned by the candidate solve.
"""
function direct_five_term_channel_kkt(solver, problem, state, config,
                                      tolerance)
    Core = Adapter.JadeJcade.ReceiverCore
    gradient = zeros(ComplexF64, size(state.C))
    rhs = zeros(ComplexF64, size(state.C))
    active_mask = falses(size(state.C))
    @inbounds for (symbol, local_problem) in enumerate(problem.locals)
        inverse_variance = 1.0 / Float64(problem.variances[symbol])
        gradient[:, :, symbol] .= config.lambda * inverse_variance .* (
            state.C[:, :, symbol] .- problem.C0[:, :, symbol])
        rhs[:, :, symbol] .= config.lambda * inverse_variance .* 
            problem.C0[:, :, symbol]
        symbols = Core._joint_cz_symbols(local_problem, state.x)
        for carrier in local_problem.active
            prediction = zero(ComplexF64)
            for slot in axes(state.C, 1)
                neighbor = local_problem.neighbor_idx[slot, carrier]
                neighbor == 0 && continue
                prediction += state.C[slot, carrier, symbol] * symbols[neighbor]
            end
            residual = prediction - problem.y[carrier, symbol]
            for slot in axes(state.C, 1)
                neighbor = local_problem.neighbor_idx[slot, carrier]
                neighbor == 0 && continue
                active_mask[slot, carrier, symbol] = true
                transmitted = symbols[neighbor]
                symbol_variance = local_problem.symbol_slots[neighbor] > 0 ?
                    Core._joint_cz_expected_qpsk_variance(transmitted) : 0.0
                gradient[slot, carrier, symbol] += inverse_variance * (
                    conj(transmitted) * residual +
                    config.expected_variance_weight * symbol_variance *
                        state.C[slot, carrier, symbol])
                rhs[slot, carrier, symbol] += inverse_variance *
                    conj(transmitted) * problem.y[carrier, symbol]
            end
        end
    end

    context = Base.invokelatest(
        getfield(solver, :pilot_temporal_context), problem, config)
    prior = context.prior
    @inbounds for symbol in 1:(length(problem.locals) - 1)
        precision = Float64(prior.precision[symbol])
        iszero(precision) && continue
        gain = ComplexF64(prior.gain[symbol])
        this = problem.locals[symbol]
        next = problem.locals[symbol + 1]
        next_active = Set(Int.(next.active))
        for carrier in this.active
            carrier in next_active || continue
            for slot in axes(state.C, 1)
                this.neighbor_idx[slot, carrier] == 0 && continue
                next.neighbor_idx[slot, carrier] == 0 && continue
                innovation = state.C[slot, carrier, symbol + 1] -
                    gain * state.C[slot, carrier, symbol]
                gradient[slot, carrier, symbol] -=
                    precision * conj(gain) * innovation
                gradient[slot, carrier, symbol + 1] +=
                    precision * innovation
            end
        end
    end

    per_symbol = Dict{String,Any}[]
    maximum_relative = 0.0
    maximum_absolute = 0.0
    for symbol in axes(state.C, 3)
        mask = @view active_mask[:, :, symbol]
        residual_norm = norm((@view gradient[:, :, symbol])[mask])
        rhs_norm = norm((@view rhs[:, :, symbol])[mask])
        relative = residual_norm / max(1.0, rhs_norm)
        maximum_relative = max(maximum_relative, relative)
        maximum_absolute = max(maximum_absolute, residual_norm)
        push!(per_symbol, Dict(
            "symbol" => symbol,
            "variables" => count(mask),
            "absolute_residual" => residual_norm,
            "relative_residual" => relative,
            "rhs_norm" => rhs_norm,
        ))
    end
    padding_values = abs.(gradient[.!active_mask])
    padding_maximum = isempty(padding_values) ? 0.0 : maximum(padding_values)
    padding_exact = all(state.C[.!active_mask] .== problem.C0[.!active_mask])
    finite = all(isfinite, gradient) && all(isfinite, rhs)
    Dict{String,Any}(
        "definition" =>
            "direct dJ/dconj(C) for physical+expected_variance+full_anchor+pilot_temporal; binary is C-constant; no coupled-system builder used",
        "maximum_absolute_kkt" => maximum_absolute,
        "maximum_relative_kkt" => maximum_relative,
        "system_relative_kkt" => norm(gradient) / max(1.0, norm(rhs)),
        "padding_maximum_absolute_kkt" => padding_maximum,
        "padding_exactly_C0" => padding_exact,
        "per_symbol" => per_symbol,
        "finite" => finite,
        "tolerance" => Float64(tolerance),
        "stationarity_passed" => finite && padding_exact &&
            maximum_relative <= Float64(tolerance),
        "prior_gain_real" => real.(ComplexF64.(prior.gain)),
        "prior_gain_imag" => imag.(ComplexF64.(prior.gain)),
        "prior_precision" => Float64.(prior.precision),
        "prior_derivation" => String(context.derivation),
        "noise_metadata_used" => Bool(context.noise_metadata_used),
    )
end

function profile_channel(solver, problem, plan, config, b, tolerance)
    state = state_for(solver, problem, plan, problem.C0, b)
    workspace = Base.invokelatest(
        getfield(solver, :prepare_workspace), problem)
    before = evaluate_objective(
        solver, problem, state, plan, config, workspace)
    certificate = Base.invokelatest(
        getfield(solver, :channel_update!), problem, state;
        config, kkt_tolerance=tolerance, workspace)
    after = evaluate_objective(
        solver, problem, state, plan, config, workspace)
    independent = direct_five_term_channel_kkt(
        solver, problem, state, config, tolerance)
    scale = max(1.0, abs(before.loss))
    nonincrease_tolerance = 1e-10 * scale
    record = Dict{String,Any}(
        "before" => tomlify(before),
        "after" => tomlify(after),
        "objective_change" => after.loss - before.loss,
        "objective_nonincrease_tolerance" => nonincrease_tolerance,
        "objective_nonincrease" => after.loss <= before.loss + nonincrease_tolerance,
        "certificate" => tomlify(certificate),
        "independent_direct_five_term_kkt" => tomlify(independent),
        "channel_sha256" => array_sha256(state.C),
    )
    (; state, workspace, record,
       valid=Bool(certificate.stationarity_passed) &&
           Bool(certificate.conditional_exact) &&
           Bool(certificate.coupled) &&
           Bool(certificate.observation_weights_unit) &&
           !Bool(certificate.pseudo_huber_active) &&
           Float64(certificate.channel_smoothness_weight) == 0.0 &&
           Bool(certificate.full_array_padding_reset) &&
           Bool(independent["stationarity_passed"]) &&
           Bool(record["objective_nonincrease"]))
end

function objective_grid(solver, problem, plan, config, bit_vectors,
                        terminal_channel, tolerance)
    channels = Dict{String,Any}(
        "C0" => problem.C0,
        "terminal_C" => terminal_channel,
    )
    profiled = Dict{String,Any}()
    reports = Dict{String,Any}()
    all_valid = true
    for (name, bits) in bit_vectors
        solved = profile_channel(
            solver, problem, plan, config, bits, tolerance)
        profiled[name] = solved
        all_valid &= solved.valid
        channel_records = Dict{String,Any}()
        for (channel_name, channel) in channels
            workspace = Base.invokelatest(
                getfield(solver, :prepare_workspace), problem)
            state = state_for(solver, problem, plan, channel, bits)
            evaluation = evaluate_objective(
                solver, problem, state, plan, config, workspace)
            channel_records[channel_name] = tomlify(evaluation)
        end
        channel_records["profiled_C"] = solved.record["after"]
        reports[name] = Dict(
            "bits_sha256" => array_sha256(Float64.(bits)),
            "channels" => channel_records,
            "profiled_channel_solve" => solved.record,
        )
    end
    (; reports, profiled, valid=all_valid)
end

function row_residual_report(problem, state)
    Core = Adapter.JadeJcade.ReceiverCore
    records = Dict{String,Any}[]
    aggregate = Float64[]
    for (symbol, local_problem) in enumerate(problem.locals)
        symbols = Vector{ComplexF64}(undef, length(local_problem.fixed_symbols))
        Base.invokelatest(
            Core._joint_cz_symbols!, symbols, local_problem, state.x)
        values = Float64[]
        inverse_variance = 1.0 / Float64(problem.variances[symbol])
        for carrier in local_problem.active
            prediction = zero(ComplexF64)
            for slot in axes(state.C, 1)
                neighbor = local_problem.neighbor_idx[slot, carrier]
                neighbor == 0 && continue
                prediction += state.C[slot, carrier, symbol] * symbols[neighbor]
            end
            push!(values, inverse_variance * abs2(
                prediction - problem.y[carrier, symbol]))
        end
        append!(aggregate, values)
        push!(records, merge(Dict("symbol" => symbol,
            "variance" => Float64(problem.variances[symbol])), summary(values)))
    end
    Dict(
        "definition" => "per active observation row: abs2(predicted-received)/v_s",
        "per_symbol" => records,
        "all_symbols" => summary(aggregate),
    )
end

function movement_and_roughness(problem, channel)
    delta = channel .- problem.C0
    per_symbol = Dict{String,Any}[]
    for (symbol, local_problem) in enumerate(problem.locals)
        movement = vec(abs2.(@view delta[:, :, symbol]))
        all_adjacent = Float64[]
        for carrier in 1:(size(delta, 2) - 1), slot in axes(delta, 1)
            push!(all_adjacent, abs2(delta[slot, carrier + 1, symbol] -
                delta[slot, carrier, symbol]))
        end
        active = sort!(collect(Int, local_problem.active))
        active_set = Set(active)
        active_adjacent = Float64[]
        for carrier in active
            carrier + 1 in active_set || continue
            for slot in axes(delta, 1)
                push!(active_adjacent, abs2(
                    delta[slot, carrier + 1, symbol] -
                    delta[slot, carrier, symbol]))
            end
        end
        push!(per_symbol, Dict(
            "symbol" => symbol,
            "movement_abs2" => summary(movement),
            "neighbor_difference_abs2_all_stored_pairs" => summary(all_adjacent),
            "neighbor_difference_abs2_active_carrier_pairs" =>
                summary(active_adjacent),
        ))
    end
    Dict(
        "correction_definition" => "DeltaC=C-C0",
        "roughness_definition" => "abs2(DeltaC[slot,k+1,s]-DeltaC[slot,k,s])",
        "channel_sha256" => array_sha256(channel),
        "per_symbol" => per_symbol,
    )
end

function operator_lag_report(solver, problem, state, plan, config)
    workspace = Base.invokelatest(
        getfield(solver, :prepare_workspace), problem)
    bit_workspace = Base.invokelatest(
        getfield(solver, :bit_workspace), problem, state;
        config, workspace)
    major = Base.invokelatest(getfield(solver, :majorizer),
        bit_workspace.K, bit_workspace.variance_concavity, problem.fixed)
    h = Float64[]
    consensus_binary = Float64[]
    denominator = Float64[]
    majorizer_fraction = Float64[]
    majorizer_to_graph = Float64[]
    degrees = Int[]
    for bit in eachindex(state.b)
        problem.fixed[bit] && continue
        degree = length(plan.variable_edges[bit])
        base = config.rho * degree - 2.0 * config.beta
        total = major.h[bit] + base
        total > 0 || error("nonpositive majorized bit denominator")
        push!(degrees, degree)
        push!(h, major.h[bit])
        push!(consensus_binary, base)
        push!(denominator, total)
        push!(majorizer_fraction, major.h[bit] / total)
        push!(majorizer_to_graph, base > 0 ? major.h[bit] / base : Inf)
    end
    all(isfinite, majorizer_to_graph) || error(
        "nonpositive graph-minus-binary curvature in free coordinates")
    Dict{String,Any}(
        "definition" =>
            "free-coordinate denominator = h + rho*parity_degree - 2beta; lag fraction = h/denominator",
        "free_coordinates" => length(h),
        "parity_degree_minimum" => minimum(degrees),
        "parity_degree_maximum" => maximum(degrees),
        "zeroed_majorizer_curvatures" => Int(major.zeroed_curvatures),
        "h" => summary(h),
        "rho_degree_minus_2beta" => summary(consensus_binary),
        "complete_denominator" => summary(denominator),
        "h_fraction_of_denominator" => summary(majorizer_fraction),
        "h_to_rho_degree_minus_2beta" => summary(majorizer_to_graph),
        "variance_concavity" => summary(Float64.(
            bit_workspace.variance_concavity[.!problem.fixed])),
    )
end

function observation_energies(problem, state, expected_variance_weight)
    Core = Adapter.JadeJcade.ReceiverCore
    values = Float64[]
    rows = NamedTuple[]
    per_symbol = Dict{String,Any}[]
    for (symbol, local_problem) in enumerate(problem.locals)
        symbols = Vector{ComplexF64}(undef, length(local_problem.fixed_symbols))
        Base.invokelatest(
            Core._joint_cz_symbols!, symbols, local_problem, state.x)
        symbol_values = Float64[]
        inverse_variance = 1.0 / Float64(problem.variances[symbol])
        for carrier in local_problem.active
            prediction = zero(ComplexF64)
            variance_term = 0.0
            for slot in axes(state.C, 1)
                neighbor = local_problem.neighbor_idx[slot, carrier]
                neighbor == 0 && continue
                response = state.C[slot, carrier, symbol]
                prediction += response * symbols[neighbor]
                local_problem.symbol_slots[neighbor] > 0 || continue
                variance_term += Float64(expected_variance_weight) *
                    abs2(response) * Base.invokelatest(
                        Core._joint_cz_expected_qpsk_variance,
                        symbols[neighbor])
            end
            physical = inverse_variance * abs2(
                prediction - problem.y[carrier, symbol])
            expected = inverse_variance * variance_term
            energy = physical + expected
            push!(values, energy)
            push!(symbol_values, energy)
            push!(rows, (; symbol, carrier=Int(carrier), physical,
                expected_variance=expected, energy))
        end
        push!(per_symbol, merge(Dict("symbol" => symbol),
            summary(symbol_values)))
    end
    (; values, rows, per_symbol)
end

@inline pseudo_huber_fit(energy::Real, delta::Real) =
    2.0 * Float64(energy) /
    (1.0 + sqrt(1.0 + Float64(energy) / Float64(delta)^2))

@inline pseudo_huber_weight(energy::Real, delta::Real) =
    1.0 / sqrt(1.0 + Float64(energy) / Float64(delta)^2)

function active_anchor_and_frequency(problem, C;
                                     anchor_weight=4.0,
                                     smoothness_weight=0.2)
    anchor_per_symbol = Float64[]
    smooth_per_symbol = Float64[]
    anchor_gradient = zeros(ComplexF64, size(C))
    frequency_gradient = zeros(ComplexF64, size(C))
    for (symbol, local_problem) in enumerate(problem.locals)
        inverse_variance = 1.0 / Float64(problem.variances[symbol])
        anchor = 0.0
        smooth = 0.0
        for carrier in local_problem.active, slot in axes(C, 1)
            local_problem.neighbor_idx[slot, carrier] == 0 && continue
            correction = C[slot, carrier, symbol] -
                problem.C0[slot, carrier, symbol]
            anchor += anchor_weight * inverse_variance * abs2(correction)
            anchor_gradient[slot, carrier, symbol] =
                2.0 * anchor_weight * inverse_variance * correction
        end
        for (left_slot, right_slot) in local_problem.smooth_edges
            left = local_problem.active[left_slot]
            right = local_problem.active[right_slot]
            for slot in axes(C, 1)
                local_problem.neighbor_idx[slot, left] == 0 && continue
                local_problem.neighbor_idx[slot, right] == 0 && continue
                difference =
                    (C[slot, right, symbol] -
                        problem.C0[slot, right, symbol]) -
                    (C[slot, left, symbol] -
                        problem.C0[slot, left, symbol])
                weight = smoothness_weight * inverse_variance
                smooth += weight * abs2(difference)
                frequency_gradient[slot, left, symbol] -=
                    2.0 * weight * difference
                frequency_gradient[slot, right, symbol] +=
                    2.0 * weight * difference
            end
        end
        push!(anchor_per_symbol, anchor)
        push!(smooth_per_symbol, smooth)
    end
    (; anchor=sum(anchor_per_symbol), smoothness=sum(smooth_per_symbol),
       anchor_per_symbol, smoothness_per_symbol=smooth_per_symbol,
       anchor_gradient, frequency_gradient)
end

function derive_historical_temporal_prior(problem, pilot_noise,
                                          anchor_weight)
    gains = ComplexF64[]
    precisions = Float64[]
    records = Dict{String,Any}[]
    for symbol in 1:(length(problem.locals) - 1)
        this_problem = problem.locals[symbol]
        next_problem = problem.locals[symbol + 1]
        slot = this_problem.ici_half_width + 1
        slot == next_problem.ici_half_width + 1 || error(
            "ICI half-width differs across adjacent symbols")
        shared = sort!(collect(intersect(
            Set(Int.(this_problem.pilot_idx)),
            Set(Int.(next_problem.pilot_idx)))))
        length(shared) >= 3 || error(
            "fewer than three shared pilots in temporal diagnostic")
        current = ComplexF64[problem.C0[slot, carrier, symbol]
            for carrier in shared]
        following = ComplexF64[problem.C0[slot, carrier, symbol + 1]
            for carrier in shared]
        energy = sum(abs2, current)
        energy > 0 || error("zero shared-pilot energy")
        gain = sum(conj(current[index]) * following[index]
            for index in eachindex(current)) / energy
        raw = mean(abs2(following[index] - gain * current[index])
            for index in eachindex(current))
        noise = Float64(pilot_noise[symbol + 1]) +
            abs2(gain) * Float64(pilot_noise[symbol])
        corrected = raw - noise
        floor = max(Float64(problem.variances[symbol]),
            Float64(problem.variances[symbol + 1])) / anchor_weight
        innovation = max(corrected, floor)
        precision = 1.0 / innovation
        push!(gains, gain)
        push!(precisions, precision)
        push!(records, Dict(
            "pair" => symbol,
            "shared_pilots" => length(shared),
            "gain_real" => real(gain),
            "gain_imag" => imag(gain),
            "gain_magnitude" => abs(gain),
            "gain_phase" => angle(gain),
            "raw" => raw,
            "pilot_noise_this" => Float64(pilot_noise[symbol]),
            "pilot_noise_next" => Float64(pilot_noise[symbol + 1]),
            "noise_subtraction" => noise,
            "corrected" => corrected,
            "floor" => floor,
            "floor_active" => corrected < floor,
            "innovation" => innovation,
            "precision" => precision,
            "anchor_precision_this" => anchor_weight /
                Float64(problem.variances[symbol]),
            "anchor_precision_next" => anchor_weight /
                Float64(problem.variances[symbol + 1]),
        ))
    end
    (; gains, precisions, records)
end

function historical_temporal_priors(problem, noise_power;
                                    anchor_weight=4.0)
    N = size(problem.C0, 2)
    exact_noise = Float64[N * Float64(noise_power) /
        Float64(scale)^2 for scale in problem.scales]
    zero_noise = zeros(Float64, length(problem.locals))
    registered = derive_historical_temporal_prior(
        problem, exact_noise, anchor_weight)
    zero_subtraction = derive_historical_temporal_prior(
        problem, zero_noise, anchor_weight)
    registered.gains == zero_subtraction.gains || error(
        "noise counterfactual changed temporal gains")
    differences = abs.(registered.precisions .- zero_subtraction.precisions)
    tolerance = 64eps(Float64) * max(1.0,
        maximum(abs, registered.precisions),
        maximum(abs, zero_subtraction.precisions))
    report = Dict{String,Any}(
        "anchor_weight" => anchor_weight,
        "registered_information_boundary" =>
            "uses authenticated exact injected replay-noise variance; oracle metadata, not deployable pilot-only information",
        "pilot_noise_registered" => exact_noise,
        "pilot_noise_zero_subtraction" => zero_noise,
        "registered" => Dict(
            "records" => registered.records,
            "precision_minimum" => minimum(registered.precisions),
            "precision_maximum" => maximum(registered.precisions),
        ),
        "zero_subtraction" => Dict(
            "records" => zero_subtraction.records,
            "precision_minimum" => minimum(zero_subtraction.precisions),
            "precision_maximum" => maximum(zero_subtraction.precisions),
        ),
        "maximum_precision_absolute_difference" => maximum(differences),
        "effective_equality_tolerance" => tolerance,
        "precisions_exactly_equal" =>
            registered.precisions == zero_subtraction.precisions,
        "precisions_effectively_equal" => maximum(differences) <= tolerance,
    )
    (; registered, zero_subtraction, report)
end

function temporal_energy_and_gradient(problem, C, prior)
    gradient = zeros(ComplexF64, size(C))
    values = Float64[]
    counts = Int[]
    gains = hasproperty(prior, :gains) ? prior.gains : prior.gain
    precisions = hasproperty(prior, :precisions) ?
        prior.precisions : prior.precision
    for symbol in eachindex(gains)
        this_problem = problem.locals[symbol]
        next_problem = problem.locals[symbol + 1]
        next_active = Set(Int.(next_problem.active))
        gain = gains[symbol]
        precision = precisions[symbol]
        value = 0.0
        count = 0
        for carrier in this_problem.active
            carrier in next_active || continue
            for slot in axes(C, 1)
                this_problem.neighbor_idx[slot, carrier] == 0 && continue
                next_problem.neighbor_idx[slot, carrier] == 0 && continue
                residual = C[slot, carrier, symbol + 1] -
                    gain * C[slot, carrier, symbol]
                value += precision * abs2(residual)
                gradient[slot, carrier, symbol] -=
                    2.0 * precision * conj(gain) * residual
                gradient[slot, carrier, symbol + 1] +=
                    2.0 * precision * residual
                count += 1
            end
        end
        push!(values, value)
        push!(counts, count)
    end
    (; value=sum(values), pairs=values, coupled_counts=counts, gradient)
end

function gradient_comparison(anchor_gradient, frequency_gradient,
                             temporal_gradient)
    anchor_norm = norm(anchor_gradient)
    frequency_norm = norm(frequency_gradient)
    temporal_norm = norm(temporal_gradient)
    combined = frequency_gradient .+ temporal_gradient
    combined_norm = norm(combined)
    ratio(value) = anchor_norm > 0 ? value / anchor_norm : 0.0
    cosine(left, right, left_norm, right_norm) =
        left_norm > 0 && right_norm > 0 ?
        real(dot(vec(left), vec(right))) / (left_norm * right_norm) : 0.0
    Dict{String,Any}(
        "gradient_convention" =>
            "exact real-objective convention g=2*dJ/dconj(C)",
        "anchor_norm" => anchor_norm,
        "anchor_relative_ratios_defined" => anchor_norm > 0,
        "frequency_norm" => frequency_norm,
        "temporal_norm" => temporal_norm,
        "frequency_plus_temporal_norm" => combined_norm,
        "frequency_to_anchor_norm_ratio" => ratio(frequency_norm),
        "temporal_to_anchor_norm_ratio" => ratio(temporal_norm),
        "combined_to_anchor_norm_ratio" => ratio(combined_norm),
        "frequency_anchor_cosine" => cosine(frequency_gradient,
            anchor_gradient, frequency_norm, anchor_norm),
        "temporal_anchor_cosine" => cosine(temporal_gradient,
            anchor_gradient, temporal_norm, anchor_norm),
        "combined_anchor_cosine" => cosine(combined,
            anchor_gradient, combined_norm, anchor_norm),
    )
end

function active_gradient_rows(problem, gradient)
    row_magnitudes = Float64[]
    coefficient_energy = 0.0
    coefficient_count = 0
    rows = Tuple{Int,Int}[]
    for (symbol, local_problem) in enumerate(problem.locals)
        for carrier in local_problem.active
            row_energy = 0.0
            for slot in axes(gradient, 1)
                local_problem.neighbor_idx[slot, carrier] == 0 && continue
                value = abs2(gradient[slot, carrier, symbol])
                row_energy += value
                coefficient_energy += value
                coefficient_count += 1
            end
            push!(row_magnitudes, sqrt(row_energy))
            push!(rows, (symbol, Int(carrier)))
        end
    end
    (; rows, row_magnitudes, coefficient_energy, coefficient_count,
       coefficient_rms=coefficient_count == 0 ? 0.0 :
           sqrt(coefficient_energy / coefficient_count))
end

function influence_prefix(order, influence, fraction)
    total = sum(influence)
    total > 0 || return Int[]
    target = fraction * total
    cumulative = 0.0
    for count in eachindex(order)
        cumulative += influence[order[count]]
        cumulative >= target && return order[1:count]
    end
    collect(order)
end

function canonical_influence_map(problem, returned_state, truth_state)
    returned = observation_energies(problem, returned_state, 0.0)
    truth = observation_energies(problem, truth_state, 0.0)
    length(returned.rows) == length(truth.rows) || error(
        "influence row counts differ")
    rows = Tuple{Int,Int}[]
    differences = Float64[]
    influence = Float64[]
    for index in eachindex(returned.rows)
        returned_row = returned.rows[index]
        truth_row = truth.rows[index]
        returned_row.symbol == truth_row.symbol &&
            returned_row.carrier == truth_row.carrier || error(
                "influence row identities differ")
        difference = returned_row.physical - truth_row.physical
        push!(rows, (returned_row.symbol, returned_row.carrier))
        push!(differences, difference)
        push!(influence, abs(difference))
    end
    order = sortperm(eachindex(rows); alg=MergeSort,
        by=index -> (-influence[index], rows[index][1], rows[index][2]))
    prefix50 = influence_prefix(order, influence, 0.5)
    prefix90 = influence_prefix(order, influence, 0.9)
    top_count = min(20, length(order))
    top_rows = [Dict(
        "rank" => rank,
        "symbol" => rows[order[rank]][1],
        "carrier" => rows[order[rank]][2],
        "returned_minus_truth" => differences[order[rank]],
        "absolute_influence" => influence[order[rank]],
        "returned_physical" => returned.rows[order[rank]].physical,
        "truth_physical" => truth.rows[order[rank]].physical,
    ) for rank in 1:top_count]
    report = Dict{String,Any}(
        "definition" =>
            "at stored terminal C: d=E_returned_hard-E_truth, I=abs(d); stable order (-I,symbol,carrier)",
        "rows" => length(rows),
        "sum_returned_minus_truth" => sum(differences),
        "sum_absolute_influence" => sum(influence),
        "positive_sum_favors" => "truth",
        "localization_defined" => sum(influence) > 0,
        "K50" => length(prefix50),
        "K90" => length(prefix90),
        "top_rows" => top_rows,
    )
    (; rows, differences, influence, order,
       prefixes=Dict(50 => prefix50, 90 => prefix90), report)
end

function one_gradient_localization(problem, gradient, anchor_gradient,
                                   influence_map)
    evaluated = active_gradient_rows(problem, gradient)
    anchor = active_gradient_rows(problem, anchor_gradient)
    evaluated.rows == influence_map.rows || error(
        "gradient rows differ from influence rows")
    G = evaluated.row_magnitudes
    I = influence_map.influence
    denominator = norm(I) * norm(G)
    report = Dict{String,Any}(
        "active_coefficient_count" => evaluated.coefficient_count,
        "active_coefficient_rms" => evaluated.coefficient_rms,
        "anchor_active_coefficient_rms" => anchor.coefficient_rms,
        "anchor_rms_ratio_defined" => anchor.coefficient_rms > 0,
        "uncentered_influence_magnitude_correlation" =>
            denominator > 0 ? dot(I, G) / denominator : 0.0,
        "correlation_defined" => denominator > 0,
    )
    if anchor.coefficient_rms > 0
        report["active_coefficient_rms_to_anchor_ratio"] =
            evaluated.coefficient_rms / anchor.coefficient_rms
    end
    gradient_order = sortperm(eachindex(G); alg=MergeSort,
        by=index -> (-G[index], influence_map.rows[index][1],
                     influence_map.rows[index][2]))
    overlap = Dict{String,Any}()
    gradient_energy = sum(abs2, G)
    for quantile in (50, 90)
        influential = influence_map.prefixes[quantile]
        count = length(influential)
        gradient_top = gradient_order[1:count]
        influential_set = Set(influential)
        gradient_set = Set(gradient_top)
        intersection = length(intersect(influential_set, gradient_set))
        union_count = length(union(influential_set, gradient_set))
        captured = gradient_energy > 0 ?
            sum(abs2(G[index]) for index in influential) / gradient_energy : 0.0
        overlap["K$quantile"] = Dict(
            "K" => count,
            "overlap_count" => intersection,
            "overlap_fraction" => count > 0 ? intersection / count : 0.0,
            "jaccard" => union_count > 0 ? intersection / union_count : 0.0,
            "captured_prior_gradient_energy_fraction" => captured,
        )
    end
    report["top_prefix_overlap"] = overlap
    report
end

function gradient_localization(problem, anchor_gradient,
                               frequency_gradient, temporal_gradient,
                               influence_map)
    combined = frequency_gradient .+ temporal_gradient
    Dict{String,Any}(
        "convention" =>
            "g=2*dJ/dconj(C), exact active coefficient mask; descriptive magnitude metrics",
        "frequency" => one_gradient_localization(problem,
            frequency_gradient, anchor_gradient, influence_map),
        "current_pilot_only_temporal" => one_gradient_localization(problem,
            temporal_gradient, anchor_gradient, influence_map),
        "frequency_plus_temporal" => one_gradient_localization(problem,
            combined, anchor_gradient, influence_map),
    )
end

function fixed_term_rescore(problem, state, config, current_prior,
                            influence_map; pseudo_huber_delta=0.926)
    energies = observation_energies(
        problem, state, config.expected_variance_weight)
    robust_values = pseudo_huber_fit.(energies.values, pseudo_huber_delta)
    weights = pseudo_huber_weight.(energies.values, pseudo_huber_delta)
    frequency = active_anchor_and_frequency(problem, state.C)
    current_temporal = temporal_energy_and_gradient(
        problem, state.C, current_prior)
    binary = 0.0
    for bit in eachindex(state.b)
        problem.fixed[bit] && continue
        binary += config.beta * state.b[bit] * (1.0 - state.b[bit])
    end
    report = Dict{String,Any}(
        "quadratic_physical_plus_expected_variance" => sum(energies.values),
        "pseudo_huber_delta" => pseudo_huber_delta,
        "pseudo_huber_fit" => sum(robust_values),
        "pseudo_huber_reduction" =>
            sum(energies.values) - sum(robust_values),
        "row_energy" => summary(energies.values),
        "pseudo_huber_weight" => summary(weights),
        "weights_below_half" => count(value -> value < 0.5, weights),
        "active_array_anchor" => frequency.anchor,
        "frequency_correction_smoothness" => frequency.smoothness,
        "anchor_per_symbol" => frequency.anchor_per_symbol,
        "smoothness_per_symbol" => frequency.smoothness_per_symbol,
        "binary_attraction" => binary,
        "current_pilot_only_temporal" => Dict(
            "value" => current_temporal.value,
            "pairs" => current_temporal.pairs,
            "coupled_counts" => current_temporal.coupled_counts,
        ),
        "gradient_relative_to_anchor" => gradient_comparison(
            frequency.anchor_gradient, frequency.frequency_gradient,
            current_temporal.gradient),
        "gradient_localization" => gradient_localization(problem,
            frequency.anchor_gradient, frequency.frequency_gradient,
            current_temporal.gradient, influence_map),
    )
    (; report, energies,
       anchor_gradient=frequency.anchor_gradient,
       frequency_gradient=frequency.frequency_gradient,
       temporal_gradient=current_temporal.gradient)
end

function expected_variance_roundoff_report(problem, state, config,
                                            measured_term)
    Core = Adapter.JadeJcade.ReceiverCore
    delta_max = 0.0
    coefficient_sum = 0.0
    terms = 0
    for (symbol, local_problem) in enumerate(problem.locals)
        symbols = Vector{ComplexF64}(undef, length(local_problem.fixed_symbols))
        Base.invokelatest(
            Core._joint_cz_symbols!, symbols, local_problem, state.x)
        inverse_variance = 1.0 / Float64(problem.variances[symbol])
        for carrier in local_problem.active, slot in axes(state.C, 1)
            neighbor = local_problem.neighbor_idx[slot, carrier]
            neighbor == 0 && continue
            local_problem.symbol_slots[neighbor] > 0 || continue
            variance = Base.invokelatest(
                Core._joint_cz_expected_qpsk_variance, symbols[neighbor])
            delta_max = max(delta_max, abs(Float64(variance)))
            coefficient_sum += inverse_variance *
                config.expected_variance_weight *
                abs2(state.C[slot, carrier, symbol])
            terms += 1
        end
    end
    product_bound = delta_max * coefficient_sum
    gamma = terms * eps(Float64) / (1.0 - terms * eps(Float64))
    bound = product_bound * (1.0 + gamma)
    tolerance = 64eps(Float64) * max(1.0, bound)
    Dict{String,Any}(
        "measured_expected_variance_term" => Float64(measured_term),
        "maximum_symbol_variance_roundoff" => delta_max,
        "weighted_active_coefficient_sum" => coefficient_sum,
        "positive_terms" => terms,
        "summation_gamma" => gamma,
        "roundoff_upper_bound" => bound,
        "comparison_tolerance" => tolerance,
        "measured_within_bound" =>
            abs(Float64(measured_term)) <= bound + tolerance,
    )
end

function diagnostic_cache(problem, case, bit_vectors, terminal_channel,
                          grid, influence_map, sources)
    local_records = Dict{String,Any}[]
    for local_problem in problem.locals
        push!(local_records, Dict(
            "active" => collect(Int, local_problem.active),
            "neighbor_idx" => Array(local_problem.neighbor_idx),
            "symbol_slots" => collect(Int, local_problem.symbol_slots),
            "smooth_edges" => collect(local_problem.smooth_edges),
            "pilot_idx" => collect(Int, local_problem.pilot_idx),
            "ici_half_width" => Int(local_problem.ici_half_width),
            "fixed_symbols" => ComplexF64.(local_problem.fixed_symbols),
            "bit_indices" => Array(local_problem.bit_indices),
        ))
    end
    Dict{String,Any}(
        "schema_version" => 1,
        "kind" => "truth-containing offline diagnostic cache; never receiver input",
        "attempt_id" => ATTEMPT_ID,
        "case_id" => CASE_ID,
        "sources" => sources,
        "input_record" => case.input_record,
        "problem" => Dict(
            "y" => Array(problem.y),
            "C0" => Array(problem.C0),
            "variances" => Float64.(problem.variances),
            "scales" => Float64.(problem.scales),
            "fixed" => BitVector(problem.fixed),
            "fixed_bits" => BitVector(problem.fixed_bits),
            "nbits" => Int(problem.nbits),
            "locals" => local_records,
        ),
        "payload_bits" => BitVector(case.bits),
        "bit_vectors" => Dict(name => copy(bits)
            for (name, bits) in bit_vectors),
        "channels" => Dict(
            "terminal_C" => copy(terminal_channel),
            "returned_infeasible_hard_profiled_C" => copy(
                grid.profiled["returned_infeasible_hard_vector"].state.C),
            "truth_profiled_C" => copy(grid.profiled["truth"].state.C),
        ),
        "canonical_influence" => Dict(
            "rows" => influence_map.rows,
            "returned_minus_truth" => influence_map.differences,
            "absolute_influence" => influence_map.influence,
            "order" => collect(Int, influence_map.order),
            "prefix50" => influence_map.prefixes[50],
            "prefix90" => influence_map.prefixes[90],
        ),
    )
end

function hard_row_structure(problem, state, config)
    Core = Adapter.JadeJcade.ReceiverCore
    energies = Float64[]
    magnitudes = Float64[]
    expected_variances = Float64[]
    neighbor_counts = Int[]
    fixed_c0_wls = 0.0
    closed_form_profiled = 0.0
    for (symbol, local_problem) in enumerate(problem.locals)
        symbols = Vector{ComplexF64}(undef, length(local_problem.fixed_symbols))
        Base.invokelatest(
            Core._joint_cz_symbols!, symbols, local_problem, state.x)
        inverse_variance = 1.0 / Float64(problem.variances[symbol])
        for carrier in local_problem.active
            anchor_prediction = zero(ComplexF64)
            energy = 0.0
            count = 0
            for slot in axes(problem.C0, 1)
                neighbor = local_problem.neighbor_idx[slot, carrier]
                neighbor == 0 && continue
                symbol_value = symbols[neighbor]
                anchor_prediction += problem.C0[slot, carrier, symbol] *
                    symbol_value
                energy += abs2(symbol_value)
                push!(magnitudes, abs(symbol_value))
                push!(expected_variances,
                    Base.invokelatest(Core._joint_cz_expected_qpsk_variance,
                        symbol_value))
                count += 1
            end
            residual = abs2(anchor_prediction - problem.y[carrier, symbol]) *
                inverse_variance
            fixed_c0_wls += residual
            closed_form_profiled += config.lambda /
                (config.lambda + energy) * residual
            push!(energies, energy)
            push!(neighbor_counts, count)
        end
    end
    energy_min = minimum(energies)
    energy_max = maximum(energies)
    row_weights = config.lambda ./ (config.lambda .+ energies)
    Dict{String,Any}(
        "rows" => length(energies),
        "symbol_energy_minimum" => energy_min,
        "symbol_energy_maximum" => energy_max,
        "symbol_energy_constant" => energy_max - energy_min <= 1e-12,
        "row_energy_sha256" => array_sha256(energies),
        "row_weight_minimum" => minimum(row_weights),
        "row_weight_maximum" => maximum(row_weights),
        "row_weight_sha256" => array_sha256(row_weights),
        "neighbor_count_minimum" => minimum(neighbor_counts),
        "neighbor_count_maximum" => maximum(neighbor_counts),
        "used_symbol_magnitude_minimum" => minimum(magnitudes),
        "used_symbol_magnitude_maximum" => maximum(magnitudes),
        "used_symbol_unit_energy" => maximum(abs.(magnitudes .- 1.0)) <= 1e-12,
        "maximum_expected_qpsk_variance" => maximum(expected_variances),
        "hard_expected_variance_numerically_zero" =>
            maximum(expected_variances) <= 64eps(Float64),
        "fixed_C0_weighted_least_squares" => fixed_c0_wls,
        "closed_form_profiled_objective" => closed_form_profiled,
        "constant_energy_profile_factor" => config.lambda /
            (config.lambda + energy_min),
    )
end

function closed_form_report(solver, problem, plan, config, bit_vectors,
                            objective, profiled)
    records = Dict{String,Any}()
    for name in ("returned_infeasible_hard_vector", "truth")
        state = state_for(solver, problem, plan, problem.C0, bit_vectors[name])
        row = hard_row_structure(problem, state, config)
        exact = Float64(objective[name]["channels"]["profiled_C"]["loss"])
        formula = Float64(row["closed_form_profiled_objective"])
        tolerance = 1e-10 * max(1.0, abs(exact))
        row["exact_profiled_objective"] = exact
        row["closed_form_absolute_error"] = abs(exact - formula)
        row["closed_form_tolerance"] = tolerance
        row["closed_form_equal"] = abs(exact - formula) <= tolerance
        # The binary and expected-variance terms must vanish for a hard word.
        terms = objective[name]["channels"]["profiled_C"]["terms"]
        row["profiled_binary_term"] = Float64(terms["binary"])
        row["profiled_expected_variance_term"] =
            Float64(terms["expected_variance"])
        records[name] = row
    end
    returned = records["returned_infeasible_hard_vector"]
    truth = records["truth"]
    row_energy_word_independent =
        String(returned["row_energy_sha256"]) ==
        String(truth["row_energy_sha256"])
    fixed_delta = Float64(truth["fixed_C0_weighted_least_squares"]) -
        Float64(returned["fixed_C0_weighted_least_squares"])
    profiled_delta = Float64(truth["exact_profiled_objective"]) -
        Float64(returned["exact_profiled_objective"])
    formula_delta = Float64(truth["closed_form_profiled_objective"]) -
        Float64(returned["closed_form_profiled_objective"])
    formula_error = abs(profiled_delta - formula_delta)
    tolerance = 1e-10 * max(1.0, abs(profiled_delta), abs(formula_delta))
    records["ranking_identity"] = Dict(
        "row_energy_word_independent" => row_energy_word_independent,
        "row_weight_word_independent" =>
            String(returned["row_weight_sha256"]) ==
            String(truth["row_weight_sha256"]),
        "single_global_profile_factor_applicable" =>
            Bool(returned["symbol_energy_constant"]) &&
            Bool(truth["symbol_energy_constant"]),
        "truth_minus_returned_fixed_C0_wls" => fixed_delta,
        "truth_minus_returned_profiled_objective" => profiled_delta,
        "truth_minus_returned_fixed_C0_row_weighted_wls" => formula_delta,
        "profiled_delta_minus_row_weighted_fixed_delta" =>
            profiled_delta - formula_delta,
        "absolute_error" => formula_error,
        "tolerance" => tolerance,
        "row_weighted_difference_equal" =>
            row_energy_word_independent && formula_error <= tolerance,
        "row_weighted_ranking_equal" => row_energy_word_independent &&
            (abs(formula_delta) <= tolerance && abs(profiled_delta) <= tolerance ||
             signbit(formula_delta) == signbit(profiled_delta)),
        "unweighted_fixed_C0_ranking_happens_to_match" =>
            (abs(fixed_delta) <= tolerance && abs(profiled_delta) <= tolerance ||
             signbit(fixed_delta) == signbit(profiled_delta)),
    )
    records
end

function rebuild_truth(context, case)
    Core = Adapter.JadeJcade.ReceiverCore
    modem = context.plan.modem
    code = context.plan.code
    payload = BitVector(case.bits)
    framed = Base.invokelatest(Core._frame_crc_append,
        payload, modem.frame_crc_bits)
    message = Base.invokelatest(Core._build_message, modem, code, framed)
    truth = BitVector(Base.invokelatest(Core._encode, code, message))
    length(truth) == code.n || error("truth codeword length changed")
    Base.invokelatest(Core._syndrome_weight, code, truth) == 0 || error(
        "reconstructed truth codeword has nonzero syndrome")
    Adapter._payload_from_word(context.plan, truth) == payload || error(
        "truth codeword does not recover authenticated payload")
    Adapter._crc_valid(context.plan, truth) || error(
        "truth codeword does not pass frame CRC")
    truth
end

function run_loaded_legacy(parsed, raw, campaign_record, worker, modules, paper,
                           entries, reference, executable)
    generic = Base.invokelatest(getfield, worker, :Generic)
    configuration = String(raw.input["configuration"])
    context = Base.invokelatest(getfield(worker, :configuration_context),
        parsed.campaign, campaign_record, modules, paper, configuration)
    capture_id = Int(raw.input["capture"])
    capture = Base.invokelatest(getfield(worker, :capture_context),
        campaign_record, modules, paper, context, capture_id)
    case = Base.invokelatest(getfield(worker, :reconstruct_frame),
        modules, paper, context, capture, reference,
        Float64(raw.input["snr_db"]), Int(raw.input["frame"]))
    require_equal(String(case.case_id), CASE_ID, "reconstructed case ID")
    for field in IDENTITY_FIELDS
        require_equal(String(case.input_record[field]), String(raw.input[field]),
            "authenticated $field")
    end
    require_equal(Float64(case.input_record["noise_power"]),
        Float64(raw.input["noise_power"]), "authenticated noise power")
    isempty(Base.invokelatest(modules.scrub, context.plan)) || error(
        "prepared plan retained dynamic state")

    candidate_source = realpath(String(raw.manifest["candidate_source"]))
    candidate_sha = String(raw.manifest["candidate_source_sha256"])
    require_hash(candidate_source, candidate_sha, "candidate source")
    coordinate = modules.candidate.CAJODE.CoordinateADMM
    solver = Adapter.load_solver!(coordinate, candidate_source, candidate_sha)
    materialized = Base.invokelatest(
        Adapter._materialize_problem, context.plan, case.waveform)
    problem = materialized.problem
    require_equal(size(raw.terminal_channel), size(problem.C0),
        "terminal channel shape")
    length(raw.posterior) == problem.nbits || error(
        "terminal posterior length differs from problem")
    length(raw.returned_word) == problem.nbits || error(
        "returned-word length differs from problem")
    soft = (raw.posterior .+ 1.0) ./ 2.0
    all(value -> isfinite(value) && -1e-12 <= value <= 1.0 + 1e-12,
        soft) || error("terminal soft bits are outside [0,1]")
    soft = clamp.(soft, 0.0, 1.0)
    all(soft[problem.fixed] .== Float64.(problem.fixed_bits[problem.fixed])) ||
        error("terminal soft bits changed fixed coordinates")
    all(raw.returned_word[problem.fixed] .==
        problem.fixed_bits[problem.fixed]) || error(
            "returned word changed fixed coordinates")

    # Truth is derived only here, after all candidate raw artifacts were
    # verified and loaded and the waveform identity was reconstructed.
    truth = rebuild_truth(context, case)
    all(truth[problem.fixed] .== problem.fixed_bits[problem.fixed]) || error(
        "truth codeword differs at fixed pilot coordinates")

    receiver_profile = Adapter.ReceiverProfile(
        attempt_id=ANCHOR_ATTEMPT_ID,
        source_sha256=candidate_sha,
        config=Dict(Symbol(key) => Float64(value)
            for (key, value) in raw.manifest["candidate_config"]),
        outer_updates=Int(raw.manifest["outer_updates"]),
        bit_kkt_tolerance=Float64(raw.manifest["bit_kkt_tolerance"]),
        bit_max_sweeps=Int(raw.manifest["bit_max_sweeps"]),
        channel_kkt_tolerance=Float64(raw.manifest["channel_kkt_tolerance"]),
    )
    config = Adapter.solver_config(solver, receiver_profile)
    plan = Base.invokelatest(getfield(solver, :prepare), problem)
    bit_vectors = Dict{String,Vector{Float64}}(
        "soft_endpoint" => soft,
        "returned_infeasible_hard_vector" => Float64.(raw.returned_word),
        "truth" => Float64.(truth),
    )
    grid = objective_grid(solver, problem, plan, config, bit_vectors,
        raw.terminal_channel, receiver_profile.channel_kkt_tolerance)

    current_state = state_for(solver, problem, plan,
        raw.terminal_channel, soft)
    operator_lag = operator_lag_report(
        solver, problem, current_state, plan, config)
    truth_profiled_state = grid.profiled["truth"].state
    returned_profiled_state =
        grid.profiled["returned_infeasible_hard_vector"].state
    returned_terminal_state = state_for(solver, problem, plan,
        raw.terminal_channel, bit_vectors[
            "returned_infeasible_hard_vector"])
    truth_terminal_state = state_for(solver, problem, plan,
        raw.terminal_channel, bit_vectors["truth"])
    influence_map = canonical_influence_map(
        problem, returned_terminal_state, truth_terminal_state)
    temporal_priors = historical_temporal_priors(
        problem, Float64(raw.input["noise_power"]); anchor_weight=4.0)
    historical_states = Dict{String,Any}(
        "C0_returned_infeasible_hard_vector" => state_for(
            solver, problem, plan, problem.C0,
            bit_vectors["returned_infeasible_hard_vector"]),
        "C0_truth" => state_for(solver, problem, plan,
            problem.C0, bit_vectors["truth"]),
        "terminal_C_returned_infeasible_hard_vector" =>
            returned_terminal_state,
        "terminal_C_truth" => truth_terminal_state,
        "returned_infeasible_hard_profiled_C" => returned_profiled_state,
        "truth_profiled_C" => truth_profiled_state,
    )
    historical_rescores = Dict{String,Any}()
    for (name, state) in historical_states
        historical_rescores[name] = historical_rescore(
            problem, state, config, temporal_priors, influence_map).report
    end
    residuals = Dict(
        "current_soft_terminal_C" => row_residual_report(problem, current_state),
        "truth_profiled_C" => row_residual_report(problem, truth_profiled_state),
    )
    channel_diagnostics = Dict(
        "terminal_C" => movement_and_roughness(
            problem, raw.terminal_channel),
        "truth_profiled_C" => movement_and_roughness(
            problem, truth_profiled_state.C),
    )
    structure = channel_structure(problem)
    closed_form = closed_form_report(solver, problem, plan, config,
        bit_vectors, grid.reports, grid.profiled)
    closed_form_valid = all(Bool(closed_form[name]["closed_form_equal"])
        for name in ("returned_infeasible_hard_vector", "truth"))
    hard_binary_exactly_zero = all(
        Float64(closed_form[name]["profiled_binary_term"]) == 0.0
        for name in ("returned_infeasible_hard_vector", "truth"))

    roundoff_bounds = Dict{String,Any}()
    for name in ("returned_infeasible_hard_vector", "truth")
        state = grid.profiled[name].state
        measured = grid.reports[name]["channels"]["profiled_C"]["terms"][
            "expected_variance"]
        roundoff_bounds[name] = expected_variance_roundoff_report(
            problem, state, config, measured)
    end
    hard_expected_variance_within_bound = all(
        Bool(item["measured_within_bound"])
        for item in values(roundoff_bounds))
    hard_expected_variance_within_bound || error(
            "hard expected-variance residual exceeds its floating bound")
    hard_zero_valid = hard_binary_exactly_zero &&
        hard_expected_variance_within_bound
    valid = grid.valid && closed_form_valid && hard_zero_valid

    historical_sources = Dict{String,Any}()
    for (name, path) in HISTORICAL_SOURCE_FILES
        historical_sources[name] = Dict(
            "path" => realpath(path), "sha256" => sha_file(path))
    end
    cache_path = parsed.out * ".reconstruction.bin"
    ispath(cache_path) && error(
        "refusing to replace diagnostic cache: $cache_path")
    cache_sources = Dict(
        "diagnostic_source_sha256" => parsed.diagnostic_source_sha256,
        "candidate_source_sha256" => candidate_sha,
        "adapter_source_sha256" => sha_file(ADAPTER_SOURCE),
    )
    atomic_serialize(cache_path, diagnostic_cache(problem, case,
        bit_vectors, raw.terminal_channel, grid, influence_map,
        cache_sources))
    cache_sha256 = sha_file(cache_path)

    generic.verify_frozen(parsed.campaign, entries)
    require_hash(candidate_source, candidate_sha, "candidate source after diagnostic")
    require_hash(ADAPTER_SOURCE,
        raw.manifest["sources"]["adapter"]["sha256"],
        "adapter source after diagnostic")
    require_hash(@__FILE__, parsed.diagnostic_source_sha256,
        "diagnostic source after diagnostic")

    report = Dict{String,Any}(
        "schema_version" => 1,
        "attempt_id" => ATTEMPT_ID,
        "status" => valid ? "complete_valid" : "complete_invalid",
        "scientific_scope" => "offline post-output endpoint diagnostic only",
        "receiver_output_modified" => false,
        "new_ber_result_generated" => false,
        "truth_used_by_candidate" => false,
        "truth_derived_after_raw_artifact_verification" => true,
        "anchor_attempt_id" => ANCHOR_ATTEMPT_ID,
        "case_id" => CASE_ID,
        "repeat_analysed" => 1,
        "deterministic_repeat_terminal_channel_equal" => true,
        "deterministic_repeat_posterior_equal" => true,
        "conditional_channel_certificates_valid" => grid.valid,
        "hard_closed_form_checks_valid" => closed_form_valid,
        "hard_binary_and_expected_variance_terms_zero" => hard_zero_valid,
        "hard_binary_terms_exactly_zero" => hard_binary_exactly_zero,
        "hard_expected_variance_terms_within_derived_floating_bound" =>
            hard_expected_variance_within_bound,
        "hard_expected_variance_floating_bound" => roundoff_bounds,
        "objective_definition" =>
            "weighted received-signal least squares + expected QPSK variance + lambda/v_s full-array channel anchor + beta*b*(1-b); ADMM augmentation excluded",
        "candidate_config" => tomlify(Adapter._effective_config(config)),
        "objective_grid" => grid.reports,
        "physical_row_residuals" => residuals,
        "channel_movement_and_roughness" => channel_diagnostics,
        "terminal_operator_lag" => operator_lag,
        "historical_term_rescore" => Dict(
            "scope" =>
                "offline evaluation of fixed historical formulas; not a combined objective, candidate, or re-solve",
            "frequency_smoothness_weight" => 0.2,
            "channel_anchor_weight" => 4.0,
            "pseudo_huber_delta" => 0.926,
            "temporal_prior" => temporal_priors.report,
            "canonical_terminal_residual_influence" => influence_map.report,
            "states" => historical_rescores,
            "sources" => historical_sources,
        ),
        "c0_structure" => structure,
        "hard_word_closed_form" => closed_form,
        "input_identity" => Dict(
            field => raw.input[field] for field in IDENTITY_FIELDS),
        "noise_power" => Float64(raw.input["noise_power"]),
        "raw_artifact_sha256" => raw.raw_hashes,
        "repeat2_raw_artifact_sha256" => raw.repeat2_raw_hashes,
        "reconstructed_truth_word_sha256" => bits_sha256(truth),
        "returned_word_logical_sha256" => bits_sha256(raw.returned_word),
        "terminal_channel_numeric_sha256" =>
            array_sha256(raw.terminal_channel),
        "terminal_posterior_numeric_sha256" => array_sha256(raw.posterior),
        "offline_reconstruction_cache" => Dict(
            "path" => cache_path,
            "sha256" => cache_sha256,
            "truth_containing" => true,
            "receiver_input_authorized" => false,
        ),
        "sources" => Dict(
            "diagnostic" => Dict("path" => realpath(@__FILE__),
                "sha256" => parsed.diagnostic_source_sha256),
            "experiment_card" => Dict("path" => realpath(EXPERIMENT_CARD),
                "sha256" => sha_file(EXPERIMENT_CARD)),
            "candidate" => Dict("path" => candidate_source,
                "sha256" => candidate_sha),
            "adapter" => Dict("path" => realpath(ADAPTER_SOURCE),
                "sha256" => sha_file(ADAPTER_SOURCE)),
            "anchor_manifest" => Dict("path" => raw.manifest_path,
                "sha256" => sha_file(raw.manifest_path)),
            "anchor_completion" => Dict("path" => raw.completion_path,
                "sha256" => sha_file(raw.completion_path)),
            "anchor_input" => Dict("path" => raw.input_path,
                "sha256" => sha_file(raw.input_path)),
            "frozen_worker" => Dict("path" => parsed.frozen_worker,
                "sha256" => sha_file(parsed.frozen_worker)),
        ),
        "runtime" => Dict(
            "julia_executable" => executable,
            "julia_version" => string(VERSION),
            "julia_threads" => Threads.nthreads(),
            "blas_threads" => 1,
            "fftw_threads" => 1,
        ),
        "finished_utc" => string(now(UTC)),
    )
    atomic_toml(parsed.out, report)
    println("$ATTEMPT_ID $(report["status"]): $(parsed.out)")
    valid ? 0 : 2
end

function pilot_prior_report(context)
    records = Dict{String,Any}[]
    for record in context.records
        push!(records, Dict(
            "pair" => Int(record.pair),
            "shared_pilots" => Int(record.shared_pilots),
            "gain_real" => real(record.gain),
            "gain_imag" => imag(record.gain),
            "gain_magnitude" => Float64(record.gain_magnitude),
            "gain_phase" => Float64(record.gain_phase),
            "raw" => Float64(record.raw),
            "floor" => Float64(record.floor),
            "floor_active" => Bool(record.floor_active),
            "innovation" => Float64(record.innovation),
            "base_precision" => Float64(record.base_precision),
            "temporal_weight" => Float64(record.temporal_weight),
            "precision" => Float64(record.precision),
            "anchor_precision_this" =>
                Float64(record.anchor_precision_this),
            "anchor_precision_next" =>
                Float64(record.anchor_precision_next),
        ))
    end
    Dict{String,Any}(
        "derivation" => String(context.derivation),
        "noise_subtraction" => String(context.noise_subtraction),
        "noise_metadata_used" => Bool(context.noise_metadata_used),
        "anchor_weight" => Float64(context.anchor_weight),
        "temporal_weight" => Float64(context.temporal_weight),
        "gain_real" => real.(ComplexF64.(context.gain)),
        "gain_imag" => imag.(ComplexF64.(context.gain)),
        "precision" => Float64.(context.precision),
        "records" => records,
    )
end

function all_numeric_finite(value)
    value isa AbstractFloat && return isfinite(value)
    value isa Complex && return isfinite(value)
    value isa AbstractDict && return all(all_numeric_finite, values(value))
    value isa NamedTuple && return all(all_numeric_finite, values(value))
    value isa Tuple && return all(all_numeric_finite, value)
    value isa AbstractArray && return all(all_numeric_finite, value)
    true
end

function run_loaded(parsed, raw, campaign_record, worker, modules, paper,
                    entries, reference, executable)
    generic = Base.invokelatest(getfield, worker, :Generic)
    configuration = String(raw.input["configuration"])
    context = Base.invokelatest(getfield(worker, :configuration_context),
        parsed.campaign, campaign_record, modules, paper, configuration)
    isempty(Base.invokelatest(modules.scrub, context.plan)) || error(
        "prepared plan retained dynamic state")

    # Raw candidate output was authenticated by main before this point.  The
    # following routine proves exact case/acquisition identity against the
    # pinned previous report before it opens the truth-bearing cache.
    cached = verify_identity_then_load_cache(raw)
    problem = problem_from_cache(cached.cache, context)
    require_equal(Float64.(problem.variances),
        Float64.(raw.trace.problem_variances),
        "cached problem variances versus temporal trace")
    require_equal(size(raw.terminal_channel), size(problem.C0),
        "terminal channel shape")
    length(raw.posterior) == problem.nbits || error(
        "terminal posterior length differs from cached problem")
    length(raw.returned_word) == problem.nbits || error(
        "returned-word length differs from cached problem")

    candidate_source = realpath(String(raw.manifest["candidate_source"]))
    candidate_sha = String(raw.manifest["candidate_source_sha256"])
    require_hash(candidate_source, candidate_sha, "candidate source")
    coordinate = modules.candidate.CAJODE.CoordinateADMM
    solver = Adapter.load_solver!(coordinate, candidate_source, candidate_sha)

    soft = clamp.((raw.posterior .+ 1.0) ./ 2.0, 0.0, 1.0)
    all(value -> isfinite(value) && 0.0 <= value <= 1.0, soft) || error(
        "terminal soft bits are outside [0,1]")
    all(soft[problem.fixed] .==
        Float64.(problem.fixed_bits[problem.fixed])) || error(
            "terminal soft bits changed fixed coordinates")
    all(raw.returned_word[problem.fixed] .==
        problem.fixed_bits[problem.fixed]) || error(
            "returned hard vector changed fixed coordinates")

    # Truth is taken only from the cache opened after the identity gate above.
    truth = BitVector(cached.cache["bit_vectors"]["truth"])
    all(truth[problem.fixed] .== problem.fixed_bits[problem.fixed]) || error(
        "cached truth differs at fixed pilot coordinates")
    Base.invokelatest(Adapter._payload_from_word, context.plan, truth) ==
        BitVector(cached.cache["payload_bits"]) || error(
            "cached truth does not recover cached authenticated payload")
    Base.invokelatest(Adapter._crc_valid, context.plan, truth) || error(
        "cached truth does not pass frame CRC")
    Base.invokelatest(getfield(solver, :syndrome_weight),
        Base.invokelatest(getfield(solver, :prepare), problem), truth) == 0 ||
        error("cached truth has nonzero syndrome")

    receiver_profile = Adapter.ReceiverProfile(
        attempt_id=ANCHOR_ATTEMPT_ID,
        source_sha256=candidate_sha,
        config=Dict(Symbol(key) => Float64(value)
            for (key, value) in raw.manifest["candidate_config"]),
        outer_updates=Int(raw.manifest["outer_updates"]),
        bit_kkt_tolerance=Float64(raw.manifest["bit_kkt_tolerance"]),
        bit_max_sweeps=Int(raw.manifest["bit_max_sweeps"]),
        channel_kkt_tolerance=Float64(raw.manifest["channel_kkt_tolerance"]),
    )
    config = Adapter.solver_config(solver, receiver_profile)
    config.temporal_weight == 1.0 || error(
        "diagnostic did not construct the registered temporal candidate")
    plan = Base.invokelatest(getfield(solver, :prepare), problem)
    bit_vectors = Dict{String,Vector{Float64}}(
        "soft_endpoint" => soft,
        "returned_infeasible_hard_vector" => Float64.(raw.returned_word),
        "truth" => Float64.(truth),
    )
    grid = objective_grid(solver, problem, plan, config, bit_vectors,
        raw.terminal_channel, receiver_profile.channel_kkt_tolerance)

    soft_profile = grid.profiled["soft_endpoint"].state.C
    soft_profile_absolute = norm(soft_profile .- raw.terminal_channel)
    soft_profile_relative = soft_profile_absolute /
        max(1.0, norm(raw.terminal_channel))
    soft_profile_maximum = maximum(abs,
        soft_profile .- raw.terminal_channel)
    soft_reproduction_tolerance = 1e-10
    soft_reproduced = soft_profile_relative <=
        soft_reproduction_tolerance

    current_prior_context = Base.invokelatest(
        getfield(solver, :pilot_temporal_context), problem, config)
    Bool(current_prior_context.noise_metadata_used) && error(
        "current prior unexpectedly used noise metadata")
    current_prior = current_prior_context.prior

    terminal_soft_state = state_for(solver, problem, plan,
        raw.terminal_channel, soft)
    returned_terminal_state = state_for(solver, problem, plan,
        raw.terminal_channel,
        bit_vectors["returned_infeasible_hard_vector"])
    truth_terminal_state = state_for(solver, problem, plan,
        raw.terminal_channel, bit_vectors["truth"])
    returned_profiled_state =
        grid.profiled["returned_infeasible_hard_vector"].state
    truth_profiled_state = grid.profiled["truth"].state
    influence_map = canonical_influence_map(
        problem, returned_terminal_state, truth_terminal_state)

    fixed_states = Dict{String,Any}(
        "C0_returned_infeasible_hard_vector" => state_for(
            solver, problem, plan, problem.C0,
            bit_vectors["returned_infeasible_hard_vector"]),
        "C0_truth" => state_for(solver, problem, plan, problem.C0,
            bit_vectors["truth"]),
        "terminal_C_soft_endpoint" => terminal_soft_state,
        "terminal_C_returned_infeasible_hard_vector" =>
            returned_terminal_state,
        "terminal_C_truth" => truth_terminal_state,
        "profiled_C_soft_endpoint" => grid.profiled["soft_endpoint"].state,
        "profiled_C_returned_infeasible_hard_vector" =>
            returned_profiled_state,
        "profiled_C_truth" => truth_profiled_state,
    )
    fixed_rescores = Dict{String,Any}()
    residuals = Dict{String,Any}()
    for (name, state) in fixed_states
        fixed_rescores[name] = fixed_term_rescore(
            problem, state, config, current_prior, influence_map).report
        residuals[name] = row_residual_report(problem, state)
    end

    channel_diagnostics = Dict(
        "terminal_C" => movement_and_roughness(problem,
            raw.terminal_channel),
        "profiled_C_soft_endpoint" => movement_and_roughness(problem,
            grid.profiled["soft_endpoint"].state.C),
        "profiled_C_returned_infeasible_hard_vector" =>
            movement_and_roughness(problem, returned_profiled_state.C),
        "profiled_C_truth" => movement_and_roughness(problem,
            truth_profiled_state.C),
    )
    structure = channel_structure(problem)
    operator_lag = operator_lag_report(
        solver, problem, terminal_soft_state, plan, config)

    hard_binary_exactly_zero = all(
        Float64(grid.reports[name]["channels"]["profiled_C"]["terms"][
            "binary"]) == 0.0
        for name in ("returned_infeasible_hard_vector", "truth"))
    roundoff_bounds = Dict{String,Any}()
    for name in ("returned_infeasible_hard_vector", "truth")
        state = grid.profiled[name].state
        measured = grid.reports[name]["channels"]["profiled_C"]["terms"][
            "expected_variance"]
        roundoff_bounds[name] = expected_variance_roundoff_report(
            problem, state, config, measured)
    end
    hard_expected_variance_within_bound = all(
        Bool(item["measured_within_bound"])
        for item in values(roundoff_bounds))
    hard_zero_valid = hard_binary_exactly_zero &&
        hard_expected_variance_within_bound

    objective_comparisons = Dict{String,Any}()
    for channel_name in ("C0", "terminal_C")
        returned_loss = Float64(grid.reports[
            "returned_infeasible_hard_vector"]["channels"][channel_name][
                "loss"])
        truth_loss = Float64(grid.reports["truth"]["channels"][
            channel_name]["loss"])
        objective_comparisons[channel_name] = Dict(
            "returned_loss" => returned_loss,
            "truth_loss" => truth_loss,
            "truth_minus_returned" => truth_loss - returned_loss,
            "negative_favors_truth" => true,
        )
    end
    returned_profiled_loss = Float64(grid.reports[
        "returned_infeasible_hard_vector"]["channels"]["profiled_C"][
            "loss"])
    truth_profiled_loss = Float64(grid.reports["truth"]["channels"][
        "profiled_C"]["loss"])
    objective_comparisons["own_coupled_profiled_C"] = Dict(
        "returned_loss" => returned_profiled_loss,
        "truth_loss" => truth_profiled_loss,
        "truth_minus_returned" =>
            truth_profiled_loss - returned_profiled_loss,
        "negative_favors_truth" => true,
    )

    historical_sources = Dict{String,Any}()
    for name in ("frequency", "pseudo_huber")
        path = HISTORICAL_SOURCE_FILES[name]
        historical_sources[name] = Dict(
            "path" => realpath(path), "sha256" => sha_file(path))
    end

    valid = grid.valid && soft_reproduced && hard_zero_valid &&
        cached.truth_accessed_after_identity_gate
    generic.verify_frozen(parsed.campaign, entries)
    require_hash(candidate_source, candidate_sha,
        "candidate source after diagnostic")
    require_hash(ADAPTER_SOURCE,
        raw.manifest["sources"]["adapter"]["sha256"],
        "adapter source after diagnostic")
    require_hash(REFERENCE_REPORT, REFERENCE_REPORT_SHA256,
        "reference report after diagnostic")
    require_hash(RECONSTRUCTION_CACHE, RECONSTRUCTION_CACHE_SHA256,
        "reconstruction cache after diagnostic")
    require_hash(EXPERIMENT_CARD, parsed.experiment_card_sha256,
        "experiment card after diagnostic")
    require_hash(@__FILE__, parsed.diagnostic_source_sha256,
        "diagnostic source after diagnostic")

    report = Dict{String,Any}(
        "schema_version" => 1,
        "attempt_id" => ATTEMPT_ID,
        "status" => valid ? "complete_valid" : "complete_invalid",
        "scientific_scope" =>
            "offline post-output temporal-endpoint diagnostic only",
        "receiver_output_modified" => false,
        "new_ber_result_generated" => false,
        "truth_used_by_candidate" => false,
        "truth_accessed_only_after_raw_and_cache_identity_gate" =>
            cached.truth_accessed_after_identity_gate,
        "cache_used_as_receiver_input" => false,
        "cache_fields_used" => ["problem", "payload_bits", "bit_vectors.truth"],
        "cached_old_endpoint_or_profile_used" => false,
        "anchor_attempt_id" => ANCHOR_ATTEMPT_ID,
        "case_id" => CASE_ID,
        "repeat_analysed" => 1,
        "deterministic_repeat_terminal_channel_equal" => true,
        "deterministic_repeat_posterior_equal" => true,
        "conditional_channel_certificates_valid" => grid.valid,
        "independent_direct_five_term_kkt_valid" => grid.valid,
        "soft_profile_reproduction" => Dict(
            "absolute_frobenius_error" => soft_profile_absolute,
            "relative_frobenius_error" => soft_profile_relative,
            "maximum_absolute_coefficient_error" => soft_profile_maximum,
            "relative_tolerance" => soft_reproduction_tolerance,
            "passed" => soft_reproduced,
        ),
        "hard_binary_terms_exactly_zero" => hard_binary_exactly_zero,
        "hard_expected_variance_terms_within_derived_floating_bound" =>
            hard_expected_variance_within_bound,
        "hard_expected_variance_floating_bound" => roundoff_bounds,
        "objective_definition" =>
            "weighted physical least squares + expected QPSK variance + lambda/v_s full-array channel anchor + beta*b*(1-b) + pilot-only temporal coupling; ADMM augmentation excluded",
        "candidate_config" => tomlify(Adapter._effective_config(config)),
        "pilot_only_temporal_prior" =>
            pilot_prior_report(current_prior_context),
        "objective_grid" => grid.reports,
        "objective_comparisons" => objective_comparisons,
        "physical_row_residuals" => residuals,
        "channel_movement_and_roughness" => channel_diagnostics,
        "terminal_operator_lag" => operator_lag,
        "fixed_historical_term_rescore" => Dict(
            "scope" =>
                "offline fixed-state evaluation only; robust fit replaces quadratic physical+EV and frequency is an addition; neither is a candidate or re-solve",
            "frequency_smoothness_weight" => 0.2,
            "channel_anchor_weight" => 4.0,
            "pseudo_huber_delta" => 0.926,
            "canonical_terminal_residual_influence" => influence_map.report,
            "states" => fixed_rescores,
            "sources" => historical_sources,
        ),
        "c0_structure" => structure,
        "input_identity" => Dict(
            field => raw.input[field] for field in IDENTITY_FIELDS),
        "noise_power_recorded_for_identity_only" =>
            Float64(raw.input["noise_power"]),
        "noise_power_used_by_current_objective" => false,
        "raw_artifact_sha256" => raw.raw_hashes,
        "repeat2_raw_artifact_sha256" => raw.repeat2_raw_hashes,
        "reconstructed_truth_word_sha256" => bits_sha256(truth),
        "returned_word_logical_sha256" => bits_sha256(raw.returned_word),
        "terminal_channel_numeric_sha256" =>
            array_sha256(raw.terminal_channel),
        "terminal_posterior_numeric_sha256" => array_sha256(raw.posterior),
        "offline_reconstruction_cache" => Dict(
            "path" => realpath(RECONSTRUCTION_CACHE),
            "sha256" => cached.cache_sha,
            "truth_containing" => true,
            "receiver_input_authorized" => false,
            "identity_verified_before_deserialization" => true,
            "source_trace_path" => cached.reference_trace_path,
            "source_trace_sha256" => cached.reference_trace_sha256,
        ),
        "sources" => Dict(
            "diagnostic" => Dict("path" => realpath(@__FILE__),
                "sha256" => parsed.diagnostic_source_sha256),
            "experiment_card" => Dict("path" => realpath(EXPERIMENT_CARD),
                "sha256" => parsed.experiment_card_sha256),
            "candidate" => Dict("path" => candidate_source,
                "sha256" => candidate_sha),
            "adapter" => Dict("path" => realpath(ADAPTER_SOURCE),
                "sha256" => sha_file(ADAPTER_SOURCE)),
            "anchor_manifest" => Dict("path" => raw.manifest_path,
                "sha256" => sha_file(raw.manifest_path)),
            "anchor_completion" => Dict("path" => raw.completion_path,
                "sha256" => sha_file(raw.completion_path)),
            "anchor_input" => Dict("path" => raw.input_path,
                "sha256" => sha_file(raw.input_path)),
            "reference_report" => Dict("path" => realpath(REFERENCE_REPORT),
                "sha256" => cached.reference_sha),
            "frozen_worker" => Dict("path" => parsed.frozen_worker,
                "sha256" => sha_file(parsed.frozen_worker)),
        ),
        "runtime" => Dict(
            "julia_executable" => executable,
            "julia_version" => string(VERSION),
            "julia_threads" => Threads.nthreads(),
            "blas_threads" => 1,
            "fftw_threads" => 1,
        ),
        "finished_utc" => string(now(UTC)),
    )
    all_numeric_finite(report) || error(
        "diagnostic report contains a nonfinite numeric value")
    atomic_toml(parsed.out, report)
    println("$ATTEMPT_ID $(report["status"]): $(parsed.out)")
    valid ? 0 : 2
end

function main_loaded(parsed, raw, campaign_record, worker, executable)
    generic = Base.invokelatest(getfield, worker, :Generic)
    entries = Base.invokelatest(
        getfield(generic, :source_lock_entries), parsed.campaign, campaign_record)
    Base.invokelatest(getfield(generic, :verify_frozen), parsed.campaign, entries)
    reference_path = joinpath(parsed.campaign,
        campaign_record["paths"]["reference_index"])
    require_hash(reference_path,
        campaign_record["provenance"]["reference_index_sha256"],
        "reference index")
    reference = Base.invokelatest(
        getfield(generic, :load_reference), reference_path)
    runtime = joinpath(parsed.campaign,
        campaign_record["paths"]["frozen_runtime"])
    modules = Base.invokelatest(
        getfield(worker, :load_modules), runtime, campaign_record["decoder"])
    sonique = joinpath(parsed.campaign,
        campaign_record["paths"]["frozen_sonique"])
    paper = Base.invokelatest(getfield(generic, :load_support_latest), sonique)
    Base.invokelatest(run_loaded, parsed, raw, campaign_record, worker,
        modules, paper, entries, reference, executable)
end

function main(args=ARGS)
    cli = parse_args(args)
    executable = verify_runtime()
    diagnostic_source_sha256 = sha_file(@__FILE__)
    experiment_card_sha256 = require_hash(EXPERIMENT_CARD,
        EXPERIMENT_CARD_SHA256, "experiment card at diagnostic start")
    raw = load_and_verify_raw(cli.anchor)
    campaign = realpath(String(raw.manifest["campaign_scaffold"]))
    campaign_record = TOML.parsefile(joinpath(campaign, "campaign.toml"))
    require_equal(String(campaign_record["attempt_id"]),
        "REBECCA-FAST-FULL-RED-CURVE-001", "campaign scaffold attempt")
    environment = joinpath(campaign,
        campaign_record["paths"]["frozen_environment"])
    realpath(dirname(Base.active_project())) == realpath(environment) || error(
        "diagnostic must use the frozen campaign environment")
    frozen_worker = joinpath(campaign,
        campaign_record["paths"]["frozen_runtime"], "experiments",
        "rebecca_fast_full_red_curve_001", "run_worker.jl")
    isfile(frozen_worker) || error("frozen worker is missing")
    parsed = (; cli..., campaign, frozen_worker, diagnostic_source_sha256,
        experiment_card_sha256)
    Base.include(@__MODULE__, frozen_worker)
    worker = Base.invokelatest(getfield, @__MODULE__,
        :RunRebeccaFastFullRedCurveWorker)
    Base.invokelatest(main_loaded, parsed, raw, campaign_record,
        worker, executable)
end

end # module PilotTemporalEndpointDiagnostic

if abspath(PROGRAM_FILE) == @__FILE__
    exit(PilotTemporalEndpointDiagnostic.main())
end
