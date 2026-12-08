#!/usr/bin/env julia

module RunRebeccaRedAnchor

using Dates, LinearAlgebra, Random, Serialization, SHA, Statistics, TOML

const ROOT = normpath(joinpath(@__DIR__, "..", ".."))
const ATTEMPT_ID = "RUN-REBECCA-RED-ANCHOR-01"
const SUPPORT_COMMIT = "590347bb8fb09af2e8b4f8bd5d7322a411853a1e"
const CONFIG_SHA256 = "fb7ebac0ec3c8dc4824538c03e0fe64ad7af4bdb6c7fc8588658bc9d290323cf"
const CAPTURE_SHA256 = "09556b49e453a351f72b5c71435aab0048f68a80ab3b926ca4353dab47e89c45"
const GRAPH_SHA256 = "fd8a50fb12c3206cbed2df604168bc2aa7d338b5a4317efdc4974a7c913bf9e7"
const REFERENCE_FRAMES_SHA256 = "0a513a4127c8e98a074d7e5ba45c46e3cf6f65dcb2268bbbe44f19dc64a8214e"
const REFERENCE_MANIFEST_SHA256 = "eddc85162539ebdd42ba21d8c86d2a2dafa32d2c26457b647aaa3419ea2df948"
const DARIA_RECEIPT_SHA256 = "d0c2a9caca8cfd5b460554217d723cc2b057776705480e4e599f048840107800"
const EXPECTED_HASHES = Dict(
    "payload_sha256" => "dd58f66736bebb7a90e008615b64a0cbff46e85b0896811b45f5b947543e5075",
    "transmitted_sha256" => "bfd6a62112267524ca0dc433c399f4796ed0f87eb3b9e809043d0ec93ab22eb1",
    "replayed_sha256" => "9bb2d682c3bd9f42d170d1ba8762d10b704f228ac632d1c4d20d976fcf5e7eec",
    "noise_sha256" => "becc070b215230ef95a0fd7f6eb663680142184fe44b6c3b873cc5727c16e57a",
    "received_sha256" => "5c63b2308120a0b637343cd4808287ba1c33009ef7aa87df77b74d99b14dbfe2",
    "corrected_sha256" => "b3edd5cb78f7ce4f9d69fdd1bcb0e3bfd527b26cecc5aa7a704819d3b7951217",
)
const SOURCES = (
    "experiments/jade_awgn/bethe_cccp.jl",
    "experiments/jade_awgn/bethe_cccp_newton.jl",
    "experiments/jade_red12/bethe_cccp_conditioning.jl",
    "experiments/jade_red12/bethe_cccp_coupled.jl",
    "experiments/jade_red12/bethe_cccp_physical.jl",
    "experiments/jade_red12/bethe_cccp_receiver.jl",
    "experiments/jade_red12/run_paper_graph.jl",
    "experiments/rebecca_red_anchor_01/EXPERIMENT_CARD.md",
    "experiments/rebecca_red_anchor_01/run_preflight.jl",
    "experiments/rebecca_red_anchor_01/run_anchor.jl",
    "experiments/jade_awgn/test_bethe_cccp.jl",
    "experiments/jade_awgn/test_bethe_cccp_newton.jl",
    "experiments/jade_awgn/test_bethe_cccp_centered_dual.jl",
    "experiments/jade_red12/test_bethe_cccp_conditioning.jl",
    "experiments/jade_red12/test_bethe_cccp_coupled.jl",
    "experiments/jade_red12/test_bethe_cccp_physical.jl",
    "experiments/jade_red12/test_bethe_cccp_receiver.jl",
)
const CORAL_ENV = Dict(
    "JCADE_PARITY_SHAPE" => "product", "JCADE_ROOT_SMOOTHING" => "1e-6",
    "JCADE_PARITY_PRECONDITIONER" => "degree_bound",
    "JCADE_PARITY_GRADIENT_MODEL" => "regularized_power",
    "JCADE_PARITY_GRADIENT_REGULARIZATION" => "0.001",
    "JCADE_PARITY_GRADIENT_EXPONENT" => "0.0665", "JCADE_PARITY_GRADIENT_MIX" => "1.0",
    "JCADE_PARITY_GRADIENT_SCOPE" => "violated_checks",
    "JCADE_PARITY_GRADIENT_WARMUP_EXPONENT" => "1.0",
    "JCADE_PARITY_GRADIENT_WARMUP_STEPS" => "0", "JCADE_PARITY_VERTEX_MARGIN_MIX" => "0.0",
    "JCADE_PARITY_WEIGHT" => "8.0", "JCADE_PROJECTED_GRADIENT_STEPS" => "170",
    "JCADE_INITIALIZATION_TEMPERATURES" => "4,1", "JCADE_CRC_EARLY_EXIT" => "true",
    "EDGE_BELIEF_ENABLED" => "false", "EDGE_GRADIENT_ADAPTER" => "none",
)

