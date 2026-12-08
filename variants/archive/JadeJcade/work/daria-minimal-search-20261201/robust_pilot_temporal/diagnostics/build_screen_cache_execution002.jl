#!/usr/bin/env julia

module RobustPilotTemporalScreenCache

using Dates
using FFTW
using LinearAlgebra
using Serialization
using SHA
using TOML

const ATTEMPT_ID =
    "DARIA-ROBUST-PILOT-TEMPORAL-SCREEN-CACHE-001"
const RECEIVER_ATTEMPT_ID =
    "R3-PILOT-TEMPORAL-ROBUST-MAJOR-RED-H1-001"
const CAMPAIGN_ATTEMPT_ID = "REBECCA-FAST-FULL-RED-CURVE-001"
const CASE_ID = "p025-snr12-red1-h1-f42"
const PINNED_JULIA =
    "/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia"
const PINNED_SCREEN_ROOT =
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/" *
    "r3-pilot-temporal-robust-major-red-h1-001/execution-001/screen5"
const EXPERIMENT_CARD =
    joinpath(@__DIR__, "EXPERIMENT_CARD_execution002.md")
const EXPERIMENT_CARD_SHA256 =
    "98f2611d89b18393d8b044a5fde15f3e3564c8fc63199b9538d3b92e7521ef6c"
const TERMINAL_RESULT = normpath(joinpath(@__DIR__, "..", "TERMINAL_RESULT.md"))
const TERMINAL_RESULT_SHA256 =
    "f0baa0710c5a4360ad085f8689a42d45842e8f5500d3ecc4e3be03410f9da590"
const CANDIDATE_SOURCE = normpath(joinpath(
    @__DIR__, "..", "robust_pilot_temporal_parity_admm.jl"))
const CANDIDATE_SHA256 =
    "ea74cf2fa57bf2d2fc4b3ac12b7e01c7ec4958a03052d148c79a44a9bb730ce2"
const ADAPTER_SOURCE = normpath(joinpath(
    @__DIR__, "..", "harness-snapshot", "receiver_adapter.jl"))
const ADAPTER_SHA256 =
    "afb982566c93f000362b6d0bdde2ae9c62031ce0bf7807f3099e251e857cd687"
const RUNNER_SHA256 =
    "d05235eff61d8d3d4c5d563053a0ebe6fc3bb4279c25001bd720002d85f0137a"
const CASES_SHA256 =
    "8fa17194c5423e827858d726ebd7ad79f93003fb1c74dd4c612ca24955221469"
const REFERENCE_INDEX_SHA256 =
    "535fa93690363e14f06072ab43733ef5332a15cf580631c8184fc109b13bcb19"
const SOURCE_LOCK_SHA256 =
    "74d71d8996ad1cd9188d0f545b847c57ca24b97ce145148ef9827ae3043e1c1e"
const FROZEN_FACADE_SHA256 =
    "c96c0baaff636420ca88503af1483165154a5cc5486271e2d78a69d192cb6993"

const PINNED_RAW_SHA256 = Dict(
    "manifest.toml" =>
        "5bf291a539ee628abe29a645f32586caf4326030bc6a0a58f7127235f81a1a45",
    "completion.toml" =>
        "2e9a0a63b6f891a3f7bf67fe6a0107bcaa7eb9ccc623d909d27121a97590a29f",
    "cases/$CASE_ID/input.toml" =>
        "6a143736a8c1c704b5200169ec36e98bea1631462dcab3ae8cd09845b32fb792",
    "cases/$CASE_ID/receipt.toml" =>
        "30edfa3954c76f4e148937e51bf2901aea20e018748d2ae65f53fe69280ff5f5",
    "cases/$CASE_ID/repeat-1/completion.toml" =>
        "e085be60a543b1b912968d0c5f21eb996a48eb81e2542326ee2a556b4e82f71a",
    "cases/$CASE_ID/repeat-1/trace.bin" =>
        "524486c1bf706d571c93e009b66b38fa3570042472608f935bcde4aea1f0f415",
    "cases/$CASE_ID/repeat-1/posterior.bin" =>
        "789e4808df0dee3d6072bd557848d8be8c7461164761096073da9da06c665d92",
    "cases/$CASE_ID/repeat-1/terminal-channel.bin" =>
        "c4a2ebc9c28be510ea99784e78ae044ca5ff942d8e178c98e9b6b071cdc38dea",
    "cases/$CASE_ID/repeat-1/decoder-bits.bin" =>
        "0758f82f092376c9fad12f6b4e673ef4741935fbae8e5180f17300962be2ddfb",
    "cases/$CASE_ID/repeat-1/payload.bin" =>
        "d1e5291b9a712035d9e44250eeef4e324a14c6498a7bd5fb4432971378a11acb",
    "cases/$CASE_ID/repeat-1/result.toml" =>
        "3bdcb119a19b65b3eff31048cce8e44abc36e5b4bb4ac1aaefb9d1bf010c5e28",
)
const RETURNED_WORD_SHA256 =
    "916383cb937a0548d7cfbb4bd2fd037c93081f2a6526ac77b685e3aeb3365c03"
const PAYLOAD_SHA256 =
    "cc29053ce22761588d8beb506cdb7815614e771a543557c97a2baebca2795686"
const OLD_WORD_SHA256 =
    "5133e37b582955e72ea0badf2ff067c17690c95c6a011bbdbc1cb89310ad8496"
const OLD_ROW_SHA256 =
    "6f3cc801c5825019f4fbd71cb56dfaabad761c9ecb577b34beb8af721a46e017"
const OLD_SOURCE_SHA256 =
    "6799d4f8fe124d922640c908fccf5bebda2e1626feb8a6948bacce4549068850"
const IDENTITY_FIELDS = (
    "capture_sha256", "payload_sha256", "transmitted_sha256",
    "replayed_sha256", "noise_sha256", "received_sha256",
    "corrected_sha256", "graph_sha256",
)

include(ADAPTER_SOURCE)
const Adapter = DARIAMinimalSearchAdapter

sha_file(path::AbstractString) = bytes2hex(open(SHA.sha256, path))
bits_sha256(bits) = bytes2hex(SHA.sha256(Vector{UInt8}(BitVector(bits))))

