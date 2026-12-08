#!/usr/bin/env julia

module RunRebeccaFastFullRedCurveWorker

using Dates
using FFTW
using LinearAlgebra
using Random
using Serialization
using SHA
using Statistics
using TOML

# Keep the established 9,024-case identity, atomic-output, and resume helpers
# authoritative.  This worker overrides only the receiver boundary that is
# different for FIX-FAST-FULLC-01.
include(joinpath(@__DIR__, "..", "rebecca_red_curve_001", "run_worker.jl"))
const Generic = RunRebeccaRedCurveWorker

const RECEIVER_ATTEMPT_ID = "FIX-FAST-FULLC-01"
const CAMPAIGN_ATTEMPT_ID = "REBECCA-FAST-FULL-RED-CURVE-001"
const RECEIVER_SOURCE_SHA256 =
    "037f55eb0d5b610a768730beeb2d1241c036a6e3898a432f160f6aa784baa990"
const CHANNEL_SHAPE = (3, 1024, 5)
const CHANNEL_KKT_TOLERANCE = 1e-10
const REGISTERED = Dict(
    "p025" => (configuration="n1024-p025", payload_bits=2_284,
                pilots_per_symbol=25, fixed_bits=250),
    "p05" => (configuration="n1024-p05", payload_bits=2_024,
               pilots_per_symbol=51, fixed_bits=510),
    "p15" => (configuration="n1024-p15", payload_bits=1_004,
               pilots_per_symbol=153, fixed_bits=1_530),
)

field_required(value, name::Symbol) = Generic.property_required(value, name)

function campaign_attempt_id(campaign_record)
    attempt = String(campaign_record["attempt_id"])
    hydrophone = Generic.campaign_hydrophone(campaign_record)
    matched = match(
        r"^REBECCA-FAST-FULL-RED(?:-H([123]))?-CURVE-[0-9]{3}$", attempt)
    matched === nothing && error("invalid campaign attempt ID")
    encoded = matched.captures[1]
    if hydrophone == 1
        (encoded === nothing || encoded == "1") ||
            error("campaign attempt ID differs from hydrophone")
    else
        encoded == string(hydrophone) ||
            error("campaign attempt ID differs from hydrophone")
    end
    attempt
end

function field_required(value::AbstractDict, name::Symbol)
    haskey(value, name) && return value[name]
    haskey(value, String(name)) && return value[String(name)]
    error("required field `$name` is absent")
end

function nested_value(value, dotted::AbstractString)
    result = value
    for component in split(dotted, '.')
        result = field_required(result, Symbol(component))
    end
    result
end

function numeric_values_finite(value)
    value isa Number && return isfinite(value)
    value isa AbstractArray && return all(numeric_values_finite, value)
    value isa Tuple && return all(numeric_values_finite, value)
    value isa NamedTuple && return all(numeric_values_finite, values(value))
    value isa AbstractDict && return all(numeric_values_finite, values(value))
    true
end

function load_modules(runtime, decoder)
    loaded = Generic.load_modules(runtime, decoder)
    prepare_symbol = Symbol(decoder["prepare_symbol"])
    Base.invokelatest(isdefined, loaded.candidate, prepare_symbol) ||
        error("receiver preparation entrypoint is absent")
    scrub_symbol = Symbol(decoder["scrub_symbol"])
    Base.invokelatest(isdefined, loaded.candidate, scrub_symbol) ||
        error("receiver scrub-audit entrypoint is absent")
    (; loaded...,
       prepare=Base.invokelatest(getfield, loaded.candidate, prepare_symbol),
       scrub=Base.invokelatest(getfield, loaded.candidate, scrub_symbol))
end