sha_file(path) = bytes2hex(open(SHA.sha256, path))
git_output(args...) = readchomp(`git -C $ROOT $args`)

function save_toml(path, value)
    open(path, "w") do io
        TOML.print(io, value; sorted=true)
    end
end

function parse_arguments(args)
    options = Dict(key => "" for key in
        ("out", "preflight", "config", "data", "sonique", "reference", "daria"))
    iseven(length(args)) || error("arguments must be --key value pairs")
    for i in 1:2:length(args)
        startswith(args[i], "--") || error("expected option name")
        key = args[i][3:end]
        haskey(options, key) || error("unsupported option --$key")
        isempty(args[i+1]) && error("empty option --$key")
        options[key] = abspath(args[i+1])
    end
    all(!isempty, values(options)) || error("all seven frozen paths are required")
    options
end

function verify_preflight(path, current_hashes)
    receipt = TOML.parsefile(path)
    receipt["attempt_id"] == ATTEMPT_ID || error("wrong preflight attempt")
    receipt["status"] == "passed" || error("numerical preflight did not pass")
    all(values(receipt["checks"])) || error("a numerical preflight check is false")
    for (name, expected) in receipt["source_hashes"]
        get(current_hashes, name, nothing) == expected ||
            error("source changed after preflight: $name")
    end
    for (name, expected) in receipt["result_hashes"]
        sha_file(joinpath(dirname(path), name)) == expected ||
            error("preflight log changed: $name")
    end
    receipt
end

function verify_references(reference, daria)
    frames = joinpath(reference, "frames.csv")
    manifest = joinpath(reference, "manifest.json")
    sha_file(frames) == REFERENCE_FRAMES_SHA256 || error("historical CORAL frames changed")
    sha_file(manifest) == REFERENCE_MANIFEST_SHA256 || error("historical CORAL manifest changed")
    sha_file(daria) == DARIA_RECEIPT_SHA256 || error("historical DARIA receipt changed")
    header, rows = let lines = readlines(frames)
        split(first(lines), ','), [split(line, ','; keepempty=true) for line in lines[2:end]]
    end
    column = Dict(name => i for (i, name) in enumerate(header))
    selected = filter(rows) do row
        row[column["configuration"]] == "n1024-p05" &&
        row[column["capture"]] == "1" && row[column["hydrophone"]] == "1" &&
        row[column["snr_db"]] == "10.0" && row[column["frame"]] == "36" &&
        row[column["receiver"]] == "jcade_regularized_power"
    end
    length(selected) == 1 || error("historical CORAL anchor row not unique")
    row = only(selected)
    for (name, expected) in EXPECTED_HASHES
        row[column[name]] == expected || error("historical CORAL $name changed")
    end
    row[column["bit_errors"]] == "0" && row[column["strict_accepted"]] == "true" ||
        error("historical CORAL anchor outcome changed")
    daria_receipt = TOML.parsefile(daria)
    drow = daria_receipt["row"]
    drow["case_id"] == "p05-snr10-red1-h1-f36" && drow["payload_errors"] == 0 &&
        drow["strict_packet_success"] === true || error("historical DARIA anchor outcome changed")
    for name in keys(EXPECTED_HASHES)
        drow[name] == EXPECTED_HASHES[name] || error("historical DARIA $name changed")
    end
    (; frames, manifest, daria_receipt, coral_row=Dict(header[i] => row[i] for i in eachindex(header)))
end

