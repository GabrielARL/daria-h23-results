#!/usr/bin/env julia

module DARIAFrequencyEndpointNoiseDiagnostic

using Dates
using FFTW
using LinearAlgebra
using Serialization
using SHA
using TOML
using JadeJcade

const ATTEMPT_ID = "DARIA-FREQUENCY-ENDPOINT-NOISE-DIAGNOSTIC-001"
const CASE_ID = "p025-snr12-red1-h1-f42"
const PINNED_JULIA =
    "/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia"
const CARD = joinpath(@__DIR__, "DIAGNOSTIC_CARD_execution001.md")
const CARD_SHA256 =
    "1043ab439105897330df8d813b3350de926bebc9ae20158e1eda0c0c5b7f2666"
const CANDIDATE = normpath(joinpath(
    @__DIR__, "..", "frequency_pilot_temporal_parity_admm.jl"))
const CANDIDATE_SHA256 =
    "8eb359a53269795425406a1ab745ad8e94a0dc938843581af353b516d1336314"
const BIT_HELPER = joinpath(
    @__DIR__, "bit_operator_equivalence_execution001.jl")
const BIT_HELPER_SHA256 =
    "00290addde4e1a6700b2a2ca07f1d34bbb40e665efe97904b9f2f29c47868334"
const VARIANCE_HELPER = joinpath(
    @__DIR__, "inactive_bin_variance_execution001.jl")
const VARIANCE_HELPER_SHA256 =
    "4637082cb6b425b1ac0aac60ffc89b8af74cbbf2a69aae6e257bac604c68ac21"

const CAMPAIGN =
    "/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/" *
    "rebecca-fast-full-red-h1-curve-001-a3"
const CAMPAIGN_ATTEMPT_ID = "REBECCA-FAST-FULL-RED-CURVE-001"
const SOURCE_LOCK_SHA256 =
    "74d71d8996ad1cd9188d0f545b847c57ca24b97ce145148ef9827ae3043e1c1e"
const CAMPAIGN_RECORD = joinpath(CAMPAIGN, "campaign.toml")
const CAMPAIGN_RECORD_SHA256 =
    "8b6d68ccb5884408dd3026b9f928d9bd5fbc3b2693e30254539df033b5c42a75"
const PINNED_ENVIRONMENT = joinpath(CAMPAIGN, "frozen", "environment")
const FROZEN_WORKER = joinpath(
    CAMPAIGN, "frozen", "rebecca", "runtime", "experiments",
    "rebecca_fast_full_red_curve_001", "run_worker.jl")
const FROZEN_WORKER_SHA256 =
    "5e631e5a58001c40673da3453eb5055764775e9ab43f6a1a3c384fde83c6e80c"
const FROZEN_FACADE = joinpath(
    CAMPAIGN, "frozen", "daria", "runtime", "src", "CAJODE.jl")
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

const SCREEN =
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/" *
    "r3-pilot-temporal-robust-frequency-major-red-h1-001/" *
    "execution-001/screen5"
const SCREEN_ATTEMPT_ID =
    "R3-PILOT-TEMPORAL-ROBUST-FREQUENCY-MAJOR-RED-H1-001"
const RAW_SHA256 = Dict(
    "manifest.toml" =>
        "0bf0dac4c4f6a816227c63250924e627b910646a0d1e5bb38458a7274a590eaf",
    "completion.toml" =>
        "bf1587d82b98977432b7e98fcd29c09501f7794bee0311a034aabc3ce098c1c2",
    "cases/$CASE_ID/input.toml" =>
        "d3793b8ebe09c1ac5ef4d1d9d4048b3464804e85270d10fed21ee83b0f32a9bc",
    "cases/$CASE_ID/receipt.toml" =>
        "a4c0cb0019d87f090df07f2d0b2239dbcce4cdce89b1e139f5a87ff7a298ee55",
    "cases/$CASE_ID/repeat-1/completion.toml" =>
        "c197120d4f4d1e7ce3dc0f8fcde85771972853fcfaba02dcc65736513f482c73",
    "cases/$CASE_ID/repeat-1/result.toml" =>
        "dfc5e59296da72ad0bf6efa843d96f0386434aff47db2e22ad6f9f608a395a1b",
    "cases/$CASE_ID/repeat-1/posterior.bin" =>
        "68fe3bcd759039a0b187de49589c918470228ff07387db9ada4ced75c4324060",
    "cases/$CASE_ID/repeat-1/terminal-channel.bin" =>
        "44780324fb5a9d2bfacd0260d75f4d9efcf46b710d950bf12b9e3c75ee8bcf24",
    "cases/$CASE_ID/repeat-1/decoder-bits.bin" =>
        "432c0ffe2844e7f45d7bbb869aad08dbdcc57f7c8cbaacf233d7830013d567ef",
    "cases/$CASE_ID/repeat-1/trace.bin" =>
        "06bfa3f10336322691b583591788dba6a7dde8aa2adbe0052d195f3267630491",
)
const ADAPTER_SHA256 =
    "afb982566c93f000362b6d0bdde2ae9c62031ce0bf7807f3099e251e857cd687"
const RUNNER_SHA256 =
    "d05235eff61d8d3d4c5d563053a0ebe6fc3bb4279c25001bd720002d85f0137a"
const CASES_SHA256 =
    "8fa17194c5423e827858d726ebd7ad79f93003fb1c74dd4c612ca24955221469"

const PHASE_A_ROOT =
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/" *
    "r3-pilot-temporal-robust-major-red-h1-001/execution-001/diagnostics/" *
    "screen-endpoint-execution-002/phase-a"
const PHASE_A_COMPLETION_SHA256 =
    "cf53550d6d4cca2be0f8bf4dbfca3f3c25be632c096f25516893ec04d0d1510f"
const PHASE_A_PRETRUTH_SHA256 =
    "d5878a1ec14061dcc5554889f00b6ff6ca2e820189d08252e9fba5eddbbc1a90"
const CACHE_SHA256 =
    "b439d191376b06a3ec3c0ee726991e49ca126e5dcfdcdb685082ee09f1c8891c"
const GRAPH_SHA256 =
    "fd8a50fb12c3206cbed2df604168bc2aa7d338b5a4317efdc4974a7c913bf9e7"
const PHASE_A_ATTEMPT_ID = "DARIA-ROBUST-PILOT-TEMPORAL-SCREEN-CACHE-001"
const OLD_DARIA_WORD_SHA256 =
    "5133e37b582955e72ea0badf2ff067c17690c95c6a011bbdbc1cb89310ad8496"
const IDENTITY_FIELDS = (
    "capture_sha256", "payload_sha256", "transmitted_sha256",
    "replayed_sha256", "noise_sha256", "received_sha256",
    "corrected_sha256",
)