function kkt_gate(update, label)
    Bool(field_required(update, :stationarity_passed)) ||
        error("$label stationarity failed")
    relative = Float64(field_required(update, :maximum_relative_kkt))
    isfinite(relative) && relative <= CHANNEL_KKT_TOLERANCE ||
        error("$label relative KKT $relative exceeds $CHANNEL_KKT_TOLERANCE")
    Bool(field_required(update, :conditional_exact)) ||
        error("$label is not conditionally exact")
    Bool(field_required(update, :coupled)) ||
        error("$label is not coupled")
    true
end

function verify_mechanism(trace, decoder_contract, input_record)
    Generic.verify_trace_contract(trace, decoder_contract)
    nested = get(get(decoder_contract, "trace_contract", Dict{String,Any}()),
                 "required_nested", Dict{String,Any}())
    for (path, expected) in nested
        actual = nested_value(trace, path)
        Generic.trace_value_matches(actual, expected) || error(
            "nested trace contract failure for $path: $actual != $expected")
    end

    pilot = String(input_record["pilot_id"])
    spec = REGISTERED[pilot]
    string(field_required(trace, :registered_configuration)) == pilot ||
        error("registered configuration differs from $pilot")
    Int(field_required(trace, :registered_payload_bits)) == spec.payload_bits ||
        error("registered payload-bit count changed")
    Int(field_required(trace, :registered_pilots_per_symbol)) ==
        spec.pilots_per_symbol || error("registered pilot count changed")
    Int(field_required(trace, :registered_fixed_coordinate_count)) ==
        spec.fixed_bits || error("registered fixed-coordinate count changed")
    Tuple(Int.(collect(field_required(trace, :channel_shape)))) == CHANNEL_SHAPE ||
        error("full-C channel shape changed")
    Int(field_required(trace, :channel_parameter_count)) == prod(CHANNEL_SHAPE) ||
        error("full-C channel-parameter count changed")
    Int(field_required(trace, :fixed_coordinate_count)) == spec.fixed_bits ||
        error("fixed-coordinate count changed")
    Float64(field_required(trace, :noise_power)) ==
        Float64(input_record["noise_power"]) ||
        error("receiver did not receive the exact replay noise_power")

    sweeps = Int(field_required(trace, :normalized_minsum_sweeps))
    first_sweeps = Int(field_required(trace, :first_pass_sweeps))
    second_sweeps = Int(field_required(trace, :second_pass_sweeps))
    sweeps == first_sweeps + second_sweeps ||
        error("normalized-min-sum sweep accounting changed")
    1 <= sweeps <= 6 || error("normalized-min-sum sweeps=$sweeps")
    for name in (:syndrome_history, :known_bits_history, :crc_history,
                 :certificate_history, :posterior_rms_history,
                 :message_change_history)
        length(field_required(trace, name)) == sweeps ||
            error("$name length differs from sweep count")
    end

    kkt_gate(field_required(trace, :first_channel_update),
             "first channel update")
    kkt_gate(field_required(trace, :second_channel_update),
             "second channel update")
    numeric_values_finite(field_required(trace, :prior_records)) ||
        error("nonfinite temporal-prior record")
    noises = Float64.(collect(field_required(trace, :pilot_noise_variances)))
    !isempty(noises) && all(value -> isfinite(value) && value > 0, noises) ||
        error("pilot-derived noise variances are not finite and positive")
    precisions = Float64.(collect(field_required(trace, :prior_precision)))
    !isempty(precisions) && all(value -> isfinite(value) && value > 0, precisions) ||
        error("temporal precisions are not finite and positive")
    for name in (:first_weight_min, :first_weight_mean,
                 :second_weight_min, :second_weight_mean)
        value = Float64(field_required(trace, name))
        isfinite(value) && 0 < value <= 1 ||
            error("$name=$value is outside (0,1]")
    end
    decoder = field_required(trace, :decoder_audit)
    Int(field_required(decoder, :bp_calls)) == 0 ||
        error("external BP entry point was called")
    Int(field_required(decoder, :minsum_calls)) == 0 ||
        error("external min-sum entry point was called")
    Int(field_required(decoder, :decoder_derivative_calls)) == 0 ||
        error("decoder derivative was called")
    all(iszero, values(field_required(decoder, :work))) ||
        error("external decoder work is nonzero")
    numeric_values_finite(field_required(trace, :audit)) ||
        error("nonfinite nested mechanism audit")
    true
