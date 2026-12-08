#!/usr/bin/env julia

module RunRebeccaRedCurveWorker

using Dates
using FFTW
using LinearAlgebra
using Random
using Serialization
using SHA
using Statistics
using TOML

const CORAL_ENV = Dict(
    "JCADE_PARITY_SHAPE" => "product",
    "JCADE_ROOT_SMOOTHING" => "1e-6",
    "JCADE_PARITY_PRECONDITIONER" => "degree_bound",
    "JCADE_PARITY_GRADIENT_MODEL" => "regularized_power",
    "JCADE_PARITY_GRADIENT_REGULARIZATION" => "0.001",
    "JCADE_PARITY_GRADIENT_EXPONENT" => "0.0665",
    "JCADE_PARITY_GRADIENT_MIX" => "1.0",
    "JCADE_PARITY_GRADIENT_SCOPE" => "violated_checks",
    "JCADE_PARITY_GRADIENT_WARMUP_EXPONENT" => "1.0",
    "JCADE_PARITY_GRADIENT_WARMUP_STEPS" => "0",
    "JCADE_PARITY_VERTEX_MARGIN_MIX" => "0.0",
    "JCADE_PARITY_WEIGHT" => "8.0",
    "JCADE_PROJECTED_GRADIENT_STEPS" => "170",
    "JCADE_INITIALIZATION_TEMPERATURES" => "4,1",
    "JCADE_CRC_EARLY_EXIT" => "true",
    "EDGE_BELIEF_ENABLED" => "false",
    "EDGE_GRADIENT_ADAPTER" => "none",
)

sha_file(path) = bytes2hex(open(SHA.sha256, path))
sha_bits(bits) = bytes2hex(SHA.sha256(UInt8.(bits)))

function save_toml(path, value)
    open(path, "w") do io
        TOML.print(io, value; sorted=true)
        flush(io)
        ccall(:fsync, Cint, (Cint,), fd(io)) == 0 ||
            error("fsync failed for $path")
    end
end

function save_serialized(path, value)
    open(path, "w") do io
        serialize(io, value)
        flush(io)
        ccall(:fsync, Cint, (Cint,), fd(io)) == 0 ||
            error("fsync failed for $path")
    end
end

function parse_args(args)
    length(args) == 4 && args[1] == "--campaign" && args[3] == "--worker-index" ||
        error("usage: run_worker.jl --campaign CAMPAIGN_ROOT --worker-index N")
    campaign = realpath(abspath(args[2]))
    worker = tryparse(Int, args[4])
    worker === nothing && error("worker index must be an integer")
    (; campaign, worker)
end

function source_lock_entries(campaign, campaign_record)
    lock_path = joinpath(campaign, campaign_record["paths"]["source_lock"])
    sha_file(lock_path) == campaign_record["provenance"]["frozen_lock_sha256"] ||
        error("frozen source-lock file changed")
    lines = readlines(lock_path)
    first(lines) == "sha256,bytes,relative_path" || error("invalid source-lock header")
    [(; sha256=fields[1], bytes=parse(Int, fields[2]), relative_path=fields[3])
     for line in lines[2:end]
     for fields in (split(line, ','; limit=3),)]
end

function verify_frozen(campaign, entries)
    for entry in entries
        path = joinpath(campaign, "frozen", entry.relative_path)
        isfile(path) || error("frozen file disappeared: $(entry.relative_path)")
        filesize(path) == entry.bytes || error("frozen file size changed: $(entry.relative_path)")
        sha_file(path) == entry.sha256 || error("frozen file changed: $(entry.relative_path)")
    end
    true
end

function load_reference(path)
    lines = readlines(path)
    isempty(lines) && error("empty reference index")
    header = split(first(lines), ',')
    length(unique(header)) == length(header) || error("duplicate reference-index columns")
    result = Dict{String,Dict{String,String}}()
    for line in lines[2:end]
        fields = split(line, ','; keepempty=true)
        length(fields) == length(header) || error("malformed reference-index row")
        row = Dict(header[index] => fields[index] for index in eachindex(header))
        case_id = row["case_id"]
        haskey(result, case_id) && error("duplicate reference case: $case_id")
        result[case_id] = row
    end
    length(result) == 9_024 || error("reference index has $(length(result)) cases")
    result
end

