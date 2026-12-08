#!/usr/bin/env julia

module RunRebeccaFastFullRedPreflight

using Dates
using FFTW
using LinearAlgebra
using Serialization
using SHA
using Statistics
using TOML

include(joinpath(@__DIR__, "run_worker.jl"))
const Worker = RunRebeccaFastFullRedCurveWorker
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
                 :terminal_channel_llr)
        Worker.field_required(left, name) == Worker.field_required(right, name) ||
            error("repeated decode differs at $name")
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
    repeats == 2 || error("authenticated preflight requires exactly two repeats")
    context = Worker.configuration_context(
        campaign, campaign_record, modules, paper, configuration)
    capture = Worker.capture_context(
        campaign_record, modules, paper, context, capture_id)
    case = Worker.reconstruct_frame(
        modules, paper, context, capture, reference, snr, frame)
    layout_root = joinpath(output, context.pilot)
    mkpath(layout_root)
    input_path = joinpath(layout_root, "input.toml")
    Generic.save_toml(input_path, merge(copy(case.input_record), Dict(
        "preflight_only" => true,
        "truth_scored" => false,
        "receiver_source_sha256" =>
            campaign_record["decoder"]["source_sha256"],
    )))

    outcomes = Any[]
    times = Float64[]
    allocations = Int[]
    for repeat in 1:repeats
        waveform = copy(case.waveform)
        before = copy(waveform)
        GC.gc(true)
        timed = @timed Base.invokelatest(modules.decode, context.plan, waveform;
            noise_power=case.noise_power,
            time_limit=Float64(campaign_record["decoder"]["time_limit_seconds"]))
        waveform == before || error("preflight repeat $repeat changed its input")
        outcome = timed.value
        Bool(Worker.field_required(outcome, :numerical_valid)) &&
            Bool(Worker.field_required(outcome, :usable_output)) ||
            error("preflight repeat $repeat was not numerically usable")
        trace = Worker.field_required(outcome, :trace)
        Worker.verify_mechanism(
            trace, campaign_record["decoder"], case.input_record)
        isempty(Base.invokelatest(modules.scrub, context.plan)) ||
            error("preflight repeat $repeat retained dynamic plan state")
        push!(outcomes, outcome)
        push!(times, timed.time)
        push!(allocations, timed.bytes)
        Generic.save_serialized(
            joinpath(layout_root, "trace-$repeat.bin"), trace)
        Generic.save_serialized(joinpath(layout_root, "payload-$repeat.bin"),
            Worker.field_required(outcome, :payload))
    end
    deterministic_equal(outcomes[1], outcomes[2])
    warmed = times[end]
    payload_bits = Int(case.input_record["payload_bits"])
    normalized = warmed * 1_000 / payload_bits
    frame_gate = warmed < Float64(preflight["frame_threshold_seconds"])
    normalized_gate = normalized < Float64(
        preflight["normalized_threshold_seconds_per_1000_payload_bits"])
    speed_passed = frame_gate || normalized_gate
    speed_passed || error(
        "warmed preflight misses both speed thresholds for $(context.pilot)")
    result = Dict{String,Any}(
        "case_id" => case.case_id,
        "configuration" => configuration,
        "pilot_id" => context.pilot,
        "authenticated_identity" => true,
        "plan_preparations" => 1,
        "repeats" => repeats,
        "same_plan_reused" => true,
        "dynamic_scrub_passed_after_every_repeat" => true,
        "deterministic_payload_and_numerical_state" => true,
        "nested_mechanism_audit_passed" => true,
        "truth_scored" => false,
        "first_decode_seconds" => times[1],
        "warmed_decode_seconds" => warmed,
        "warmed_seconds_per_1000_payload_bits" => normalized,
        "frame_gate_passed" => frame_gate,
        "normalized_gate_passed" => normalized_gate,
        "speed_passed" => speed_passed,
        "allocated_bytes" => allocations,
        "payload_sha256" => Generic.sha_bits(
            Worker.field_required(outcomes[end], :payload)),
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
    hydrophone = Generic.campaign_hydrophone(campaign_record)
    Int(campaign_record["preflight"]["hydrophone"]) == hydrophone ||
        error("preflight hydrophone differs from campaign population")
    campaign_record["decoder"]["source_sha256"] ==
        Worker.RECEIVER_SOURCE_SHA256 || error("receiver source hash changed")
    environment = joinpath(parsed.campaign,
        campaign_record["paths"]["frozen_environment"])
    realpath(dirname(Base.active_project())) == realpath(environment) || error(
        "preflight must use the frozen campaign environment")
    if ispath(parsed.out)
        isdir(parsed.out) && isempty(readdir(parsed.out)) ||
            error("preflight output exists and is not empty: $(parsed.out)")
    else
        mkpath(parsed.out)
    end
    entries = Generic.source_lock_entries(parsed.campaign, campaign_record)
    Generic.verify_frozen(parsed.campaign, entries)
    lock_before = Generic.sha_file(joinpath(parsed.campaign,
        campaign_record["paths"]["source_lock"]))
    reference_path = joinpath(parsed.campaign,
        campaign_record["paths"]["reference_index"])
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
            # The frozen replay modules are loaded after this wrapper is
            # compiled.  Enter each layout in the newest world, matching the
            # worker's established `invokelatest(run_loaded, ...)` boundary.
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
        all(Bool(result["speed_passed"]) for result in values(results))
    passed = isempty(failure) && source_unchanged && layouts_passed
    receipt = Dict{String,Any}(
        "schema_version" => 1,
        "status" => passed ? "passed" : "failed",
        "failure" => failure,
        "campaign_attempt_id" => campaign_attempt,
        "hydrophone" => hydrophone,
        "receiver_attempt_id" => Worker.RECEIVER_ATTEMPT_ID,
        "receiver_source_sha256" => Worker.RECEIVER_SOURCE_SHA256,
        "reference_index_sha256" =>
            campaign_record["provenance"]["reference_index_sha256"],
        "source_lock_sha256" => lock_after,
        "source_unchanged" => source_unchanged,
        "authenticated_layouts" => sort!(collect(keys(results))),
        "three_layouts_authenticated" => layouts_passed,
        "repeats_per_layout" => 2,
        "persistent_plan_reuse_passed" => layouts_passed,
        "nested_mechanism_audit_passed" => layouts_passed,
        "truth_scored" => false,
        "launch_eligible" => passed,
        "results" => results,
        "artifact_sha256" => artifact_hashes(parsed.out),
        "finished_utc" => string(now(UTC)),
    )
    Generic.save_toml(joinpath(parsed.out, "receipt.toml"), receipt)
    passed || error("three-layout repeated preflight failed: $failure")
    println("three-layout repeated preflight passed: $(parsed.out)")
    0
end

end # module

if abspath(PROGRAM_FILE) == @__FILE__
    exit(RunRebeccaFastFullRedPreflight.main())
end