end

function configuration_context(campaign, campaign_record, modules, paper,
                               configuration)
    replay = modules.replay
    support, lfm = paper.support, paper.lfm
    sonique = joinpath(campaign, campaign_record["paths"]["frozen_sonique"])
    config_path = joinpath(sonique, "research", "jade", "experiments",
        "two_lfm", "configs", "$configuration.toml")
    settings = support.read_configuration(config_path)
    replay.check_geometry(settings)
    support.sha_file(config_path) == replay.FOUR_CONFIG_SHA256[basename(config_path)] ||
        error("configuration hash changed: $configuration")
    receivers = replay.build_paper_receivers(settings)
    code = receivers.code
    graph = replay.paper_graph_evidence(code)
    plan = Base.invokelatest(modules.prepare, receivers.jade, settings.nbits,
        settings.fc, settings.fs)
    isempty(Base.invokelatest(modules.scrub, plan)) ||
        error("newly prepared plan retained dynamic state")
    pilot = replace(configuration, "n1024-" => "")
    spec = REGISTERED[pilot]
    plan.payload_length == spec.payload_bits ||
        error("prepared plan payload changed for $configuration")
    lfm_config = settings.config["lfm"]
    geometry = lfm.Geometry(fs=settings.fs,
        chirp_samples=Int(lfm_config["chirp_samples"]),
        guard_samples=Int(lfm_config["guard_samples"]),
        bandwidth=Float64(lfm_config["bandwidth_fraction"]))
    pilot_guard = replay.acquisition_guard(receivers.jade, settings, lfm)
    (; configuration, pilot, settings, receivers, code, graph, plan, geometry,
       pilot_guard)
end

function capture_context(campaign_record, modules, paper, context, capture_id)
    replay = modules.replay
    support, lfm = paper.support, paper.lfm
    data_root = campaign_record["paths"]["data_root"]
    hydrophone = Generic.campaign_hydrophone(campaign_record)
    capture_entry = replay.selected_capture(data_root, capture_id, support)
    capture_data = support.capture_data(capture_entry.path)
    capture = support.capture_from_dict(capture_data;
        receiver=hydrophone, name="red_$capture_id")
    warm_bits = falses(context.settings.nbits)
    warm_payload = replay.JadeJcade.modulate(context.receivers.jade, warm_bits,
        context.settings.fc, context.settings.fs)
    warm_tx = lfm.wrap(warm_payload, context.geometry)
    channel_samples = length(support.channel_input(
        warm_tx, capture.fs, context.settings.fs))
    schedule = support.snapshots(capture, channel_samples,
        context.settings.frames)
    (; capture_id, capture_entry, capture, schedule, hydrophone)
end