function graph_sha256(code)
    encoded = Int[]
    sizehint!(encoded, length(code.check_vars) + sum(length, code.check_vars))
    for check in code.check_vars
        push!(encoded, length(check))
        append!(encoded, Int.(check))
    end
    bytes2hex(SHA.sha256(join(encoded, ",")))
end

function array_sha256(values::AbstractArray)
    owned = Array(values)
    if eltype(owned) <: Bool
        return bytes2hex(SHA.sha256(Vector{UInt8}(vec(owned))))
    elseif isbitstype(eltype(owned))
        return bytes2hex(SHA.sha256(reinterpret(UInt8, vec(owned))))
    end
    error("array hash requires an isbits element type, found $(eltype(owned))")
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

function require_true(value, label)
    Bool(value) || error("$label is false")
    true
end

function deserialize_file(path)
    open(path, "r") do io
        deserialize(io)
    end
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
    staging = path * ".staging-$(getpid())-$(time_ns())"
    ispath(staging) && error("staging path already exists: $staging")
    open(staging, "w") do io
        writer(io)
        flush(io)
        ccall(:fsync, Cint, (Cint,), fd(io)) == 0 || error(
            "fsync failed for $staging")
    end
    chmod(staging, 0o444)
    ispath(path) && error("refusing to replace existing output: $path")
    mv(staging, path)
    fsync_directory(dirname(path))
    (stat(path).mode & 0o222) == 0 || error("output is writable: $path")
    path
end

atomic_toml(path, value) = publish_readonly(path) do io
    TOML.print(io, value; sorted=true)
end

atomic_serialize(path, value) = publish_readonly(path) do io
    serialize(io, value)
end

function parse_args(args)
    values = Dict{String,String}()
    index = 1
    while index <= length(args)
        index == length(args) && error("missing value for $(args[index])")
        option = args[index]
        option in ("--screen", "--out-root") || error(
            "usage: build_screen_cache.jl --screen SCREEN --out-root ROOT")
        key = option[3:end]
        haskey(values, key) && error("duplicate option $option")
        values[key] = args[index + 1]
        index += 2
    end
    all(haskey(values, key) for key in ("screen", "out-root")) || error(
        "usage: build_screen_cache.jl --screen SCREEN --out-root ROOT")
    screen = realpath(abspath(values["screen"]))
    require_equal(screen, realpath(PINNED_SCREEN_ROOT), "screen root")
    out_root = abspath(values["out-root"])
    ispath(out_root) && error("refusing to reuse output root: $out_root")
    (; screen, out_root)
end

function verify_runtime()
    VERSION == v"1.12.6" || error("Phase A requires Julia 1.12.6")
    Threads.nthreads() == 1 || error("Phase A requires one Julia thread")
    executable = realpath(joinpath(Sys.BINDIR, Base.julia_exename()))
    require_equal(executable, realpath(PINNED_JULIA), "Julia executable")
    for name in (
        "JULIA_NUM_THREADS", "OPENBLAS_NUM_THREADS", "OMP_NUM_THREADS",
        "MKL_NUM_THREADS", "BLIS_NUM_THREADS", "GOTO_NUM_THREADS",
        "VECLIB_MAXIMUM_THREADS", "NUMEXPR_NUM_THREADS",
        "FFTW_NUM_THREADS",
    )
        require_equal(get(ENV, name, ""), "1", "environment $name")
    end
    require_equal(get(ENV, "OMP_DYNAMIC", ""), "FALSE", "OMP_DYNAMIC")
    require_equal(get(ENV, "MKL_DYNAMIC", ""), "FALSE", "MKL_DYNAMIC")
    BLAS.set_num_threads(1)
    FFTW.set_num_threads(1)
    executable
end

function raw_path(screen, relative)
    path = normpath(joinpath(screen, relative))
    startswith(path, screen * Base.Filesystem.path_separator) || error(
        "raw artifact escaped screen root: $relative")
    path
end

function verify_declared_map(root, mapping, label)
    verified = Dict{String,String}()
    for (relative_any, expected_any) in mapping
        relative = String(relative_any)
        expected = String(expected_any)
        verified[relative] = require_hash(raw_path(root, relative), expected,
            "$label $relative")
    end
    verified
end

function scalar_certificate_passed(value)
    value isa Bool && return value
    hasproperty(value, :passed) && return Bool(value.passed)
    error("certificate does not expose a passed flag")
end

function trajectory_record(update)
    initial = update.bit_initial_kkt
    final = update.bit_final_kkt
    bit_refresh = update.bit_weight_refresh
    channel_refresh = update.channel_weight_refresh
    Dict{String,Any}(
        "step" => Int(update.step),
        "syndrome" => Int(update.syndrome),
        "integrality_rms" => Float64(update.integrality_rms),
        "integrality_max" => Float64(update.integrality_max),
        "primal_rms" => Float64(update.primal_rms),
        "dual_rms" => Float64(update.dual_rms),
        "maximum_abs_b_minus_z" => Float64(update.maximum_abs_b_minus_z),
        "bit_changed_coordinates" => Int(update.bit_changed_coordinates),
        "bit_objective_change" => Float64(update.bit_objective_change),
        "bit_actual_decrease" => Float64(update.before_b - update.after_b),
        "bit_predicted_decrease" =>
            Float64(update.before_b - update.bit_surrogate_after),
        "bit_majorant_gap" => Float64(update.bit_majorant_gap),
        "bit_initial_projected_kkt_max" =>
            Float64(initial.maximum_projected_residual),
        "bit_initial_projected_kkt_rms" =>
            Float64(initial.projected_residual_rms),
        "bit_final_projected_kkt_max" =>
            Float64(final.maximum_projected_residual),
        "bit_final_projected_kkt_rms" =>
            Float64(final.projected_residual_rms),
        "bit_final_raw_kkt_max" => Float64(final.maximum_kkt_violation),
        "bit_weight_mean" => Float64(bit_refresh.weight_mean),
        "bit_weight_min" => Float64(bit_refresh.weight_min),
        "bit_weights_below_half" => Int(bit_refresh.weights_below_half),
        "bit_energy_mean" => Float64(bit_refresh.energy_mean),
        "bit_energy_max" => Float64(bit_refresh.energy_max),
        "channel_weight_mean" => Float64(channel_refresh.weight_mean),
        "channel_weight_min" => Float64(channel_refresh.weight_min),
        "channel_weights_below_half" =>
            Int(channel_refresh.weights_below_half),
        "channel_energy_mean" => Float64(channel_refresh.energy_mean),
        "channel_energy_max" => Float64(channel_refresh.energy_max),
        "channel_objective_change" => Float64(update.channel_objective_change),
        "channel_relative_kkt" => Float64(update.maximum_relative_kkt),
        "bit_nested_certificate_passed" =>
            Bool(update.bit_nested_certificate_passed),
        "channel_nested_certificate_passed" =>
            Bool(update.channel_nested_certificate_passed),
    )