sha_file(path::AbstractString) = bytes2hex(open(SHA.sha256, path))
bits_sha256(bits) = bytes2hex(SHA.sha256(Vector{UInt8}(BitVector(bits))))

function array_sha256(values::AbstractArray)
    owned = Array(values)
    if eltype(owned) <: Bool
        return bytes2hex(SHA.sha256(Vector{UInt8}(vec(owned))))
    elseif isbitstype(eltype(owned))
        return bytes2hex(SHA.sha256(reinterpret(UInt8, vec(owned))))
    end
    error("array hash requires an isbits element type")
end

function require_hash(path, expected, label)
    isfile(path) || error("missing $label: $path")
    actual = sha_file(path)
    actual == lowercase(String(expected)) || error(
        "$label SHA-256 mismatch: $actual != $expected")
    actual
end

require_equal(actual, expected, label) = actual == expected ? actual :
    error("$label changed: $actual != $expected")
require_true(value, label) = Bool(value) ? true : error("$label is false")

function dget(value, key::AbstractString)
    value isa AbstractDict || error("expected dictionary for $key")
    haskey(value, key) && return value[key]
    symbol = Symbol(key)
    haskey(value, symbol) && return value[symbol]
    error("missing field $key")
end

function dmaybe(value, key::AbstractString, default=nothing)
    value isa AbstractDict || return default
    haskey(value, key) && return value[key]
    symbol = Symbol(key)
    haskey(value, symbol) && return value[symbol]
    default
end

function deserialize_file(path)
    open(path, "r") do io
        deserialize(io)
    end
end

function tomlify(value)
    value === nothing && return "none"
    value isa Symbol && return String(value)
    value isa AbstractFloat && !isfinite(value) && return string(value)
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

function fsync_directory(path)
    io = open(path, read=true)
    try
        ccall(:fsync, Cint, (Cint,), fd(io)) == 0 || error(
            "directory fsync failed for $path")
    finally
        close(io)
    end
end

function publish_readonly(writer::Function, path)
    mkpath(dirname(path))
    temporary = path * ".staging-$(getpid())-$(time_ns())"
    open(temporary, "w") do io
        writer(io)
        flush(io)
        ccall(:fsync, Cint, (Cint,), fd(io)) == 0 || error(
            "fsync failed for $temporary")
    end
    chmod(temporary, 0o444)
    ispath(path) && error("refusing to replace existing output: $path")
    mv(temporary, path)
    fsync_directory(dirname(path))
    (stat(path).mode & 0o222) == 0 || error("output is writable: $path")
    path
end

atomic_toml(path, value) = publish_readonly(path) do io
    TOML.print(io, value; sorted=true)
end

function parse_args(args)
    length(args) == 2 && args[1] == "--out-root" || error(
        "usage: frequency_endpoint_noise_diagnostic.jl --out-root PATH")
    out_root = abspath(args[2])
    ispath(out_root) && error("refusing to reuse output root: $out_root")
    (; out_root)
end

function verify_runtime()
    VERSION == v"1.12.6" || error("Julia 1.12.6 required")
    Threads.nthreads() == 1 || error("one Julia thread required")
    require_equal(realpath(joinpath(Sys.BINDIR, Base.julia_exename())),
        realpath(PINNED_JULIA), "Julia executable")
    for name in (
        "JULIA_NUM_THREADS", "OPENBLAS_NUM_THREADS", "OMP_NUM_THREADS",
        "MKL_NUM_THREADS", "BLIS_NUM_THREADS", "GOTO_NUM_THREADS",
        "VECLIB_MAXIMUM_THREADS", "NUMEXPR_NUM_THREADS", "FFTW_NUM_THREADS",
    )
        require_equal(get(ENV, name, ""), "1", "environment $name")
    end
    require_equal(get(ENV, "OMP_DYNAMIC", ""), "FALSE", "OMP_DYNAMIC")
    require_equal(get(ENV, "MKL_DYNAMIC", ""), "FALSE", "MKL_DYNAMIC")
    require_equal(get(ENV, "DARIA_ROUTE3_LOCK_HELD", ""), "1",
        "exclusive Route-3 lock declaration")
    BLAS.set_num_threads(1)
    FFTW.set_num_threads(1)
    true
end

function verify_declared_map(root, declared, label)
    verified = Dict{String,String}()
    for (relative, expected) in declared
        relative_string = String(relative)
        isabspath(relative_string) && error(
            "$label contains an absolute path: $relative_string")
        candidate = normpath(joinpath(root, relative_string))
        relative_to_root = relpath(candidate, root)
        (relative_to_root == ".." || startswith(relative_to_root, "../")) &&
            error("$label escapes its root: $relative_string")
        verified[relative_string] = require_hash(
            candidate, String(expected), "$label $relative_string")
    end
    verified
end

function authenticate_scaffold()
    require_hash(CAMPAIGN_RECORD, CAMPAIGN_RECORD_SHA256,
        "campaign record")
    require_hash(FROZEN_WORKER, FROZEN_WORKER_SHA256, "frozen worker")
    campaign_record = TOML.parsefile(CAMPAIGN_RECORD)
    require_equal(String(dget(campaign_record, "attempt_id")),
        CAMPAIGN_ATTEMPT_ID, "campaign scaffold attempt")
    require_equal(String(dget(campaign_record, "status")), "prepared",
        "campaign scaffold status")
    require_equal(String(dget(dget(campaign_record, "provenance"),
        "frozen_lock_sha256")), SOURCE_LOCK_SHA256,
        "campaign frozen lock identity")
    active_project = Base.active_project()
    active_project === nothing && error("no active Julia project")
    require_equal(realpath(dirname(active_project)), realpath(PINNED_ENVIRONMENT),
        "active frozen environment")
    if !isdefined(@__MODULE__, :RunRebeccaFastFullRedCurveWorker)
        Base.include(@__MODULE__, FROZEN_WORKER)
    end
    worker = Base.invokelatest(getfield, @__MODULE__,
        :RunRebeccaFastFullRedCurveWorker)
    generic = Base.invokelatest(getfield, worker, :Generic)
    entries = Base.invokelatest(getfield(generic, :source_lock_entries),
        CAMPAIGN, campaign_record)
    Base.invokelatest(getfield(generic, :verify_frozen), CAMPAIGN, entries)
    (; campaign_record, worker, generic, entries,
       campaign_record_sha256=sha_file(CAMPAIGN_RECORD))
end

function scalar_certificate_passed(record)
    measure = hasproperty(record, :change) ?
        getproperty(record, :change) : getproperty(record, :residual)
    Bool(getproperty(record, :passed)) &&
        isfinite(Float64(measure)) &&
        isfinite(Float64(getproperty(record, :tolerance)))
end