function reconstruct_frame(modules, paper, context, capture, reference,
                           snr, frame)
    replay = modules.replay
    support, lfm = paper.support, paper.lfm
    settings = context.settings
    hydrophone = capture.hydrophone
    payload_seed = replay.gate_payload_seed(
        settings.seed, capture.capture_id, frame)
    noise_seed = replay.gate_noise_seed(
        settings.seed, capture.capture_id, hydrophone, frame)
    bits = rand(MersenneTwister(payload_seed), Bool, settings.nbits)
    payload = replay.JadeJcade.modulate(context.receivers.jade, bits,
        settings.fc, settings.fs)
    transmitted = lfm.wrap(payload, context.geometry)
    channel_input = support.channel_input(
        transmitted, capture.capture.fs, settings.fs)
    guarded = support.apply_capture(capture.capture, channel_input;
        snapshot=capture.schedule.starts[frame])
    replayed = support.modem_output(guarded, capture.capture.fs, settings.fs)
    reference_power = mean(abs2, replayed)
    isfinite(reference_power) && reference_power > 0 ||
        error("invalid replay power")
    unit_noise = randn(MersenneTwister(noise_seed), ComplexF64,
        length(replayed))
    noise_power = reference_power / 10.0^(Float64(snr) / 10.0)
    noise = sqrt(noise_power) .* unit_noise
    received = replayed + noise
    acquired = lfm.acquire(received, context.geometry;
        fc=settings.fc, pilot_guard=context.pilot_guard)
    acquired.diagnostics.acquired || error(
        "two-arrival acquisition failed before decoder")
    case_id = Generic.case_identifier(
        context.pilot, capture.capture_id, snr, frame, hydrophone)
    expected = reference[case_id]
    actual = (
        snapshot=capture.schedule.starts[frame], payload_seed, noise_seed,
        payload_bits=settings.nbits,
        payload_sha256=support.sha_payload(bits),
        transmitted_sha256=support.sha_signal(transmitted),
        replayed_sha256=support.sha_signal(replayed),
        noise_sha256=support.sha_signal(noise),
        received_sha256=support.sha_signal(received),
        corrected_sha256=support.sha_signal(acquired.waveform),
    )
    Generic.compare_identity(actual, expected, case_id)
    capture.capture_entry.sha256 == expected["capture_sha256"] ||
        error("capture hash mismatch at $case_id")
    input_record = Dict{String,Any}(
        "case_id" => case_id,
        "configuration" => context.configuration,
        "pilot_id" => context.pilot,
        "capture" => capture.capture_id,
        "hydrophone" => hydrophone,
        "snr_db" => Float64(snr),
        "frame" => frame,
        "snapshot" => actual.snapshot,
        "payload_seed" => payload_seed,
        "noise_seed" => noise_seed,
        "payload_bits" => settings.nbits,
        "capture_sha256" => capture.capture_entry.sha256,
        "payload_sha256" => actual.payload_sha256,
        "transmitted_sha256" => actual.transmitted_sha256,
        "replayed_sha256" => actual.replayed_sha256,
        "noise_sha256" => actual.noise_sha256,
        "received_sha256" => actual.received_sha256,
        "corrected_sha256" => actual.corrected_sha256,
        "reference_power" => reference_power,
        "noise_power" => noise_power,
        "graph_sha256" => context.graph.parity_sha256,
        "reference_match" => true,
    )
    (; case_id, bits, waveform=acquired.waveform,
       diagnostics=acquired.diagnostics, input_record, noise_power)
end

function warm_authenticated_case(campaign, worker, modules, decoder_contract,
                                 context, case)
    before = copy(case.waveform)
    GC.gc(true)
    timed = @timed Base.invokelatest(modules.decode, context.plan, case.waveform;
        noise_power=case.noise_power,
        time_limit=Float64(decoder_contract["time_limit_seconds"]))
    case.waveform == before || error("warm-up modified authenticated input")
    outcome = timed.value
    Bool(field_required(outcome, :numerical_valid)) &&
        Bool(field_required(outcome, :usable_output)) ||
        error("authenticated worker warm-up was not numerically usable")
    trace = field_required(outcome, :trace)
    verify_mechanism(trace, decoder_contract, case.input_record)
    isempty(Base.invokelatest(modules.scrub, context.plan)) ||
        error("persistent plan retained warm-up frame state")
    prefix = "worker-$(lpad(worker, 2, '0'))-$(context.pilot)-warmup"
    trace_path = joinpath(campaign, "logs", "$prefix-trace.bin")
    payload_path = joinpath(campaign, "logs", "$prefix-payload.bin")
    Generic.save_serialized(trace_path, trace)
    Generic.save_serialized(payload_path, field_required(outcome, :payload))
    Generic.save_toml(joinpath(campaign, "logs", "$prefix.toml"), Dict(
        "kind" => "authenticated compilation warm-up; not a scientific case",
        "case_id" => case.case_id,
        "truth_scored" => false,
        "decode_seconds" => timed.time,
        "allocated_bytes" => timed.bytes,
        "trace_sha256" => Generic.sha_file(trace_path),
        "payload_artifact_sha256" => Generic.sha_file(payload_path),
        "finished_utc" => string(now(UTC)),
    ))
    true
