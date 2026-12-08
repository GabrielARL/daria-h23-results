#!/usr/bin/env julia

module RunSmoothMetricAblationAWGN

using Dates
using LinearAlgebra
using Printf
using Random
using SHA
using Statistics
using TOML

const BP_GD_ROOT = realpath(joinpath(@__DIR__, "..", ".."))
const JADE_ROOT = "/home/gabiel/Documents/GitHub/JadeJcade"
const BASE_RUNNER_PATH = joinpath(
    BP_GD_ROOT, "experiments", "rq3_gbpe_smooth_exact_awgn_001",
    "run_smooth_exact.jl")
include(BASE_RUNNER_PATH)
const BASE = RunSmoothExactGBPEAWGN
const RTR = BASE.RTR
const AWGN = BASE.AWGN

const SOLVER_PATH = joinpath(@__DIR__, "smooth_metric_solver.jl")
include(SOLVER_PATH)
using .SmoothMetricGBPEAWGN
const SOL = SmoothMetricGBPEAWGN

const EXPERIMENT_ID = "RQ3-GBPE-SMOOTH-METRIC-ABLATION-001"
const GRAPH_SHA256 =
    "94d94376995c6eb9e21a5859dde6354d7233f61634b5dbdc91fd70653f5f6e2d"
const RETAINED_INPUT_PATH = "/home/gabiel/Documents/GitHub/bp-gd-runs/" *
    "rq3-check-local-factorial-awgn-001-20261110/strict_input_freeze.csv"
const RETAINED_INPUT_SHA256 =
    "a1b838f12e88a12965c94b4a90afa27a12951777265cce4a708f0694c605f8e3"
const RETAINED_RUN_ROOT = "/home/gabiel/Documents/GitHub/bp-gd-runs/" *
    "rq3-gbpe-g1-smooth-exact-support-awgn-001-20261111"
const RETAINED_SCORED_PATH = joinpath(RETAINED_RUN_ROOT, "scored_frames.csv")
const RETAINED_SCORED_SHA256 =
    "8a488ce33239781edf8cd9ca156fcf7d0e10c8891657604bef57fb975743b0a1"
const RETAINED_EE_PATH = joinpath(
    RETAINED_RUN_ROOT, "candidate", "arm_1111.csv")
const RETAINED_EE_SHA256 =
    "21abd4b796c28c98f69f3aa843cb5c183aed894a7006318eb5c8459bf99c63fe"

const CARD_PATH = joinpath(
    BP_GD_ROOT, "research", "rq3_gbpe_smooth_metric_ablation_001_card.md")
const TEST_PATH = joinpath(@__DIR__, "test_smooth_metric.jl")
const ANALYSIS_PATH = joinpath(@__DIR__, "analyze_metric_ablation.py")

const ARMS = ("NE", "EN", "NN")
const FORBIDDEN_CONTROL_ARM = "EE"
const SNR_DB = 1.5
const FRAMES = 1:24
const CODED_BITS = 10_200
const INFORMATION_BITS = 5_100
const EXPECTED_CASES_PER_ARM = length(FRAMES)
const SUPPORT_TOLERANCE = 1.0e-10
const WALL_LIMIT_SECONDS = 7_200.0
const BENCHMARK_REPETITIONS = 3
const BENCHMARK_RECEIPT_NAME = "benchmark_receipt.toml"
const WALL_START_RECEIPT_NAME = "stage_a_wall_start.toml"
const WALL_COMPLETE_RECEIPT_NAME = "stage_a_wall_complete.toml"
const WALL_FAILURE_RECEIPT_NAME = "stage_a_wall_failure.toml"

file_sha256(path::AbstractString) = BASE.file_sha256(path)
hash_values(values...) = BASE.hash_values(values...)
write_csv(args...) = BASE.write_csv(args...)
read_csv_table(path::AbstractString) = BASE.read_csv_table(path)
read_csv(path::AbstractString) = BASE.read_csv(path)
write_toml(path::AbstractString, value) = BASE.write_toml(path, value)
require_single_thread() = BASE.require_single_thread()
require_new_file(path::AbstractString) = BASE.require_new_file(path)
require_empty_output(path::AbstractString) = BASE.require_empty_output(path)
pack_bits(bits::AbstractVector{Bool}) = BASE.pack_bits(bits)
unpack_bits(bytes::Vector{UInt8}, count::Int) = BASE.unpack_bits(bytes, count)

struct CampaignClock
    start_ns::UInt64
    deadline_ns::UInt64
    boot_id::String
end

function boot_id()
    path = "/proc/sys/kernel/random/boot_id"
    isfile(path) || error("monotonic wall requires Linux boot identity")
    strip(read(path, String))
end

function campaign_clock()
    start_ns = time_ns()
    limit_ns = round(UInt64, WALL_LIMIT_SECONDS * 1.0e9)
    CampaignClock(start_ns, start_ns + limit_ns, boot_id())
end

function wall_elapsed_seconds(clock::CampaignClock)
    boot_id() == clock.boot_id ||
        error("system boot changed during the Stage-A wall")
    Float64(time_ns() - clock.start_ns) / 1.0e9
end

function require_wall(clock::CampaignClock, stage::AbstractString)
    elapsed = wall_elapsed_seconds(clock)
    time_ns() <= clock.deadline_ns ||
        error("Stage-A wall exceeded at $stage after $elapsed seconds")
    elapsed
end

function source_paths()
    jade_sources = String[]
    for (root, _, files) in walkdir(joinpath(JADE_ROOT, "src"))
        append!(jade_sources,
            joinpath.(root, filter(name -> endswith(name, ".jl"), files)))
    end
    sort!(jade_sources)
    paths = unique(vcat(
        [@__FILE__, SOLVER_PATH, TEST_PATH, ANALYSIS_PATH, CARD_PATH,
         BASE_RUNNER_PATH, BASE.SOLVER_PATH, BASE.REGISTERED_RUNNER,
         RTR.CORE_PATH, RTR.GENERATOR_PATH,
         joinpath(JADE_ROOT, "Project.toml"),
         joinpath(JADE_ROOT, "Manifest.toml")],
        jade_sources))
    all(isfile, paths) || begin
        missing = filter(path -> !isfile(path), paths)
        error("one or more required sources are missing: $(join(missing, ", "))")
    end
    paths
end

function source_manifest()
    Dict(abspath(path) => file_sha256(path) for path in source_paths())
end

function source_bundle_sha256(manifest=source_manifest())
    hash_values(["$(path)=$(manifest[path])"
                 for path in sort!(collect(keys(manifest)))])
end

