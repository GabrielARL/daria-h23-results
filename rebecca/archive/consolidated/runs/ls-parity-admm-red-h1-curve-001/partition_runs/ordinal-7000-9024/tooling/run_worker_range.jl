#!/usr/bin/env julia

using SHA

const EXPECTED_FROZEN_WORKER_SHA256 =
    "44caf9b42be99d22f1cda248489c59631b5ebd7bfab99d697cf859faf7953d62"

function option(args, name)
    positions = findall(==(name), args)
    length(positions) == 1 || error("expected exactly one $name option")
    index = only(positions)
    index < length(args) || error("missing value after $name")
    args[index + 1]
end

campaign_argument = option(ARGS, "--campaign")
worker_argument = option(ARGS, "--worker-index")
start_argument = option(ARGS, "--ordinal-start")
stop_argument = option(ARGS, "--ordinal-stop")
label_argument = option(ARGS, "--partition-label")

campaign_root = realpath(campaign_argument)
ordinal_start = parse(Int, start_argument)
ordinal_stop = parse(Int, stop_argument)
1 <= ordinal_start <= ordinal_stop <= 9_024 || error(
    "ordinal range must satisfy 1 <= start <= stop <= 9024")
occursin(r"^[a-z0-9][a-z0-9._-]*$", label_argument) || error(
    "partition label contains unsupported characters")

frozen_worker = joinpath(campaign_root, "frozen", "rebecca", "runtime",
    "experiments", "ls_parity_admm_red_h1_curve_001", "run_worker.jl")
actual_worker_sha256 = bytes2hex(sha256(read(frozen_worker)))
actual_worker_sha256 == EXPECTED_FROZEN_WORKER_SHA256 || error(
    "frozen LS worker hash changed: $actual_worker_sha256")

if "--check-only" in ARGS
    println("ordinal range wrapper: passed")
    println("frozen worker SHA-256: $actual_worker_sha256")
    println("range: $ordinal_start..$ordinal_stop")
    exit(0)
end

include(frozen_worker)

module RunLSParityADMMOrdinalRangeWorker

using Dates
using FFTW
using LinearAlgebra
using TOML

const Frozen = Main.RunLSParityADMMRedH1CurveWorker
const Harness = Frozen.Harness
const Generic = Frozen.Generic

function range_intersects(configuration_index, capture, ordinal_start, ordinal_stop)
    first_ordinal = Generic.case_ordinal(configuration_index, capture, 1, 1)
    last_ordinal = Generic.case_ordinal(configuration_index, capture, 16, 47)
    !(last_ordinal < ordinal_start || first_ordinal > ordinal_stop)
end

function expected_worker_cases(ordinal_start, ordinal_stop, workers, worker)
    count(ordinal -> mod(ordinal - 1, workers) + 1 == worker,
        ordinal_start:ordinal_stop)
end

function run_loaded_range(campaign, worker, campaign_record, entries, reference,
                          modules, paper, affinity, ordinal_start, ordinal_stop,
                          partition_label, stop_marker)
    population = campaign_record["population"]
    decoder_contract = campaign_record["decoder"]
    workers = Int(campaign_record["execution"]["workers"])
    configurations = String.(population["configurations"])
    captures = Int.(population["captures"])
    snrs = Float64.(population["snr_db"])
    frames = Int.(population["frames"])
    hydrophone = Generic.campaign_hydrophone(campaign_record)
    campaign_attempt = Frozen.campaign_attempt_id(campaign_record)
    attempted = 0
    skipped = 0
    completed = 0
    paused = false
    preparations = Dict{String,Int}()

    for (configuration_index, configuration) in enumerate(configurations)
        any(range_intersects(configuration_index, capture,
                ordinal_start, ordinal_stop) for capture in captures) || continue
        isfile(stop_marker) && (paused = true; break)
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
        Frozen.warm_authenticated_case(campaign, worker, modules,
            decoder_contract, context, warm_case)

        for capture_id in captures
            range_intersects(configuration_index, capture_id,
                ordinal_start, ordinal_stop) || continue
            isfile(stop_marker) && (paused = true; break)
            capture = Harness.capture_context(
                campaign_record, modules, paper, context, capture_id)
            for frame in frames
                isfile(stop_marker) && (paused = true; break)
                assigned = [(snr_index, snr)
                    for (snr_index, snr) in enumerate(snrs)
                    if ordinal_start <= Generic.case_ordinal(
                            configuration_index, capture_id, snr_index, frame) <=
                            ordinal_stop &&
                       mod(Generic.case_ordinal(configuration_index, capture_id,
                                                snr_index, frame) - 1,
                           workers) + 1 == worker]
                for (_, snr) in assigned
                    isfile(stop_marker) && (paused = true; break)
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
                    result = Frozen.write_case(campaign, worker, modules,
                        decoder_contract, context, case, final_path, affinity,
                        campaign_attempt)
                    completed += 1
                    ordinal = Generic.case_ordinal(configuration_index,
                        capture_id, findfirst(==(snr), snrs), frame)
                    println("worker=$worker ordinal=$ordinal case=$case_id " *
                            "status=$(result["status"]) new=$completed " *
                            "skipped=$skipped range=$ordinal_start..$ordinal_stop")
                    flush(stdout)
                end
                paused && break
            end
            paused && break
        end
        preparations[context.pilot] == 1 || error(
            "persistent plan was not prepared exactly once for $(context.pilot)")
        paused && break
    end

    Generic.verify_frozen(campaign, entries)
    expected = expected_worker_cases(
        ordinal_start, ordinal_stop, workers, worker)
    paused || completed + skipped == expected || error(
        "range accounting mismatch for worker $worker: " *
        "$(completed + skipped) != $expected")
    worker_result = Dict(
        "worker_index" => worker,
        "workers" => workers,
        "attempted" => attempted,
        "completed" => completed,
        "skipped" => skipped,
        "expected_partition_cases" => expected,
        "ordinal_start" => ordinal_start,
        "ordinal_stop" => ordinal_stop,
        "partition_label" => partition_label,
        "cpu_affinity" => affinity,
        "plan_preparations" => preparations,
        "persistent_static_plan_per_configuration" => true,
        "fresh_problem_parity_state_and_workspace_per_frame" => true,
        "status" => paused ? "paused" : "finished",
        "finished_utc" => string(now(UTC)),
    )
    run_root = joinpath(campaign, "partition_runs", partition_label)
    mkpath(run_root)
    Generic.save_toml(joinpath(run_root,
        "worker-$(lpad(worker, 2, '0'))-completion.toml"), worker_result)
    worker_result