function resolve_dotted(root, dotted)
    value = root
    for name in split(String(dotted), '.')
        symbol = Symbol(name)
        Base.invokelatest(isdefined, value, symbol) ||
            error("decoder module component not found: $name")
        value = Base.invokelatest(getfield, value, symbol)
    end
    value
end

function resolve_decoder_entrypoints(container, decoder)
    candidate = resolve_dotted(container, decoder["module"])
    decode_symbol = Symbol(decoder["symbol"])
    Base.invokelatest(isdefined, candidate, decode_symbol) ||
        error("decoder entrypoint is absent")
    warmup_name = strip(String(get(decoder, "warmup_symbol", "")))
    warmup = if isempty(warmup_name)
        nothing
    else
        warmup_symbol = Symbol(warmup_name)
        Base.invokelatest(isdefined, candidate, warmup_symbol) ||
            error("decoder warm-up entrypoint is absent")
        Base.invokelatest(getfield, candidate, warmup_symbol)
    end
    (; candidate,
       decode=Base.invokelatest(getfield, candidate, decode_symbol),
       warmup)
end

function load_modules(runtime, decoder)
    replay = Module(:RebeccaRedCurveReplay)
    Core.eval(replay, :(include(path::AbstractString) = Base.include(@__MODULE__, path)))
    withenv((key => value for (key, value) in CORAL_ENV)...) do
        Base.include(replay, joinpath(runtime, "experiments", "jade_red12",
            "run_paper_graph.jl"))
    end
    container = Module(:RebeccaRedCurveDecoder)
    Base.include(container, joinpath(runtime, decoder["source_file"]))
    entrypoints = resolve_decoder_entrypoints(container, decoder)
    (; replay, entrypoints...)
end

function load_support_latest(sonique)
    run_file = joinpath(sonique, "research", "jade", "experiments",
        "two_lfm", "run.jl")
    isfile(run_file) || error("frozen replay support not found: $run_file")
    Base.include(Main, run_file)
    campaign = Base.invokelatest(getfield, Main, :TwoLFMCampaign)
    support = Base.invokelatest(getfield, campaign, :R)
    lfm = Base.invokelatest(getfield, campaign, :TwoLFM)
    (; campaign, support, lfm)
end

function cpu_affinity()
    line = only(filter(line -> startswith(line, "Cpus_allowed_list:"),
        readlines("/proc/self/status")))
    strip(split(line, ':'; limit=2)[2])
end

function campaign_hydrophone(campaign_record)
    hydrophone = Int(get(campaign_record["population"], "hydrophone", 1))
    hydrophone in 1:3 || error("campaign hydrophone must be 1, 2, or 3")
    hydrophone
end

function case_identifier(pilot, capture, snr, frame, hydrophone=1)
    "$(pilot)-snr$(lpad(Int(round(snr)), 2, '0'))-red$(capture)-h$(hydrophone)-f$(lpad(frame, 2, '0'))"
end

function case_ordinal(configuration_index, capture, snr_index, frame)
    (((configuration_index - 1) * 4 + (capture - 1)) * 16 + (snr_index - 1)) * 47 + frame
end

function case_directory(campaign, pilot, capture, snr, frame, hydrophone=1)
    joinpath(campaign, "cases", pilot, "red$capture", "h$hydrophone",
        "s$(lpad(Int(round(snr)), 2, '0'))", "f$(lpad(frame, 2, '0'))")
end

function completion_valid(path, expected_case_id=nothing)
    completion_path = joinpath(path, "completion.toml")
    isfile(completion_path) || return false
    completion = try
        TOML.parsefile(completion_path)
    catch
        return false
    end
    completion["atomic_complete"] === true || return false
    expected_case_id === nothing || completion["case_id"] == expected_case_id || return false
    expected_artifacts = Set(("input.toml", "lfm_trace.bin", "trace.bin",
        "payload.bin", "result.toml"))
    Set(String.(keys(completion["artifact_sha256"]))) == expected_artifacts || return false
    for (relative, expected) in completion["artifact_sha256"]
        artifact = joinpath(path, relative)
        isfile(artifact) && sha_file(artifact) == expected || return false
    end
    if expected_case_id !== nothing
        input_record = try
            TOML.parsefile(joinpath(path, "input.toml"))
        catch
            return false
        end
        result = try
            TOML.parsefile(joinpath(path, "result.toml"))
        catch
            return false
        end
        input_record["case_id"] == expected_case_id || return false
        result["case_id"] == expected_case_id || return false
        input_record["reference_match"] === true || return false
    end
    true