function validate_retained_artifacts()
    file_sha256(RETAINED_SCORED_PATH) == RETAINED_SCORED_SHA256 ||
        error("retained scored comparator hash differs")
    file_sha256(RETAINED_EE_PATH) == RETAINED_EE_SHA256 ||
        error("retained EE candidate hash differs")
    true
end

function validate_input_table(path::AbstractString)
    file_sha256(path) == RETAINED_INPUT_SHA256 ||
        error("retained strict input table hash differs")
    rows = read_csv(path)
    expected_all = Set((snr, frame)
        for snr in (1.0, 1.25, 1.5, 1.75, 2.0) for frame in 1:200)
    length(rows) == length(expected_all) ||
        error("retained input table must contain 1,000 cases")
    observed = Set{Tuple{Float64,Int}}()
    for row in rows
        key = (parse(Float64, row["snr_db"]), parse(Int, row["frame"]))
        key in expected_all || error("unexpected retained input key $key")
        key in observed && error("duplicate retained input key $key")
        push!(observed, key)
        variance = parse(Float64, row["noise_variance"])
        isfinite(variance) && variance > 0.0 ||
            error("invalid noise variance at $key")
        for field in ("noise_sha256", "received_sha256", "llr_sha256")
            occursin(r"^[0-9a-f]{64}$", row[field]) ||
                error("invalid $field at $key")
        end
    end
    observed == expected_all || error("retained input population differs")
    rows
end

function candidate_source_slice()
    source = read(@__FILE__, String)
    start_marker = "# CANDIDATE_BOUNDARY_START"
    stop_marker = "# CANDIDATE_BOUNDARY_END"
    first_index = findfirst(start_marker, source)
    last_index = findfirst(stop_marker, source)
    first_index === nothing && error("candidate boundary start is missing")
    last_index === nothing && error("candidate boundary end is missing")
    first_index.stop < last_index.start ||
        error("candidate source boundary is inverted")
    source[first_index.stop + 1:last_index.start - 1]
end

function source_boundary_gate()
    candidate = read(SOLVER_PATH, String) * "\n" * candidate_source_slice()
    forbidden = Pair{String,Regex}[
        "BP decoder call" => r"\bbp_?decode\w*\s*\(",
        "normalized-min-sum call" =>
            r"\bnormalized_?min_?sum\w*\s*\(",
        "min-sum call" => r"\bmin_?sum\w*\s*\(",
        "sum-product call" => r"\bsum_?product\w*\s*\(",
        "active-set projector call" =>
            r"\b(?:project_even|parity_project_box|projector)\w*\s*\(",
        "transmitted-word access" =>
            r"\btransmitted(?:_word|_bits)?\b",
        "truth access" => r"\btruth(?:_context|_bits|_word)?\b",
    ]
    for (label, pattern) in forbidden
        occursin(pattern, candidate) && error("$label found in candidate path")
    end
    for label in ARMS
        SOL.arm_label(SOL.arm_from_label(label)) == label ||
            error("metric arm round-trip differs for $label")
    end
    SOL.arm_label(SOL.arm_from_label(FORBIDDEN_CONTROL_ARM)) ==
        FORBIDDEN_CONTROL_ARM || error("EE source control is unavailable")
    true
end

function run_gate()
    require_single_thread()
    source_boundary_gate()
    validate_retained_artifacts()
    validate_input_table(RETAINED_INPUT_PATH)
    command = Cmd([
        Base.julia_cmd().exec...,
        "--startup-file=no",
        "--threads=1",
        TEST_PATH,
    ])
    environment = copy(ENV)
    environment["OMP_NUM_THREADS"] = "1"
    environment["OPENBLAS_NUM_THREADS"] = "1"
    run(setenv(command, environment))
    println("gate_pass experiment_id=$EXPERIMENT_ID")
    true
end

function schedule_dictionary()
    Dict{String,Any}(
        "schema_version" => 1,
        "stage" => "A",
        "updates" => SOL.FROZEN_UPDATES,
        "binary_weight" => SOL.FROZEN_BINARY_WEIGHT,
        "eta_u" => SOL.FROZEN_ETA_U,
        "eta_a" => SOL.FROZEN_ETA_A,
        "rho" => SOL.FROZEN_RHO,
        "gamma" => SOL.FROZEN_GAMMA,
        "initialization_scale" => 0.5,
        "snr_db" => SNR_DB,
        "frames_first" => first(FRAMES),
        "frames_last" => last(FRAMES),
        "allowed_population_arms" => collect(ARMS),
        "forbidden_population_control" => FORBIDDEN_CONTROL_ARM,
        "local_representation" => "exact_even_pattern_probability_mean",
        "fixed_depth" => true,
        "early_stop" => false)
end

function candidate_context_and_plan()
    _, code, _ = RTR.code_and_plan(CODED_BITS, INFORMATION_BITS)
    AWGN._sha_graph(code) == GRAPH_SHA256 ||
        error("registered graph hash differs")
    channel_symbols = AWGN.qpsk_symbols(ones(Float64, CODED_BITS))
    plan = SOL.prepare_plan(code.check_vars, CODED_BITS)
    plan.edge_count == 30_600 ||
        error("registered Tanner edge count differs")
    (; channel_symbols), plan
end

function input_packet(context, snr::Float64, frame::Int)
    variance = AWGN.noise_variance_from_ebn0(
        snr, INFORMATION_BITS / CODED_BITS)
    rng = MersenneTwister(AWGN.NOISE_SEED + frame)
    unit_noise = complex.(
        randn(rng, length(context.channel_symbols)),
        randn(rng, length(context.channel_symbols))) ./ sqrt(2.0)
    received = context.channel_symbols .+ sqrt(variance) .* unit_noise
    llr = clamp.(AWGN.awgn_llrs(received, variance),
                 -AWGN.LLR_CLIP, AWGN.LLR_CLIP)
    (; variance, llr,
       noise_sha256=AWGN._sha_vector(unit_noise),
       received_sha256=AWGN._sha_vector(received),
       llr_sha256=AWGN._sha_vector(llr))
end