function verify_candidate_trace(trace)
    require_equal(Int(trace.iterations_requested), 50,
        "candidate requested updates")
    require_equal(Int(trace.iterations_run), 50,
        "candidate completed updates")
    require_equal(Int(trace.update_attempts), 50,
        "candidate attempted updates")
    require_equal(length(trace.updates), 50, "candidate trace rows")
    require_equal(Int(trace.weight_refreshes), 100,
        "candidate weight refreshes")
    require_equal(Int(trace.robust_weight_refreshes), 100,
        "candidate robust weight refreshes")
    require_equal(Int(trace.expected_weight_refreshes), 100,
        "candidate expected weight refreshes")
    require_true(trace.robust_objective_counted_once,
        "candidate robust objective counted once")
    require_true(trace.frequency_objective_counted_once,
        "candidate frequency objective counted once")
    require_true(trace.registered_mechanism_verified,
        "candidate registered mechanism")
    require_true(trace.registered_schedule_complete,
        "candidate fixed schedule")
    require_true(trace.terminal_state_finite, "candidate terminal finiteness")
    require_equal(trace.numerical_status, :passed,
        "candidate numerical status")
    require_equal(trace.termination_reason, :iteration_budget_exhausted,
        "candidate termination")
    require_equal(Int(trace.acceptance_checks), 0,
        "candidate acceptance checks")
    trace.first_accepted_iteration === nothing || error(
        "candidate unexpectedly records an accepted iteration")
    require_true(!Bool(trace.accepted), "candidate accepted flag")
    require_true(trace.no_external_decoder, "candidate decoder firewall")
    require_true(trace.no_fallback_output, "candidate fallback firewall")
    require_true(!trace.truth_dependent_selection,
        "candidate truth-blind selection")
    for field in (:decoder_calls, :bp_calls, :minsum_calls,
                  :decoder_derivative_calls, :fallback_calls)
        require_equal(Int(getproperty(trace, field)), 0,
            "candidate trace $field")
    end
    require_equal(Float64(trace.lambda), 4.0, "trace lambda")
    require_equal(Float64(trace.beta), 0.8, "trace beta")
    require_equal(Float64(trace.rho), 3.0, "trace rho")
    require_equal(Float64(trace.expected_variance_weight), 1.0,
        "trace expected-variance weight")
    require_equal(Float64(trace.temporal_weight), 1.0,
        "trace temporal weight")
    require_equal(Float64(trace.delta), 0.926, "trace pseudo-Huber delta")
    require_equal(Float64(trace.frequency_weight), 0.2,
        "trace frequency weight")
    require_equal(trace.temporal_noise_subtraction, :none,
        "trace pilot-only temporal derivation")
    require_true(!Bool(trace.temporal_noise_metadata_used),
        "trace exact-noise firewall")
    for (index, update) in enumerate(trace.updates)
        require_equal(Int(update.step), index, "candidate update step")
        require_true(update.completed, "candidate update $index completion")
        require_equal(update.numerical_status, :passed,
            "candidate update $index numerical status")
        require_true(update.bit_nested_certificate_passed,
            "candidate update $index bit nested certificate")
        require_true(update.channel_nested_certificate_passed,
            "candidate update $index channel nested certificate")
        require_true(update.stationarity_passed,
            "candidate update $index channel stationarity")
        require_true(update.conditional_surrogate_exact,
            "candidate update $index conditional surrogate")
        require_true(scalar_certificate_passed(update.bit_tangent_touch),
            "candidate update $index bit tangent")
        require_true(scalar_certificate_passed(
            update.bit_surrogate_descent),
            "candidate update $index bit surrogate descent")
        require_true(scalar_certificate_passed(
            update.bit_half_quadratic_majorization),
            "candidate update $index bit majorization")
        require_true(scalar_certificate_passed(update.channel_tangent_touch),
            "candidate update $index channel tangent")
        require_true(scalar_certificate_passed(
            update.channel_surrogate_descent),
            "candidate update $index channel surrogate descent")
        require_true(scalar_certificate_passed(
            update.channel_half_quadratic_majorization),
            "candidate update $index channel majorization")
        require_equal(update.bit_weight_refresh.phase, :before_bit,
            "candidate bit refresh phase")
        require_equal(update.channel_weight_refresh.phase, :before_channel,
            "candidate channel refresh phase")
    end
    Dict{String,Any}(
        "iterations_requested" => 50,
        "iterations_run" => 50,
        "update_attempts" => 50,
        "weight_refreshes" => 100,
        "all_bit_nested_certificates" => true,
        "all_channel_nested_certificates" => true,
        "registered_schedule_complete" => true,
        "exact_replay_noise_power_field_not_accessed" => true,
    )
end

