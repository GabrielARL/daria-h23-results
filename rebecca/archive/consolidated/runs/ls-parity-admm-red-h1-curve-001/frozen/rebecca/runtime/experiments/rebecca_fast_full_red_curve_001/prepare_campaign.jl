#!/usr/bin/env julia

module PrepareRebeccaFastFullRedCampaign

using Dates
using SHA
using TOML

include(joinpath(@__DIR__, "..", "rebecca_red_curve_001", "prepare_campaign.jl"))
const Generic = PrepareRebeccaRedCampaign

const ATTEMPT_ID = "REBECCA-FAST-FULL-RED-CURVE-001"
const DISPLAY_LABEL = "REBECCA (fast-full)"
const RECEIVER_ATTEMPT_ID = "FIX-FAST-FULLC-01"
const RECEIVER_RELATIVE =
    joinpath("experiments", "fix_fast_fullc_01", "fullc_nms_2pass.jl")
const RECEIVER_SHA256 =
    "037f55eb0d5b610a768730beeb2d1241c036a6e3898a432f160f6aa784baa990"
const EXPECTED_CASES = 9_024
const REQUIRED = (
    "out", "runtime", "sonique", "environment", "daria", "data",
    "reference-index", "reference-receipt", "workers", "time-limit",
)
const OPTIONAL = ("hydrophone", "campaign-attempt-id")

sha_file(path) = bytes2hex(open(SHA.sha256, path))

function parse_options(args)
    iseven(length(args)) || error("arguments must be --key value pairs")
    result = Dict{String,String}()
    for index in 1:2:length(args)
        startswith(args[index], "--") || error("expected --option")
        key = args[index][3:end]
        key in (REQUIRED..., OPTIONAL...) || error("unsupported option --$key")
        haskey(result, key) && error("duplicate option --$key")
        isempty(args[index + 1]) && error("empty option --$key")
        result[key] = args[index + 1]
    end
    for key in REQUIRED
        haskey(result, key) || error("missing required option --$key")
    end
    result
end

function selected_hydrophone(options)
    value = tryparse(Int, get(options, "hydrophone", "1"))
    value !== nothing && value in 1:3 ||
        error("--hydrophone must be 1, 2, or 3")
    value
end

function selected_attempt_id(options, hydrophone)
    default = hydrophone == 1 ? ATTEMPT_ID :
        "REBECCA-FAST-FULL-RED-H$(hydrophone)-CURVE-001"
    attempt = get(options, "campaign-attempt-id", default)
    matched = match(
        r"^REBECCA-FAST-FULL-RED(?:-H([123]))?-CURVE-[0-9]{3}$", attempt)
    matched === nothing && error("invalid --campaign-attempt-id: $attempt")
    encoded = matched.captures[1]
    if hydrophone == 1
        (encoded === nothing || encoded == "1") ||
            error("campaign attempt ID does not identify hydrophone 1")
    else
        encoded == string(hydrophone) ||
            error("campaign attempt ID does not identify hydrophone $hydrophone")
    end
    attempt
end

function parse_positive_int(value, name)
    parsed = tryparse(Int, value)
    parsed !== nothing && parsed > 0 || error("--$name must be a positive integer")
    parsed
end

function parse_positive_float(value, name)
    parsed = tryparse(Float64, value)
    parsed !== nothing && isfinite(parsed) && parsed > 0 ||
        error("--$name must be positive and finite")
    parsed
end

function daria_sources(root)
    source = joinpath(root, "runtime", "src")
    isdir(source) || error("DARIA runtime source is absent: $source")
    relatives = sort([
        relpath(joinpath(directory, name), root)
        for (directory, _, files) in walkdir(source)
        for name in files if endswith(name, ".jl")
    ])
    isempty(relatives) && error("DARIA source closure is empty")
    relatives
end

function copy_daria(root, destination, relatives)
    for relative in relatives
        Generic.copy_file_checked(
            joinpath(root, relative), joinpath(destination, relative))
    end