function benchmark(output_input::AbstractString)
    require_single_thread()
    run_gate()
    source_hashes = source_manifest()
    output = require_empty_output(output_input)
    _, plan = candidate_context_and_plan()
    synthetic_llr = Vector{Float64}(undef, plan.nbits)
    @inbounds for bit in 1:plan.nbits
        synthetic_llr[bit] = SOL.LLR_CLIP *
            sinpi(2.0 * (bit - 1) / plan.nbits)
    end
    maximum_seconds = Dict{String,Float64}()
    timing = Dict{String,Any}()
    trajectories = Dict{String,String}()
    for label in ARMS
        arm = SOL.arm_from_label(label)
        seconds = Float64[]
        expected_trajectory = nothing
        for repetition in 1:BENCHMARK_REPETITIONS
            timed = @timed SOL.decode(plan, synthetic_llr, arm)
            result = timed.value
            result.diagnostics.finite ||
                error("$label rehearsal $repetition became nonfinite")
            result.diagnostics.updates == SOL.FROZEN_UPDATES ||
                error("$label rehearsal update count differs")
            result.diagnostics.exact_support_max_violation <=
                SUPPORT_TOLERANCE ||
                error("$label rehearsal violates exact local support")
            if expected_trajectory === nothing
                expected_trajectory = result.trajectory_sha256
            else
                result.trajectory_sha256 == expected_trajectory ||
                    error("$label rehearsal trajectory differs")
            end
            push!(seconds, Float64(timed.time))
        end
        maximum_seconds[label] = maximum(seconds)
        timing[label] = Dict(
            "seconds" => seconds,
            "median_seconds" => median(seconds),
            "maximum_seconds" => maximum(seconds))
        trajectories[label] = expected_trajectory::String
    end
    projected_seconds = 1.5 * 2.0 * length(FRAMES) *
        sum(values(maximum_seconds))
    projected_seconds <= WALL_LIMIT_SECONDS ||
        error("rehearsal projects $projected_seconds seconds beyond wall")
    source_manifest() == source_hashes ||
        error("source changed during production-size rehearsals")
    receipt = Dict{String,Any}(
        "schema_version" => 1,
        "experiment_id" => EXPERIMENT_ID,
        "stage" => "A",
        "created_utc" => string(now(UTC)),
        "graph_sha256" => GRAPH_SHA256,
        "synthetic_llr_sha256" => hash_values(synthetic_llr),
        "repetitions_per_arm" => BENCHMARK_REPETITIONS,
        "timing" => timing,
        "trajectory_sha256" => trajectories,
        "projection_margin" => 1.5,
        "projected_total_stage_a_seconds" => projected_seconds,
        "wall_limit_seconds" => WALL_LIMIT_SECONDS,
        "fits_registered_wall" => true,
        "source_bundle_sha256" => source_bundle_sha256(source_hashes),
        "julia_version" => string(VERSION),
        "julia_threads" => Threads.nthreads(),
        "blas_threads" => BLAS.get_num_threads())
    path = require_new_file(joinpath(output, BENCHMARK_RECEIPT_NAME))
    write_toml(path, receipt)
    println("benchmark_receipt_sha256=", file_sha256(path))
    println("projected_total_stage_a_seconds=", projected_seconds)
    true
end

function require_benchmark_receipt(output::AbstractString,
                                   expected_source_bundle::AbstractString)
    path = joinpath(output, BENCHMARK_RECEIPT_NAME)
    isfile(path) || error("missing production-size benchmark receipt")
    receipt = TOML.parsefile(path)
    receipt["experiment_id"] == EXPERIMENT_ID ||
        error("benchmark experiment ID differs")
    receipt["stage"] == "A" || error("benchmark stage differs")
    receipt["fits_registered_wall"] == true ||
        error("benchmark does not fit registered wall")
    receipt["projected_total_stage_a_seconds"] <= WALL_LIMIT_SECONDS ||
        error("benchmark projection exceeds registered wall")
    receipt["source_bundle_sha256"] == expected_source_bundle ||
        error("source changed after benchmark")
    path, receipt
end

function freeze(output_input::AbstractString)
    require_single_thread()
    run_gate()
    paths = source_paths()
    output = abspath(output_input)
    isdir(output) ||
        error("benchmark OUTPUT must create output before freeze")
    sort(readdir(output)) == [BENCHMARK_RECEIPT_NAME] ||
        error("pre-freeze output must contain only benchmark receipt")
    source_hashes = source_manifest()
    source_bundle = source_bundle_sha256(source_hashes)
    benchmark_path, benchmark_data =
        require_benchmark_receipt(output, source_bundle)
    archived = BASE.archive_sources(output, paths)
    for path in keys(source_hashes)
        archived[path]["sha256"] == source_hashes[path] ||
            error("archived source differs: $path")
    end
    imported_input = joinpath(output, "imported_strict_input_freeze.csv")
    cp(RETAINED_INPUT_PATH, imported_input; force=false)
    file_sha256(imported_input) == RETAINED_INPUT_SHA256 ||
        error("copied input freeze differs")
    schedule_path = joinpath(output, "frozen_stage_a_schedule.toml")
    write_toml(schedule_path, schedule_dictionary())
    manifest = Dict{String,Any}(
        "schema_version" => 1,
        "experiment_id" => EXPERIMENT_ID,
        "stage" => "A",
        "created_utc" => string(now(UTC)),
        "graph_sha256" => GRAPH_SHA256,
        "retained_input_source" => RETAINED_INPUT_PATH,
        "retained_input_sha256" => RETAINED_INPUT_SHA256,
        "imported_input_path" => basename(imported_input),
        "imported_input_sha256" => file_sha256(imported_input),
        "retained_scored_sha256" => RETAINED_SCORED_SHA256,
        "retained_ee_candidate_sha256" => RETAINED_EE_SHA256,
        "schedule_path" => basename(schedule_path),
        "schedule_sha256" => file_sha256(schedule_path),
        "source_sha256" => source_hashes,
        "source_bundle_sha256" => source_bundle,
        "source_archive" => archived,
        "benchmark_receipt_path" => basename(benchmark_path),
        "benchmark_receipt_sha256" => file_sha256(benchmark_path),
        "projected_total_stage_a_seconds" =>
            benchmark_data["projected_total_stage_a_seconds"],
        "wall_limit_seconds" => WALL_LIMIT_SECONDS,
        "gate" => Dict(
            "synthetic_source_tests_passed" => true,
            "candidate_boundary_audit_passed" => true,
            "retained_comparator_hashes_passed" => true,
            "awgn_population_cases_opened" => 0),
        "candidate_boundary" => Dict(
            "allowed_arms" => collect(ARMS),
            "forbidden_population_control" => FORBIDDEN_CONTROL_ARM,
            "snr_db" => SNR_DB,
            "frames_first" => first(FRAMES),
            "frames_last" => last(FRAMES),
            "truth_read_by_candidate" => false,
            "syndrome_dependent_stopping" => false,
            "fixed_update_count" => SOL.FROZEN_UPDATES,
            "exact_support_tolerance" => SUPPORT_TOLERANCE),
        "registered_launch" => Dict(
            "benchmark" => "OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 " *
                "julia --startup-file=no --threads=1 " *
                "experiments/rq3_gbpe_smooth_metric_ablation_001/" *
                "run_metric_ablation.jl benchmark OUTPUT",
            "freeze" => "OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 " *
                "julia --startup-file=no --threads=1 " *
                "experiments/rq3_gbpe_smooth_metric_ablation_001/" *
                "run_metric_ablation.jl freeze OUTPUT",
            "launch_stage_a" =>
                "OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 " *
                "julia --startup-file=no --threads=1 " *
                "experiments/rq3_gbpe_smooth_metric_ablation_001/" *
                "run_metric_ablation.jl launch-stage-a OUTPUT",
            "score_stage_a" =>
                "OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 " *
                "julia --startup-file=no --threads=1 " *
                "experiments/rq3_gbpe_smooth_metric_ablation_001/" *
                "run_metric_ablation.jl score-stage-a OUTPUT"),
        "stage_b" => Dict(
            "status" => "dormant_requires_followup_activation",
            "new_frames_first" => 25,
            "new_frames_last" => 200,
            "untouched_ranges_authorized" => false))
    manifest_path = joinpath(output, "frozen_manifest.toml")
    write_toml(manifest_path, manifest)
    println("frozen_manifest_sha256=", file_sha256(manifest_path))
    println("source_bundle_sha256=", source_bundle)
    true