function authenticate_raw_candidate()
    for (relative, expected) in RAW_SHA256
        require_hash(joinpath(SCREEN, relative), expected,
            "candidate7 raw artifact $relative")
    end
    manifest_path = joinpath(SCREEN, "manifest.toml")
    completion_path = joinpath(SCREEN, "completion.toml")
    case_root = joinpath(SCREEN, "cases", CASE_ID)
    repeat_root = joinpath(case_root, "repeat-1")
    receipt_path = joinpath(case_root, "receipt.toml")
    repeat_completion_path = joinpath(repeat_root, "completion.toml")
    result_path = joinpath(repeat_root, "result.toml")
    manifest = TOML.parsefile(manifest_path)
    completion = TOML.parsefile(completion_path)
    receipt = TOML.parsefile(receipt_path)
    repeat_completion = TOML.parsefile(repeat_completion_path)
    result = TOML.parsefile(result_path)

    require_equal(String(dget(manifest, "attempt_id")), SCREEN_ATTEMPT_ID,
        "candidate7 manifest attempt")
    require_equal(String(dget(manifest, "profile")), "screen5",
        "candidate7 profile")
    require_equal(String(dget(manifest, "candidate_source_sha256")),
        CANDIDATE_SHA256, "candidate7 source")
    require_equal(String(dget(manifest, "frozen_source_lock_sha256")),
        SOURCE_LOCK_SHA256, "candidate7 scaffold lock")
    require_equal(Int(dget(manifest, "outer_updates")), 50,
        "candidate7 update budget")
    require_equal(Int(dget(dget(manifest, "threads"), "julia")), 1,
        "candidate7 Julia threads")
    config = Dict(String(key) => Float64(value)
        for (key, value) in dget(manifest, "candidate_config"))
    require_equal(config, Dict(
        "lambda" => 4.0, "beta" => 0.8, "rho" => 3.0,
        "expected_variance_weight" => 1.0,
        "temporal_weight" => 1.0, "delta" => 0.926,
        "frequency_weight" => 0.2), "candidate7 configuration")
    for (name, expected) in (
        "candidate" => CANDIDATE_SHA256,
        "adapter" => ADAPTER_SHA256,
        "runner" => RUNNER_SHA256,
        "cases" => CASES_SHA256,
    )
        source = dget(dget(manifest, "sources"), name)
        require_equal(String(dget(source, "sha256")), expected,
            "candidate7 $name source record")
        require_hash(String(dget(source, "path")), expected,
            "candidate7 $name source")
    end
    require_equal(String(dget(completion, "status")), "complete_rejected",
        "candidate7 screen status")
    require_equal(String(dget(completion, "stopped_after_case")), CASE_ID,
        "candidate7 stop case")
    require_true(!Bool(dget(completion, "profile_gate_passed")),
        "candidate7 rejected screen")
    require_equal(String(dget(receipt, "attempt_id")), SCREEN_ATTEMPT_ID,
        "candidate7 receipt attempt")
    require_equal(String(dget(receipt, "case_id")), CASE_ID,
        "candidate7 receipt case")
    require_equal(String(dget(receipt, "status")), "complete_rejected",
        "candidate7 receipt status")
    require_true(Bool(dget(receipt, "authenticated_identity")),
        "candidate7 physical authentication")
    require_true(Bool(dget(receipt,
        "truth_scored_only_after_raw_output_durable")),
        "candidate7 truth firewall")
    require_equal(Int(dget(receipt, "repeats")), 1,
        "candidate7 repeat count")
    require_equal(String(dget(repeat_completion, "status")), "complete",
        "candidate7 repeat completion")
    require_true(Bool(dget(repeat_completion, "atomic_complete")),
        "candidate7 atomic repeat")
    require_true(Bool(dget(result, "raw_output_durable_before_truth_scoring")),
        "candidate7 raw durability")
    require_true(Bool(dget(result, "numerical_valid")),
        "candidate7 numerical validity")
    require_true(Bool(dget(result, "usable_output")),
        "candidate7 usable output")
    require_equal(Int(dget(result, "independently_recomputed_syndrome")), 8,
        "candidate7 syndrome")
    require_true(Bool(dget(result, "independently_recomputed_crc_valid")),
        "candidate7 CRC")
    require_true(Bool(dget(result,
        "independently_recomputed_known_bits_valid")),
        "candidate7 fixed bits")

    top_hashes = verify_declared_map(
        SCREEN, dget(completion, "artifact_sha256"),
        "candidate7 screen artifact")
    case_hashes = verify_declared_map(
        case_root, dget(receipt, "artifact_sha256"),
        "candidate7 case artifact")
    repeat_hashes = verify_declared_map(
        repeat_root, dget(repeat_completion, "artifact_sha256"),
        "candidate7 repeat artifact")
    require_equal(top_hashes["cases/$CASE_ID/receipt.toml"],
        sha_file(receipt_path), "candidate7 top receipt link")
    require_equal(String(dget(dget(completion, "case_receipt_sha256"),
        CASE_ID)), sha_file(receipt_path), "candidate7 receipt index")

    # The exact-noise-bearing input TOML remains unopened here.  After every
    # nested receipt hash is verified, load only the saved receiver outputs.
    trace = deserialize_file(joinpath(repeat_root, "trace.bin"))
    posterior = Float64.(deserialize_file(joinpath(
        repeat_root, "posterior.bin")))
    terminal_C = ComplexF64.(deserialize_file(joinpath(
        repeat_root, "terminal-channel.bin")))
    hard_word = BitVector(deserialize_file(joinpath(
        repeat_root, "decoder-bits.bin")))
    all(isfinite, posterior) || error("candidate7 posterior is nonfinite")
    all(isfinite, terminal_C) || error("candidate7 channel is nonfinite")
    require_equal(bits_sha256(hard_word),
        String(dget(result, "decoder_bits_output_sha256")),
        "candidate7 returned-word identity")
    require_equal(String(trace.returned_decoder_bits_sha256),
        bits_sha256(hard_word), "candidate7 trace word identity")
    require_equal(BitVector(trace.returned_decoder_bits), hard_word,
        "candidate7 trace returned word")
    trace_record = verify_candidate_trace(trace)
    (; manifest_path, completion_path, receipt_path,
       repeat_completion_path, result_path,
       input_path=joinpath(case_root, "input.toml"),
       manifest, completion, receipt, repeat_completion, result,
       trace, posterior, terminal_C, hard_word, trace_record,
       raw_hashes=RAW_SHA256, top_hashes, case_hashes, repeat_hashes)
end

function authenticate_problem_cache(raw)
    completion_path = joinpath(PHASE_A_ROOT, "phase_a_completion.toml")
    pretruth_path = joinpath(PHASE_A_ROOT, "pretruth_manifest.toml")
    cache_path = joinpath(PHASE_A_ROOT, "truth_cache.bin")
    require_hash(completion_path, PHASE_A_COMPLETION_SHA256,
        "Phase-A cache completion")
    require_hash(pretruth_path, PHASE_A_PRETRUTH_SHA256,
        "Phase-A cache pretruth manifest")
    require_hash(cache_path, CACHE_SHA256, "Phase-A problem cache")
    completion = TOML.parsefile(completion_path)
    pretruth = TOML.parsefile(pretruth_path)
    require_equal(String(dget(completion, "status")), "complete_valid",
        "Phase-A cache status")
    require_equal(String(dget(completion, "attempt_id")),
        PHASE_A_ATTEMPT_ID, "Phase-A cache attempt")
    require_equal(String(dget(completion, "case_id")), CASE_ID,
        "Phase-A cache case")
    require_true(Bool(dget(completion,
        "truth_accessed_after_pretruth_durable")),
        "Phase-A cache truth boundary")
    require_true(!Bool(dget(completion, "receiver_input_authorized")),
        "Phase-A cache receiver-input authorization")
    require_true(!Bool(dget(completion, "candidate_source_loaded")),
        "Phase-A candidate load flag")
    require_equal(Int(dget(completion, "receiver_solve_calls")), 0,
        "Phase-A receiver solve calls")
    require_equal(Int(dget(completion, "outer_updates_executed")), 0,
        "Phase-A outer updates")
    require_equal(String(dget(completion, "pretruth_manifest_sha256")),
        PHASE_A_PRETRUTH_SHA256, "Phase-A pretruth link")
    require_equal(String(dget(completion, "truth_cache_sha256")),
        CACHE_SHA256, "Phase-A cache link")
    require_equal(String(dget(pretruth, "status")), "pretruth_complete",
        "Phase-A pretruth status")
    require_true(!Bool(dget(pretruth,
        "truth_accessed_by_phase_a_script")),
        "Phase-A pretruth firewall")

    cache = deserialize_file(cache_path)
    require_equal(Int(dget(cache, "schema_version")), 1,
        "Phase-A cache schema")
    require_equal(String(dget(cache, "kind")),
        "robust_pilot_temporal_screen_truth_cache", "Phase-A cache kind")
    require_equal(String(dget(cache, "case_id")), CASE_ID,
        "Phase-A cache case")
    require_true(!Bool(dget(cache, "receiver_input_authorized")),
        "Phase-A cache receiver-input authorization")
    require_true(!Bool(dget(cache, "candidate_source_loaded")),
        "Phase-A cache candidate flag")
    require_equal(String(dget(cache, "pretruth_manifest_sha256")),
        PHASE_A_PRETRUTH_SHA256, "Phase-A cache pretruth identity")
    cache_identity = dget(cache, "identity")
    old_identity = dget(dget(raw.receipt, "old_daria"), "physical_hashes")
    for field in IDENTITY_FIELDS
        require_equal(String(dget(cache_identity, field)),
            String(dget(old_identity, field)), "same-case physical $field")
    end
    code = dget(cache, "code")
    require_equal(String(dget(code, "graph_sha256")), GRAPH_SHA256,
        "same-case graph")
    (; completion_path, pretruth_path, cache_path,
       completion, pretruth, cache,
       completion_sha256=PHASE_A_COMPLETION_SHA256,
       pretruth_sha256=PHASE_A_PRETRUTH_SHA256,
       cache_sha256=CACHE_SHA256)