end

function write_case(campaign, worker, modules, decoder_contract, context,
                    case, final_path, affinity, campaign_attempt)
    parent = dirname(final_path)
    mkpath(parent)
    staging = joinpath(parent,
        ".staging-$(basename(final_path))-w$(worker)-p$(getpid())-$(time_ns())")
    ispath(staging) && error("staging collision: $staging")
    mkpath(staging)
    input_record = copy(case.input_record)
    input_record["worker_index"] = worker
    input_record["cpu_affinity"] = affinity
    Generic.save_toml(joinpath(staging, "input.toml"), input_record)
    Generic.save_serialized(joinpath(staging, "lfm_trace.bin"), case.diagnostics)

    status = "decoder_exception"
    failure = ""
    audit_failure = ""
    outcome = nothing
    timed = nothing
    before = copy(case.waveform)
    try
        GC.gc(true)
        timed = @timed Base.invokelatest(modules.decode, context.plan,
            case.waveform; noise_power=case.noise_power,
            time_limit=Float64(decoder_contract["time_limit_seconds"]))
        case.waveform == before || error("decoder modified authenticated input")
        outcome = timed.value
        status = "decoded"
    catch err
        failure = sprint(showerror, err, catch_backtrace())
    end

    trace = outcome === nothing ? nothing : field_required(outcome, :trace)
    payload = outcome === nothing ? nothing : field_required(outcome, :payload)
    # These two fsync-completed artifacts precede every comparison with truth.
    Generic.save_serialized(joinpath(staging, "trace.bin"), trace)
    Generic.save_serialized(joinpath(staging, "payload.bin"), payload)

    audit_passed = false
    sweeps = -1
    if outcome !== nothing
        try
            String(field_required(trace, :attempt_id)) == RECEIVER_ATTEMPT_ID ||
                error("decoder trace attempt ID changed")
            verify_mechanism(trace, decoder_contract, input_record)
            isempty(Base.invokelatest(modules.scrub, context.plan)) ||
                error("persistent plan retained dynamic frame state")
            sweeps = Int(field_required(trace, :normalized_minsum_sweeps))
            audit_passed = true
        catch err
            audit_failure = sprint(showerror, err, catch_backtrace())
            status = "audit_failed"
        end
    end

    execution_succeeded = outcome !== nothing
    numerical_valid = execution_succeeded &&
        Bool(field_required(outcome, :numerical_valid))
    usable_output = execution_succeeded &&
        Bool(field_required(outcome, :usable_output))
    syndrome = outcome === nothing ? -1 : Int(field_required(outcome, :syndrome))
    known_bits_valid = outcome !== nothing &&
        Bool(field_required(outcome, :known_bits_valid))
    crc_valid = outcome !== nothing && Bool(field_required(outcome, :crc_valid))
    payload_returned = payload !== nothing && length(payload) == length(case.bits)
    # Truth scoring starts only after the raw trace and payload are durable.
    raw_errors = payload_returned ? count(payload .!= case.bits) : -1
    certificate_valid = syndrome == 0 && known_bits_valid && crc_valid
    ber_eligible = execution_succeeded && audit_passed && numerical_valid &&
        usable_output && payload_returned
    strict_accepted = ber_eligible && certificate_valid && raw_errors == 0
    status = status == "decoded" && !ber_eligible ? "decoder_ineligible" : status
    result = Dict{String,Any}(
        "case_id" => case.case_id,
        "campaign_attempt_id" => campaign_attempt,
        "status" => status,
        "failure" => failure,
        "audit_failure" => audit_failure,
        "decoder_attempt_id" => RECEIVER_ATTEMPT_ID,
        "decoder_status" => outcome === nothing ? "exception" :
            string(field_required(outcome, :status)),
        "execution_succeeded" => execution_succeeded,
        "audit_passed" => audit_passed,
        "numerical_valid" => numerical_valid,
        "usable_output" => usable_output,
        "payload_returned" => payload_returned,
        "certificate_valid" => certificate_valid,
        "ber_eligible" => ber_eligible,
        "strict_accepted" => strict_accepted,
        "payload_errors" => raw_errors,
        "decoded_bits" => payload_returned ? length(case.bits) : 0,
        "syndrome" => syndrome,
        "known_bits_valid" => known_bits_valid,
        "crc_valid" => crc_valid,
        "decode_seconds" => timed === nothing ? -1.0 : timed.time,
        "allocated_bytes" => timed === nothing ? -1 : timed.bytes,
        "gc_seconds" => timed === nothing ? -1.0 : timed.gctime,
        "compile_seconds" => timed === nothing ? -1.0 : timed.compile_time,
        "payload_output_sha256" => payload_returned ? Generic.sha_bits(payload) : "",
        "graph_sha256" => context.graph.parity_sha256,
        "bp_calls" => outcome === nothing ? -1 : 0,
        "minsum_calls" => outcome === nothing ? -1 : 0,
        "decoder_derivative_calls" => outcome === nothing ? -1 : 0,
        "normalized_minsum_sweeps" => sweeps,
        "full_channel_updates" => outcome === nothing ? -1 : 2,
        "raw_output_durable_before_truth_scoring" => true,
        "completed_utc" => string(now(UTC)),
    )
    Generic.save_toml(joinpath(staging, "result.toml"), result)
    artifacts = Dict(name => Generic.sha_file(joinpath(staging, name))
        for name in ("input.toml", "lfm_trace.bin", "trace.bin",
                     "payload.bin", "result.toml"))
    completion = Dict(
        "schema_version" => 1,
        "case_id" => case.case_id,
        "status" => status,
        "atomic_complete" => true,
        "worker_index" => worker,
        "artifact_sha256" => artifacts,
        "finished_utc" => string(now(UTC)),
    )
    Generic.save_toml(joinpath(staging, "completion.toml"), completion)
    ispath(final_path) && error("case path appeared during execution: $final_path")
    mv(staging, final_path)
    Generic.completion_valid(final_path, case.case_id) ||
        error("atomic case verification failed: $final_path")
    result