end

function require_frozen(output::AbstractString)
    path = joinpath(output, "frozen_manifest.toml")
    isfile(path) || error("missing frozen manifest")
    manifest = TOML.parsefile(path)
    manifest["experiment_id"] == EXPERIMENT_ID ||
        error("experiment ID differs")
    manifest["stage"] == "A" || error("frozen stage differs")
    current_sources = source_manifest()
    current_sources == manifest["source_sha256"] ||
        error("source changed after freeze")
    source_bundle_sha256(current_sources) ==
        manifest["source_bundle_sha256"] ||
        error("source bundle differs")
    manifest["wall_limit_seconds"] == WALL_LIMIT_SECONDS ||
        error("wall limit differs")
    require_benchmark_receipt(output, manifest["source_bundle_sha256"])
    imported = joinpath(output, manifest["imported_input_path"])
    file_sha256(imported) == RETAINED_INPUT_SHA256 ||
        error("imported input freeze changed")
    schedule_path = joinpath(output, manifest["schedule_path"])
    file_sha256(schedule_path) == manifest["schedule_sha256"] ||
        error("frozen schedule changed")
    TOML.parsefile(schedule_path) == schedule_dictionary() ||
        error("frozen schedule values differ")
    validate_retained_artifacts()
    manifest
end

function input_lookup(output::AbstractString, manifest)
    rows = validate_input_table(joinpath(output, manifest["imported_input_path"]))
    selected = filter(row ->
        parse(Float64, row["snr_db"]) == SNR_DB &&
        parse(Int, row["frame"]) in FRAMES, rows)
    length(selected) == length(FRAMES) ||
        error("Stage-A input subset differs")
    Dict(parse(Int, row["frame"]) => (;
        variance=parse(Float64, row["noise_variance"]),
        noise_sha256=row["noise_sha256"],
        received_sha256=row["received_sha256"],
        llr_sha256=row["llr_sha256"]) for row in selected)
end

function required_property(value, names::Symbol...)
    for name in names
        hasproperty(value, name) && return getproperty(value, name)
    end
    error("required property is missing; expected one of $(join(names, ", "))")
end

function terminal_metrics(plan, result)
    soft = result.soft_output
    length(soft) == plan.nbits || error("terminal soft-output width differs")
    hard = BitVector(value < 0.0 for value in soft)
    tie_count = count(iszero, soft)
    syndrome = 0
    @inbounds for check in 1:plan.nchecks
        parity = false
        for edge in plan.check_offsets[check]:(plan.check_offsets[check + 1] - 1)
            parity = xor(parity, hard[plan.edge_bits[edge]])
        end
        syndrome += parity
    end
    diagnostics = result.diagnostics
    residual_inf = Float64(required_property(
        diagnostics, :consensus_residual_inf, :residual_inf))
    residual_rms = Float64(required_property(
        diagnostics, :consensus_residual_rms, :residual_rms))
    support = Float64(required_property(
        diagnostics, :exact_support_max_violation))
    minimum_shared_s = Float64(required_property(
        diagnostics, :minimum_shared_s))
    minimum_covariance_trace = Float64(required_property(
        diagnostics, :minimum_covariance_trace))
    attenuation = Float64(required_property(
        diagnostics, :covariance_attenuation_norm_ratio))
    objective = Float64(required_property(diagnostics, :objective))
    augmented_objective = Float64(required_property(
        diagnostics, :augmented_objective))
    max_abs_u = Float64(required_property(diagnostics, :max_abs_u))
    max_abs_local_parameter = Float64(required_property(
        diagnostics, :max_abs_local_parameter))
    max_abs_scaled_multiplier = Float64(required_property(
        diagnostics, :max_abs_scaled_multiplier))
    fractionality = hasproperty(diagnostics, :fractionality) ?
        Float64(diagnostics.fractionality) : mean(1.0 .- abs.(soft))
    all(isfinite, (residual_inf, residual_rms, support,
                   minimum_shared_s, minimum_covariance_trace,
                   attenuation, fractionality, objective,
                   augmented_objective, max_abs_u,
                   max_abs_local_parameter, max_abs_scaled_multiplier)) ||
        error("terminal diagnostic became nonfinite")
    hasproperty(diagnostics, :syndrome_weight) &&
        Int(diagnostics.syndrome_weight) != syndrome &&
        error("independent syndrome differs from solver diagnostic")
    support <= SUPPORT_TOLERANCE ||
        error("terminal local state violates exact support")
    diagnostic_sha256 = hash_values(
        [residual_inf, residual_rms, support, minimum_shared_s,
         minimum_covariance_trace, attenuation, fractionality,
         objective, augmented_objective, max_abs_u,
         max_abs_local_parameter, max_abs_scaled_multiplier,
         Float64(syndrome), Float64(tie_count)], hard)
    (; hard, syndrome_weight=syndrome, parity_valid=iszero(syndrome),
       tie_count, hard_weight=count(hard), fractionality,
       consensus_residual_inf=residual_inf,
       consensus_residual_rms=residual_rms,
       exact_support_max_violation=support,
       minimum_shared_s, minimum_covariance_trace,
       covariance_attenuation_norm_ratio=attenuation,
       objective, augmented_objective, max_abs_u,
       max_abs_local_parameter, max_abs_scaled_multiplier,
       diagnostic_sha256)
end