end

smooth_edges(raw) = Tuple{Int,Int}[
    (Int(edge[1]), Int(edge[2])) for edge in raw]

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
            full_fft=ComplexF64.(dget(item, "full_fft")),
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
    all(local_problem -> length(local_problem.full_fft) == size(problem.y, 1),
        locals) || error("cached full FFT length differs from received bins")
    all(isfinite, problem.y) && all(isfinite, problem.C0) &&
        all(local_problem -> all(isfinite, local_problem.full_fft), locals) &&
        all(value -> isfinite(value) && value > 0.0, problem.variances) &&
        all(value -> isfinite(value) && value > 0.0, problem.scales) ||
        error("cached receiver-observable problem is invalid")
    problem
end

function _validated_solver(backend, coordinate)
    solver = getfield(backend, :LeastSquaresParityADMM)
    getfield(solver, :Coordinate) === coordinate || error(
        "candidate did not reuse frozen CoordinateADMM")
    getfield(solver, :Core) === JadeJcade.ReceiverCore || error(
        "candidate did not reuse ReceiverCore")
    getfield(solver, :FrozenRobust) === getfield(Main.CAJODE,
        :RobustObjective) || error("candidate robust module differs from facade")
    getfield(solver, :FrozenTemporal) === getfield(Main.CAJODE,
        :TemporalObjective) || error(
            "candidate temporal module differs from facade")
    solver
end

function _module_contract_record(solver, coordinate)
    robust = getfield(solver, :FrozenRobust)
    temporal = getfield(solver, :FrozenTemporal)
    receiver = parentmodule(temporal)
    identities = Dict{String,Any}(
        "candidate" => string(solver),
        "coordinate" => string(coordinate),
        "robust" => string(robust),
        "temporal" => string(temporal),
        "historical_receiver" => string(receiver),
        "core" => string(getfield(solver, :Core)),
        "coordinate_identity" => getfield(solver, :Coordinate) === coordinate,
        "robust_identity" => robust === getfield(Main.CAJODE,
            :RobustObjective),
        "temporal_identity" => temporal === getfield(Main.CAJODE,
            :TemporalObjective),
        "receiver_identity" => receiver === getfield(Main.CAJODE,
            :TemporalReceiver),
        "core_identity" => getfield(solver, :Core) ===
            JadeJcade.ReceiverCore,
    )
    all(value -> !(value isa Bool) || value,
        values(identities)) || error("frozen module identity mismatch")
    (; robust, temporal, receiver, identities)
end

function load_scientific_modules()
    require_hash(CARD, CARD_SHA256, "diagnostic card")
    require_hash(CANDIDATE, CANDIDATE_SHA256, "candidate source")
    require_hash(BIT_HELPER, BIT_HELPER_SHA256, "bit-equivalence helper")
    require_hash(VARIANCE_HELPER, VARIANCE_HELPER_SHA256,
        "inactive-bin estimator helper")
    require_hash(FROZEN_FACADE, FROZEN_FACADE_SHA256, "frozen facade")
    for (relative, expected) in FROZEN_INCLUDED_SOURCES
        require_hash(joinpath(dirname(FROZEN_FACADE), relative), expected,
            "frozen included source $relative")
    end
    if !isdefined(Main, :CAJODE)
        Base.include(Main, FROZEN_FACADE)
    end
    coordinate = Base.invokelatest(getfield, Main.CAJODE, :CoordinateADMM)
    backend = Module(:FrequencyEndpointNoiseBackend)
    Core.eval(backend, :(const CoordinateADMM = $coordinate))
    Base.include(backend, CANDIDATE)
    solver = Base.invokelatest(_validated_solver, backend, coordinate)
    if !isdefined(@__MODULE__, :DARIAFrequencyBitOperatorEquivalence)
        Base.include(@__MODULE__, BIT_HELPER)
    end
    if !isdefined(@__MODULE__, :InactiveBinVariance)
        Base.include(@__MODULE__, VARIANCE_HELPER)
    end
    bit_helper = Base.invokelatest(getfield, @__MODULE__,
        :DARIAFrequencyBitOperatorEquivalence)
    variance_helper = Base.invokelatest(getfield, @__MODULE__,
        :InactiveBinVariance)
    contract = Base.invokelatest(_module_contract_record, solver, coordinate)
    (; solver, bit_helper, variance_helper,
       temporal=contract.temporal, identities=contract.identities)
end

function hard_channel_llr_initialization(problem)
    core = JadeJcade.ReceiverCore
    seed = Base.invokelatest(core._joint_cz_initial_state,
        problem, zeros(problem.nbits))
    seed.C == problem.C0 || error("hard-LLR channel start differs from C0")
    all(iszero, seed.x) || error("hard-LLR seed differs from x=zeros")
    llr = Base.invokelatest(core._joint_cz_channel_llrs, problem, seed)
    all(isfinite, llr) || error("hard channel LLR is nonfinite")
    b = Float64.(llr .< 0.0)
    b[problem.fixed] .= Float64.(problem.fixed_bits[problem.fixed])
    all(value -> value == 0.0 || value == 1.0, b) || error(
        "hard channel-LLR initialization is not binary")
    b[problem.fixed] == Float64.(problem.fixed_bits[problem.fixed]) || error(
        "hard channel-LLR initialization violates fixed bits")
    (; b, llr,
       rule="b_i=1 iff conditional channel LLR_i<0, then overwrite fixed coordinates",
       bits_sha256=bits_sha256(BitVector(b .>= 0.5)))
end

function temporal_prior_record(derived, pilot_noise, label)
    Dict{String,Any}(
        "label" => String(label),
        "pilot_noise" => Float64.(pilot_noise),
        "gain_real" => real.(derived.prior.gain),
        "gain_imag" => imag.(derived.prior.gain),
        "precision" => Float64.(derived.prior.precision),
        "records" => tomlify(derived.records),
        "floor_active" => Bool[Bool(record.floor_active)
            for record in derived.records],
    )
