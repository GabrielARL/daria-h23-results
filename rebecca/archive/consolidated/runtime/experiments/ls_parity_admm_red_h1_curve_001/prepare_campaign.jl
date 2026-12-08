#!/usr/bin/env julia

module PrepareLSParityADMMRedH1Campaign

using Dates
using SHA
using TOML

include(joinpath(@__DIR__, "..",
    "rebecca_fast_full_red_curve_001", "prepare_campaign.jl"))
const Fast = PrepareRebeccaFastFullRedCampaign
const Generic = Fast.Generic

const ATTEMPT_ID = "R3-LS-PARITY-ADMM-RED-H1-REPEAT-001"
const DISPLAY_LABEL = ATTEMPT_ID
const RECEIVER_RELATIVE = joinpath("experiments",
    "ls_parity_admm_red_h1_curve_001", "receiver.jl")
const ADAPTER_RELATIVE = joinpath("experiments",
    "ls_parity_admm_red_h1_curve_001", "receiver_adapter.jl")
const LS_RELATIVE = joinpath("experiments",
    "ls_parity_admm_red_h1_curve_001", "least_squares_parity_admm.jl")
const RECEIVER_SHA256 =
    "7d7e1175b40efe0578f4257e819ce6b234d4a8dcb85efb89e928bbe65317444d"
const ADAPTER_SHA256 =
    "88e1ab45f89b792a037a09b2213f10145da13be6ec3b614676001a02ceb3072f"
const LS_SHA256 =
    "05aa8b5dd44428f3a101f76555de65eec52f38911519b1057fee6c47db5fe4f7"
const SONIQUE_COMMIT = "590347bb8fb09af2e8b4f8bd5d7322a411853a1e"
const EXPECTED_CASES = 9_024
const REQUIRED = (
    "out", "runtime", "sonique", "environment", "daria", "ls-source",
    "data", "reference-index", "reference-receipt", "anchor-receipt",
    "workers", "time-limit",
)

sha_file(path) = bytes2hex(open(SHA.sha256, path))

function parse_options(args)
    iseven(length(args)) || error("arguments must be --key value pairs")
    result = Dict{String,String}()
    for index in 1:2:length(args)
        startswith(args[index], "--") || error("expected --option")
        key = args[index][3:end]
        key in REQUIRED || error("unsupported option --$key")
        haskey(result, key) && error("duplicate option --$key")
        isempty(args[index + 1]) && error("empty option --$key")
        result[key] = args[index + 1]
    end
    for key in REQUIRED
        haskey(result, key) || error("missing required option --$key")
    end
    result
end