function work_metrics(result)
    work = result.work
    operator_evaluations = Int(required_property(
        work, :operator_evaluations, :update_operator_evaluations))
    diagnostic_evaluations = Int(required_property(
        work, :diagnostic_evaluations))
    bit_coordinate_evaluations = Int(required_property(
        work, :bit_coordinate_evaluations))
    core_bit_coordinate_evaluations = Int(required_property(
        work, :core_bit_coordinate_evaluations))
    diagnostic_bit_coordinate_evaluations = Int(required_property(
        work, :diagnostic_bit_coordinate_evaluations))
    check_evaluations = Int(required_property(work, :check_evaluations))
    core_check_evaluations = Int(required_property(
        work, :core_check_evaluations))
    diagnostic_check_evaluations = Int(required_property(
        work, :diagnostic_check_evaluations))
    pairwise_logadd_calls = Int(required_property(
        work, :pairwise_logadd_calls))
    parity_branch_contributions = Int(required_property(
        work, :parity_branch_contributions))
    enumerated_pattern_evaluations = Int(required_property(
        work, :enumerated_pattern_evaluations))
    consensus_edge_visits = Int(required_property(
        work, :consensus_edge_visits))
    core_consensus_edge_visits = Int(required_property(
        work, :core_consensus_edge_visits))
    diagnostic_consensus_edge_visits = Int(required_property(
        work, :diagnostic_consensus_edge_visits))
    scalar_state_updates = Int(required_property(
        work, :scalar_state_updates))
    core_check_evaluations == operator_evaluations * 5_100 ||
        error("core check-evaluation count differs")
    diagnostic_check_evaluations == diagnostic_evaluations * 5_100 ||
        error("diagnostic check-evaluation count differs")
    check_evaluations ==
        core_check_evaluations + diagnostic_check_evaluations ||
        error("total check-evaluation count differs")
    pairwise_logadd_calls ==
        12 * SOL.CHECK_DEGREE * check_evaluations ||
        error("pairwise log-add count differs")
    parity_branch_contributions ==
        24 * SOL.CHECK_DEGREE * check_evaluations ||
        error("parity-branch contribution count differs")
    iszero(enumerated_pattern_evaluations) ||
        error("linear parity kernel unexpectedly enumerated patterns")
    core_consensus_edge_visits == operator_evaluations * 30_600 ||
        error("core consensus edge-visit count differs")
    diagnostic_consensus_edge_visits ==
        diagnostic_evaluations * 30_600 ||
        error("diagnostic consensus edge-visit count differs")
    consensus_edge_visits ==
        core_consensus_edge_visits + diagnostic_consensus_edge_visits ||
        error("total consensus edge-visit count differs")
    core_bit_coordinate_evaluations == operator_evaluations * 10_200 ||
        error("core bit-coordinate count differs")
    diagnostic_bit_coordinate_evaluations ==
        diagnostic_evaluations * 10_200 ||
        error("diagnostic bit-coordinate count differs")
    bit_coordinate_evaluations ==
        core_bit_coordinate_evaluations +
        diagnostic_bit_coordinate_evaluations ||
        error("total bit-coordinate count differs")
    (; operator_evaluations, diagnostic_evaluations,
       pattern_count=0, bit_coordinate_evaluations, check_evaluations,
       core_bit_coordinate_evaluations,
       diagnostic_bit_coordinate_evaluations,
       core_check_evaluations, diagnostic_check_evaluations,
       pairwise_logadd_calls, parity_branch_contributions,
       enumerated_pattern_evaluations, consensus_edge_visits,
       core_consensus_edge_visits, diagnostic_consensus_edge_visits,
       scalar_state_updates, even_pattern_evaluations=0)
end

function decode_once(plan, llr, arm)
    peak_before = isdefined(Sys, :maxrss) ? Int(Sys.maxrss()) : -1
    timed = @timed begin
        result = SOL.decode(plan, llr, arm)
        result.diagnostics.finite || error("candidate became nonfinite")
        result.diagnostics.updates == SOL.FROZEN_UPDATES ||
            error("candidate update count differs")
        metrics = terminal_metrics(plan, result)
        (; result, metrics)
    end
    result = timed.value.result
    metrics = timed.value.metrics
    work = work_metrics(result)
    peak_after = isdefined(Sys, :maxrss) ? Int(Sys.maxrss()) : -1
    scientific_state_sha256 = SOL.scientific_sha256(result)
    soft_sha256 = hash_values(result.soft_output)
    u_sha256 = hash_values(result.u)
    local_state_sha256 = hash_values(result.local_parameters)
    multipliers_sha256 = hash_values(result.scaled_multipliers)
    hard_sha256 = hash_values(metrics.hard)
    execution_sha256 = hash_values(
        [scientific_state_sha256, result.trajectory_sha256,
         metrics.diagnostic_sha256],
        [getproperty(work, name) for name in propertynames(work)])
    (; result, metrics, work, soft_sha256, u_sha256,
       local_state_sha256, multipliers_sha256, hard_sha256,
       scientific_state_sha256,
       trajectory_sha256=result.trajectory_sha256, execution_sha256,
       seconds=Float64(timed.time), allocated_bytes=Int(timed.bytes),
       gc_seconds=Float64(timed.gctime),
       peak_rss_before_bytes=peak_before,
       peak_rss_after_bytes=peak_after)
end

function require_replay(primary, replay, label::AbstractString)
    for field in (
        :soft_sha256, :u_sha256, :local_state_sha256,
        :multipliers_sha256, :hard_sha256, :scientific_state_sha256,
        :trajectory_sha256, :execution_sha256)
        getproperty(primary, field) == getproperty(replay, field) ||
            error("repeated execution differs for $field at $label")
    end
    isequal(primary.result.soft_output, replay.result.soft_output) ||
        error("repeated soft output differs at $label")
    isequal(primary.result.u, replay.result.u) ||
        error("repeated unconstrained state differs at $label")
    isequal(primary.result.local_parameters,
            replay.result.local_parameters) ||
        error("repeated local state differs at $label")
    isequal(primary.result.scaled_multipliers,
            replay.result.scaled_multipliers) ||
        error("repeated multipliers differ at $label")
    primary.metrics.diagnostic_sha256 ==
        replay.metrics.diagnostic_sha256 ||
        error("repeated diagnostics differ at $label")
    true
end

# CANDIDATE_BOUNDARY_START