end

function property_required(value, name::Symbol)
    hasproperty(value, name) || error("decoder result lacks $name")
    getproperty(value, name)
end

function trace_counter(trace, name::Symbol)
    hasproperty(trace, name) || error("decoder trace lacks $name")
    Int(getproperty(trace, name))
end

trace_value_matches(actual, expected) =
    actual isa Symbol && expected isa AbstractString ? string(actual) == expected :
    actual == expected

function verify_trace_contract(trace, decoder_contract)
    contract = get(decoder_contract, "trace_contract", Dict{String,Any}())
    required = get(contract, "required_trace", Dict{String,Any}())
    for (name, expected) in required
        actual = property_required(trace, Symbol(name))
        trace_value_matches(actual, expected) || error(
            "decoder trace contract failure for $name: $actual != $expected")
    end
    accepted = get(contract, "required_accepted_record", Dict{String,Any}())
    isempty(accepted) && return true
    records = property_required(trace, :records)
    for record in records
        Bool(property_required(record, :accepted)) || continue
        update = property_required(record, :update)
        if get(accepted, "check_messages_equal_edges", false) === true
            sweep = property_required(update, :sweep)
            Int(property_required(sweep, :check_messages)) ==
                Int(property_required(trace, :edges)) ||
                error("accepted sweep did not visit every retained edge")
        end
        if get(accepted, "channel_accepted", false) === true
            channel = property_required(update, :channel)
            channel !== nothing && Bool(property_required(channel, :accepted)) ||
                error("accepted outer record lacks an accepted channel update")
        end
    end
    true
end

function compare_identity(actual, reference, case_id)
    for (field, value) in pairs(actual)
        expected = reference[String(field)]
        string(value) == expected || error(
            "physical identity failure at $case_id for $field: $(value) != $expected")
    end
    true
end

function fresh_modem(replay, settings, code)
    options = replay.receiver_options(settings.modem)
    modem = replay.JadeJcade.Jade.Modulation(; options...)
    modem.code = code
    modem.receiver_trace = nothing
    modem
end

function full_generated_warmup(campaign, worker, campaign_record, modules, paper)
    replay = modules.replay
    support, lfm = paper.support, paper.lfm
    decoder_contract = campaign_record["decoder"]
    sonique = joinpath(campaign, campaign_record["paths"]["frozen_sonique"])
    config_path = joinpath(sonique, "research", "jade", "experiments",
        "two_lfm", "configs", "n1024-p05.toml")
    settings = support.read_configuration(config_path)
    replay.check_geometry(settings)
    receivers = replay.build_paper_receivers(settings)
    code = receivers.code
    modem = fresh_modem(replay, settings, code)
    lfm_config = settings.config["lfm"]
    geometry = lfm.Geometry(fs=settings.fs,
        chirp_samples=Int(lfm_config["chirp_samples"]),
        guard_samples=Int(lfm_config["guard_samples"]),
        bandwidth=Float64(lfm_config["bandwidth_fraction"]))
    pilot_guard = replay.acquisition_guard(modem, settings, lfm)
    seed = settings.seed + 77_700 + worker
    bits = rand(MersenneTwister(seed), Bool, settings.nbits)
    payload = replay.JadeJcade.modulate(modem, bits, settings.fc, settings.fs)
    transmitted = lfm.wrap(payload, geometry)
    acquired = lfm.acquire([zeros(ComplexF64, 40); transmitted;
        zeros(ComplexF64, 256)], geometry; fc=settings.fc, pilot_guard)
    acquired.diagnostics.acquired || error("generated full warm-up acquisition failed")
    before = copy(acquired.waveform)
    GC.gc(true)
    timed = @timed Base.invokelatest(modules.decode, modem, acquired.waveform,
        settings.nbits, settings.fc, settings.fs;
        time_limit=Float64(decoder_contract["time_limit_seconds"]))
    acquired.waveform == before || error("decoder modified generated warm-up input")
    outcome = timed.value
    trace = property_required(outcome, :trace)
    String(property_required(trace, :attempt_id)) == decoder_contract["attempt_id"] ||
        error("generated warm-up trace attempt ID changed")
    Bool(property_required(outcome, :numerical_valid)) &&
        Bool(property_required(outcome, :usable_output)) &&
        Int(property_required(outcome, :syndrome)) == 0 &&
        Bool(property_required(outcome, :known_bits_valid)) &&
        Bool(property_required(outcome, :crc_valid)) ||
        error("selected decoder failed generated full warm-up certificate")
    for name in ("bp_calls", "minsum_calls", "decoder_derivative_calls")
        count = trace_counter(trace, Symbol(name))
        count <= Int(decoder_contract["max_$(name)"]) ||
            error("generated warm-up exceeds frozen $name maximum")
    end
    verify_trace_contract(trace, decoder_contract)
    trace_path = joinpath(campaign, "logs", "worker-$(lpad(worker, 2, '0'))-warmup-trace.bin")
    payload_path = joinpath(campaign, "logs", "worker-$(lpad(worker, 2, '0'))-warmup-payload.bin")
    save_serialized(trace_path, trace)
    save_serialized(payload_path, property_required(outcome, :payload))
    receipt = Dict(
        "kind" => "generated compilation warm-up; not a scientific case",
        "worker_index" => worker,
        "seed" => seed,
        "decode_seconds" => timed.time,
        "allocated_bytes" => timed.bytes,
        "trace_sha256" => sha_file(trace_path),
        "payload_artifact_sha256" => sha_file(payload_path),
        "finished_utc" => string(now(UTC)),
    )
    save_toml(joinpath(campaign, "logs",
        "worker-$(lpad(worker, 2, '0'))-warmup.toml"), receipt)
    receipt