end

function main(args=ARGS)
    campaign = realpath(Main.campaign_argument)
    worker = parse(Int, Main.worker_argument)
    ordinal_start = Main.ordinal_start
    ordinal_stop = Main.ordinal_stop
    partition_label = Main.label_argument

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

    campaign_record = TOML.parsefile(joinpath(campaign, "campaign.toml"))
    campaign_record["status"] == "prepared" || error(
        "campaign is not prepared")
    Frozen.campaign_attempt_id(campaign_record)
    decoder = campaign_record["decoder"]
    decoder["source_sha256"] == Frozen.RECEIVER_SOURCE_SHA256 || error(
        "receiver source hash changed")
    campaign_record["provenance"]["adapter_source_sha256"] ==
        Frozen.ADAPTER_SOURCE_SHA256 || error("adapter source hash changed")
    campaign_record["provenance"]["least_squares_source_sha256"] ==
        Frozen.LS_SOURCE_SHA256 || error("least-squares source hash changed")
    workers = Int(campaign_record["execution"]["workers"])
    workers == 2 || error("campaign requires exactly two workers")
    1 <= worker <= workers || error("worker index outside 1:$workers")
    affinity = Generic.cpu_affinity()
    expected_cpu = worker == 1 ? "0" : "2"
    affinity == expected_cpu || error(
        "worker $worker must be pinned to CPU $expected_cpu, found $affinity")
    entries = Generic.source_lock_entries(campaign, campaign_record)
    Generic.verify_frozen(campaign, entries)
    reference_path = joinpath(campaign,
        campaign_record["paths"]["reference_index"])
    Generic.sha_file(reference_path) ==
        campaign_record["provenance"]["reference_index_sha256"] || error(
            "reference index changed")
    reference = Generic.load_reference(reference_path)
    all(occursin("-h1-", identifier) for identifier in keys(reference)) ||
        error("reference index differs from hydrophone 1")
    runtime = joinpath(campaign,
        campaign_record["paths"]["frozen_runtime"])
    environment = joinpath(campaign,
        campaign_record["paths"]["frozen_environment"])
    realpath(dirname(Base.active_project())) == realpath(environment) || error(
        "worker must use the frozen campaign environment")
    modules = Frozen.load_modules(runtime, decoder)
    sonique = joinpath(campaign,
        campaign_record["paths"]["frozen_sonique"])
    paper = Generic.load_support_latest(sonique)
    stop_marker = joinpath(campaign, "partition_runs", partition_label,
        "stop.requested")
    result = Base.invokelatest(run_loaded_range, campaign, worker,
        campaign_record, entries, reference, modules, paper, affinity,
        ordinal_start, ordinal_stop, partition_label, stop_marker)
    println("worker $worker $(result["status"]): " *
            "$(result["completed"]) new cases")
    0
end

end # module RunLSParityADMMOrdinalRangeWorker

exit(RunLSParityADMMOrdinalRangeWorker.main())