function candidate(arm_text::String, output_input::AbstractString;
                   clock::Union{Nothing,CampaignClock}=nothing)
    require_single_thread()
    clock === nothing && error(
        "candidate arms run only inside launch-stage-a")
    arm_text in ARMS || error("unsupported Stage-A arm $arm_text")
    arm_text == FORBIDDEN_CONTROL_ARM &&
        error("retained EE control must not be rerun")
    campaign = clock::CampaignClock
    require_wall(campaign, "candidate $arm_text start")
    output = abspath(output_input)
    manifest = require_frozen(output)
    lookup = input_lookup(output, manifest)
    context, plan = candidate_context_and_plan()
    arm = SOL.arm_from_label(arm_text)

    directory = joinpath(output, "candidate")
    mkpath(directory)
    csv_path = require_new_file(joinpath(directory, "arm_$arm_text.csv"))
    bits_path = require_new_file(joinpath(directory, "arm_$arm_text.bits"))
    receipt_path =
        require_new_file(joinpath(directory, "arm_$arm_text.receipt.toml"))
    rows = NamedTuple[]
    open(bits_path, "w") do bit_io
        for (case_index, frame) in enumerate(FRAMES)
            require_wall(campaign, "candidate $arm_text case $case_index")
            packet = input_packet(context, SNR_DB, frame)
            frozen = lookup[frame]
            packet.variance == frozen.variance ||
                error("noise variance differs at frame $frame")
            (packet.noise_sha256 == frozen.noise_sha256 &&
             packet.received_sha256 == frozen.received_sha256 &&
             packet.llr_sha256 == frozen.llr_sha256) ||
                error("input hashes differ at frame $frame")
            primary = decode_once(plan, packet.llr, arm)
            replay = decode_once(plan, packet.llr, arm)
            require_replay(primary, replay, "$arm_text frame $frame")
            metrics = primary.metrics
            result = primary.result
            packed = pack_bits(metrics.hard)
            offset = position(bit_io)
            write(bit_io, packed)
            push!(rows, (;
                attempt_id=EXPERIMENT_ID, stage="A", arm=arm_text,
                shared_metric=string(arm_text[1]),
                local_metric=string(arm_text[2]),
                G=1, B=1, P=1, E=1,
                snr_db=SNR_DB, frame,
                graph_sha256=GRAPH_SHA256,
                input_freeze_sha256=manifest["imported_input_sha256"],
                schedule_sha256=manifest["schedule_sha256"],
                source_sha256=manifest["source_bundle_sha256"],
                noise_sha256=packet.noise_sha256,
                received_sha256=packet.received_sha256,
                llr_sha256=packet.llr_sha256,
                soft_sha256=primary.soft_sha256,
                u_sha256=primary.u_sha256,
                local_state_sha256=primary.local_state_sha256,
                multipliers_sha256=primary.multipliers_sha256,
                hard_sha256=primary.hard_sha256,
                scientific_state_sha256=primary.scientific_state_sha256,
                trajectory_sha256=primary.trajectory_sha256,
                execution_sha256=primary.execution_sha256,
                diagnostic_sha256=metrics.diagnostic_sha256,
                update_count=result.diagnostics.updates,
                stop_reason="fixed_depth",
                syndrome_weight=metrics.syndrome_weight,
                parity_valid=metrics.parity_valid,
                tie_count=metrics.tie_count,
                hard_weight=metrics.hard_weight,
                fractionality=metrics.fractionality,
                consensus_residual_inf=metrics.consensus_residual_inf,
                consensus_residual_rms=metrics.consensus_residual_rms,
                exact_support_max_violation=
                    metrics.exact_support_max_violation,
                minimum_shared_s=metrics.minimum_shared_s,
                minimum_covariance_trace=
                    metrics.minimum_covariance_trace,
                covariance_attenuation_norm_ratio=
                    metrics.covariance_attenuation_norm_ratio,
                objective=metrics.objective,
                augmented_objective=metrics.augmented_objective,
                max_abs_u=metrics.max_abs_u,
                max_abs_local_parameter=metrics.max_abs_local_parameter,
                max_abs_scaled_multiplier=
                    metrics.max_abs_scaled_multiplier,
                operator_evaluations=primary.work.operator_evaluations,
                diagnostic_evaluations=primary.work.diagnostic_evaluations,
                pattern_count=primary.work.pattern_count,
                bit_coordinate_evaluations=
                    primary.work.bit_coordinate_evaluations,
                core_bit_coordinate_evaluations=
                    primary.work.core_bit_coordinate_evaluations,
                diagnostic_bit_coordinate_evaluations=
                    primary.work.diagnostic_bit_coordinate_evaluations,
                check_evaluations=primary.work.check_evaluations,
                core_check_evaluations=
                    primary.work.core_check_evaluations,
                diagnostic_check_evaluations=
                    primary.work.diagnostic_check_evaluations,
                pairwise_logadd_calls=
                    primary.work.pairwise_logadd_calls,
                parity_branch_contributions=
                    primary.work.parity_branch_contributions,
                enumerated_pattern_evaluations=
                    primary.work.enumerated_pattern_evaluations,
                consensus_edge_visits=primary.work.consensus_edge_visits,
                core_consensus_edge_visits=
                    primary.work.core_consensus_edge_visits,
                diagnostic_consensus_edge_visits=
                    primary.work.diagnostic_consensus_edge_visits,
                scalar_state_updates=primary.work.scalar_state_updates,
                even_pattern_evaluations=
                    primary.work.even_pattern_evaluations,
                primary_seconds=primary.seconds,
                replay_seconds=replay.seconds,
                primary_allocated_bytes=primary.allocated_bytes,
                replay_allocated_bytes=replay.allocated_bytes,
                primary_gc_seconds=primary.gc_seconds,
                replay_gc_seconds=replay.gc_seconds,
                primary_peak_rss_before_bytes=
                    primary.peak_rss_before_bytes,
                primary_peak_rss_after_bytes=
                    primary.peak_rss_after_bytes,
                replay_peak_rss_before_bytes=
                    replay.peak_rss_before_bytes,
                replay_peak_rss_after_bytes=
                    replay.peak_rss_after_bytes,
                hard_bit_offset=offset,
                hard_bit_bytes=length(packed),
                replay_equal=true))
            println("candidate_progress arm=$arm_text " *
                    "cases=$case_index/$EXPECTED_CASES_PER_ARM")
            flush(stdout)
        end
    end
    length(rows) == EXPECTED_CASES_PER_ARM ||
        error("candidate row count differs")
    write_csv(csv_path, rows)
    receipt = Dict{String,Any}(
        "schema_version" => 1,
        "experiment_id" => EXPERIMENT_ID,
        "stage" => "A",
        "arm" => arm_text,
        "rows" => length(rows),
        "candidate_csv_sha256" => file_sha256(csv_path),
        "candidate_bits_sha256" => file_sha256(bits_path),
        "frozen_manifest_sha256" =>
            file_sha256(joinpath(output, "frozen_manifest.toml")),
        "all_scientific_replays_equal" => true,
        "telemetry_excluded_from_replay_equality" => true,
        "campaign_wall_elapsed_seconds" =>
            require_wall(campaign, "candidate $arm_text receipt"),
        "truth_opened" => false,
        "completed_utc" => string(now(UTC)))
    write_toml(receipt_path, receipt)
    println("candidate_complete arm=$arm_text rows=$(length(rows))")
    true