end

function verify_trace(trace)
    require_equal(Int(trace.iterations_requested), 50, "requested updates")
    require_equal(Int(trace.iterations_run), 50, "completed updates")
    require_equal(Int(trace.update_attempts), 50, "attempted updates")
    require_equal(length(trace.updates), 50, "trace row count")
    require_equal(Int(trace.weight_refreshes), 100, "weight refreshes")
    require_equal(Int(trace.robust_weight_refreshes), 100,
        "robust weight refreshes")
    require_equal(Int(trace.expected_weight_refreshes), 100,
        "expected weight refreshes")
    require_true(trace.robust_objective_counted_once,
        "robust objective counted once")
    require_true(trace.registered_mechanism_verified,
        "registered mechanism verification")
    require_true(trace.registered_schedule_complete,
        "registered schedule completion")
    require_true(trace.terminal_state_finite, "terminal-state finiteness")
    require_equal(trace.numerical_status, :passed, "trace numerical status")
    require_equal(trace.termination_reason, :iteration_budget_exhausted,
        "trace termination reason")
    trace.first_accepted_iteration === nothing || error(
        "screen trace unexpectedly records an accepted iteration")
    require_equal(Int(trace.acceptance_checks), 0, "acceptance checks")
    require_true(!Bool(trace.accepted), "accepted flag is false")
    for name in (:decoder_calls, :bp_calls, :minsum_calls,
                 :decoder_derivative_calls, :fallback_calls)
        require_equal(Int(getproperty(trace, name)), 0, "trace $name")
    end
    require_true(trace.no_external_decoder, "no external decoder")
    require_true(trace.no_fallback_output, "no fallback output")
    require_true(!trace.truth_dependent_selection, "truth-blind selection")
    refresh_index = 0
    records = Dict{String,Any}[]
    for (index, update) in enumerate(trace.updates)
        require_equal(Int(update.step), index, "update step")
        require_true(update.completed, "update $index completed")
        require_equal(update.numerical_status, :passed,
            "update $index numerical status")
        require_true(update.bit_nested_certificate_passed,
            "update $index bit nested certificate")
        require_true(update.channel_nested_certificate_passed,
            "update $index channel nested certificate")
        require_true(update.stationarity_passed,
            "update $index channel stationarity")
        require_true(update.conditional_surrogate_exact,
            "update $index conditional surrogate exactness")
        require_true(scalar_certificate_passed(update.bit_tangent_touch),
            "update $index bit tangent touch")
        require_true(scalar_certificate_passed(update.bit_surrogate_descent),
            "update $index bit surrogate descent")
        require_true(scalar_certificate_passed(update.bit_majorization),
            "update $index bit majorization")
        require_true(scalar_certificate_passed(
            update.bit_half_quadratic_majorization),
            "update $index bit half-quadratic majorization")
        require_true(scalar_certificate_passed(update.channel_tangent_touch),
            "update $index channel tangent touch")
        require_true(scalar_certificate_passed(update.channel_surrogate_descent),
            "update $index channel surrogate descent")
        require_true(scalar_certificate_passed(
            update.channel_half_quadratic_majorization),
            "update $index channel half-quadratic majorization")
        refresh_index += 1
        require_equal(update.bit_weight_refresh.phase, :before_bit,
            "update $index bit refresh phase")
        require_equal(Int(update.bit_weight_refresh.refresh_index),
            refresh_index, "update $index bit refresh index")
        refresh_index += 1
        require_equal(update.channel_weight_refresh.phase, :before_channel,
            "update $index channel refresh phase")
        require_equal(Int(update.channel_weight_refresh.refresh_index),
            refresh_index, "update $index channel refresh index")
        push!(records, trajectory_record(update))
    end
    require_equal(refresh_index, 100, "refresh sequence length")
    records
end