end

function copy_environment(template, destination)
    project_source = joinpath(template, "Project.toml")
    manifest_source = joinpath(template, "Manifest.toml")
    isfile(project_source) && isfile(manifest_source) ||
        error("environment template is incomplete")
    mkpath(destination)
    Generic.copy_file_checked(project_source, joinpath(destination, "Project.toml"))
    manifest = TOML.parsefile(manifest_source)
    dependencies = manifest["deps"]
    for (name, relative) in (
            "JadeJcade" => "../rebecca/runtime",
            "JunaCore" => "../sonique/research/jade/JadeCore")
        haskey(dependencies, name) || error("environment manifest lacks $name")
        tables = dependencies[name]
        tables isa AbstractVector && length(tables) == 1 ||
            error("environment manifest has ambiguous $name entry")
        tables[1]["path"] = relative
    end
    Generic.save_toml(joinpath(destination, "Manifest.toml"), manifest)
    (; source_project_sha256=sha_file(project_source),
       source_manifest_sha256=sha_file(manifest_source))
end

function main(args=ARGS)
    options = parse_options(args)
    VERSION == v"1.12.6" || error("campaign requires Julia 1.12.6")
    Threads.nthreads() == 1 || error("preparation requires one Julia thread")
    workers = parse_positive_int(options["workers"], "workers")
    time_limit = parse_positive_float(options["time-limit"], "time-limit")
    hydrophone = selected_hydrophone(options)
    campaign_attempt_id = selected_attempt_id(options, hydrophone)
    runtime = realpath(abspath(options["runtime"]))
    sonique = realpath(abspath(options["sonique"]))
    environment = realpath(abspath(options["environment"]))
    daria = realpath(abspath(options["daria"]))
    data = realpath(abspath(options["data"]))
    output = abspath(options["out"])
    ispath(output) && error("refusing to replace existing campaign root: $output")
    reference_index = realpath(abspath(options["reference-index"]))
    reference_receipt = realpath(abspath(options["reference-receipt"]))
    Generic.verify_reference(
        reference_index, reference_receipt; hydrophone=hydrophone)
    capture_hashes = Generic.verify_data_captures(data, reference_index)
    sonique_commit = Generic.require_clean_sonique(sonique)
    receiver_path = joinpath(runtime, RECEIVER_RELATIVE)
    sha_file(receiver_path) == RECEIVER_SHA256 ||
        error("FIX-FAST-FULLC-01 source changed")

    source_list = joinpath(@__DIR__, "source_list.txt")
    trace_contract_relative = joinpath("experiments",
        "rebecca_fast_full_red_curve_001", "trace_contract.toml")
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
    all(relative -> relative in relatives, live_src) ||
        error("runtime source closure omits src/**/*.jl")
    daria_relatives = daria_sources(daria)
    trace_contract = TOML.parsefile(joinpath(runtime, trace_contract_relative))

    mkpath(output)
    frozen = joinpath(output, "frozen")
    # Keep the suite's live sibling layout inside the frozen tree.  The
    # byte-identical receiver climbs four levels from
    # rebecca/runtime/experiments/fix_fast_fullc_01 to include daria/....
    frozen_runtime = joinpath(frozen, "rebecca", "runtime")
    frozen_sonique = joinpath(frozen, "sonique")
    frozen_environment = joinpath(frozen, "environment")
    frozen_daria = joinpath(frozen, "daria")
    frozen_evidence = joinpath(frozen, "evidence")
    try
        Generic.copy_runtime(runtime, frozen_runtime, relatives)
        sonique_files = Generic.copy_sonique(sonique, frozen_sonique)
        environment_source = copy_environment(environment, frozen_environment)
        copy_daria(daria, frozen_daria, daria_relatives)
        mkpath(frozen_evidence)
        Generic.copy_file_checked(reference_index,
            joinpath(frozen_evidence, "reference_index.csv"))
        Generic.copy_file_checked(reference_receipt,
            joinpath(frozen_evidence, "reference_receipt.toml"))

        entries = Generic.hash_tree(frozen)
        lock_path = joinpath(output, "frozen_sha256.csv")
        Generic.write_source_lock(lock_path, entries)
        campaign = Dict{String,Any}(
            "schema_version" => 1,
            "status" => "prepared",
            "attempt_id" => campaign_attempt_id,
            "display_label" => DISPLAY_LABEL,
            "prepared_utc" => string(now(UTC)),
            "population" => Dict(
                "configurations" => ["n1024-p025", "n1024-p05", "n1024-p15"],
                "captures" => collect(1:4),
                "hydrophone" => hydrophone,
                "snr_db" => collect(0.0:2.0:30.0),
                "frames" => collect(1:47),
                "expected_cases" => EXPECTED_CASES,
                "expected_cells" => 192,
                "frames_per_cell" => 47,
            ),
            "decoder" => Dict(
                "attempt_id" => RECEIVER_ATTEMPT_ID,
                "source_file" => RECEIVER_RELATIVE,
                "source_sha256" => RECEIVER_SHA256,
                "module" => "FixFastFullC01",
                "symbol" => "decode_prepared",
                "prepare_symbol" => "prepare_registered_plan",
                "scrub_symbol" => "dynamic_scrub_issues",
                "warmup_symbol" => "",
                "time_limit_seconds" => time_limit,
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
                "hydrophone" => hydrophone,
                "snr_db" => 30.0,
                "frame" => 23,
                "repeats" => 2,
                "frame_threshold_seconds" => 2.0,
                "normalized_threshold_seconds_per_1000_payload_bits" => 1.0,
            ),
            "execution" => Dict(
                "workers" => workers,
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
                    "decoder output and trace durable before truth scoring",
                "result_policy" =>
                    "compact atomic per-case directory; no certificate filtering of BER",
                "plan_policy" =>
                    "one persistent prepared plan per configuration and worker",
            ),
            "paths" => Dict(
                "data_root" => data,
                "frozen_runtime" => "frozen/rebecca/runtime",
                "frozen_sonique" => "frozen/sonique",
                "frozen_environment" => "frozen/environment",
                "frozen_daria" => "frozen/daria",
                "reference_index" => "frozen/evidence/reference_index.csv",
                "reference_receipt" => "frozen/evidence/reference_receipt.toml",
                "source_lock" => "frozen_sha256.csv",
                "preflight_receipt" => "preflight/receipt.toml",
            ),
            "provenance" => Dict(
                "source_runtime" => runtime,
                "source_sonique" => sonique,
                "source_daria" => daria,
                "sonique_commit" => sonique_commit,
                "runtime_files" => length(relatives),
                "runtime_src_julia_files" => length(live_src),
                "daria_source_files" => length(daria_relatives),
                "sonique_files" => length(sonique_files),
                "frozen_files" => length(entries),
                "frozen_lock_sha256" => sha_file(lock_path),
                "receiver_source_sha256" => RECEIVER_SHA256,
                "campaign_attempt_id" => campaign_attempt_id,
                "reference_hydrophone" => hydrophone,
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
        println("Prepared immutable $DISPLAY_LABEL campaign: $output")
        println("attempt=$campaign_attempt_id hydrophone=$hydrophone")
        println("cases=$EXPECTED_CASES workers=$workers; no scientific case was run")
        println("Run the frozen three-layout repeated preflight before launch.")
        0
    catch
        open(joinpath(output, "PREPARATION_FAILED.txt"), "w") do io
            println(io, "Preparation failed at $(now(UTC)); do not launch this root.")
        end
        rethrow()
    end
end

end # module

if abspath(PROGRAM_FILE) == @__FILE__
    exit(PrepareRebeccaFastFullRedCampaign.main())
end