end

# CANDIDATE_BOUNDARY_END

function candidate_files(output::AbstractString)
    directory = joinpath(output, "candidate")
    [(arm,
      joinpath(directory, "arm_$arm.csv"),
      joinpath(directory, "arm_$arm.bits"),
      joinpath(directory, "arm_$arm.receipt.toml")) for arm in ARMS]
end

function finalize(output_input::AbstractString;
                  clock::Union{Nothing,CampaignClock}=nothing)
    require_single_thread()
    clock === nothing && error("finalize runs only inside launch-stage-a")
    campaign = clock::CampaignClock
    output = abspath(output_input)
    manifest = require_frozen(output)
    artifact_hashes = Dict{String,String}()
    common_inputs = Dict{Int,Tuple{String,String,String}}()
    for (arm, csv_path, bits_path, receipt_path) in candidate_files(output)
        all(isfile, (csv_path, bits_path, receipt_path)) ||
            error("candidate artifacts missing for $arm")
        receipt = TOML.parsefile(receipt_path)
        receipt["experiment_id"] == EXPERIMENT_ID ||
            error("candidate receipt experiment differs")
        receipt["stage"] == "A" || error("candidate receipt stage differs")
        receipt["arm"] == arm || error("candidate receipt arm differs")
        receipt["rows"] == EXPECTED_CASES_PER_ARM ||
            error("candidate receipt row count differs")
        receipt["truth_opened"] == false ||
            error("candidate receipt says truth opened")
        receipt["all_scientific_replays_equal"] == true ||
            error("candidate receipt contains replay mismatch")
        file_sha256(csv_path) == receipt["candidate_csv_sha256"] ||
            error("candidate CSV differs from receipt")
        file_sha256(bits_path) == receipt["candidate_bits_sha256"] ||
            error("candidate bits differ from receipt")
        rows = read_csv(csv_path)
        length(rows) == EXPECTED_CASES_PER_ARM ||
            error("candidate CSV row count differs")
        observed = Set{Int}()
        for row in rows
            row["attempt_id"] == EXPERIMENT_ID ||
                error("candidate attempt ID differs")
            row["stage"] == "A" || error("candidate row stage differs")
            row["arm"] == arm || error("candidate row arm differs")
            row["replay_equal"] == "true" ||
                error("candidate repeated execution mismatch")
            row["stop_reason"] == "fixed_depth" ||
                error("candidate stop reason differs")
            parse(Int, row["update_count"]) == SOL.FROZEN_UPDATES ||
                error("candidate update count differs")
            parse(Float64, row["exact_support_max_violation"]) <=
                SUPPORT_TOLERANCE || error("support violation exceeds gate")
            frame = parse(Int, row["frame"])
            frame in FRAMES || error("unexpected Stage-A frame $frame")
            frame in observed && error("duplicate frame $frame for $arm")
            push!(observed, frame)
            hashes = (row["noise_sha256"], row["received_sha256"],
                      row["llr_sha256"])
            if haskey(common_inputs, frame)
                common_inputs[frame] == hashes ||
                    error("paired physical input differs at frame $frame")
            else
                common_inputs[frame] = hashes
            end
        end
        observed == Set(FRAMES) || error("candidate frame set differs")
        for artifact in (csv_path, bits_path, receipt_path)
            artifact_hashes[relpath(artifact, output)] = file_sha256(artifact)
        end
    end
    length(common_inputs) == length(FRAMES) ||
        error("common Stage-A input set differs")
    commit = Dict{String,Any}(
        "schema_version" => 1,
        "experiment_id" => EXPERIMENT_ID,
        "stage" => "A",
        "committed_utc" => string(now(UTC)),
        "arms" => collect(ARMS),
        "forbidden_population_control" => FORBIDDEN_CONTROL_ARM,
        "rows_per_arm" => EXPECTED_CASES_PER_ARM,
        "artifact_sha256" => artifact_hashes,
        "frozen_manifest_sha256" =>
            file_sha256(joinpath(output, "frozen_manifest.toml")),
        "scientific_state_only_replay_equality" => true,
        "timing_allocation_gc_and_peak_rss_excluded_from_replay_equality" =>
            true,
        "campaign_wall_elapsed_seconds_before_commit" =>
            require_wall(campaign, "Stage-A candidate commit"),
        "truth_opened" => false)
    path = require_new_file(joinpath(output, "stage_a_candidate_commit.toml"))
    write_toml(path, commit)
    println("stage_a_candidate_commit_sha256=", file_sha256(path))
    true
end

function launch_stage_a(output_input::AbstractString)
    require_single_thread()
    output = abspath(output_input)
    isfile(joinpath(output, "frozen_manifest.toml")) ||
        error("freeze must complete before Stage A")
    for path in (
        joinpath(output, "candidate"),
        joinpath(output, "stage_a_candidate_commit.toml"),
        joinpath(output, WALL_START_RECEIPT_NAME),
        joinpath(output, WALL_COMPLETE_RECEIPT_NAME),
        joinpath(output, WALL_FAILURE_RECEIPT_NAME))
        ispath(path) && error("fresh Stage-A target already contains $(basename(path))")
    end
    clock = campaign_clock()
    start_path = require_new_file(joinpath(output, WALL_START_RECEIPT_NAME))
    write_toml(start_path, Dict{String,Any}(
        "schema_version" => 1,
        "experiment_id" => EXPERIMENT_ID,
        "stage" => "A",
        "started_utc" => string(now(UTC)),
        "start_monotonic_ns" => Int(clock.start_ns),
        "deadline_monotonic_ns" => Int(clock.deadline_ns),
        "boot_id" => clock.boot_id,
        "wall_limit_seconds" => WALL_LIMIT_SECONDS,
        "arms" => collect(ARMS),
        "truth_opened" => false))
    try
        manifest = require_frozen(output)
        input_lookup(output, manifest)
        for arm in ARMS
            candidate(arm, output; clock=clock)
        end
        finalize(output; clock=clock)
        elapsed = require_wall(clock, "Stage-A completion")
        complete_path =
            require_new_file(joinpath(output, WALL_COMPLETE_RECEIPT_NAME))
        write_toml(complete_path, Dict{String,Any}(
            "schema_version" => 1,
            "experiment_id" => EXPERIMENT_ID,
            "stage" => "A",
            "completed_utc" => string(now(UTC)),
            "boot_id" => clock.boot_id,
            "wall_limit_seconds" => WALL_LIMIT_SECONDS,
            "elapsed_seconds" => elapsed,
            "within_wall" => true,
            "candidate_commit_sha256" => file_sha256(joinpath(
                output, "stage_a_candidate_commit.toml")),
            "truth_opened" => false))
        println("stage_a_complete elapsed_seconds=", elapsed)
        true
    catch error_value
        failure_path = joinpath(output, WALL_FAILURE_RECEIPT_NAME)
        if !ispath(failure_path)
            try
                write_toml(failure_path, Dict{String,Any}(
                    "schema_version" => 1,
                    "experiment_id" => EXPERIMENT_ID,
                    "stage" => "A",
                    "failed_utc" => string(now(UTC)),
                    "elapsed_seconds" => wall_elapsed_seconds(clock),
                    "error" => sprint(showerror, error_value),
                    "truth_opened" => false))
            catch
            end
        end
        rethrow()
    end