end

function verify_sources_after(scaffold, raw, cache_bundle, source_sha)
    require_hash(@__FILE__, source_sha, "diagnostic driver after execution")
    require_hash(CARD, CARD_SHA256, "diagnostic card after execution")
    require_hash(CANDIDATE, CANDIDATE_SHA256,
        "candidate source after execution")
    require_hash(BIT_HELPER, BIT_HELPER_SHA256,
        "bit helper after execution")
    require_hash(VARIANCE_HELPER, VARIANCE_HELPER_SHA256,
        "variance helper after execution")
    require_hash(FROZEN_FACADE, FROZEN_FACADE_SHA256,
        "frozen facade after execution")
    require_hash(CAMPAIGN_RECORD, CAMPAIGN_RECORD_SHA256,
        "campaign record after execution")
    require_hash(FROZEN_WORKER, FROZEN_WORKER_SHA256,
        "frozen worker after execution")
    for (relative, expected) in FROZEN_INCLUDED_SOURCES
        require_hash(joinpath(dirname(FROZEN_FACADE), relative), expected,
            "frozen included source after execution $relative")
    end
    for (relative, expected) in RAW_SHA256
        require_hash(joinpath(SCREEN, relative), expected,
            "candidate7 raw after execution $relative")
    end
    require_hash(cache_bundle.completion_path,
        cache_bundle.completion_sha256, "Phase-A completion after execution")
    require_hash(cache_bundle.pretruth_path,
        cache_bundle.pretruth_sha256, "Phase-A pretruth after execution")
    require_hash(cache_bundle.cache_path, cache_bundle.cache_sha256,
        "Phase-A cache after execution")
    Base.invokelatest(getfield(scaffold.generic, :verify_frozen),
        CAMPAIGN, scaffold.entries)
    true
end