function load_modules()
    replay = Module(:RebeccaRedReplay)
    Core.eval(replay, :(include(path::AbstractString) = Base.include(@__MODULE__, path)))
    withenv((key => value for (key, value) in CORAL_ENV)...) do
        Base.include(replay, joinpath(ROOT, "experiments/jade_red12/run_paper_graph.jl"))
    end
    container = Module(:RebeccaPureCandidate)
    Base.include(container, joinpath(ROOT, "experiments/jade_red12/bethe_cccp_receiver.jl"))
    replay, Base.invokelatest(getfield, container, :BetheCCCPReceiver)
end

function archive_inputs(output, options, current_hashes, references)
    mkpath(joinpath(output, "source"))
    for relative in SOURCES
        destination = joinpath(output, "source", relative)
        mkpath(dirname(destination))
        cp(joinpath(ROOT, relative), destination)
        sha_file(destination) == current_hashes[relative] || error("source changed while archiving")
    end
    for (source, relative) in (
        (options["config"], "config.toml"),
        (options["preflight"], "numerical_preflight/preflight.toml"),
        (references.frames, "comparators/coral_frames.csv"),
        (references.manifest, "comparators/coral_manifest.json"),
        (options["daria"], "comparators/daria_case.toml"),
    )
        destination = joinpath(output, relative)
        mkpath(dirname(destination)); cp(source, destination)
    end
    project = Base.active_project()
    environment_manifest = joinpath(dirname(project), "Manifest.toml")
    isfile(environment_manifest) || error("pinned Julia environment manifest required")
    mkpath(joinpath(output, "environment"))
    cp(project, joinpath(output, "environment/Project.toml"))
    cp(environment_manifest, joinpath(output, "environment/Manifest.toml"))
end