function verify_anchor_receipt(path, runtime, ls_source)
    receipt = TOML.parsefile(path)
    get(receipt, "status", "") == "passed" || error(
        "anchor receipt did not pass")
    get(receipt, "attempt_id", "") == ATTEMPT_ID || error(
        "anchor receipt attempt changed")
    get(receipt, "case_id", "") == "p05-snr30-red1-h1-f23" || error(
        "anchor receipt identity changed")
    Int(get(receipt, "repeats", 0)) == 2 || error(
        "anchor receipt does not record two repeats")
    get(receipt, "deterministic_output", false) === true || error(
        "anchor receipt does not certify deterministic output")
    get(receipt, "warmed_time_gate_passed", false) === true || error(
        "anchor receipt did not pass the warmed 60-second gate")
    get(receipt, "warmed_allocation_gate_passed", false) === true || error(
        "anchor receipt did not pass the warmed 6-GiB allocation gate")
    Int(get(receipt, "outer_updates", 0)) == 50 || error(
        "anchor update count changed")
    Float64(get(receipt, "lambda", NaN)) == 4.0 || error(
        "anchor lambda changed")
    Float64(get(receipt, "rho", NaN)) == 3.0 || error(
        "anchor rho changed")
    get(receipt, "least_squares_source_sha256", "") == LS_SHA256 || error(
        "anchor least-squares source changed")
    get(receipt, "receiver_adapter_source_sha256", "") == ADAPTER_SHA256 || error(
        "anchor adapter source changed")
    sha_file(joinpath(runtime, ADAPTER_RELATIVE)) == ADAPTER_SHA256 || error(
        "live adapter source changed")
    sha_file(ls_source) == LS_SHA256 || error(
        "live least-squares source changed")
    get(receipt, "timed_anchor_finalized", false) === true || error(
        "anchor receipt is not the finalized /usr/bin/time -v result")
    get(receipt, "preflight_eligible", false) === true || error(
        "anchor receipt is not preflight eligible")
    get(receipt, "campaign_launch_authorized", true) === false || error(
        "anchor receipt improperly authorizes campaign launch")
    for (field, relative) in (
            "runner_source_sha256" => joinpath("experiments",
                "ls_parity_admm_red_h1_curve_001", "run_anchor.jl"),
            "wrapper_source_sha256" => joinpath("experiments",
                "ls_parity_admm_red_h1_curve_001", "run_anchor_with_time.sh"),
            "experiment_card_sha256" => joinpath("experiments",
                "ls_parity_admm_red_h1_curve_001", "EXPERIMENT_CARD.md"))
        String(get(receipt, field, "")) == sha_file(joinpath(runtime, relative)) ||
            error("anchor receipt source hash changed for $relative")
    end
    digest = String(get(receipt, "measured_time_artifact_sha256", ""))
    occursin(r"^[0-9a-f]{64}$", digest) || error(
        "anchor measured-time artifact hash is invalid")
    artifact_name = String(get(receipt, "measured_time_artifact", ""))
    basename(artifact_name) == artifact_name && !isempty(artifact_name) || error(
        "anchor measured-time artifact path is invalid")
    artifact_path = joinpath(dirname(path), artifact_name)
    isfile(artifact_path) || error(
        "anchor measured-time artifact is absent: $artifact_path")
    sha_file(artifact_path) == digest || error(
        "anchor measured-time artifact hash changed")
    artifact_hashes = get(receipt, "artifact_sha256", Dict{String,Any}())
    get(artifact_hashes, artifact_name, "") == digest || error(
        "anchor receipt artifact map does not authenticate GNU time output")
    for (relative_raw, expected_raw) in artifact_hashes
        relative = normpath(String(relative_raw))
        isabspath(relative) && error("anchor artifact path is absolute")
        (relative == ".." || startswith(relative, "..$(Base.Filesystem.path_separator)")) &&
            error("anchor artifact escapes its result root: $relative")
        candidate = joinpath(dirname(path), relative)
        isfile(candidate) || error("anchor artifact is absent: $relative")
        sha_file(candidate) == String(expected_raw) || error(
            "anchor artifact hash changed: $relative")
    end
    max_rss = Int(get(receipt, "measured_time_max_rss_kib", -1))
    0 < max_rss <= 6 * 1024^2 || error(
        "anchor maximum RSS exceeds the 6-GiB gate")
    (; receipt, artifact_path, artifact_name, digest, max_rss)
end