function load_and_verify_raw(screen)
    for (relative, expected) in PINNED_RAW_SHA256
        require_hash(raw_path(screen, relative), expected, "pinned raw $relative")
    end
    manifest_path = raw_path(screen, "manifest.toml")
    completion_path = raw_path(screen, "completion.toml")
    case_root = raw_path(screen, "cases/$CASE_ID")
    input_path = joinpath(case_root, "input.toml")
    receipt_path = joinpath(case_root, "receipt.toml")
    repeat_root = joinpath(case_root, "repeat-1")
    repeat_completion_path = joinpath(repeat_root, "completion.toml")
    result_path = joinpath(repeat_root, "result.toml")
    manifest = TOML.parsefile(manifest_path)
    completion = TOML.parsefile(completion_path)
    input = TOML.parsefile(input_path)
    receipt = TOML.parsefile(receipt_path)
    repeat_completion = TOML.parsefile(repeat_completion_path)
    result = TOML.parsefile(result_path)

    require_equal(String(manifest["attempt_id"]), RECEIVER_ATTEMPT_ID,
        "manifest attempt ID")
    require_equal(String(manifest["profile"]), "screen5", "profile")
    require_equal(String(completion["status"]), "complete_rejected",
        "screen completion status")
    require_equal(String(completion["stopped_after_case"]), CASE_ID,
        "screen stop case")
    require_equal(String.(completion["completed_case_ids"]), [CASE_ID],
        "completed screen cases")
    require_equal(String(input["case_id"]), CASE_ID, "input case ID")
    require_equal(String(receipt["case_id"]), CASE_ID, "receipt case ID")
    require_equal(String(receipt["status"]), "complete_rejected",
        "case receipt status")
    require_true(receipt["truth_scored_only_after_raw_output_durable"],
        "raw-output truth firewall")
    require_equal(String(repeat_completion["status"]), "complete",
        "repeat completion status")
    require_true(repeat_completion["atomic_complete"],
        "repeat atomic completion")

    top_hashes = verify_declared_map(screen, completion["artifact_sha256"],
        "screen completion artifact")
    case_hashes = verify_declared_map(case_root, receipt["artifact_sha256"],
        "case receipt artifact")
    repeat_hashes = verify_declared_map(repeat_root,
        repeat_completion["artifact_sha256"], "repeat artifact")
    require_equal(top_hashes["cases/$CASE_ID/receipt.toml"],
        sha_file(receipt_path), "top-level receipt hash")
    require_equal(String(completion["case_receipt_sha256"][CASE_ID]),
        sha_file(receipt_path), "case-receipt index hash")

    for (name, expected) in (
        "candidate" => CANDIDATE_SHA256,
        "adapter" => ADAPTER_SHA256,
        "runner" => RUNNER_SHA256,
        "cases" => CASES_SHA256,
    )
        source = manifest["sources"][name]
        require_equal(String(source["sha256"]), expected,
            "$name manifest hash")
        require_hash(String(source["path"]), expected, "$name source")
    end
    require_equal(String(manifest["reference_index_sha256"]),
        REFERENCE_INDEX_SHA256, "reference-index hash")
    require_equal(String(manifest["frozen_source_lock_sha256"]),
        SOURCE_LOCK_SHA256, "source-lock hash")
    require_equal(String(manifest["candidate_source_sha256"]),
        CANDIDATE_SHA256, "candidate source hash")
    require_equal(Dict(String(k) => Float64(v)
        for (k, v) in manifest["candidate_config"]), Dict(
            "lambda" => 4.0, "beta" => 0.8, "rho" => 3.0,
            "expected_variance_weight" => 1.0,
            "temporal_weight" => 1.0, "delta" => 0.926,
        ), "candidate config")
    require_equal(String(input["old_daria"]["row_sha256"]),
        OLD_ROW_SHA256, "old-DARIA row hash")
    require_equal(String(input["old_daria"]["source_sha256"]),
        OLD_SOURCE_SHA256, "old-DARIA source hash")
    require_equal(String(input["old_daria"]["returned_word_sha256"]),
        OLD_WORD_SHA256, "old-DARIA returned-word hash")
    require_equal(String(input["payload_sha256"]), PAYLOAD_SHA256,
        "authenticated payload hash")

    # These raw candidate outputs are loaded only after every nested hash map
    # above has been checked.  The payload artifact remains unopened until the
    # durable pretruth manifest exists.
    trace = deserialize_file(joinpath(repeat_root, "trace.bin"))
    posterior = Float64.(deserialize_file(joinpath(repeat_root, "posterior.bin")))
    terminal_C = ComplexF64.(deserialize_file(
        joinpath(repeat_root, "terminal-channel.bin")))
    hard_word = BitVector(deserialize_file(joinpath(repeat_root,
        "decoder-bits.bin")))
    all(isfinite, posterior) || error("posterior contains a nonfinite value")
    all(isfinite, terminal_C) || error("terminal channel is nonfinite")
    require_equal(bits_sha256(hard_word), RETURNED_WORD_SHA256,
        "canonical returned hard-vector hash")
    require_equal(String(result["decoder_bits_output_sha256"]),
        RETURNED_WORD_SHA256, "result hard-vector hash")
    require_equal(String(result["payload_output_sha256"]), PAYLOAD_SHA256,
        "result payload hash")
    require_equal(Int(result["independently_recomputed_syndrome"]), 8,
        "recorded terminal syndrome")
    require_true(result["independently_recomputed_crc_valid"],
        "recorded terminal CRC")
    require_true(result["independently_recomputed_known_bits_valid"],
        "recorded terminal fixed bits")
    require_true(result["raw_output_durable_before_truth_scoring"],
        "repeat raw-output truth firewall")
    trajectory = verify_trace(trace)
    (; manifest, completion, input, receipt, repeat_completion, result,
       trace, posterior, terminal_C, hard_word, trajectory,
       manifest_path, completion_path, input_path, receipt_path,
       repeat_completion_path, result_path, repeat_root,
       raw_hashes=merge(top_hashes, Dict(
           "completion.toml" => sha_file(completion_path))),
       case_hashes, repeat_hashes)
end

function array_descriptor(values)
    Dict{String,Any}(
        "eltype" => string(eltype(values)),
        "shape" => collect(size(values)),
        "length" => length(values),
        "sha256" => array_sha256(values),
    )
end

function digest_descriptors(records)
    lines = String[]
    for key in sort!(collect(keys(records)))
        record = records[key]
        push!(lines, "$key|$(record["eltype"])|" *
            join(record["shape"], ",") * "|$(record["sha256"])")
    end
    bytes2hex(SHA.sha256(codeunits(join(lines, "\n"))))
end

function local_record(local_problem)
    Dict{String,Any}(
        "active" => copy(Int.(local_problem.active)),
        "active_slots" => copy(Int.(local_problem.active_slots)),
        "symbol_slots" => copy(Int.(local_problem.symbol_slots)),
        "fixed_symbols" => copy(ComplexF64.(local_problem.fixed_symbols)),
        "pilot_idx" => copy(Int.(local_problem.pilot_idx)),
        "data_idx" => copy(Int.(local_problem.data_idx)),
        "bit_indices" => copy(Int.(local_problem.bit_indices)),
        "inner_mask" => BitVector(local_problem.inner_mask),
        "inner_bits" => BitVector(local_problem.inner_bits),
        "fixed_mask" => BitVector(local_problem.fixed_mask),
        "fixed_bits" => BitVector(local_problem.fixed_bits),
        "ici_half_width" => Int(local_problem.ici_half_width),
        "offsets" => copy(Int.(local_problem.offsets)),
        "neighbor_idx" => copy(Int.(local_problem.neighbor_idx)),
        "full_fft" => copy(ComplexF64.(local_problem.full_fft)),
        "h0" => copy(ComplexF64.(local_problem.h0)),
        "smooth_edges" => [(Int(edge[1]), Int(edge[2]))
            for edge in local_problem.smooth_edges],
    )
end

function layout_record(layout)
    Dict{String,Any}(
        "signature" => repr(layout.signature),
        "active" => copy(Int.(layout.active)),
        "pilot_idx" => copy(Int.(layout.pilot_idx)),
        "data_idx" => copy(Int.(layout.data_idx)),
        "pilot_syms" => copy(ComplexF64.(layout.pilot_syms)),
        "bands" => [copy(Int.(band)) for band in layout.bands],
        "band_ids" => copy(Int.(layout.band_ids)),
        "active_rank" => copy(Int.(layout.active_rank)),
        "coded_idx" => copy(Int.(layout.coded_idx)),
        "bit_indices" => copy(Int.(layout.bit_indices)),
    )