function run_loaded(parsed, scaffold, raw, cache_bundle, loaded, source_sha)
    problem = problem_from_cache(cache_bundle.cache)
    solver = loaded.solver
    bit_compare = Base.invokelatest(getfield, loaded.bit_helper,
        :compare_bit_operator)
    estimate_variance = Base.invokelatest(getfield, loaded.variance_helper,
        :estimate_inactive_bin_variance)
    run_toy_tests = Base.invokelatest(getfield, loaded.variance_helper,
        :run_toy_tests)

    length(raw.posterior) == problem.nbits || error(
        "candidate7 posterior length differs from cached problem")
    size(raw.terminal_C) == size(problem.C0) || error(
        "candidate7 channel shape differs from cached problem")
    length(raw.hard_word) == problem.nbits || error(
        "candidate7 hard-word length differs from cached problem")
    terminal_b = (raw.posterior .+ 1.0) ./ 2.0
    all(value -> isfinite(value) && 0.0 <= value <= 1.0, terminal_b) ||
        error("recovered candidate7 b is outside [0,1]")
    terminal_b[problem.fixed] ==
        Float64.(problem.fixed_bits[problem.fixed]) || error(
            "recovered candidate7 b violates fixed coordinates")
    terminal_hard = BitVector(problem.fixed[index] ?
        problem.fixed_bits[index] : terminal_b[index] >= 0.5
        for index in 1:problem.nbits)
    require_equal(terminal_hard, raw.hard_word,
        "candidate7 posterior versus hard word")
    initial = hard_channel_llr_initialization(problem)
    require_equal(String(raw.trace.initialization_bits_sha256),
        initial.bits_sha256, "authenticated hard-LLR initialization")

    initial_comparison = Base.invokelatest(bit_compare,
        solver, problem, problem.C0, initial.b;
        label="hard_channel_llr_initial", tolerance=1e-12)
    terminal_comparison = Base.invokelatest(bit_compare,
        solver, problem, raw.terminal_C, terminal_b;
        label="candidate7_terminal_fresh_parity", tolerance=1e-12)
    part_a_passed = Bool(initial_comparison.passed) &&
        Bool(terminal_comparison.passed)

    toy_tests = Base.invokelatest(run_toy_tests)
    Bool(toy_tests.passed) || error(
        "registered inactive-bin estimator toy tests failed")
    estimate = Base.invokelatest(estimate_variance, problem)
    temporal = loaded.temporal
    derive_prior = Base.invokelatest(getfield, temporal, :derive_prior)
    estimated_prior = Base.invokelatest(derive_prior, problem;
        anchor_weight=4.0, pilot_noise=estimate.pilot_noise)
    estimated_prior_record = temporal_prior_record(
        estimated_prior, estimate.pilot_noise, "inactive_bin_estimate")

    receiver_allowlist = Dict{String,Any}(
        "cache_top_level_fields_accessed" => [
            "schema_version", "kind", "case_id",
            "receiver_input_authorized", "candidate_source_loaded",
            "pretruth_manifest_sha256", "identity", "problem",
            "layouts", "code",
        ],
        "cache_problem_fields_accessed" => [
            "y", "C0", "variances", "scales", "fixed", "fixed_bits",
            "nbits", "locals",
        ],
        "cache_local_fields_accessed" => [
            "active", "neighbor_idx", "symbol_slots", "smooth_edges",
            "pilot_idx", "ici_half_width", "fixed_symbols",
            "bit_indices", "data_idx", "full_fft",
        ],
        "candidate_output_fields_accessed" => [
            "posterior", "terminal_channel", "hard_word",
            "trace_except_exact_replay_noise_power",
        ],
        "cache_truth_accessed" => false,
        "cache_input_record_accessed" => false,
        "candidate_input_toml_parsed" => false,
        "trace_exact_replay_noise_power_accessed" => false,
    )
    precomparison = Dict{String,Any}(
        "schema_version" => 1,
        "attempt_id" => ATTEMPT_ID,
        "case_id" => CASE_ID,
        "status" => "precomparison_complete",
        "diagnostic_not_receiver_candidate" => true,
        "receiver_input_authorized" => false,
        "truth_accessed" => false,
        "exact_noise_accessed" => false,
        "receiver_solve_calls" => 0,
        "channel_solve_calls" => 0,
        "outer_updates_executed" => 0,
        "consensus_updates_executed" => 0,
        "dual_updates_executed" => 0,
        "source_sha256" => source_sha,
        "card_sha256" => CARD_SHA256,
        "candidate_source_sha256" => CANDIDATE_SHA256,
        "bit_helper_sha256" => BIT_HELPER_SHA256,
        "variance_helper_sha256" => VARIANCE_HELPER_SHA256,
        "cache_sha256" => CACHE_SHA256,
        "candidate_screen_completion_sha256" =>
            RAW_SHA256["completion.toml"],
        "candidate_case_receipt_sha256" =>
            RAW_SHA256["cases/$CASE_ID/receipt.toml"],
        "module_identity" => loaded.identities,
        "receiver_observable_field_allowlist" => receiver_allowlist,
        "candidate_trace_authentication" => raw.trace_record,
        "terminal_recovery" => Dict(
            "rule" => "b=(posterior+1)/2; threshold at 0.5; overwrite rule already represented by fixed coordinates",
            "posterior_sha256" => RAW_SHA256[
                "cases/$CASE_ID/repeat-1/posterior.bin"],
            "terminal_channel_sha256" => RAW_SHA256[
                "cases/$CASE_ID/repeat-1/terminal-channel.bin"],
            "hard_word_sha256" => bits_sha256(raw.hard_word),
            "fixed_coordinates_valid" => true,
        ),
        "hard_channel_llr_initialization" => Dict(
            "rule" => initial.rule,
            "bits_sha256" => initial.bits_sha256,
            "llr_minimum" => minimum(initial.llr),
            "llr_maximum" => maximum(initial.llr),
            "llr_rms" => norm(initial.llr) / sqrt(length(initial.llr)),
        ),
        "part_a_bit_operator_equivalence" => Dict(
            "tolerance" => 1e-12,
            "passed" => part_a_passed,
            "initial" => tomlify(initial_comparison),
            "terminal_fresh_parity" => tomlify(terminal_comparison),
            "terminal_saved_replica_dual_available" => false,
            "channel_updates_executed" => 0,
            "consensus_updates_executed" => 0,
            "outer_updates_executed" => 0,
        ),
        "part_b_inactive_bin_estimator" => Dict(
            "definition" => String(estimate.definition),
            "N" => Int(estimate.N),
            "symbol_count" => Int(estimate.symbol_count),
            "inactive_indices" => estimate.inactive_indices,
            "inactive_counts" => estimate.inactive_counts,
            "per_bin_energies" => estimate.per_bin_energies,
            "per_symbol_energy_sums" => estimate.per_symbol_energy_sums,
            "per_symbol_bin_means" => estimate.per_symbol_bin_means,
            "total_energy" => estimate.total_energy,
            "total_bin_count" => estimate.total_bin_count,
            "vhat_fft" => estimate.vhat_fft,
            "time_domain_input_variance" =>
                estimate.time_domain_input_variance,
            "scales" => estimate.scales,
            "pilot_noise" => estimate.pilot_noise,
            "trimming" => estimate.trimming,
            "edge_removal" => estimate.edge_removal,
            "fitted_coefficient" => estimate.fitted_coefficient,
            "derived_historical_temporal_prior" =>
                estimated_prior_record,
            "toy_tests" => tomlify(toy_tests),
        ),
        "interpretation_limits" => Dict(
            "same_objective_operator_check_is_receiver_run" => false,
            "variance_estimate_is_assumed_unbiased_in_replay" => false,
            "pass_establishes_parity_recovery" => false,
            "successor_receiver_authorized" => false,
        ),
        "finished_utc" => string(now(UTC)),
    )

    precomparison_path = joinpath(parsed.out_root, "precomparison.toml")
    atomic_toml(precomparison_path, tomlify(precomparison))
    precomparison_sha = sha_file(precomparison_path)
    precompletion_path = joinpath(
        parsed.out_root, "precomparison_completion.toml")
    precompletion = Dict{String,Any}(
        "schema_version" => 1,
        "attempt_id" => ATTEMPT_ID,
        "case_id" => CASE_ID,
        "status" => "precomparison_complete",
        "truth_accessed" => false,
        "exact_noise_accessed" => false,
        "receiver_input_authorized" => false,
        "receiver_solve_calls" => 0,
        "outer_updates_executed" => 0,
        "precomparison_path" => realpath(precomparison_path),
        "precomparison_sha256" => precomparison_sha,
        "source_sha256" => source_sha,
        "card_sha256" => CARD_SHA256,
        "candidate_source_sha256" => CANDIDATE_SHA256,
        "bit_helper_sha256" => BIT_HELPER_SHA256,
        "variance_helper_sha256" => VARIANCE_HELPER_SHA256,
        "cache_sha256" => CACHE_SHA256,
        "finished_utc" => string(now(UTC)),
    )
    atomic_toml(precompletion_path, precompletion)
    precompletion_sha = sha_file(precompletion_path)
    require_hash(precomparison_path, precomparison_sha,
        "durable precomparison before calibration")
    require_hash(precompletion_path, precompletion_sha,
        "durable precomparison completion before calibration")

    # This is the first exact-noise/truth-field access.  Both durable files
    # above are closed, fsynced, renamed, directory-fsynced and read-only.
    candidate_input = TOML.parsefile(raw.input_path)
    cache_input_record = dget(cache_bundle.cache, "input_record")
    exact_noise_power = Float64(dget(candidate_input, "noise_power"))
    cache_noise_power = Float64(dget(cache_input_record, "noise_power"))
    require_equal(cache_noise_power, exact_noise_power,
        "same-case exact replay noise")
    isfinite(exact_noise_power) && exact_noise_power > 0.0 || error(
        "exact replay noise power is invalid")
    for field in IDENTITY_FIELDS
        require_equal(String(dget(candidate_input, field)),
            String(dget(cache_input_record, field)),
            "post-firewall exact-case identity $field")
    end
    require_equal(String(dget(candidate_input, "graph_sha256")),
        GRAPH_SHA256, "post-firewall candidate graph")
    require_equal(Int(dget(raw.result, "payload_errors")), 0,
        "post-firewall candidate payload errors")
    require_equal(Int(dget(dget(raw.receipt, "old_daria"),
        "payload_errors")), 0, "post-firewall old-DARIA payload errors")
    require_equal(String(dget(dget(raw.receipt, "old_daria"),
        "returned_word_sha256")), OLD_DARIA_WORD_SHA256,
        "post-firewall old-DARIA word")

    N = size(problem.y, 1)
    exact_pilot_noise = N * exact_noise_power ./ abs2.(problem.scales)
    exact_prior = Base.invokelatest(derive_prior, problem;
        anchor_weight=4.0, pilot_noise=exact_pilot_noise)
    ratio = estimate.time_domain_input_variance / exact_noise_power
    per_symbol_ratios = estimate.pilot_noise ./ exact_pilot_noise
    ratio_tolerance = 128eps(Float64) * max(1.0, abs(ratio))
    per_symbol_ratio_identity = all(value ->
        isfinite(value) && abs(value - ratio) <= ratio_tolerance,
        per_symbol_ratios)
    per_symbol_ratio_identity || error(
        "per-symbol pilot-noise ratios do not equal the registered R")
    estimated_floor_active = Bool[Bool(record.floor_active)
        for record in estimated_prior.records]
    exact_floor_active = Bool[Bool(record.floor_active)
        for record in exact_prior.records]
    ratio_in_gate = 0.5 <= ratio <= 2.0
    not_all_estimated_floors_active = !all(estimated_floor_active)
    estimator_gate_passed = ratio_in_gate &&
        not_all_estimated_floors_active

    summary = Dict{String,Any}(
        "schema_version" => 1,
        "attempt_id" => ATTEMPT_ID,
        "case_id" => CASE_ID,
        "status" => "complete_valid",
        "diagnostic_not_receiver_candidate" => true,
        "receiver_input_authorized" => false,
        "receiver_solve_calls" => 0,
        "channel_solve_calls" => 0,
        "outer_updates_executed" => 0,
        "consensus_updates_executed" => 0,
        "dual_updates_executed" => 0,
        "precomparison_completion_path" => realpath(precompletion_path),
        "precomparison_completion_sha256" => precompletion_sha,
        "precomparison_path" => realpath(precomparison_path),
        "precomparison_sha256" => precomparison_sha,
        "truth_or_exact_noise_accessed_only_after_precomparison_durable" =>
            true,
        "cache_truth_field_accessed" => false,
        "exact_noise_accessed_for_offline_calibration_only" => true,
        "source_sha256" => source_sha,
        "card_sha256" => CARD_SHA256,
        "candidate_source_sha256" => CANDIDATE_SHA256,
        "bit_helper_sha256" => BIT_HELPER_SHA256,
        "variance_helper_sha256" => VARIANCE_HELPER_SHA256,
        "part_a_bit_operator_equivalence_passed" => part_a_passed,
        "part_b_estimator_gate_passed" => estimator_gate_passed,
        "part_b_calibration" => Dict(
            "vhat_fft" => estimate.vhat_fft,
            "N" => N,
            "estimated_time_domain_input_variance" =>
                estimate.time_domain_input_variance,
            "exact_replay_noise_power" => exact_noise_power,
            "R" => ratio,
            "R_required_interval" => [0.5, 2.0],
            "R_in_required_interval" => ratio_in_gate,
            "estimated_pilot_noise" => estimate.pilot_noise,
            "exact_pilot_noise" => exact_pilot_noise,
            "per_symbol_estimated_to_exact_ratios" => per_symbol_ratios,
            "all_per_symbol_ratios_equal_R" =>
                per_symbol_ratio_identity,
            "ratio_identity_tolerance" => ratio_tolerance,
            "estimated_prior" => estimated_prior_record,
            "exact_noise_prior" => temporal_prior_record(
                exact_prior, exact_pilot_noise, "oracle_calibration_only"),
            "estimated_floor_active" => estimated_floor_active,
            "exact_floor_active" => exact_floor_active,
            "not_all_estimated_floors_active" =>
                not_all_estimated_floors_active,
            "gate_definition" =>
                "R in [0.5,2.0] and not all estimated-prior floors active",
            "gate_passed" => estimator_gate_passed,
        ),
        "interpretation" => Dict(
            "operator_mismatch_requires_localization" => !part_a_passed,
            "estimator_closed_for_blocking_observation" =>
                !estimator_gate_passed,
            "estimator_pass_proves_parity_recovery" => false,
            "estimator_pass_proves_general_accuracy" => false,
            "successor_receiver_authorized" => false,
            "coefficient_or_estimator_sweep_authorized" => false,
        ),
        "finished_utc" => string(now(UTC)),
    )

    verify_sources_after(scaffold, raw, cache_bundle, source_sha)
    summary_path = joinpath(parsed.out_root, "summary.toml")
    atomic_toml(summary_path, tomlify(summary))
    summary_sha = sha_file(summary_path)
    completion_path = joinpath(parsed.out_root, "completion.toml")
    completion = Dict{String,Any}(
        "schema_version" => 1,
        "attempt_id" => ATTEMPT_ID,
        "case_id" => CASE_ID,
        "status" => "complete_valid",
        "source_path" => realpath(@__FILE__),
        "source_sha256" => source_sha,
        "card_path" => realpath(CARD),
        "card_sha256" => CARD_SHA256,
        "candidate_source_sha256" => CANDIDATE_SHA256,
        "bit_helper_sha256" => BIT_HELPER_SHA256,
        "variance_helper_sha256" => VARIANCE_HELPER_SHA256,
        "cache_sha256" => CACHE_SHA256,
        "candidate_screen_completion_sha256" =>
            RAW_SHA256["completion.toml"],
        "candidate_case_receipt_sha256" =>
            RAW_SHA256["cases/$CASE_ID/receipt.toml"],
        "precomparison_sha256" => precomparison_sha,
        "precomparison_completion_sha256" => precompletion_sha,
        "summary_path" => realpath(summary_path),
        "summary_sha256" => summary_sha,
        "receiver_input_authorized" => false,
        "receiver_solve_calls" => 0,
        "channel_solve_calls" => 0,
        "outer_updates_executed" => 0,
        "part_a_bit_operator_equivalence_passed" => part_a_passed,
        "part_b_estimator_gate_passed" => estimator_gate_passed,
        "all_execution_certificates_passed" => true,
        "successor_receiver_authorized" => false,
        "finished_utc" => string(now(UTC)),
    )
    atomic_toml(completion_path, completion)
    println("$ATTEMPT_ID complete_valid")
    println("part_a_bit_operator_equivalence_passed=$part_a_passed")
    println("part_b_estimator_gate_passed=$estimator_gate_passed")
    println("precomparison=$precomparison_path sha256=$precomparison_sha")
    println("summary=$summary_path sha256=$summary_sha")
    println("completion=$completion_path sha256=$(sha_file(completion_path))")
    0
end

function main_loaded(parsed, scaffold, raw, cache_bundle, source_sha)
    loaded = load_scientific_modules()
    Base.invokelatest(run_loaded, parsed, scaffold, raw, cache_bundle,
        loaded, source_sha)
end

function main(args=ARGS)
    parsed = parse_args(args)
    verify_runtime()
    source_sha = sha_file(@__FILE__)
    require_hash(CARD, CARD_SHA256, "registered diagnostic card")
    require_hash(CANDIDATE, CANDIDATE_SHA256, "registered candidate")
    require_hash(BIT_HELPER, BIT_HELPER_SHA256,
        "registered bit-equivalence helper")
    require_hash(VARIANCE_HELPER, VARIANCE_HELPER_SHA256,
        "registered inactive-bin helper")
    scaffold = authenticate_scaffold()
    raw = authenticate_raw_candidate()
    cache_bundle = authenticate_problem_cache(raw)
    Base.invokelatest(main_loaded, parsed, scaffold, raw, cache_bundle,
        source_sha)
end

end # module DARIAFrequencyEndpointNoiseDiagnostic

if abspath(PROGRAM_FILE) == @__FILE__
    exit(DARIAFrequencyEndpointNoiseDiagnostic.main())
end