function run_loaded(options, replay, candidate, paper, current_hashes, preflight, references, output)
    support, lfm = paper.support, paper.lfm
    settings = support.read_configuration(options["config"])
    replay.check_geometry(settings)
    settings.nbits == 2024 && settings.seed == 4 || error("payload length or seed changed")
    sha_file(options["config"]) == CONFIG_SHA256 || error("configuration changed")
    receivers = replay.build_paper_receivers(settings)
    code = receivers.code
    graph = replay.paper_graph_evidence(code)
    graph.parity_sha256 == GRAPH_SHA256 || error("LDPC graph changed")
    code.n == 10200 && code.k == 2550 && length(code.check_vars) == 7650 ||
        error("LDPC dimensions changed")
    modem = replay.JadeJcade.Jade.Modulation(; replay.receiver_options(settings.modem)...)
    modem.code = code
    modem.mode === :joint_cz && modem.ldpc_scope === :frame && !modem.sync ||
        error("candidate receiver geometry changed")

    capture_entry = replay.selected_capture(options["data"], 1, support)
    capture_entry.sha256 == CAPTURE_SHA256 || error("Red-1 capture changed")
    capture_data = support.capture_data(capture_entry.path)
    capture = support.capture_from_dict(capture_data; receiver=1, name="red_1")
    lfm_config = settings.config["lfm"]
    geometry = lfm.Geometry(fs=settings.fs,
        chirp_samples=Int(lfm_config["chirp_samples"]),
        guard_samples=Int(lfm_config["guard_samples"]),
        bandwidth=Float64(lfm_config["bandwidth_fraction"]))
    pilot_guard = replay.acquisition_guard(modem, settings, lfm)

    payload_seed, noise_seed = 100040, 10101040
    bits = rand(MersenneTwister(payload_seed), Bool, settings.nbits)
    payload = replay.JadeJcade.modulate(modem, bits, settings.fc, settings.fs)
    transmitted = lfm.wrap(payload, geometry)
    channel_input = support.channel_input(transmitted, capture.fs, settings.fs)
    schedule = support.snapshots(capture, length(channel_input), settings.frames)
    schedule.starts[36] == 3415 || error("capture snapshot changed")
    replayed = support.modem_output(
        support.apply_capture(capture, channel_input; snapshot=schedule.starts[36]),
        capture.fs, settings.fs)
    reference_power = mean(abs2, replayed)
    noise_power = reference_power / 10.0
    noise = sqrt(noise_power) .* randn(MersenneTwister(noise_seed), ComplexF64, length(replayed))
    received = replayed + noise
    acquired = lfm.acquire(received, geometry; fc=settings.fc, pilot_guard)
    acquired.diagnostics.acquired || error("two-LFM acquisition failed")
    actual_hashes = Dict(
        "payload_sha256" => support.sha_payload(bits),
        "transmitted_sha256" => support.sha_signal(transmitted),
        "replayed_sha256" => support.sha_signal(replayed),
        "noise_sha256" => support.sha_signal(noise),
        "received_sha256" => support.sha_signal(received),
        "corrected_sha256" => support.sha_signal(acquired.waveform),
    )
    actual_hashes == EXPECTED_HASHES || error("frozen physical input identity failed: $actual_hashes")
    isapprox(reference_power, 1.6712662512487728; atol=0, rtol=0) || error("reference power changed")
    isapprox(noise_power, 0.16712662512487728; atol=0, rtol=0) || error("noise power changed")

    mkpath(joinpath(output, "inputs")); mkpath(joinpath(output, "truth")); mkpath(joinpath(output, "traces"))
    serialize(joinpath(output, "inputs/acquired_samples.bin"), acquired.waveform)
    serialize(joinpath(output, "truth/transmitted_bits.bin"), bits)
    support.write_json(joinpath(output, "traces/lfm.json"), acquired.diagnostics)
    input_identity = Dict("case_id" => "p05-snr10-red1-h1-f36", "configuration" => "n1024-p05",
        "capture" => 1, "hydrophone" => 1, "snr_db" => 10.0, "frame" => 36,
        "snapshot" => 3415, "payload_seed" => payload_seed, "noise_seed" => noise_seed,
        "payload_bits" => settings.nbits, "reference_power" => reference_power,
        "noise_power" => noise_power, "hashes" => actual_hashes)
    save_toml(joinpath(output, "input_identity.toml"), input_identity)

    candidate.warmup_cccp(; penalty_beta=0.0)
    before = copy(acquired.waveform)
    timed = @timed candidate.decode_rebecca(modem, acquired.waveform, settings.nbits,
        settings.fc, settings.fs; time_limit=120.0)
    acquired.waveform == before || error("REBECCA modified the authenticated input")
    outcome = timed.value
    support.write_json(joinpath(output, "traces/rebecca.json"), outcome.trace)
    outcome.trace.attempt_id == ATTEMPT_ID && outcome.trace.penalty_beta == 0.0 &&
        outcome.trace.centered_dual === true || error("REBECCA objective identity changed")
    outcome.trace.bp_calls == 0 && outcome.trace.minsum_calls == 0 &&
        outcome.trace.decoder_derivative_calls == 0 &&
        outcome.trace.decoder_audit.bp_calls == 0 || error("forbidden decoder fallback detected")

    usable = outcome.usable_output && outcome.numerical_valid && outcome.payload !== nothing
    errors = usable ? count(outcome.payload .!= bits) : -1
    strict = usable && errors == 0 && outcome.syndrome == 0 &&
        outcome.known_bits_valid && outcome.crc_valid
    status = !outcome.numerical_valid || !outcome.usable_output ? "anchor_numerical_failed" :
        strict ? "anchor_passed" : "anchor_accuracy_failed"
    result = Dict(
        "attempt_id" => ATTEMPT_ID, "status" => status,
        "case_id" => "p05-snr10-red1-h1-f36", "usable_output" => outcome.usable_output,
        "numerical_valid" => outcome.numerical_valid, "solver_status" => string(outcome.status),
        "payload_errors" => errors, "decoded_bits" => usable ? length(bits) : 0,
        "payload_ber" => usable ? errors / length(bits) : "NaN",
        "syndrome" => outcome.syndrome, "known_bits_valid" => outcome.known_bits_valid,
        "crc_valid" => outcome.crc_valid, "strict_accepted" => strict,
        "decode_seconds" => timed.time, "allocated_bytes" => timed.bytes,
        "initial_objective" => outcome.trace.initial_objective,
        "final_objective" => outcome.trace.final_objective,
        "accepted_outer" => outcome.trace.accepted_outer,
        "penalty_beta" => outcome.trace.penalty_beta, "temperature" => outcome.trace.temperature,
        "centered_dual" => outcome.trace.centered_dual,
        "bp_calls" => outcome.trace.bp_calls,
        "expansion_authorized" => false, "ber_curve_authorized" => false,
    )
    save_toml(joinpath(output, "result.toml"), result)
    result