end

function pretruth_array_descriptors(problem, layouts, receiver_input,
                                    terminal_C, b, hard_word)
    records = Dict{String,Any}(
        "receiver_input_corrected_waveform" => array_descriptor(receiver_input),
        "problem_y" => array_descriptor(problem.y),
        "problem_C0" => array_descriptor(problem.C0),
        "problem_variances" => array_descriptor(problem.variances),
        "problem_scales" => array_descriptor(problem.scales),
        "problem_fixed" => array_descriptor(problem.fixed),
        "problem_fixed_bits" => array_descriptor(problem.fixed_bits),
        "terminal_C" => array_descriptor(terminal_C),
        "terminal_b" => array_descriptor(b),
        "terminal_hard_word" => array_descriptor(hard_word),
    )
    for (s, local_problem) in enumerate(problem.locals)
        records["local_$(s)_active"] = array_descriptor(local_problem.active)
        records["local_$(s)_data_idx"] = array_descriptor(local_problem.data_idx)
        records["local_$(s)_neighbor_idx"] = array_descriptor(local_problem.neighbor_idx)
        records["local_$(s)_bit_indices"] = array_descriptor(local_problem.bit_indices)
        records["local_$(s)_full_fft"] = array_descriptor(local_problem.full_fft)
        records["local_$(s)_h0"] = array_descriptor(local_problem.h0)
    end
    for (s, layout) in enumerate(layouts)
        records["layout_$(s)_active"] = array_descriptor(layout.active)
        records["layout_$(s)_pilot_idx"] = array_descriptor(layout.pilot_idx)
        records["layout_$(s)_data_idx"] = array_descriptor(layout.data_idx)
        records["layout_$(s)_coded_idx"] = array_descriptor(layout.coded_idx)
        records["layout_$(s)_bit_indices"] = array_descriptor(layout.bit_indices)
    end
    records
end

function code_roles(Core, modem, code, payload_length, framed_length)
    roles = fill("redundancy", code.n)
    message_index = zeros(Int, code.n)
    payload_index = zeros(Int, code.n)
    crc_index = zeros(Int, code.n)
    framed_cursor = 0
    parity_columns = code.n - code.k
    for p in 1:code.k
        bit = Int(code.invperm[parity_columns + p])
        message_index[bit] = p
        if Base.invokelatest(Core._message_is_pilot, modem, p, code.k)
            roles[bit] = "inner_pilot"
            continue
        end
        framed_cursor += 1
        if framed_cursor <= payload_length
            roles[bit] = "payload"
            payload_index[bit] = framed_cursor
        elseif framed_cursor <= framed_length
            roles[bit] = "crc"
            crc_index[bit] = framed_cursor - payload_length
        else
            roles[bit] = "message_padding"
        end
    end
    (; roles, message_index, payload_index, crc_index)
end

function code_record(code, role_map)
    Dict{String,Any}(
        "k" => Int(code.k), "n" => Int(code.n), "npc" => Int(code.npc),
        "method" => String(code.method), "seed" => Int(code.seed),
        "no4cycle" => Bool(code.no4cycle),
        "icols" => copy(Int.(code.icols)),
        "invperm" => copy(Int.(code.invperm)),
        "gen" => BitMatrix(code.gen), "H" => BitMatrix(code.H),
        "check_vars" => [copy(Int.(check)) for check in code.check_vars],
        "var_edges" => [[(Int(edge[1]), Int(edge[2])) for edge in edges]
            for edges in code.var_edges],
        "graph_sha256" => graph_sha256(code),
        "graph_hash_encoding" =>
            "comma-separated decimal [check_degree; 1-based check variables], UTF-8, no final newline",
        "parity_matrix_sha256" => bits_sha256(vec(code.H)),
        "parity_matrix_hash_encoding" =>
            "column-major bytes, 0=false and 1=true",
        "codeword_roles" => role_map.roles,
        "message_index_by_codeword" => role_map.message_index,
        "payload_index_by_codeword" => role_map.payload_index,
        "crc_index_by_codeword" => role_map.crc_index,
    )
end

function verify_sources(parsed, campaign, campaign_record)
    require_hash(parsed.source_path, parsed.source_sha256, "Phase-A source")
    require_hash(EXPERIMENT_CARD, parsed.card_sha256, "experiment card")
    require_hash(CANDIDATE_SOURCE, CANDIDATE_SHA256, "candidate source")
    require_hash(ADAPTER_SOURCE, ADAPTER_SHA256, "adapter source")
    require_hash(TERMINAL_RESULT, TERMINAL_RESULT_SHA256, "terminal result")
    daria_runtime = joinpath(campaign,
        campaign_record["paths"]["frozen_daria"], "runtime")
    facade = joinpath(daria_runtime, "src", "CAJODE.jl")
    historical = Dict(
        "frequency" => joinpath(daria_runtime, "src", "current_routemap",
            "joint_cbz_coordinate_admm.jl"),
        "temporal" => joinpath(daria_runtime, "src", "current_routemap",
            "joint_cbz_temporal_admm.jl"),
        "robust" => joinpath(daria_runtime, "src", "current_routemap",
            "joint_cbz_robust_admm.jl"),
    )
    expected_historical = Dict(
        "frequency" =>
            "23115d0aef0ddb73a231e8428906f14c754e5790d04d1c1efcbd884b16d5ab84",
        "temporal" =>
            "10b30829be4cc0673dfa3ac5a9ce98ab2ea863f545bed17658fd88547558bea8",
        "robust" =>
            "14fa3762e0f124d998b5a268ee069948aa9dc2835695b04a5e84ff522d7590a0",
    )
    for (name, path) in historical
        require_hash(path, expected_historical[name], "historical $name source")
    end
    require_hash(facade, FROZEN_FACADE_SHA256, "frozen CAJODE facade")
    Dict{String,Any}(
        "phase_a" => Dict("path" => parsed.source_path,
            "sha256" => parsed.source_sha256),
        "experiment_card" => Dict("path" => realpath(EXPERIMENT_CARD),
            "sha256" => parsed.card_sha256),
        "candidate" => Dict("path" => realpath(CANDIDATE_SOURCE),
            "sha256" => CANDIDATE_SHA256),
        "adapter" => Dict("path" => realpath(ADAPTER_SOURCE),
            "sha256" => ADAPTER_SHA256),
        "terminal_result" => Dict("path" => realpath(TERMINAL_RESULT),
            "sha256" => TERMINAL_RESULT_SHA256),
        "frozen_facade" => Dict("path" => realpath(facade),
            "sha256" => FROZEN_FACADE_SHA256),
        "historical_frequency" => Dict("path" => realpath(historical["frequency"]),
            "sha256" => expected_historical["frequency"]),
        "historical_temporal" => Dict("path" => realpath(historical["temporal"]),
            "sha256" => expected_historical["temporal"]),
        "historical_robust" => Dict("path" => realpath(historical["robust"]),
            "sha256" => expected_historical["robust"]),
    )
