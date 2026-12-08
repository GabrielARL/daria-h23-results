#!/usr/bin/env julia

module RunLSParityADMMRedH1CurveWorker

using Dates
using FFTW
using LinearAlgebra
using Serialization
using TOML

# Reuse the authenticated 9,024-case reconstruction, identity, static-plan,
# and atomic/resume helpers.  This worker replaces only the receiver-specific
# mechanism audit and result fields.
include(joinpath(@__DIR__, "..",
    "rebecca_fast_full_red_curve_001", "run_worker.jl"))
const Harness = RunRebeccaFastFullRedCurveWorker
const Generic = Harness.Generic

const ATTEMPT_ID = "R3-LS-PARITY-ADMM-RED-H1-REPEAT-001"
const RECEIVER_SOURCE_SHA256 =
    "7d7e1175b40efe0578f4257e819ce6b234d4a8dcb85efb89e928bbe65317444d"
const ADAPTER_SOURCE_SHA256 =
    "88e1ab45f89b792a037a09b2213f10145da13be6ec3b614676001a02ceb3072f"
const LS_SOURCE_SHA256 =
    "05aa8b5dd44428f3a101f76555de65eec52f38911519b1057fee6c47db5fe4f7"
const OUTER_UPDATES = 50
const LAMBDA = 4.0
const RHO = 3.0
const MAX_WARMED_SECONDS = 60.0
const MAX_WARMED_ALLOCATED_BYTES = 6 * 1024^3

field_required(value, name::Symbol) = Harness.field_required(value, name)

function campaign_attempt_id(campaign_record)
    attempt = String(campaign_record["attempt_id"])
    attempt == ATTEMPT_ID || error("campaign attempt ID changed")
    Generic.campaign_hydrophone(campaign_record) == 1 || error(
        "least-squares campaign is registered only for hydrophone 1")
    attempt
end

function load_modules(runtime, decoder)
    Harness.load_modules(runtime, decoder)
end

function verify_completed_update(update)
    Bool(field_required(update, :completed)) || error(
        "least-squares update is incomplete")
    Bool(field_required(update, :bit_kkt_converged)) || error(
        "bit block did not satisfy its registered KKT gate")
    Float64(field_required(update, :bit_kkt_tolerance)) == 1e-8 || error(
        "bit KKT tolerance changed")
    Int(field_required(update, :bit_sweep_budget)) == 50 || error(
        "bit sweep budget changed")
    Bool(field_required(update, :bit_monotonicity_passed)) || error(
        "bit block objective increased")
    Bool(field_required(update, :stationarity_passed)) || error(
        "channel block did not satisfy its registered KKT gate")
    Float64(field_required(update, :kkt_tolerance)) == 1e-10 || error(
        "channel KKT tolerance changed")
    relative = Float64(field_required(update, :maximum_relative_kkt))
    isfinite(relative) && relative <= 1e-10 || error(
        "channel relative KKT residual exceeds the registered tolerance")
    Bool(field_required(update, :channel_monotonicity_passed)) || error(
        "channel block objective increased")
    Bool(field_required(update, :conditional_exact)) || error(
        "channel block is not conditionally exact")
    Bool(field_required(update, :full_array_anchor)) || error(
        "channel block did not use the full-array anchor")
    Bool(field_required(update, :consensus_ran)) || error(
        "parity consensus update did not run")
    field_required(update, :numerical_status) === :passed || error(
        "completed update has a failed numerical status")
    Harness.numeric_values_finite(update) || error(
        "completed update contains a nonfinite numerical value")
    true
end