end

function run_loaded(campaign, worker, campaign_record, entries, reference,
                    modules, paper, affinity)
    population = campaign_record["population"]
    decoder_contract = campaign_record["decoder"]
    workers = Int(campaign_record["execution"]["workers"])
    configurations = String.(population["configurations"])
    captures = Int.(population["captures"])
    snrs = Float64.(population["snr_db"])
    frames = Int.(population["frames"])
    hydrophone = Generic.campaign_hydrophone(campaign_record)
    campaign_attempt = campaign_attempt_id(campaign_record)
    attempted = 0
    skipped = 0
    completed = 0
    preparations = Dict{String,Int}()

    for (configuration_index, configuration) in enumerate(configurations)
        context = configuration_context(
            campaign, campaign_record, modules, paper, configuration)
        preparations[context.pilot] = get(preparations, context.pilot, 0) + 1
        warmed = false
        for capture_id in captures
            capture = capture_context(
                campaign_record, modules, paper, context, capture_id)
            for frame in frames
                assigned = [(snr_index, snr)
                    for (snr_index, snr) in enumerate(snrs)
                    if mod(Generic.case_ordinal(configuration_index, capture_id,
                                                snr_index, frame) - 1,
                           workers) + 1 == worker]
                for (_, snr) in assigned
                    case_id = Generic.case_identifier(
                        context.pilot, capture_id, snr, frame, hydrophone)
                    final_path = Generic.case_directory(
                        campaign, context.pilot, capture_id, snr, frame,
                        hydrophone)
                    if ispath(final_path)
                        Generic.completion_valid(final_path, case_id) || error(
                            "existing case is not a valid atomic result: $final_path")
                        skipped += 1
                        continue
                    end
                    case = reconstruct_frame(
                        modules, paper, context, capture, reference, snr, frame)
                    if !warmed
                        warm_authenticated_case(campaign, worker, modules,
                            decoder_contract, context, case)
                        warmed = true
                    end
                    attempted += 1
                    result = write_case(campaign, worker, modules,
                        decoder_contract, context, case, final_path, affinity,
                        campaign_attempt)
                    completed += 1
                    println("worker=$worker case=$case_id status=$(result["status"]) " *
                            "new=$completed skipped=$skipped")
                    flush(stdout)
                end
            end
        end
        preparations[context.pilot] == 1 ||
            error("persistent plan was not prepared exactly once for $(context.pilot)")
    end
    Generic.verify_frozen(campaign, entries)
    worker_result = Dict(
        "worker_index" => worker,
        "workers" => workers,
        "attempted" => attempted,
        "completed" => completed,
        "skipped" => skipped,
        "cpu_affinity" => affinity,
        "plan_preparations" => preparations,
        "persistent_plan_per_configuration" => true,
        "status" => "finished",
        "finished_utc" => string(now(UTC)),
    )
    Generic.save_toml(joinpath(campaign, "logs",
        "worker-$(lpad(worker, 2, '0'))-completion.toml"), worker_result)
    worker_result