end

function run_loaded(parsed, raw, campaign_record, worker, modules, paper,
                    entries, reference, executable)
    generic = Base.invokelatest(getfield, worker, :Generic)
    configuration = String(raw.input["configuration"])
    context = Base.invokelatest(getfield(worker, :configuration_context),
        parsed.campaign, campaign_record, modules, paper, configuration)
    capture = Base.invokelatest(getfield(worker, :capture_context),
        campaign_record, modules, paper, context, Int(raw.input["capture"]))
    case = Base.invokelatest(getfield(worker, :reconstruct_frame),
        modules, paper, context, capture, reference,
        Float64(raw.input["snr_db"]), Int(raw.input["frame"]))
    require_equal(String(case.case_id), CASE_ID, "reconstructed case ID")
    for field in IDENTITY_FIELDS
        require_equal(String(case.input_record[field]), String(raw.input[field]),
            "reconstructed $field")
    end
    for field in ("snapshot", "payload_seed", "noise_seed", "payload_bits")
        require_equal(Int(case.input_record[field]), Int(raw.input[field]),
            "reconstructed $field")
    end
    require_equal(Float64(case.input_record["reference_power"]),
        Float64(raw.input["reference_power"]), "reconstructed reference power")
    require_equal(Float64(case.input_record["noise_power"]),
        Float64(raw.input["noise_power"]), "reconstructed noise power")
    require_equal(array_sha256(case.waveform),
        String(raw.input["corrected_sha256"]),
        "reconstructed corrected receiver-input samples")
    isempty(Base.invokelatest(modules.scrub, context.plan)) || error(
        "prepared plan retained dynamic decoder state")

    materialized = Base.invokelatest(Adapter._materialize_problem,
        context.plan, case.waveform)
    problem = materialized.problem
    require_equal(size(raw.terminal_C), size(problem.C0),
        "terminal channel shape")
    require_equal(length(raw.posterior), problem.nbits, "posterior length")
    require_equal(length(raw.hard_word), problem.nbits, "hard-vector length")
    b_unclamped = (raw.posterior .+ 1.0) ./ 2.0
    all(value -> isfinite(value) && -1e-12 <= value <= 1.0 + 1e-12,
        b_unclamped) || error("recovered relaxed vector is outside [0,1]")
    b = clamp.(b_unclamped, 0.0, 1.0)
    require_equal(2.0 .* b .- 1.0, raw.posterior,
        "posterior affine round trip")
    all(raw.hard_word[problem.fixed] .==
        problem.fixed_bits[problem.fixed]) || error(
            "returned hard vector changed fixed coordinates")
    Core = Adapter.JadeJcade.ReceiverCore
    code = context.plan.code
    require_equal(graph_sha256(code),
        String(raw.input["graph_sha256"]), "reconstructed graph")
    terminal_syndrome = Base.invokelatest(Core._syndrome_weight,
        code, raw.hard_word)
    require_equal(terminal_syndrome, 8, "independent terminal syndrome")
    require_true(Adapter._crc_valid(context.plan, raw.hard_word),
        "independent terminal CRC")
    returned_payload = Adapter._payload_from_word(context.plan, raw.hard_word)
    require_equal(bits_sha256(returned_payload), PAYLOAD_SHA256,
        "returned-payload digest")

    layouts = context.plan.layouts
    descriptors = pretruth_array_descriptors(
        problem, layouts, case.waveform, raw.terminal_C, b, raw.hard_word)
    problem_digest = digest_descriptors(descriptors)
    sources = verify_sources(parsed, parsed.campaign, campaign_record)
    pretruth_path = joinpath(parsed.out_root, "pretruth_manifest.toml")
    pretruth = Dict{String,Any}(
        "schema_version" => 1,
        "attempt_id" => ATTEMPT_ID,
        "case_id" => CASE_ID,
        "status" => "pretruth_complete",
        "truth_accessed_by_phase_a_script" => false,
        "candidate_source_loaded" => false,
        "receiver_solve_calls" => 0,
        "outer_updates_executed" => 0,
        "receiver_input_authorized" => false,
        "screen_root" => parsed.screen,
        "screen_manifest_sha256" => sha_file(raw.manifest_path),
        "screen_completion_sha256" => sha_file(raw.completion_path),
        "case_input_sha256" => sha_file(raw.input_path),
        "case_receipt_sha256" => sha_file(raw.receipt_path),
        "repeat_completion_sha256" => sha_file(raw.repeat_completion_path),
        "raw_artifact_sha256" => raw.raw_hashes,
        "case_artifact_sha256" => raw.case_hashes,
        "repeat_artifact_sha256" => raw.repeat_hashes,
        "physical_identity" => Dict(String(field) => String(raw.input[field])
            for field in IDENTITY_FIELDS),
        "reconstruction" => Dict(
            "selected_acquisition_candidate" => materialized.selected_index,
            "acquisition_candidate_count" => length(materialized.candidates),
            "corrected_receiver_input_sha256" => array_sha256(case.waveform),
            "corrected_signal_identity_sha256" =>
                String(raw.input["corrected_sha256"]),
            "problem_layout_received_digest_sha256" => problem_digest,
            "problem_nbits" => problem.nbits,
            "problem_channel_shape" => collect(size(problem.C0)),
            "symbol_count" => length(problem.locals),
        ),
        "terminal" => Dict(
            "b_sha256" => array_sha256(b),
            "posterior_sha256" => array_sha256(raw.posterior),
            "C_sha256" => array_sha256(raw.terminal_C),
            "hard_word_sha256" => bits_sha256(raw.hard_word),
            "syndrome" => terminal_syndrome,
            "known_bits_valid" => true,
            "crc_valid" => true,
            "returned_payload_sha256" => bits_sha256(returned_payload),
            "payload_error_count_independently_available" => false,
        ),
        "trace" => Dict(
            "updates_completed" => 50,
            "weight_refreshes" => 100,
            "first_accepted_iteration_available" => false,
            "acceptance_checks" => 0,
            "per_update_scalar_rows" => length(raw.trajectory),
            "per_update_bit_vectors_available" => false,
            "per_update_replica_dual_snapshots_available" => false,
            "trajectory" => raw.trajectory,
            "final_ten" => raw.trajectory[41:50],
        ),
        "arrays" => descriptors,
        "sources" => sources,
        "runtime" => Dict(
            "julia_executable" => executable,
            "julia_version" => string(VERSION),
            "julia_threads" => Threads.nthreads(),
            "blas_threads" => 1,
            "fftw_threads" => 1,
        ),
        "finished_utc" => string(now(UTC)),
    )
    atomic_toml(pretruth_path, pretruth)
    pretruth_sha = sha_file(pretruth_path)
    require_hash(pretruth_path, pretruth_sha, "durable pretruth manifest")

    # Truth firewall opens only after the pretruth record is immutable and
    # durable.  No value below is or can be used as receiver input.
    payload = BitVector(case.bits)
    require_equal(bits_sha256(payload), PAYLOAD_SHA256,
        "reconstructed authenticated payload")
    framed = BitVector(Base.invokelatest(Core._frame_crc_append,
        payload, context.plan.modem.frame_crc_bits))
    message = BitVector(Base.invokelatest(Core._build_message,
        context.plan.modem, code, framed))
    truth_word = BitVector(Base.invokelatest(Core._encode, code, message))
    require_equal(bits_sha256(truth_word), OLD_WORD_SHA256,
        "truth word versus authenticated old-DARIA strict-success word")
    require_equal(Base.invokelatest(Core._syndrome_weight, code, truth_word),
        0, "truth syndrome")
    require_true(Adapter._crc_valid(context.plan, truth_word), "truth CRC")
    require_equal(Adapter._payload_from_word(context.plan, truth_word), payload,
        "truth payload recovery")
    require_equal(returned_payload, payload, "returned payload versus truth")
    require_equal(count(pair -> pair[1] != pair[2],
            zip(raw.hard_word, truth_word)),
        count(xor.(raw.hard_word, truth_word)), "payload-independent word errors")
    returned_payload_artifact = BitVector(deserialize_file(
        joinpath(raw.repeat_root, "payload.bin")))
    require_equal(returned_payload_artifact, payload,
        "durable returned-payload artifact versus truth")

    role_map = code_roles(Core, context.plan.modem, code,
        length(payload), length(framed))
    code_cache = code_record(code, role_map)
    require_equal(String(code_cache["graph_sha256"]),
        String(raw.input["graph_sha256"]), "cached graph hash")
    local_cache = [local_record(local_problem)
        for local_problem in problem.locals]
    layout_cache = [layout_record(layout) for layout in layouts]
    cache = Dict{String,Any}(
        "schema_version" => 1,
        "kind" => "robust_pilot_temporal_screen_truth_cache",
        "attempt_id" => ATTEMPT_ID,
        "case_id" => CASE_ID,
        "receiver_input_authorized" => false,
        "candidate_source_loaded" => false,
        "receiver_solve_calls" => 0,
        "outer_updates_executed" => 0,
        "truth_accessed_after_pretruth_durable" => true,
        "pretruth_manifest_path" => realpath(pretruth_path),
        "pretruth_manifest_sha256" => pretruth_sha,
        "sources" => sources,
        "input_record" => deepcopy(raw.input),
        "identity" => Dict(String(field) => String(raw.input[field])
            for field in IDENTITY_FIELDS),
        "problem" => Dict{String,Any}(
            "y" => copy(ComplexF64.(problem.y)),
            "C0" => copy(ComplexF64.(problem.C0)),
            "variances" => copy(Float64.(problem.variances)),
            "scales" => copy(Float64.(problem.scales)),
            "fixed" => BitVector(problem.fixed),
            "fixed_bits" => BitVector(problem.fixed_bits),
            "nbits" => Int(problem.nbits),
            "locals" => local_cache,
            "descriptor_digest_sha256" => problem_digest,
            "receiver_input_corrected_waveform" =>
                copy(ComplexF64.(case.waveform)),
        ),
        "layouts" => layout_cache,
        "code" => code_cache,
        "terminal" => Dict{String,Any}(
            "b" => b, "posterior" => raw.posterior,
            "C" => raw.terminal_C, "hard_word" => raw.hard_word,
            "b_sha256" => array_sha256(b),
            "C_sha256" => array_sha256(raw.terminal_C),
            "hard_word_sha256" => bits_sha256(raw.hard_word),
            "syndrome" => 8, "known_bits_valid" => true,
            "crc_valid" => true,
        ),
        "truth" => Dict{String,Any}(
            "word" => truth_word, "payload" => payload,
            "framed" => framed, "message" => message,
            "word_sha256" => bits_sha256(truth_word),
            "payload_sha256" => bits_sha256(payload),
            "framed_sha256" => bits_sha256(framed),
            "message_sha256" => bits_sha256(message),
            "syndrome" => 0, "crc_valid" => true,
            "payload_recovered" => true,
        ),
        "trajectory" => Dict{String,Any}(
            "rows" => raw.trajectory,
            "final_ten" => raw.trajectory[41:50],
            "per_update_bit_vectors_available" => false,
            "per_update_replica_dual_snapshots_available" => false,
        ),
        "created_utc" => string(now(UTC)),
    )
    cache_path = joinpath(parsed.out_root, "truth_cache.bin")
    atomic_serialize(cache_path, cache)
    cache_sha = sha_file(cache_path)
    roundtrip = deserialize_file(cache_path)
    require_equal(roundtrip["case_id"], CASE_ID, "cache round-trip case ID")
    require_equal(roundtrip["pretruth_manifest_sha256"], pretruth_sha,
        "cache round-trip pretruth hash")
    require_equal(bits_sha256(roundtrip["truth"]["word"]), OLD_WORD_SHA256,
        "cache round-trip truth hash")
    require_true(!roundtrip["receiver_input_authorized"],
        "cache receiver-input authorization")

    Base.invokelatest(getfield(generic, :verify_frozen),
        parsed.campaign, entries)
    sources_after = verify_sources(parsed, parsed.campaign, campaign_record)
    require_equal(sources_after, sources, "source identity after Phase A")
    for (relative, expected) in PINNED_RAW_SHA256
        require_hash(raw_path(parsed.screen, relative), expected,
            "post-Phase-A raw $relative")
    end
    require_hash(pretruth_path, pretruth_sha, "final pretruth manifest")
    require_hash(cache_path, cache_sha, "final truth cache")

    completion_path = joinpath(parsed.out_root, "phase_a_completion.toml")
    completion = Dict{String,Any}(
        "schema_version" => 1,
        "attempt_id" => ATTEMPT_ID,
        "case_id" => CASE_ID,
        "status" => "complete_valid",
        "truth_accessed_after_pretruth_durable" => true,
        "receiver_input_authorized" => false,
        "candidate_source_loaded" => false,
        "receiver_solve_calls" => 0,
        "outer_updates_executed" => 0,
        "pretruth_manifest_path" => realpath(pretruth_path),
        "pretruth_manifest_sha256" => pretruth_sha,
        "truth_cache_path" => realpath(cache_path),
        "truth_cache_sha256" => cache_sha,
        "phase_a_source_path" => parsed.source_path,
        "phase_a_source_sha256" => parsed.source_sha256,
        "experiment_card_path" => realpath(EXPERIMENT_CARD),
        "experiment_card_sha256" => parsed.card_sha256,
        "candidate_source_path" => realpath(CANDIDATE_SOURCE),
        "candidate_source_sha256" => CANDIDATE_SHA256,
        "adapter_source_path" => realpath(ADAPTER_SOURCE),
        "adapter_source_sha256" => ADAPTER_SHA256,
        "frozen_facade_path" => sources["frozen_facade"]["path"],
        "frozen_facade_sha256" => sources["frozen_facade"]["sha256"],
        "screen_manifest_sha256" => sha_file(raw.manifest_path),
        "screen_completion_sha256" => sha_file(raw.completion_path),
        "case_input_sha256" => sha_file(raw.input_path),
        "case_receipt_sha256" => sha_file(raw.receipt_path),
        "repeat_completion_sha256" => sha_file(raw.repeat_completion_path),
        "physical_identity_verified" => true,
        "terminal_syndrome" => 8,
        "terminal_crc_valid" => true,
        "terminal_payload_errors" => 0,
        "truth_syndrome" => 0,
        "finished_utc" => string(now(UTC)),
    )
    atomic_toml(completion_path, completion)
    require_hash(completion_path, sha_file(completion_path),
        "Phase-A completion")
    println("$ATTEMPT_ID complete_valid")
    println("pretruth=$pretruth_path sha256=$pretruth_sha")
    println("cache=$cache_path sha256=$cache_sha")
    println("completion=$completion_path sha256=$(sha_file(completion_path))")
    0