end

function verify_candidate_commit(output::AbstractString)
    path = joinpath(output, "stage_a_candidate_commit.toml")
    isfile(path) || error("Stage-A candidate phase is not committed")
    commit = TOML.parsefile(path)
    commit["experiment_id"] == EXPERIMENT_ID ||
        error("candidate commit experiment differs")
    commit["arms"] == collect(ARMS) ||
        error("candidate commit arms differ")
    commit["truth_opened"] == false ||
        error("candidate commit says truth opened")
    for (_, csv_path, bits_path, receipt_path) in candidate_files(output)
        for artifact in (csv_path, bits_path, receipt_path)
            relative = relpath(artifact, output)
            file_sha256(artifact) == commit["artifact_sha256"][relative] ||
                error("committed candidate artifact changed: $relative")
        end
    end
    commit
end

function verify_wall_completion(output::AbstractString)
    ispath(joinpath(output, WALL_FAILURE_RECEIPT_NAME)) &&
        error("Stage A has a fail-closed wall receipt")
    path = joinpath(output, WALL_COMPLETE_RECEIPT_NAME)
    isfile(path) || error("Stage-A wall did not complete")
    receipt = TOML.parsefile(path)
    receipt["experiment_id"] == EXPERIMENT_ID ||
        error("wall receipt experiment differs")
    receipt["stage"] == "A" || error("wall receipt stage differs")
    receipt["within_wall"] == true || error("wall receipt is not complete")
    receipt["elapsed_seconds"] <= WALL_LIMIT_SECONDS ||
        error("wall elapsed time exceeds limit")
    receipt["truth_opened"] == false ||
        error("wall receipt says truth opened")
    receipt
end

function score_stage_a(output_input::AbstractString)
    require_single_thread()
    output = abspath(output_input)
    require_frozen(output)
    verify_candidate_commit(output)
    verify_wall_completion(output)
    evaluation = RTR.evaluation_context()
    evaluation.graph_hash == GRAPH_SHA256 || error("scorer graph differs")
    transmitted = evaluation.transmitted
    payload_positions = evaluation.pilot.payload_positions
    length(transmitted) == CODED_BITS || error("scorer word length differs")
    length(payload_positions) == INFORMATION_BITS ||
        error("scorer information positions differ")
    rows_out = NamedTuple[]
    bytes_per_word = cld(CODED_BITS, 8)
    for (arm, csv_path, bits_path, _) in candidate_files(output)
        header, rows = read_csv_table(csv_path)
        open(bits_path, "r") do bit_io
            next_offset = 0
            for row in rows
                offset = parse(Int, row["hard_bit_offset"])
                count_bytes = parse(Int, row["hard_bit_bytes"])
                offset == next_offset || error("noncontiguous bit offset")
                count_bytes == bytes_per_word || error("packed width differs")
                seek(bit_io, offset)
                hard = unpack_bits(read(bit_io, count_bytes), CODED_BITS)
                next_offset += count_bytes
                hash_values(hard) == row["hard_sha256"] ||
                    error("packed estimate hash differs")
                coded_errors = count(hard .!= transmitted)
                information_errors = count(
                    hard[payload_positions] .!= transmitted[payload_positions])
                parity_valid = row["parity_valid"] == "true"
                exact_word = iszero(coded_errors)
                wrong_valid_word = parity_valid && !exact_word
                outcome_class = exact_word ? "exact_word" :
                    wrong_valid_word ? "wrong_valid_word" :
                    parse(Int, row["tie_count"]) > 0 ? "tie" :
                    "parity_invalid"
                candidate_pairs =
                    (Symbol(column) => row[column] for column in header)
                push!(rows_out, (; candidate_pairs...,
                    coded_bit_errors=coded_errors,
                    information_bit_errors=information_errors,
                    exact_word, wrong_valid_word, outcome_class))
            end
            position(bit_io) == filesize(bits_path) ||
                error("candidate bit file has trailing bytes for $arm")
        end
    end
    length(rows_out) == length(ARMS) * length(FRAMES) ||
        error("scored Stage-A population differs")
    path = require_new_file(joinpath(output, "stage_a_scored_frames.csv"))
    write_csv(path, rows_out)
    receipt = Dict{String,Any}(
        "schema_version" => 1,
        "experiment_id" => EXPERIMENT_ID,
        "stage" => "A",
        "scored_rows" => length(rows_out),
        "scored_frames_sha256" => file_sha256(path),
        "candidate_commit_sha256" => file_sha256(joinpath(
            output, "stage_a_candidate_commit.toml")),
        "truth_opened_after_candidate_commit" => true,
        "scored_utc" => string(now(UTC)))
    receipt_path = require_new_file(joinpath(output, "stage_a_scorer_receipt.toml"))
    write_toml(receipt_path, receipt)
    command = `python3 $ANALYSIS_PATH $output`
    run(command)
    println("stage_a_scored rows=$(length(rows_out)) sha256=$(file_sha256(path))")
    true
end

function usage()
    println("usage:")
    println("  run_metric_ablation.jl gate")
    println("  run_metric_ablation.jl benchmark OUTPUT")
    println("  run_metric_ablation.jl freeze OUTPUT")
    println("  run_metric_ablation.jl launch-stage-a OUTPUT")
    println("  run_metric_ablation.jl score-stage-a OUTPUT")
end

function main(args=ARGS)
    isempty(args) && return usage()
    command = args[1]
    if command == "gate" && length(args) == 1
        run_gate()
    elseif command == "benchmark" && length(args) == 2
        benchmark(abspath(args[2]))
    elseif command == "freeze" && length(args) == 2
        freeze(abspath(args[2]))
    elseif command == "launch-stage-a" && length(args) == 2
        launch_stage_a(abspath(args[2]))
    elseif command == "score-stage-a" && length(args) == 2
        score_stage_a(abspath(args[2]))
    else
        usage()
        error("invalid command")
    end
end

if abspath(PROGRAM_FILE) == @__FILE__
    main()
end

end # module