end

function write_case(campaign, worker, modules, decoder_contract, settings, code,
        graph_sha256, waveform, bits, input_record, lfm_diagnostics, final_path)
    parent = dirname(final_path)
    mkpath(parent)
    staging = joinpath(parent,
        ".staging-$(basename(final_path))-w$(worker)-p$(getpid())-$(time_ns())")
    ispath(staging) && error("staging collision: $staging")
    mkpath(staging)
    save_toml(joinpath(staging, "input.toml"), input_record)
    save_serialized(joinpath(staging, "lfm_trace.bin"), lfm_diagnostics)

    status = "decoder_exception"
    failure = ""
    outcome = nothing
    timed = nothing
    before = copy(waveform)
    try
        modem = fresh_modem(modules.replay, settings, code)
        GC.gc(true)
        timed = @timed Base.invokelatest(modules.decode, modem, waveform,
            settings.nbits, settings.fc, settings.fs;
            time_limit=Float64(decoder_contract["time_limit_seconds"]))
        waveform == before || error("decoder modified authenticated input")
        outcome = timed.value
        status = "decoded"
    catch err
        failure = sprint(showerror, err, catch_backtrace())
    end

    trace = outcome === nothing ? nothing : property_required(outcome, :trace)
    payload = outcome === nothing ? nothing : property_required(outcome, :payload)
    save_serialized(joinpath(staging, "trace.bin"), trace)
    save_serialized(joinpath(staging, "payload.bin"), payload)

    audit_failure = ""
    counters = Dict("bp_calls" => -1, "minsum_calls" => -1,
        "decoder_derivative_calls" => -1)
    if outcome !== nothing
        try
            String(property_required(trace, :attempt_id)) == decoder_contract["attempt_id"] ||
                error("decoder trace attempt ID changed")
            for name in keys(counters)
                counters[name] = trace_counter(trace, Symbol(name))
                maximum = Int(decoder_contract["max_$(name)"])
                counters[name] <= maximum || error(
                    "$name=$(counters[name]) exceeds frozen maximum $maximum")
            end
            verify_trace_contract(trace, decoder_contract)
        catch err
            audit_failure = sprint(showerror, err, catch_backtrace())
            status = "audit_failed"
        end
    end

    execution_succeeded = outcome !== nothing
    audit_passed = execution_succeeded && isempty(audit_failure)
    numerical_valid = execution_succeeded && Bool(property_required(outcome, :numerical_valid))
    usable_output = execution_succeeded && Bool(property_required(outcome, :usable_output))
    syndrome = outcome === nothing ? -1 : Int(property_required(outcome, :syndrome))
    known_bits_valid = outcome !== nothing && Bool(property_required(outcome, :known_bits_valid))
    crc_valid = outcome !== nothing && Bool(property_required(outcome, :crc_valid))
    payload_returned = payload !== nothing && length(payload) == length(bits)
    raw_errors = payload_returned ? count(payload .!= bits) : -1
    certificate_valid = syndrome == 0 && known_bits_valid && crc_valid
    # BER measures every complete, numerically usable decoder output.  Parity,
    # known-bit, and CRC certificates are packet-level metrics, not a filter on
    # the BER population.
    ber_eligible = execution_succeeded && audit_passed && numerical_valid &&
        usable_output && payload_returned
    strict_accepted = ber_eligible && certificate_valid && raw_errors == 0
    status = status == "decoded" && !ber_eligible ? "decoder_ineligible" : status
    result = Dict{String,Any}(
        "case_id" => input_record["case_id"],
        "status" => status,
        "failure" => failure,
        "audit_failure" => audit_failure,
        "decoder_attempt_id" => decoder_contract["attempt_id"],
        "decoder_status" => outcome === nothing ? "exception" : string(property_required(outcome, :status)),
        "execution_succeeded" => execution_succeeded,
        "audit_passed" => audit_passed,
        "numerical_valid" => numerical_valid,
        "usable_output" => usable_output,
        "payload_returned" => payload_returned,
        "certificate_valid" => certificate_valid,
        "ber_eligible" => ber_eligible,
        "strict_accepted" => strict_accepted,
        "payload_errors" => raw_errors,
        "decoded_bits" => payload_returned ? length(bits) : 0,
        "syndrome" => syndrome,
        "known_bits_valid" => known_bits_valid,
        "crc_valid" => crc_valid,
        "decode_seconds" => timed === nothing ? -1.0 : timed.time,
        "allocated_bytes" => timed === nothing ? -1 : timed.bytes,
        "gc_seconds" => timed === nothing ? -1.0 : timed.gctime,
        "compile_seconds" => timed === nothing ? -1.0 : timed.compile_time,
        "payload_output_sha256" => payload_returned ? sha_bits(payload) : "",
        "graph_sha256" => graph_sha256,
        "bp_calls" => counters["bp_calls"],
        "minsum_calls" => counters["minsum_calls"],
        "decoder_derivative_calls" => counters["decoder_derivative_calls"],
        "completed_utc" => string(now(UTC)),
    )
    save_toml(joinpath(staging, "result.toml"), result)
    artifacts = Dict(
        name => sha_file(joinpath(staging, name))
        for name in ("input.toml", "lfm_trace.bin", "trace.bin", "payload.bin", "result.toml")
    )
    completion = Dict(
        "schema_version" => 1,
        "case_id" => input_record["case_id"],
        "status" => status,
        "atomic_complete" => true,
        "worker_index" => worker,
        "artifact_sha256" => artifacts,
        "finished_utc" => string(now(UTC)),
    )
    save_toml(joinpath(staging, "completion.toml"), completion)
    ispath(final_path) && error("case path appeared during execution: $final_path")
    mv(staging, final_path)
    completion_valid(final_path, input_record["case_id"]) ||
        error("atomic case verification failed: $final_path")
    result