function verify_mechanism(trace, decoder_contract, input_record)
    Generic.verify_trace_contract(trace, decoder_contract)
    String(field_required(trace, :attempt_id)) == ATTEMPT_ID || error(
        "least-squares trace attempt ID changed")
    Int(field_required(trace, :iterations_requested)) == OUTER_UPDATES || error(
        "outer-update request changed")
    Bool(field_required(trace, :early_stop_on_accepted)) === false || error(
        "accepted-word early stop was enabled")
    Float64(field_required(trace, :lambda)) == LAMBDA || error(
        "least-squares lambda changed")
    Float64(field_required(trace, :rho)) == RHO || error(
        "least-squares rho changed")
    String(field_required(trace, :source_sha256)) == LS_SOURCE_SHA256 || error(
        "least-squares source identity changed")
    Float64(field_required(trace, :exact_replay_noise_power)) ==
        Float64(input_record["noise_power"]) || error(
            "receiver did not receive the exact replay noise power")
    Bool(field_required(trace,
        :exact_replay_noise_power_used_by_objective)) === false || error(
            "least-squares objective unexpectedly used replay noise power")
    Bool(field_required(trace, :truth_dependent_selection)) === false || error(
        "receiver used truth-dependent selection")
    Bool(field_required(trace, :no_external_decoder)) === true || error(
        "receiver invoked an external decoder")
    Bool(field_required(trace, :no_fallback_output)) === true || error(
        "receiver used a fallback output")
    Int(field_required(trace, :fallback_calls)) == 0 || error(
        "receiver invoked a fallback path")
    Bool(field_required(trace, :campaign_launch_authorized)) === false || error(
        "receiver trace attempted to authorize campaign launch")
    decoder_audit = field_required(trace, :decoder_audit)
    Bool(field_required(decoder_audit, :zero)) === true || error(
        "decoder audit was nonzero")
    all(iszero, values(field_required(decoder_audit, :work))) || error(
        "decoder work counters were nonzero")
    for name in (:bp_calls, :minsum_calls, :decoder_derivative_calls)
        Int(field_required(trace, name)) == 0 || error(
            "$name changed from zero")
    end

    updates = field_required(trace, :updates)
    attempts = Int(field_required(trace, :update_attempts))
    attempts == length(updates) || error("update-attempt accounting changed")
    1 <= attempts <= OUTER_UPDATES || error("invalid update-attempt count")
    numerical = field_required(trace, :numerical_status)
    if numerical === :passed
        Int(field_required(trace, :iterations_run)) == OUTER_UPDATES || error(
            "numerically passed frame did not complete all 50 updates")
        attempts == OUTER_UPDATES || error(
            "numerically passed frame did not attempt all 50 updates")
        all(verify_completed_update, updates) || error(
            "passed frame has an unaudited update")
    elseif numerical === :failed
        Int(field_required(trace, :iterations_run)) < OUTER_UPDATES || error(
            "failed frame claims all updates completed")
        Bool(field_required(last(updates), :completed)) === false || error(
            "failed frame has no incomplete terminal update")
    else
        error("unregistered numerical status: $numerical")
    end
    initialization = String(field_required(trace,
        :initialization_bits_sha256))
    occursin(r"^[0-9a-f]{64}$", initialization) || error(
        "invalid initialization-bit hash")
    candidates = field_required(trace, :acquisition_candidates)
    count(candidate -> Bool(field_required(candidate, :selected)), candidates) == 1 ||
        error("residual-CFO selection is not unique")
    returned_word = BitVector(field_required(trace, :returned_decoder_bits))
    Generic.sha_bits(returned_word) == String(field_required(
        trace, :returned_decoder_bits_sha256)) || error(
        "returned codeword hash changed")
    Int(field_required(trace, :independently_recomputed_syndrome)) >= 0 ||
        error("independent syndrome is invalid")
    Bool(field_required(trace,
        :independently_recomputed_known_bits_valid)) isa Bool || error(
        "independent fixed-bit record is invalid")
    Bool(field_required(trace, :independently_recomputed_crc_valid)) isa Bool ||
        error("independent CRC record is invalid")
    true
end