end

function main(args=ARGS)
    parsed = Generic.parse_args(args)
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
    campaign_attempt_id(campaign_record)
    campaign_record["decoder"]["source_sha256"] == RECEIVER_SOURCE_SHA256 ||
        error("full-C receiver source hash changed")
    workers = Int(campaign_record["execution"]["workers"])
    1 <= parsed.worker <= workers || error("worker index outside 1:$workers")
    affinity = Generic.cpu_affinity()
    occursin(r"^\d+$", affinity) || error(
        "worker must be pinned to one logical CPU, found affinity $affinity")
    entries = Generic.source_lock_entries(parsed.campaign, campaign_record)
    Generic.verify_frozen(parsed.campaign, entries)
    reference_path = joinpath(parsed.campaign,
        campaign_record["paths"]["reference_index"])
    Generic.sha_file(reference_path) ==
        campaign_record["provenance"]["reference_index_sha256"] ||
        error("reference index changed")
    reference = Generic.load_reference(reference_path)
    hydrophone = Generic.campaign_hydrophone(campaign_record)
    all(occursin("-h$(hydrophone)-", identifier) for identifier in keys(reference)) ||
        error("reference index differs from campaign hydrophone")
    runtime = joinpath(parsed.campaign,
        campaign_record["paths"]["frozen_runtime"])
    environment = joinpath(parsed.campaign,
        campaign_record["paths"]["frozen_environment"])
    realpath(dirname(Base.active_project())) == realpath(environment) || error(
        "worker must use the frozen campaign environment")
    modules = load_modules(runtime, campaign_record["decoder"])
    sonique = joinpath(parsed.campaign,
        campaign_record["paths"]["frozen_sonique"])
    paper = Generic.load_support_latest(sonique)
    result = Base.invokelatest(run_loaded, parsed.campaign, parsed.worker,
        campaign_record, entries, reference, modules, paper, affinity)
    println("worker $(parsed.worker) finished: $(result["completed"]) new cases")
    0
end

end # module

if abspath(PROGRAM_FILE) == @__FILE__
    exit(RunRebeccaFastFullRedCurveWorker.main())
end