end

function run_loaded(campaign, worker, campaign_record, entries, reference,
        modules, paper, affinity)
    replay = modules.replay
    support, lfm = paper.support, paper.lfm
    population = campaign_record["population"]
    decoder_contract = campaign_record["decoder"]
    workers = Int(campaign_record["execution"]["workers"])
    configurations = String.(population["configurations"])
    captures = Int.(population["captures"])
    snrs = Float64.(population["snr_db"])
    frames = Int.(population["frames"])
    hydrophone = campaign_hydrophone(campaign_record)
    data_root = campaign_record["paths"]["data_root"]
    sonique = joinpath(campaign, campaign_record["paths"]["frozen_sonique"])

    if modules.warmup !== nothing
        Base.invokelatest(modules.warmup;
            penalty_beta=0.0,
            belief_solver=Symbol(decoder_contract["warmup_solver"]),
            belief_inner_limit=Int(decoder_contract["warmup_inner_limit"]))
    end
    full_generated_warmup(campaign, worker, campaign_record, modules, paper)

    attempted = 0
    skipped = 0
    completed = 0
    for (configuration_index, configuration) in enumerate(configurations)
        pilot = replace(configuration, "n1024-" => "")
        config_path = joinpath(sonique, "research", "jade", "experiments",
            "two_lfm", "configs", "$configuration.toml")
        settings = support.read_configuration(config_path)
        replay.check_geometry(settings)
        support.sha_file(config_path) == replay.FOUR_CONFIG_SHA256[basename(config_path)] ||
            error("configuration hash changed: $configuration")
        receivers = replay.build_paper_receivers(settings)
        code = receivers.code
        graph = replay.paper_graph_evidence(code)
        base_modem = receivers.jade
        lfm_config = settings.config["lfm"]
        geometry = lfm.Geometry(fs=settings.fs,
            chirp_samples=Int(lfm_config["chirp_samples"]),
            guard_samples=Int(lfm_config["guard_samples"]),
            bandwidth=Float64(lfm_config["bandwidth_fraction"]))
        pilot_guard = replay.acquisition_guard(base_modem, settings, lfm)

        for capture_id in captures
            capture_entry = replay.selected_capture(data_root, capture_id, support)
            capture_data = support.capture_data(capture_entry.path)
            capture = support.capture_from_dict(capture_data;
                receiver=hydrophone, name="red_$capture_id")
            warm_bits = falses(settings.nbits)
            warm_payload = replay.JadeJcade.modulate(base_modem, warm_bits,
                settings.fc, settings.fs)
            warm_tx = lfm.wrap(warm_payload, geometry)
            channel_samples = length(support.channel_input(
                warm_tx, capture.fs, settings.fs))
            schedule = support.snapshots(capture, channel_samples, settings.frames)

            for frame in frames
                assigned_snrs = [(snr_index, snr) for (snr_index, snr) in enumerate(snrs)
                    if mod(case_ordinal(configuration_index, capture_id, snr_index, frame) - 1,
                        workers) + 1 == worker]
                isempty(assigned_snrs) && continue
                payload_seed = replay.gate_payload_seed(settings.seed, capture_id, frame)
                noise_seed = replay.gate_noise_seed(
                    settings.seed, capture_id, hydrophone, frame)
                bits = rand(MersenneTwister(payload_seed), Bool, settings.nbits)
                payload = replay.JadeJcade.modulate(base_modem, bits,
                    settings.fc, settings.fs)
                transmitted = lfm.wrap(payload, geometry)
                channel_input = support.channel_input(transmitted, capture.fs, settings.fs)
                guarded = support.apply_capture(capture, channel_input;
                    snapshot=schedule.starts[frame])
                replayed = support.modem_output(guarded, capture.fs, settings.fs)
                reference_power = mean(abs2, replayed)
                isfinite(reference_power) && reference_power > 0 ||
                    error("invalid replay power")
                unit_noise = randn(MersenneTwister(noise_seed), ComplexF64,
                    length(replayed))

                for (snr_index, snr) in assigned_snrs
                    case_id = case_identifier(
                        pilot, capture_id, snr, frame, hydrophone)
                    final_path = case_directory(
                        campaign, pilot, capture_id, snr, frame, hydrophone)
                    if ispath(final_path)
                        completion_valid(final_path, case_id) || error(
                            "existing case is not a valid atomic result: $final_path")
                        skipped += 1
                        continue
                    end
                    attempted += 1
                    noise_power = reference_power / 10^(snr / 10)
                    noise = sqrt(noise_power) .* unit_noise
                    received = replayed + noise
                    acquired = lfm.acquire(received, geometry;
                        fc=settings.fc, pilot_guard)
                    acquired.diagnostics.acquired || error(
                        "two-arrival acquisition failed before decoder at $case_id")
                    expected = reference[case_id]
                    actual = (
                        snapshot=schedule.starts[frame],
                        payload_seed,
                        noise_seed,
                        payload_bits=settings.nbits,
                        payload_sha256=support.sha_payload(bits),
                        transmitted_sha256=support.sha_signal(transmitted),
                        replayed_sha256=support.sha_signal(replayed),
                        noise_sha256=support.sha_signal(noise),
                        received_sha256=support.sha_signal(received),
                        corrected_sha256=support.sha_signal(acquired.waveform),
                    )
                    compare_identity(actual, expected, case_id)
                    capture_entry.sha256 == expected["capture_sha256"] || error(
                        "capture hash mismatch at $case_id")
                    input_record = Dict{String,Any}(
                        "case_id" => case_id,
                        "configuration" => configuration,
                        "pilot_id" => pilot,
                        "capture" => capture_id,
                        "hydrophone" => hydrophone,
                        "snr_db" => snr,
                        "frame" => frame,
                        "snapshot" => schedule.starts[frame],
                        "payload_seed" => payload_seed,
                        "noise_seed" => noise_seed,
                        "payload_bits" => settings.nbits,
                        "capture_sha256" => capture_entry.sha256,
                        "payload_sha256" => actual.payload_sha256,
                        "transmitted_sha256" => actual.transmitted_sha256,
                        "replayed_sha256" => actual.replayed_sha256,
                        "noise_sha256" => actual.noise_sha256,
                        "received_sha256" => actual.received_sha256,
                        "corrected_sha256" => actual.corrected_sha256,
                        "reference_power" => reference_power,
                        "noise_power" => noise_power,
                        "graph_sha256" => graph.parity_sha256,
                        "reference_match" => true,
                        "worker_index" => worker,
                        "cpu_affinity" => affinity,
                    )
                    result = write_case(campaign, worker, modules,
                        decoder_contract, settings, code, graph.parity_sha256,
                        acquired.waveform, bits, input_record,
                        acquired.diagnostics, final_path)
                    completed += 1
                    println("worker=$worker case=$case_id status=$(result["status"]) " *
                        "new=$completed skipped=$skipped")
                    flush(stdout)
                end
            end
        end
    end
    verify_frozen(campaign, entries)
    worker_result = Dict(
        "worker_index" => worker,
        "workers" => workers,
        "attempted" => attempted,
        "completed" => completed,
        "skipped" => skipped,
        "cpu_affinity" => affinity,
        "status" => "finished",
        "finished_utc" => string(now(UTC)),
    )
    save_toml(joinpath(campaign, "logs", "worker-$(lpad(worker, 2, '0'))-completion.toml"),
        worker_result)
    worker_result