end

function run_after_load(options, replay, candidate, current_hashes, preflight, references, output)
    Base.invokelatest(() -> replay.FFTW.set_num_threads(1))
    runtime_root = realpath(dirname(dirname(pathof(replay.JadeJcade))))
    runtime_root == realpath(ROOT) || error("JadeJcade loaded from another checkout")
    replay.require_clean_revision(options["sonique"], SUPPORT_COMMIT; label="Sonique")
    paper = replay.load_paper_support(options["sonique"])
    Base.invokelatest(run_loaded, options, replay, candidate, paper,
        current_hashes, preflight, references, output)
end

function main(args=ARGS)
    options = parse_arguments(args)
    VERSION == v"1.12.6" && Threads.nthreads() == 1 ||
        error("Julia 1.12.6 and one thread required")
    BLAS.set_num_threads(1)
    output = options["out"]
    ispath(output) && error("refusing to replace existing output: $output")
    mkpath(output)
    current_hashes = Dict(name => sha_file(joinpath(ROOT, name)) for name in SOURCES)
    status, failure, result = "execution_failed", "", Dict{String,Any}()
    try
        preflight = verify_preflight(options["preflight"], current_hashes)
        references = verify_references(options["reference"], options["daria"])
        archive_inputs(output, options, current_hashes, references)
        replay, candidate = load_modules()
        result = Base.invokelatest(run_after_load, options, replay, candidate,
            current_hashes, preflight, references, output)
        status = result["status"]
    catch err
        failure = sprint(showerror, err, catch_backtrace())
    end
    source_unchanged = Dict(name => sha_file(joinpath(ROOT, name)) for name in SOURCES) == current_hashes
    source_unchanged || (status = "source_changed")
    manifest = Dict(
        "attempt_id" => ATTEMPT_ID, "created_utc" => string(now(UTC)),
        "source_root" => ROOT, "source_head" => git_output("rev-parse", "HEAD"),
        "source_status" => git_output("status", "--porcelain=v1", "--untracked-files=all"),
        "source_hashes" => current_hashes, "source_unchanged" => source_unchanged,
        "profile" => Dict("temperature" => 1.0, "penalty_beta" => 0.0,
            "centered_dual" => true, "max_outer" => 80, "max_newton" => 80,
            "max_pcg" => 200, "time_limit_seconds" => 120.0,
            "consistency_tolerance" => 1e-7, "gradient_tolerance" => 1e-8),
        "command" => copy(ARGS), "julia_version" => string(VERSION),
        "julia_threads" => Threads.nthreads(), "blas_threads" => BLAS.get_num_threads(),
        "comparison_policy" => "pinned historical outputs; exact shared CORAL/DARIA corrected samples",
        "truth_policy" => "truth scored only after the single REBECCA call",
        "classification" => "approved descriptive noncausal reopening; no novelty or repair claim",
    )
    save_toml(joinpath(output, "manifest.toml"), manifest)
    artifacts = Dict{String,String}()
    for (directory, _, files) in walkdir(output), name in files
        path = joinpath(directory, name)
        relpath(path, output) == "completion.toml" && continue
        artifacts[relpath(path, output)] = sha_file(path)
    end
    completion = Dict(
        "attempt_id" => ATTEMPT_ID, "status" => status,
        "finished_utc" => string(now(UTC)), "failure" => failure,
        "source_unchanged" => source_unchanged,
        "expansion_authorized" => false, "ber_curve_authorized" => false,
        "result_hashes" => artifacts,
    )
    merge!(completion, Dict("anchor_result" => result))
    save_toml(joinpath(output, "completion.toml"), completion)
    println("REBECCA Red anchor: $status; $output")
    isempty(failure) || println(stderr, failure)
    status == "anchor_passed" ? 0 : 2
end

end


if abspath(PROGRAM_FILE) == @__FILE__
    exit(RunRebeccaRedAnchor.main())
end

