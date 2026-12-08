#!/usr/bin/env julia

module RunLSParityADMMRedH1Preflight

using Dates
using FFTW
using LinearAlgebra
using Serialization
using TOML

include(joinpath(@__DIR__, "run_worker.jl"))
const Worker = RunLSParityADMMRedH1CurveWorker
const Generic = Worker.Generic

function parse_args(args)
    length(args) == 4 && args[1] == "--campaign" && args[3] == "--out" ||
        error("usage: run_preflight.jl --campaign CAMPAIGN_ROOT --out OUTPUT")
    campaign = realpath(abspath(args[2]))
    out = abspath(args[4])
    (; campaign, out)
end

function artifact_hashes(root)
    hashes = Dict{String,String}()
    for (directory, _, files) in walkdir(root), name in files
        relative = relpath(joinpath(directory, name), root)
        relative == "receipt.toml" && continue
        hashes[relative] = Generic.sha_file(joinpath(root, relative))
    end
    hashes
end

function deterministic_equal(left, right)
    for name in (:payload, :decoder_bits, :posterior, :terminal_channel,
                 :terminal_channel_llr, :status, :syndrome,
                 :known_bits_valid, :crc_valid, :numerical_valid,
                 :usable_output)
        Worker.field_required(left, name) == Worker.field_required(right, name) ||
            error("repeated decode differs at $name")
    end
    left_trace = Worker.field_required(left, :trace)
    right_trace = Worker.field_required(right, :trace)
    for name in (:initialization_bits_sha256, :selected_candidate,
                 :iterations_run, :update_attempts, :numerical_status,
                 :numerical_reason, :termination_reason,
                 :returned_decoder_bits_sha256,
                 :independently_recomputed_syndrome,
                 :independently_recomputed_known_bits_valid,
                 :independently_recomputed_crc_valid)
        Worker.field_required(left_trace, name) ==
            Worker.field_required(right_trace, name) || error(
            "repeated decode differs at trace field $name")
    end
    true
end