end

function main(args=ARGS)
    parsed = parse_args(args)
    VERSION == v"1.12.6" || error("campaign requires Julia 1.12.6")
    Threads.nthreads() == 1 || error("worker requires one Julia thread")
    for name in (
        "JULIA_NUM_THREADS", "OPENBLAS_NUM_THREADS", "OMP_NUM_THREADS",
        "MKL_NUM_THREADS", "BLIS_NUM_THREADS", "GOTO_NUM_THREADS",
        "VECLIB_MAXIMUM_THREADS", "NUMEXPR_NUM_THREADS", "FFTW_NUM_THREADS",
    )
        get(ENV, name, "") == "1" || error("$name must be 1")
    end
    get(ENV, "OMP_DYNAMIC", "") == "FALSE" || error("OMP_DYNAMIC must be FALSE")
    get(ENV, "MKL_DYNAMIC", "") == "FALSE" || error("MKL_DYNAMIC must be FALSE")
    BLAS.set_num_threads(1)
    FFTW.set_num_threads(1)
    campaign_record = TOML.parsefile(joinpath(parsed.campaign, "campaign.toml"))
    campaign_record["status"] == "prepared" || error("campaign is not prepared")
    workers = Int(campaign_record["execution"]["workers"])
    1 <= parsed.worker <= workers || error("worker index outside 1:$workers")
    affinity = cpu_affinity()
    occursin(r"^\d+$", affinity) || error(
        "worker must be pinned to one logical CPU, found affinity $affinity")
    entries = source_lock_entries(parsed.campaign, campaign_record)
    verify_frozen(parsed.campaign, entries)
    reference_path = joinpath(parsed.campaign,
        campaign_record["paths"]["reference_index"])
    sha_file(reference_path) == campaign_record["provenance"]["reference_index_sha256"] ||
        error("reference index changed")
    reference = load_reference(reference_path)
    hydrophone = campaign_hydrophone(campaign_record)
    all(occursin("-h$(hydrophone)-", identifier) for identifier in keys(reference)) ||
        error("reference index differs from campaign hydrophone")
    runtime = joinpath(parsed.campaign, campaign_record["paths"]["frozen_runtime"])
    environment = joinpath(parsed.campaign,
        campaign_record["paths"]["frozen_environment"])
    realpath(dirname(Base.active_project())) == realpath(environment) || error(
        "worker must use the frozen campaign environment")
    modules = load_modules(runtime, campaign_record["decoder"])
    sonique = joinpath(parsed.campaign, campaign_record["paths"]["frozen_sonique"])
    paper = load_support_latest(sonique)
    result = Base.invokelatest(run_loaded, parsed.campaign, parsed.worker,
        campaign_record, entries, reference, modules, paper, affinity)
    println("worker $(parsed.worker) finished: $(result["completed"]) new cases")
    0
end

end

if abspath(PROGRAM_FILE) == @__FILE__
    exit(RunRebeccaRedCurveWorker.main())
end