function main(args=ARGS)
    options = parse_options(args)
    VERSION == v"1.12.6" || error("campaign requires Julia 1.12.6")
    Threads.nthreads() == 1 || error("preparation requires one Julia thread")
    parse(Int, options["workers"]) == 2 || error(
        "campaign requires exactly two workers")
    parse(Float64, options["time-limit"]) == 60.0 || error(
        "campaign requires the registered 60-second post-return limit")

    runtime = realpath(abspath(options["runtime"]))
    sonique = realpath(abspath(options["sonique"]))
    environment = realpath(abspath(options["environment"]))
    daria = realpath(abspath(options["daria"]))
    ls_source = realpath(abspath(options["ls-source"]))
    data = realpath(abspath(options["data"]))
    reference_index = realpath(abspath(options["reference-index"]))
    reference_receipt = realpath(abspath(options["reference-receipt"]))
    anchor_receipt = realpath(abspath(options["anchor-receipt"]))
    output = abspath(options["out"])
    ispath(output) && error("refusing to replace existing campaign root: $output")

    sha_file(joinpath(runtime, RECEIVER_RELATIVE)) == RECEIVER_SHA256 ||
        error("receiver source changed")
    sha_file(joinpath(runtime, ADAPTER_RELATIVE)) == ADAPTER_SHA256 ||
        error("receiver adapter source changed")
    sha_file(ls_source) == LS_SHA256 || error("least-squares source changed")
    anchor = verify_anchor_receipt(anchor_receipt, runtime, ls_source)
    Generic.verify_reference(reference_index, reference_receipt; hydrophone=1)
    capture_hashes = Generic.verify_data_captures(data, reference_index)
    sonique_commit = Generic.require_clean_sonique(sonique)
    sonique_commit == SONIQUE_COMMIT || error(
        "Sonique commit differs from the frozen Figure-13 reconstruction")

    source_list = joinpath(@__DIR__, "source_list.txt")
    trace_contract_relative = joinpath("experiments",
        "ls_parity_admm_red_h1_curve_001", "trace_contract.toml")
    source_options = Dict(
        "decoder-file" => RECEIVER_RELATIVE,
        "source-list" => source_list,
        "trace-contract" => trace_contract_relative,
    )
    relatives = Generic.runtime_sources(runtime, source_options)
    live_src = sort([
        relpath(joinpath(directory, name), runtime)
        for (directory, _, files) in walkdir(joinpath(runtime, "src"))
        for name in files if endswith(name, ".jl")
    ])
    all(relative -> relative in relatives, live_src) || error(
        "runtime source closure omits src/**/*.jl")
    daria_relatives = Fast.daria_sources(daria)
    trace_contract = TOML.parsefile(joinpath(runtime, trace_contract_relative))

    mkpath(output)
    frozen = joinpath(output, "frozen")
    frozen_runtime = joinpath(frozen, "rebecca", "runtime")
    frozen_sonique = joinpath(frozen, "sonique")
    frozen_environment = joinpath(frozen, "environment")
    frozen_daria = joinpath(frozen, "daria")
    frozen_evidence = joinpath(frozen, "evidence")
    try
        Generic.copy_runtime(runtime, frozen_runtime, relatives)
        Generic.copy_file_checked(ls_source, joinpath(frozen_runtime, LS_RELATIVE))
        sonique_files = Generic.copy_sonique(sonique, frozen_sonique)
        environment_source = Fast.copy_environment(
            environment, frozen_environment)
        Fast.copy_daria(daria, frozen_daria, daria_relatives)
        mkpath(frozen_evidence)
        Generic.copy_file_checked(reference_index,
            joinpath(frozen_evidence, "reference_index.csv"))
        Generic.copy_file_checked(reference_receipt,
            joinpath(frozen_evidence, "reference_receipt.toml"))
        Generic.copy_file_checked(anchor_receipt,
            joinpath(frozen_evidence, "anchor_receipt.toml"))
        Generic.copy_file_checked(anchor.artifact_path,
            joinpath(frozen_evidence, anchor.artifact_name))

        entries = Generic.hash_tree(frozen)
        lock_path = joinpath(output, "frozen_sha256.csv")
        Generic.write_source_lock(lock_path, entries)
        campaign = Dict{String,Any}(
            "schema_version" => 1,
            "status" => "prepared",
            "attempt_id" => ATTEMPT_ID,
            "display_label" => DISPLAY_LABEL,
            "prepared_utc" => string(now(UTC)),
            "population" => Dict(
                "configurations" => ["n1024-p025", "n1024-p05", "n1024-p15"],
                "captures" => collect(1:4),
                "hydrophone" => 1,
                "snr_db" => collect(0.0:2.0:30.0),
                "frames" => collect(1:47),
                "expected_cases" => EXPECTED_CASES,
                "expected_cells" => 192,
                "frames_per_cell" => 47,
            ),
            "decoder" => Dict(
                "attempt_id" => ATTEMPT_ID,
                "source_file" => RECEIVER_RELATIVE,
                "source_sha256" => RECEIVER_SHA256,
                "module" => "LSParityADMMRedH1Receiver",
                "symbol" => "decode_prepared",
                "prepare_symbol" => "prepare_registered_plan",
                "scrub_symbol" => "dynamic_scrub_issues",
                "warmup_symbol" => "",
                "time_limit_seconds" => 60.0,
                "max_bp_calls" => 0,
                "max_minsum_calls" => 0,
                "max_decoder_derivative_calls" => 0,
                "trace_contract" => trace_contract,
            ),
            "preflight" => Dict(
                "required" => true,
                "receipt" => "preflight/receipt.toml",
                "configurations" => ["n1024-p025", "n1024-p05", "n1024-p15"],
                "capture" => 1,
                "hydrophone" => 1,
                "snr_db" => 30.0,
                "frame" => 23,
                "repeats" => 2,
                "warmed_time_gate_seconds" => 60.0,
                "warmed_allocation_gate_bytes" => 6 * 1024^3,
                "ber_gate" => false,
                "retuning_authorized" => false,
            ),
            "execution" => Dict(
                "workers" => 2,
                "cpu_affinity" => [0, 2],
                "julia_version" => string(VERSION),
                "julia_threads_per_worker" => 1,
                "blas_threads_per_worker" => 1,
                "fftw_threads_per_worker" => 1,
                "omp_threads_per_worker" => 1,
                "thread_environment" => Dict(
                    "JULIA_NUM_THREADS" => "1",
                    "OPENBLAS_NUM_THREADS" => "1",
                    "OMP_NUM_THREADS" => "1",
                    "MKL_NUM_THREADS" => "1",
                    "BLIS_NUM_THREADS" => "1",
                    "GOTO_NUM_THREADS" => "1",
                    "VECLIB_MAXIMUM_THREADS" => "1",
                    "NUMEXPR_NUM_THREADS" => "1",
                    "FFTW_NUM_THREADS" => "1",
                    "OMP_DYNAMIC" => "FALSE",
                    "MKL_DYNAMIC" => "FALSE",
                ),
                "truth_policy" =>
                    "raw decoder output and trace durable before truth scoring",
                "result_policy" =>
                    "compact atomic per-case directory; no certificate filtering of BER",
                "plan_policy" =>
                    "one persistent static plan per configuration and worker; fresh problem, parity state, and workspace per frame",
            ),
            "paths" => Dict(
                "data_root" => data,
                "frozen_runtime" => "frozen/rebecca/runtime",
                "frozen_sonique" => "frozen/sonique",
                "frozen_environment" => "frozen/environment",
                "frozen_daria" => "frozen/daria",
                "reference_index" => "frozen/evidence/reference_index.csv",
                "reference_receipt" => "frozen/evidence/reference_receipt.toml",
                "anchor_receipt" => "frozen/evidence/anchor_receipt.toml",
                "anchor_measured_time_artifact" =>
                    joinpath("frozen", "evidence", anchor.artifact_name),
                "source_lock" => "frozen_sha256.csv",
                "preflight_receipt" => "preflight/receipt.toml",
            ),
            "provenance" => Dict(
                "source_runtime" => runtime,
                "source_sonique" => sonique,
                "source_daria" => daria,
                "sonique_commit" => sonique_commit,
                "runtime_files" => length(relatives) + 1,
                "runtime_src_julia_files" => length(live_src),
                "daria_source_files" => length(daria_relatives),
                "sonique_files" => length(sonique_files),
                "frozen_files" => length(entries),
                "frozen_lock_sha256" => sha_file(lock_path),
                "receiver_source_sha256" => RECEIVER_SHA256,
                "adapter_source_sha256" => ADAPTER_SHA256,
                "least_squares_source_sha256" => LS_SHA256,
                "anchor_receipt_sha256" => sha_file(
                    joinpath(frozen_evidence, "anchor_receipt.toml")),
                "anchor_measured_time_artifact_sha256" =>
                    sha_file(joinpath(frozen_evidence, anchor.artifact_name)),
                "anchor_measured_time_max_rss_kib" => anchor.max_rss,
                "campaign_attempt_id" => ATTEMPT_ID,
                "reference_hydrophone" => 1,
                "reference_index_sha256" => sha_file(
                    joinpath(frozen_evidence, "reference_index.csv")),
                "reference_receipt_sha256" => sha_file(
                    joinpath(frozen_evidence, "reference_receipt.toml")),
                "runtime_project_sha256" => sha_file(
                    joinpath(frozen_runtime, "Project.toml")),
                "runtime_manifest_sha256" => sha_file(
                    joinpath(frozen_runtime, "Manifest.toml")),
                "environment_project_sha256" => sha_file(
                    joinpath(frozen_environment, "Project.toml")),
                "environment_manifest_sha256" => sha_file(
                    joinpath(frozen_environment, "Manifest.toml")),
                "source_environment_project_sha256" =>
                    environment_source.source_project_sha256,
                "source_environment_manifest_sha256" =>
                    environment_source.source_manifest_sha256,
                "trace_contract_sha256" => sha_file(
                    joinpath(frozen_runtime, trace_contract_relative)),
                "data_capture_sha256" => capture_hashes,
            ),
        )
        Generic.save_toml(joinpath(output, "campaign.toml"), campaign)
        mkpath(joinpath(output, "cases"))
        mkpath(joinpath(output, "logs"))
        mkpath(joinpath(output, "preflight"))
        Generic.make_read_only(frozen)
        println("Prepared immutable least-squares H1 campaign: $output")
        println("attempt=$ATTEMPT_ID cases=$EXPECTED_CASES workers=2 cpus=0,2")
        println("No preflight or scientific case was run.")
        0
    catch
        open(joinpath(output, "PREPARATION_FAILED.txt"), "w") do io
            println(io, "Preparation failed at $(now(UTC)); do not launch this root.")
        end
        rethrow()
    end
end

end # module PrepareLSParityADMMRedH1Campaign

if abspath(PROGRAM_FILE) == @__FILE__
    exit(PrepareLSParityADMMRedH1Campaign.main())
end