function run_layout(output, campaign, campaign_record, entries, reference,
                    modules, paper, configuration)
    preflight = campaign_record["preflight"]
    capture_id = Int(preflight["capture"])
    snr = Float64(preflight["snr_db"])
    frame = Int(preflight["frame"])
    repeats = Int(preflight["repeats"])
    repeats == 2 || error("preflight requires exactly two fresh repeats")
    context = Worker.Harness.configuration_context(
        campaign, campaign_record, modules, paper, configuration)
    capture = Worker.Harness.capture_context(
        campaign_record, modules, paper, context, capture_id)
    # reconstruct_frame refuses to return until payload, transmitted, replayed,
    # noise, received, and corrected-waveform hashes match the reference row.
    case = Worker.Harness.reconstruct_frame(
        modules, paper, context, capture, reference, snr, frame)
    layout_root = joinpath(output, context.pilot)
    mkpath(layout_root)
    Generic.save_toml(joinpath(layout_root, "input.toml"), merge(
        copy(case.input_record), Dict{String,Any}(
            "preflight_only" => true,
            "truth_scored" => false,
            "receiver_source_sha256" =>
                campaign_record["decoder"]["source_sha256"],
            "adapter_source_sha256" =>
                campaign_record["provenance"]["adapter_source_sha256"],
            "least_squares_source_sha256" =>
                campaign_record["provenance"]["least_squares_source_sha256"],
        )))

    outcomes = Any[]
    times = Float64[]
    allocations = Int[]
    for repeat in 1:repeats
        waveform = copy(case.waveform)
        before = copy(waveform)
        GC.gc(true)
        timed = @timed Base.invokelatest(
            modules.decode, context.plan, waveform;
            noise_power=case.noise_power,
            time_limit=Float64(campaign_record["decoder"]["time_limit_seconds"]))
        waveform == before || error(
            "preflight repeat $repeat changed its authenticated input")
        outcome = timed.value

        # Persist every raw receiver output before mechanism checks.  The
        # preflight never compares these outputs with payload truth.
        trace = Worker.field_required(outcome, :trace)
        Generic.save_serialized(
            joinpath(layout_root, "trace-$repeat.bin"), trace)
        Generic.save_serialized(joinpath(layout_root, "payload-$repeat.bin"),
            Worker.field_required(outcome, :payload))
        Generic.save_serialized(
            joinpath(layout_root, "decoder-bits-$repeat.bin"),
            Worker.field_required(outcome, :decoder_bits))

        Bool(Worker.field_required(outcome, :numerical_valid)) &&
            Bool(Worker.field_required(outcome, :usable_output)) || error(
            "preflight repeat $repeat was not numerically usable")
        Worker.verify_mechanism(
            trace, campaign_record["decoder"], case.input_record)
        word = BitVector(Worker.field_required(outcome, :decoder_bits))
        word == BitVector(Worker.field_required(
            trace, :returned_decoder_bits)) || error(
            "durable returned codeword differs from receiver trace")
        Int(Worker.field_required(trace,
            :independently_recomputed_syndrome)) ==
            Int(Worker.field_required(outcome, :syndrome)) || error(
            "independent syndrome differs from receiver output")
        Bool(Worker.field_required(trace,
            :independently_recomputed_known_bits_valid)) ==
            Bool(Worker.field_required(outcome, :known_bits_valid)) || error(
            "independent fixed-bit check differs from receiver output")
        Bool(Worker.field_required(trace,
            :independently_recomputed_crc_valid)) ==
            Bool(Worker.field_required(outcome, :crc_valid)) || error(
            "independent CRC check differs from receiver output")
        isempty(Base.invokelatest(modules.scrub, context.plan)) || error(
            "preflight repeat $repeat retained dynamic plan state")
        push!(outcomes, outcome)
        push!(times, timed.time)
        push!(allocations, timed.bytes)
    end
    deterministic_equal(outcomes[1], outcomes[2])
    warmed_seconds = times[end]
    warmed_allocated = allocations[end]
    time_gate = warmed_seconds <= Float64(
        preflight["warmed_time_gate_seconds"])
    allocation_gate = warmed_allocated <= Int(
        preflight["warmed_allocation_gate_bytes"])
    time_gate || error(
        "warmed preflight exceeded 60 seconds for $(context.pilot)")
    allocation_gate || error(
        "warmed preflight exceeded 6 GiB allocated for $(context.pilot)")
    all(outcome -> Int(Worker.field_required(
        Worker.field_required(outcome, :trace), :iterations_run)) == 50,
        outcomes) || error("preflight did not complete all 50 updates")
    result = Dict{String,Any}(
        "case_id" => case.case_id,
        "configuration" => configuration,
        "pilot_id" => context.pilot,
        "authenticated_identity" => true,
        "six_reference_hashes_matched_before_decode" => true,
        "plan_preparations" => 1,
        "repeats" => repeats,
        "same_static_plan_reused" => true,
        "fresh_problem_parity_state_and_workspace_per_repeat" => true,
        "dynamic_scrub_passed_after_every_repeat" => true,
        "deterministic_payload_codeword_and_numerical_state" => true,
        "mechanism_audit_passed" => true,
        "truth_scored" => false,
        "ber_gate" => false,
        "first_decode_seconds" => times[1],
        "warmed_decode_seconds" => warmed_seconds,
        "allocated_bytes" => allocations,
        "warmed_allocated_bytes" => warmed_allocated,
        "warmed_time_gate_passed" => time_gate,
        "warmed_allocation_gate_passed" => allocation_gate,
        "resource_gates_passed" => time_gate && allocation_gate,
        "payload_sha256" => Generic.sha_bits(
            Worker.field_required(outcomes[end], :payload)),
        "decoder_bits_sha256" => Generic.sha_bits(BitVector(
            Worker.field_required(outcomes[end], :decoder_bits))),
        "initialization_bits_sha256" => String(Worker.field_required(
            Worker.field_required(outcomes[end], :trace),
            :initialization_bits_sha256)),
        "finished_utc" => string(now(UTC)),
    )
    Generic.save_toml(joinpath(layout_root, "result.toml"), result)
    Generic.verify_frozen(campaign, entries)
    result
end