function warm_authenticated_case(campaign, worker, modules, decoder_contract,
                                 context, case)
    before = copy(case.waveform)
    GC.gc(true)
    timed = @timed Base.invokelatest(
        modules.decode, context.plan, case.waveform;
        noise_power=case.noise_power,
        time_limit=Float64(decoder_contract["time_limit_seconds"]))
    case.waveform == before || error("warm-up modified authenticated input")
    outcome = timed.value
    Bool(field_required(outcome, :numerical_valid)) &&
        Bool(field_required(outcome, :usable_output)) || error(
            "authenticated worker warm-up was not numerically usable")
    trace = field_required(outcome, :trace)
    verify_mechanism(trace, decoder_contract, case.input_record)
    isempty(Base.invokelatest(modules.scrub, context.plan)) || error(
        "persistent plan retained warm-up frame state")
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
    Generic.save_serialized(joinpath(staging, "lfm_trace.bin"),
        case.diagnostics)

    status = "decoder_exception"
    failure = ""
    audit_failure = ""
    outcome = nothing
    timed = nothing
    before = copy(case.waveform)
    try
        GC.gc(true)
        timed = @timed Base.invokelatest(
            modules.decode, context.plan, case.waveform;
            noise_power=case.noise_power,
            time_limit=Float64(decoder_contract["time_limit_seconds"]))
        case.waveform == before || error(
            "decoder modified authenticated input")
        outcome = timed.value
        status = "decoded"
    catch err
        failure = sprint(showerror, err, catch_backtrace())
    end

    trace = outcome === nothing ? nothing : field_required(outcome, :trace)
    payload = outcome === nothing ? nothing : field_required(outcome, :payload)
    # These fsync-completed artifacts precede every comparison with truth.
    Generic.save_serialized(joinpath(staging, "trace.bin"), trace)
    Generic.save_serialized(joinpath(staging, "payload.bin"), payload)

    audit_passed = false
    if outcome !== nothing
        try
            verify_mechanism(trace, decoder_contract, input_record)
            word = BitVector(field_required(outcome, :decoder_bits))
            word == BitVector(field_required(trace, :returned_decoder_bits)) ||
                error("returned codeword differs from the durable trace record")
            Int(field_required(trace,
                :independently_recomputed_syndrome)) ==
                Int(field_required(outcome, :syndrome)) || error(
                "independent syndrome differs from receiver output")
            Bool(field_required(trace,
                :independently_recomputed_known_bits_valid)) ==
                Bool(field_required(outcome, :known_bits_valid)) || error(
                "independent fixed-bit check differs from receiver output")
            Bool(field_required(trace, :independently_recomputed_crc_valid)) ==
                Bool(field_required(outcome, :crc_valid)) || error(
                "independent CRC check differs from receiver output")
            isempty(Base.invokelatest(modules.scrub, context.plan)) || error(
                "persistent plan retained dynamic frame state")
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
    syndrome = outcome === nothing ? -1 :
        Int(field_required(outcome, :syndrome))
    known_bits_valid = outcome !== nothing &&
        Bool(field_required(outcome, :known_bits_valid))
    crc_valid = outcome !== nothing && Bool(field_required(outcome, :crc_valid))
    payload_returned = payload !== nothing && length(payload) == length(case.bits)
    # Truth scoring starts only after raw trace and payload are durable.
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
        "decoder_attempt_id" => ATTEMPT_ID,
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
        "payload_output_sha256" => payload_returned ?
            Generic.sha_bits(payload) : "",
        "decoder_bits_sha256" => outcome === nothing ? "" :
            Generic.sha_bits(BitVector(field_required(outcome, :decoder_bits))),
        "graph_sha256" => context.graph.parity_sha256,
        "bp_calls" => outcome === nothing ? -1 : 0,
        "minsum_calls" => outcome === nothing ? -1 : 0,
        "decoder_derivative_calls" => outcome === nothing ? -1 : 0,
        "updates" => outcome === nothing ? -1 :
            Int(field_required(trace, :iterations_run)),
        "update_attempts" => outcome === nothing ? -1 :
            Int(field_required(trace, :update_attempts)),
        "numerical_status" => outcome === nothing ? "exception" :
            string(field_required(trace, :numerical_status)),
        "numerical_reason" => outcome === nothing ? "exception" :
            string(field_required(trace, :numerical_reason)),
        "termination_reason" => outcome === nothing ? "exception" :
            string(field_required(trace, :termination_reason)),
        "initialization_bits_sha256" => outcome === nothing ? "" :
            String(field_required(trace, :initialization_bits_sha256)),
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
    ispath(final_path) && error(
        "case path appeared during execution: $final_path")
    mv(staging, final_path)
    Generic.completion_valid(final_path, case.case_id) || error(
        "atomic case verification failed: $final_path")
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
        context = Harness.configuration_context(
            campaign, campaign_record, modules, paper, configuration)
        preparations[context.pilot] = get(preparations, context.pilot, 0) + 1
        preflight = campaign_record["preflight"]
        warm_capture = Harness.capture_context(
            campaign_record, modules, paper, context,
            Int(preflight["capture"]))
        warm_case = Harness.reconstruct_frame(
            modules, paper, context, warm_capture, reference,
            Float64(preflight["snr_db"]), Int(preflight["frame"]))
        warm_authenticated_case(campaign, worker, modules,
            decoder_contract, context, warm_case)
        for capture_id in captures
            capture = Harness.capture_context(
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
                    case = Harness.reconstruct_frame(
                        modules, paper, context, capture, reference, snr, frame)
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
        preparations[context.pilot] == 1 || error(
            "persistent plan was not prepared exactly once for $(context.pilot)")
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
        "persistent_static_plan_per_configuration" => true,
        "fresh_problem_parity_state_and_workspace_per_frame" => true,
        "compilation_warmup_identity" =>
            "Red1/H1/30dB/frame23 for each registered pilot layout",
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
    get(ENV, "OMP_DYNAMIC", "") == "FALSE" || error(
        "OMP_DYNAMIC must be FALSE")
    get(ENV, "MKL_DYNAMIC", "") == "FALSE" || error(
        "MKL_DYNAMIC must be FALSE")
    BLAS.set_num_threads(1)
    FFTW.set_num_threads(1)
    campaign_record = TOML.parsefile(joinpath(parsed.campaign, "campaign.toml"))
    campaign_record["status"] == "prepared" || error(
        "campaign is not prepared")
    campaign_attempt_id(campaign_record)
    decoder = campaign_record["decoder"]
    decoder["source_sha256"] == RECEIVER_SOURCE_SHA256 || error(
        "receiver source hash changed")
    campaign_record["provenance"]["adapter_source_sha256"] ==
        ADAPTER_SOURCE_SHA256 || error("adapter source hash changed")
    campaign_record["provenance"]["least_squares_source_sha256"] ==
        LS_SOURCE_SHA256 || error("least-squares source hash changed")
    workers = Int(campaign_record["execution"]["workers"])
    workers == 2 || error("campaign requires exactly two workers")
    1 <= parsed.worker <= workers || error("worker index outside 1:$workers")
    affinity = Generic.cpu_affinity()
    expected_cpu = parsed.worker == 1 ? "0" : "2"
    affinity == expected_cpu || error(
        "worker $(parsed.worker) must be pinned to CPU $expected_cpu, found $affinity")
    entries = Generic.source_lock_entries(parsed.campaign, campaign_record)
    Generic.verify_frozen(parsed.campaign, entries)
    reference_path = joinpath(parsed.campaign,
        campaign_record["paths"]["reference_index"])
    Generic.sha_file(reference_path) ==
        campaign_record["provenance"]["reference_index_sha256"] || error(
            "reference index changed")
    reference = Generic.load_reference(reference_path)
    all(occursin("-h1-", identifier) for identifier in keys(reference)) ||
        error("reference index differs from hydrophone 1")
    runtime = joinpath(parsed.campaign,
        campaign_record["paths"]["frozen_runtime"])
    environment = joinpath(parsed.campaign,
        campaign_record["paths"]["frozen_environment"])
    realpath(dirname(Base.active_project())) == realpath(environment) || error(
        "worker must use the frozen campaign environment")
    modules = load_modules(runtime, decoder)
    sonique = joinpath(parsed.campaign,
        campaign_record["paths"]["frozen_sonique"])
    paper = Generic.load_support_latest(sonique)
    result = Base.invokelatest(run_loaded, parsed.campaign, parsed.worker,
        campaign_record, entries, reference, modules, paper, affinity)
    println("worker $(parsed.worker) finished: $(result["completed"]) new cases")
    0
end

end # module RunLSParityADMMRedH1CurveWorker

if abspath(PROGRAM_FILE) == @__FILE__
    exit(RunLSParityADMMRedH1CurveWorker.main())
end