end

function main_loaded(parsed, raw, campaign_record, worker, executable)
    generic = Base.invokelatest(getfield, worker, :Generic)
    entries = Base.invokelatest(getfield(generic, :source_lock_entries),
        parsed.campaign, campaign_record)
    Base.invokelatest(getfield(generic, :verify_frozen),
        parsed.campaign, entries)
    reference_path = joinpath(parsed.campaign,
        campaign_record["paths"]["reference_index"])
    require_hash(reference_path, REFERENCE_INDEX_SHA256, "reference index")
    reference = Base.invokelatest(getfield(generic, :load_reference),
        reference_path)
    runtime = joinpath(parsed.campaign,
        campaign_record["paths"]["frozen_runtime"])
    modules = Base.invokelatest(getfield(worker, :load_modules),
        runtime, campaign_record["decoder"])
    sonique = joinpath(parsed.campaign,
        campaign_record["paths"]["frozen_sonique"])
    paper = Base.invokelatest(getfield(generic, :load_support_latest), sonique)
    Base.invokelatest(run_loaded, parsed, raw, campaign_record, worker,
        modules, paper, entries, reference, executable)
end

function main(args=ARGS)
    cli = parse_args(args)
    executable = verify_runtime()
    source_path = realpath(@__FILE__)
    source_sha256 = sha_file(source_path)
    card_sha256 = require_hash(EXPERIMENT_CARD, EXPERIMENT_CARD_SHA256,
        "registered experiment card")
    require_hash(CANDIDATE_SOURCE, CANDIDATE_SHA256, "candidate source")
    require_hash(ADAPTER_SOURCE, ADAPTER_SHA256, "adapter source")
    require_hash(TERMINAL_RESULT, TERMINAL_RESULT_SHA256, "terminal result")
    raw = load_and_verify_raw(cli.screen)
    campaign = realpath(String(raw.manifest["campaign_scaffold"]))
    campaign_record = TOML.parsefile(joinpath(campaign, "campaign.toml"))
    require_equal(String(campaign_record["attempt_id"]), CAMPAIGN_ATTEMPT_ID,
        "campaign scaffold attempt")
    environment = joinpath(campaign,
        campaign_record["paths"]["frozen_environment"])
    require_equal(realpath(dirname(Base.active_project())), realpath(environment),
        "active frozen environment")
    frozen_worker = joinpath(campaign,
        campaign_record["paths"]["frozen_runtime"], "experiments",
        "rebecca_fast_full_red_curve_001", "run_worker.jl")
    isfile(frozen_worker) || error("frozen worker is missing")
    parsed = (; cli..., campaign, frozen_worker, source_path,
        source_sha256, card_sha256)
    Base.include(@__MODULE__, frozen_worker)
    worker = Base.invokelatest(getfield, @__MODULE__,
        :RunRebeccaFastFullRedCurveWorker)
    Base.invokelatest(main_loaded, parsed, raw, campaign_record,
        worker, executable)
end

end # module RobustPilotTemporalScreenCache

if abspath(PROGRAM_FILE) == @__FILE__
    exit(RobustPilotTemporalScreenCache.main())
end