function main(args=ARGS)
    parsed = parse_args(args)
    VERSION == v"1.12.6" || error("preflight requires Julia 1.12.6")
    Threads.nthreads() == 1 || error("preflight requires one Julia thread")
    BLAS.set_num_threads(1)
    FFTW.set_num_threads(1)
    campaign_record = TOML.parsefile(joinpath(parsed.campaign, "campaign.toml"))
    campaign_attempt = Worker.campaign_attempt_id(campaign_record)
    Generic.campaign_hydrophone(campaign_record) == 1 || error(
        "preflight requires hydrophone 1")
    campaign_record["decoder"]["source_sha256"] ==
        Worker.RECEIVER_SOURCE_SHA256 || error("receiver source hash changed")
    campaign_record["provenance"]["adapter_source_sha256"] ==
        Worker.ADAPTER_SOURCE_SHA256 || error("adapter source hash changed")
    campaign_record["provenance"]["least_squares_source_sha256"] ==
        Worker.LS_SOURCE_SHA256 || error("least-squares source hash changed")
    environment = joinpath(parsed.campaign,
        campaign_record["paths"]["frozen_environment"])
    realpath(dirname(Base.active_project())) == realpath(environment) || error(
        "preflight must use the frozen campaign environment")
    if ispath(parsed.out)
        isdir(parsed.out) && isempty(readdir(parsed.out)) || error(
            "preflight output exists and is not empty: $(parsed.out)")
    else
        mkpath(parsed.out)
    end
    entries = Generic.source_lock_entries(parsed.campaign, campaign_record)
    Generic.verify_frozen(parsed.campaign, entries)
    lock_before = Generic.sha_file(joinpath(parsed.campaign,
        campaign_record["paths"]["source_lock"]))
    reference_path = joinpath(parsed.campaign,
        campaign_record["paths"]["reference_index"])
    Generic.sha_file(reference_path) ==
        campaign_record["provenance"]["reference_index_sha256"] || error(
        "reference index changed")
    reference = Generic.load_reference(reference_path)
    runtime = joinpath(parsed.campaign,
        campaign_record["paths"]["frozen_runtime"])
    modules = Worker.load_modules(runtime, campaign_record["decoder"])
    sonique = joinpath(parsed.campaign,
        campaign_record["paths"]["frozen_sonique"])
    paper = Generic.load_support_latest(sonique)

    results = Dict{String,Any}()
    failure = ""
    try
        for configuration in String.(
                campaign_record["preflight"]["configurations"])
            result = Base.invokelatest(run_layout, parsed.out,
                parsed.campaign, campaign_record, entries, reference, modules,
                paper, configuration)
            results[result["pilot_id"]] = result
        end
    catch err
        failure = sprint(showerror, err, catch_backtrace())
    end
    Generic.verify_frozen(parsed.campaign, entries)
    lock_after = Generic.sha_file(joinpath(parsed.campaign,
        campaign_record["paths"]["source_lock"]))
    source_unchanged = lock_before == lock_after ==
        campaign_record["provenance"]["frozen_lock_sha256"]
    layouts_passed = Set(keys(results)) == Set(("p025", "p05", "p15")) &&
        all(result -> Bool(result["resource_gates_passed"]), values(results))
    passed = isempty(failure) && source_unchanged && layouts_passed
    receipt = Dict{String,Any}(
        "schema_version" => 1,
        "status" => passed ? "passed" : "failed",
        "failure" => failure,
        "campaign_attempt_id" => campaign_attempt,
        "hydrophone" => 1,
        "receiver_attempt_id" => Worker.ATTEMPT_ID,
        "receiver_source_sha256" => Worker.RECEIVER_SOURCE_SHA256,
        "adapter_source_sha256" => Worker.ADAPTER_SOURCE_SHA256,
        "least_squares_source_sha256" => Worker.LS_SOURCE_SHA256,
        "reference_index_sha256" =>
            campaign_record["provenance"]["reference_index_sha256"],
        "source_lock_sha256" => lock_after,
        "source_unchanged" => source_unchanged,
        "authenticated_layouts" => sort!(collect(keys(results))),
        "three_layouts_authenticated" => layouts_passed,
        "repeats_per_layout" => 2,
        "all_repeats_completed_50_updates" => layouts_passed,
        "warmed_time_and_allocation_gates_passed" => layouts_passed,
        "persistent_static_plan_reuse_passed" => layouts_passed,
        "fresh_solve_state_per_repeat" => layouts_passed,
        "mechanism_audit_passed" => layouts_passed,
        "truth_scored" => false,
        "ber_gate" => false,
        "retuning_authorized" => false,
        "launch_eligible" => passed,
        "results" => results,
        "artifact_sha256" => artifact_hashes(parsed.out),
        "finished_utc" => string(now(UTC)),
    )
    Generic.save_toml(joinpath(parsed.out, "receipt.toml"), receipt)
    passed || error("three-layout repeated preflight failed: $failure")
    println("authenticated three-layout preflight passed: $(parsed.out)")
    0
end

end # module RunLSParityADMMRedH1Preflight

if abspath(PROGRAM_FILE) == @__FILE__
    exit(RunLSParityADMMRedH1Preflight.main())
end
