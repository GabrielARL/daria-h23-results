#!/usr/bin/env julia

module RunSmoothExactGBPEAWGN

using Dates
using LinearAlgebra
using Printf
using Random
using SHA
using Statistics
using TOML

const BP_GD_ROOT = realpath(joinpath(@__DIR__, "..", ".."))
const JADE_ROOT = "/home/gabiel/Documents/GitHub/JadeJcade"
const REGISTERED_RUNNER = joinpath(
    JADE_ROOT, "experiments", "jade_awgn", "run_trained_parity_admm_awgn.jl")
include(REGISTERED_RUNNER)
const RTR = RunTrainedParityADMMAWGN
const AWGN = RTR.AWGN

const SOLVER_PATH = joinpath(@__DIR__, "smooth_exact_solver.jl")
include(SOLVER_PATH)
using .SmoothExactGBPEAWGN
const SOL = SmoothExactGBPEAWGN

const EXPERIMENT_ID = "RQ3-GBPE-G1-SMOOTH-EXACT-SUPPORT-AWGN-001"
const GRAPH_SHA256 =
    "94d94376995c6eb9e21a5859dde6354d7233f61634b5dbdc91fd70653f5f6e2d"
const RETAINED_INPUT_PATH = "/home/gabiel/Documents/GitHub/bp-gd-runs/" *
    "rq3-check-local-factorial-awgn-001-20261110/strict_input_freeze.csv"
const RETAINED_INPUT_SHA256 =
    "a1b838f12e88a12965c94b4a90afa27a12951777265cce4a708f0694c605f8e3"
const CARD_PATH = joinpath(BP_GD_ROOT, "research",
    "rq3_gbpe_g1_smooth_exact_support_awgn_001_card.md")
const TEST_PATH = joinpath(@__DIR__, "test_smooth_exact.jl")
const ANALYSIS_PATH = joinpath(@__DIR__, "analyze_smooth_exact.py")

const ARMS = ("1001", "1011", "1101", "1111")
const FORBIDDEN_OLD_ARMS = (
    "0000", "0001", "0010", "0011", "0100", "0101", "0110", "0111",
    "1000", "1010", "1100", "1110")
const SNR_DB = (1.0, 1.25, 1.5, 1.75, 2.0)
const FRAMES = 1:200
const CODED_BITS = 10_200
const INFORMATION_BITS = 5_100
const EXPECTED_CASES_PER_ARM = length(SNR_DB) * length(FRAMES)
const SUPPORT_TOLERANCE = 1.0e-10
const WALL_LIMIT_SECONDS = 43_200.0
const BENCHMARK_REPETITIONS_PER_P = 5
const BENCHMARK_RECEIPT_NAME = "benchmark_receipt.toml"
const WALL_START_RECEIPT_NAME = "campaign_wall_start.toml"
const WALL_COMPLETE_RECEIPT_NAME = "campaign_wall_complete.toml"
const WALL_FAILURE_RECEIPT_NAME = "campaign_wall_failure.toml"

file_sha256(path::AbstractString) =
    open(io -> bytes2hex(sha256(io)), path)

function hash_values(values...)
    io = IOBuffer()
    for valueset in values
        if valueset isa AbstractArray{Bool}
            write(io, UInt8.(vec(valueset)))
        elseif valueset isa AbstractArray && isbitstype(eltype(valueset))
            array = collect(vec(valueset))
            write(io, reinterpret(UInt8, array))
        elseif valueset isa AbstractArray
            for value in vec(valueset)
                print(io, repr(value), '\n')
            end
        else
            print(io, repr(valueset), '\n')
        end
    end
    bytes2hex(sha256(take!(io)))
end

function csv_value(value)
    value isa AbstractFloat && return @sprintf("%.17g", value)
    value isa Bool && return value ? "true" : "false"
    string(value)
end

function write_csv(path::AbstractString, rows,
                   columns=propertynames(first(rows)))
    isempty(rows) && throw(ArgumentError("cannot write an empty CSV"))
    open(path, "w") do io
        println(io, join(string.(columns), ','))
        for row in rows
            println(io, join((csv_value(getproperty(row, column))
                              for column in columns), ','))
        end
    end
    path
end

function read_csv_table(path::AbstractString)
    lines = readlines(path)
    isempty(lines) && error("empty CSV: $path")
    header = split(first(lines), ',')
    length(unique(header)) == length(header) ||
        error("duplicate CSV column at $path")
    rows = Dict{String,String}[]
    for (line_number, line) in enumerate(lines[2:end])
        isempty(line) && continue
        fields = split(line, ','; keepempty=true)
        length(fields) == length(header) ||
            error("CSV width differs at $path:$(line_number + 1)")
        push!(rows, Dict(header[index] => fields[index]
                         for index in eachindex(header)))
    end
    header, rows
end

read_csv(path::AbstractString) = last(read_csv_table(path))

function write_toml(path::AbstractString, value)
    open(path, "w") do io
        TOML.print(io, value; sorted=true)
    end
    path
end

function require_single_thread()
    Threads.nthreads() == 1 ||
        error("scientific execution requires one Julia thread")
    BLAS.set_num_threads(1)
    BLAS.get_num_threads() == 1 || error("BLAS must use one thread")
    for name in ("OMP_NUM_THREADS", "OPENBLAS_NUM_THREADS")
        get(ENV, name, "1") == "1" || error("$name must equal 1")
    end
    true
end

function require_new_file(path::AbstractString)
    ispath(path) && error("refusing to overwrite $path")
    mkpath(dirname(path))
    path
end

function require_empty_output(path::AbstractString)
    output = abspath(path)
    ispath(output) && !isempty(readdir(output)) &&
        error("output directory must be absent or empty: $output")
    mkpath(output)
    output
end

function boot_id()
    path = "/proc/sys/kernel/random/boot_id"
    isfile(path) || error("monotonic wall requires Linux boot identity")
    strip(read(path, String))
end

struct CampaignClock
    start_ns::UInt64
    deadline_ns::UInt64
    boot_id::String
end

function campaign_clock()
    start_ns = time_ns()
    limit_ns = round(UInt64, WALL_LIMIT_SECONDS * 1.0e9)
    CampaignClock(start_ns, start_ns + limit_ns, boot_id())
end

function wall_elapsed_seconds(clock::CampaignClock)
    boot_id() == clock.boot_id ||
        error("system boot changed during the monotonic campaign wall")
    Float64(time_ns() - clock.start_ns) / 1.0e9
end

function require_wall(clock::CampaignClock, stage::AbstractString)
    elapsed = wall_elapsed_seconds(clock)
    time_ns() <= clock.deadline_ns ||
        error("campaign wall exceeded at $stage after $(elapsed) seconds")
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
         REGISTERED_RUNNER, RTR.CORE_PATH, RTR.GENERATOR_PATH,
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

function archive_sources(output::AbstractString, paths=source_paths())
    directory = joinpath(output, "source")
    mkpath(directory)
    archived = Dict{String,Any}()
    for (index, path) in enumerate(paths)
        destination = joinpath(
            directory, @sprintf("%02d_%s", index, basename(path)))
        cp(path, destination; force=false)
        archived[abspath(path)] = Dict(
            "archive_path" => relpath(destination, output),
            "sha256" => file_sha256(destination))
    end
    archived
end

function validate_input_table(path::AbstractString)
    file_sha256(path) == RETAINED_INPUT_SHA256 ||
        error("retained strict input table hash differs")
    rows = read_csv(path)
    length(rows) == EXPECTED_CASES_PER_ARM || error(
        "retained input table must contain $EXPECTED_CASES_PER_ARM cases")
    expected = Set((snr, frame) for snr in SNR_DB for frame in FRAMES)
    observed = Set{Tuple{Float64,Int}}()
    for row in rows
        key = (parse(Float64, row["snr_db"]), parse(Int, row["frame"]))
        key in expected || error("unexpected retained input key $key")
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
    observed == expected || error("retained input population differs")
    rows
end

function source_boundary_gate()
    runner_source = read(@__FILE__, String)
    candidate_start =
        findfirst("function candidate_context_and_plan", runner_source)
    candidate_stop = findfirst("function candidate_files", runner_source)
    candidate_start === nothing &&
        error("candidate adapter start not found")
    candidate_stop === nothing &&
        error("candidate adapter end not found")
    candidate_start.start < candidate_stop.start ||
        error("candidate adapter boundary is inverted")
    source = read(SOLVER_PATH, String) * "\n" *
        runner_source[candidate_start.start:(candidate_stop.start - 1)]
    forbidden = Pair{String,Regex}[
        "BP decoder call" => r"\bbp_?decode\w*\s*\(",
        "normalized-min-sum call" =>
            r"\bnormalized_?min_?sum\w*\s*\(",
        "min-sum call" => r"\bmin_?sum\w*\s*\(",
        "sum-product call" => r"\bsum_?product\w*\s*\(",
        "active-set projector call" =>
            r"\b(?:project_even|parity_project_box|projector)\w*\s*\(",
        "product-parity operation" =>
            r"\b(?:product_parity|leave_one_out|parity_weight)\w*",
        "transmitted-word access" =>
            r"\btransmitted(?:_word|_bits)?\b",
    ]
    for (label, pattern) in forbidden
        occursin(pattern, source) && error("$label found in candidate solver")
    end
    for old_arm in FORBIDDEN_OLD_ARMS
        occursin("\"$old_arm\"", read(SOLVER_PATH, String)) &&
            error("old measured arm $old_arm found in new solver")
    end
    true
end

function run_gate()
    require_single_thread()
    source_boundary_gate()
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
        "updates" => SOL.FROZEN_UPDATES,
        "binary_weight_when_B1" => SOL.FROZEN_BINARY_WEIGHT,
        "eta_u" => SOL.FROZEN_ETA_U,
        "eta_a" => SOL.FROZEN_ETA_A,
        "rho" => SOL.FROZEN_RHO,
        "gamma" => SOL.FROZEN_GAMMA,
        "initialization_scale" => 0.5,
        "local_map" => "conditional_even_softmax_over_32_vertices",
        "exact_support" => true,
        "snr_db" => collect(SNR_DB),
        "frames_first" => first(FRAMES),
        "frames_last" => last(FRAMES),
        "allowed_arms" => collect(ARMS))
end

function validate_solver_work(plan, result)
    work = result.work
    work.operator_evaluations == 2 * SOL.FROZEN_UPDATES ||
        error("operator-evaluation count differs")
    work.diagnostic_evaluations == 1 ||
        error("solver terminal-diagnostic count differs")
    work.pattern_count == 32 ||
        error("even-pattern count differs")
    work.bit_coordinate_evaluations ==
        work.operator_evaluations * plan.nbits ||
        error("bit-coordinate work count differs")
    work.edge_coordinate_evaluations ==
        work.operator_evaluations * plan.edge_count ||
        error("edge-coordinate work count differs")
    work.check_evaluations ==
        work.operator_evaluations * plan.nchecks ||
        error("check work count differs")
    work.even_pattern_evaluations ==
        work.check_evaluations * work.pattern_count ||
        error("even-pattern work count differs")
    work.softmax_exponential_evaluations ==
        work.even_pattern_evaluations ||
        error("softmax exponential count differs")
    work.softmax_normalizations == work.check_evaluations ||
        error("softmax normalization count differs")
    true
end

function benchmark(output_input::AbstractString)
    require_single_thread()
    run_gate()
    source_hashes = source_manifest()
    output = require_empty_output(output_input)
    _, plan = candidate_context_and_plan()
    synthetic_llr = Vector{Float64}(undef, plan.nbits)
    @inbounds for bit in 1:plan.nbits
        synthetic_llr[bit] =
            SOL.LLR_CLIP * sinpi(2.0 * (bit - 1) / plan.nbits)
    end
    arms = (("P0", SOL.arm_from_label("1001")),
            ("P1", SOL.arm_from_label("1011")))
    timing = Dict{String,Any}()
    trajectory = Dict{String,String}()
    work_receipt = Dict{String,Any}()
    maximum_seconds = Dict{String,Float64}()
    for (label, arm) in arms
        seconds = Float64[]
        expected_hash = nothing
        representative = nothing
        for repetition in 1:BENCHMARK_REPETITIONS_PER_P
            timed = @timed SOL.decode(plan, synthetic_llr, arm)
            result = timed.value
            result.diagnostics.finite ||
                error("$label rehearsal $repetition became nonfinite")
            result.diagnostics.updates == SOL.FROZEN_UPDATES ||
                error("$label rehearsal update count differs")
            result.diagnostics.exact_support_max_violation <=
                SUPPORT_TOLERANCE ||
                error("$label rehearsal violates exact local support")
            validate_solver_work(plan, result)
            occursin(r"^[0-9a-f]{64}$", result.trajectory_sha256) ||
                error("$label rehearsal trajectory digest is invalid")
            if expected_hash === nothing
                expected_hash = result.trajectory_sha256
            else
                result.trajectory_sha256 == expected_hash ||
                    error("$label rehearsal trajectory differs")
            end
            representative = result
            push!(seconds, Float64(timed.time))
        end
        result = representative
        timing[label] = Dict(
            "seconds" => seconds,
            "median_seconds" => median(seconds),
            "maximum_seconds" => maximum(seconds))
        maximum_seconds[label] = maximum(seconds)
        trajectory[label] = expected_hash::String
        work_receipt[label] = Dict(
            string(name) => getproperty(result.work, name)
            for name in propertynames(result.work))
    end
    # Two arms at each P level, 1,000 cases per arm, primary plus repeated
    # execution. The 1.25 factor is a prospective scheduling margin.
    projected_seconds = 1.25 * 4_000.0 *
        (maximum_seconds["P0"] + maximum_seconds["P1"])
    projected_seconds <= WALL_LIMIT_SECONDS ||
        error("rehearsal projects $(projected_seconds) seconds, beyond wall")
    source_manifest() == source_hashes ||
        error("source changed during production-size rehearsals")
    receipt = Dict{String,Any}(
        "schema_version" => 1,
        "experiment_id" => EXPERIMENT_ID,
        "created_utc" => string(now(UTC)),
        "graph_sha256" => GRAPH_SHA256,
        "synthetic_llr_sha256" => hash_values(synthetic_llr),
        "repetitions_per_p_level" => BENCHMARK_REPETITIONS_PER_P,
        "production_nbits" => plan.nbits,
        "production_nchecks" => plan.nchecks,
        "production_edges" => plan.edge_count,
        "timing" => timing,
        "trajectory_sha256" => trajectory,
        "work" => work_receipt,
        "projection_margin" => 1.25,
        "projected_total_campaign_seconds" => projected_seconds,
        "wall_limit_seconds" => WALL_LIMIT_SECONDS,
        "fits_registered_wall" => true,
        "source_bundle_sha256" =>
            source_bundle_sha256(source_hashes),
        "julia_version" => string(VERSION),
        "julia_threads" => Threads.nthreads(),
        "blas_threads" => BLAS.get_num_threads(),
        "omp_threads" => get(ENV, "OMP_NUM_THREADS", "1"),
        "openblas_threads" => get(ENV, "OPENBLAS_NUM_THREADS", "1"))
    path = require_new_file(joinpath(output, BENCHMARK_RECEIPT_NAME))
    write_toml(path, receipt)
    println("benchmark_receipt_sha256=", file_sha256(path))
    println("projected_total_campaign_seconds=", projected_seconds)
    true
end

function require_benchmark_receipt(output::AbstractString,
                                   expected_source_bundle::AbstractString)
    path = joinpath(output, BENCHMARK_RECEIPT_NAME)
    isfile(path) || error("missing production-size benchmark receipt")
    receipt = TOML.parsefile(path)
    receipt["experiment_id"] == EXPERIMENT_ID ||
        error("benchmark experiment ID differs")
    receipt["graph_sha256"] == GRAPH_SHA256 ||
        error("benchmark graph differs")
    receipt["repetitions_per_p_level"] ==
        BENCHMARK_REPETITIONS_PER_P ||
        error("benchmark repetition count differs")
    receipt["fits_registered_wall"] == true ||
        error("benchmark does not fit registered wall")
    receipt["projected_total_campaign_seconds"] <=
        WALL_LIMIT_SECONDS ||
        error("benchmark wall projection exceeds registered limit")
    receipt["source_bundle_sha256"] == expected_source_bundle ||
        error("source changed after production-size benchmark")
    path, receipt
end

function freeze(output_input::AbstractString)
    require_single_thread()
    run_gate()
    validate_input_table(RETAINED_INPUT_PATH)
    paths = source_paths()
    output = abspath(output_input)
    isdir(output) || error(
        "benchmark OUTPUT must create the output directory before freeze")
    sort(readdir(output)) == [BENCHMARK_RECEIPT_NAME] ||
        error("pre-freeze output must contain only benchmark receipt")

    source_hashes = source_manifest()
    source_bundle = source_bundle_sha256(source_hashes)
    benchmark_path, benchmark_data =
        require_benchmark_receipt(output, source_bundle)
    archived = archive_sources(output, paths)
    for path in keys(source_hashes)
        archived[path]["sha256"] == source_hashes[path] ||
            error("archived source differs from frozen source: $path")
    end
    source_manifest() == source_hashes ||
        error("source changed during freeze")
    imported_input = joinpath(output, "imported_strict_input_freeze.csv")
    cp(RETAINED_INPUT_PATH, imported_input; force=false)
    file_sha256(imported_input) == RETAINED_INPUT_SHA256 ||
        error("copied strict input table hash differs")

    schedule_path = joinpath(output, "frozen_schedule.toml")
    write_toml(schedule_path, schedule_dictionary())
    schedule_hash = file_sha256(schedule_path)
    manifest = Dict{String,Any}(
        "schema_version" => 1,
        "experiment_id" => EXPERIMENT_ID,
        "created_utc" => string(now(UTC)),
        "graph_sha256" => GRAPH_SHA256,
        "retained_input_source" => RETAINED_INPUT_PATH,
        "retained_input_sha256" => RETAINED_INPUT_SHA256,
        "imported_input_path" => basename(imported_input),
        "imported_input_sha256" => file_sha256(imported_input),
        "schedule_path" => basename(schedule_path),
        "schedule_sha256" => schedule_hash,
        "source_sha256" => source_hashes,
        "source_bundle_sha256" => source_bundle,
        "source_archive" => archived,
        "benchmark_receipt_path" => basename(benchmark_path),
        "benchmark_receipt_sha256" => file_sha256(benchmark_path),
        "projected_total_campaign_seconds" =>
            benchmark_data["projected_total_campaign_seconds"],
        "wall_limit_seconds" => WALL_LIMIT_SECONDS,
        "gate" => Dict(
            "synthetic_source_tests_passed" => true,
            "candidate_boundary_audit_passed" => true,
            "awgn_population_cases_opened" => 0),
        "registered_launch" => Dict(
            "gate" => "OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 " *
                "julia --startup-file=no --threads=1 " *
                "experiments/rq3_gbpe_smooth_exact_awgn_001/" *
                "run_smooth_exact.jl gate",
            "freeze" => "OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 " *
                "julia --startup-file=no --threads=1 " *
                "experiments/rq3_gbpe_smooth_exact_awgn_001/" *
                "run_smooth_exact.jl freeze OUTPUT",
            "benchmark" =>
                "OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 " *
                "julia --startup-file=no --threads=1 " *
                "experiments/rq3_gbpe_smooth_exact_awgn_001/" *
                "run_smooth_exact.jl benchmark OUTPUT",
            "launch" => "single process; sequential arms " *
                "1001,1011,1101,1111; command " *
                "OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 " *
                "julia --startup-file=no --threads=1 " *
                "experiments/rq3_gbpe_smooth_exact_awgn_001/" *
                "run_smooth_exact.jl launch OUTPUT; internal candidate " *
                "and finalize; monotonic wall 43200 seconds",
            "score" =>
                "OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 " *
                "julia --startup-file=no --threads=1 " *
                "experiments/rq3_gbpe_smooth_exact_awgn_001/" *
                "run_smooth_exact.jl score OUTPUT; only after " *
                "candidate_commit.toml and wall completion exist"),
        "environment" => Dict(
            "julia_version" => string(VERSION),
            "julia_threads" => Threads.nthreads(),
            "blas_threads" => BLAS.get_num_threads(),
            "cpu" => Sys.CPU_NAME,
            "word_size" => Sys.WORD_SIZE,
            "kernel" => string(Sys.KERNEL),
            "machine" => string(Sys.MACHINE),
            "omp_threads" => get(ENV, "OMP_NUM_THREADS", "1"),
            "openblas_threads" =>
                get(ENV, "OPENBLAS_NUM_THREADS", "1")),
        "candidate_boundary" => Dict(
            "allowed_arms" => collect(ARMS),
            "forbidden_old_arms" => collect(FORBIDDEN_OLD_ARMS),
            "bp_calls" => 0,
            "normalized_min_sum_calls" => 0,
            "active_set_projector_calls" => 0,
            "transmitted_word_read_by_candidate" => false,
            "syndrome_dependent_stopping" => false,
            "fixed_update_count" => SOL.FROZEN_UPDATES,
            "exact_support_tolerance" => SUPPORT_TOLERANCE))
    manifest_path = joinpath(output, "frozen_manifest.toml")
    write_toml(manifest_path, manifest)
    println("frozen_manifest_sha256=", file_sha256(manifest_path))
    println("source_bundle_sha256=", manifest["source_bundle_sha256"])
    println("schedule_sha256=", schedule_hash)
    println("imported_input_sha256=", file_sha256(imported_input))
    true
end

function require_frozen(output::AbstractString)
    manifest_path = joinpath(output, "frozen_manifest.toml")
    isfile(manifest_path) || error("missing frozen manifest")
    manifest = TOML.parsefile(manifest_path)
    manifest["experiment_id"] == EXPERIMENT_ID ||
        error("experiment ID differs")
    manifest["graph_sha256"] == GRAPH_SHA256 ||
        error("graph hash differs")
    current_sources = source_manifest()
    current_sources == manifest["source_sha256"] ||
        error("source changed after freeze")
    source_bundle_sha256(current_sources) ==
        manifest["source_bundle_sha256"] ||
        error("source bundle digest differs")
    manifest["wall_limit_seconds"] == WALL_LIMIT_SECONDS ||
        error("registered campaign wall differs")
    benchmark_path = joinpath(
        output, manifest["benchmark_receipt_path"])
    file_sha256(benchmark_path) ==
        manifest["benchmark_receipt_sha256"] ||
        error("benchmark receipt changed")
    require_benchmark_receipt(
        output, manifest["source_bundle_sha256"])
    imported = joinpath(output, manifest["imported_input_path"])
    file_sha256(imported) == manifest["imported_input_sha256"] ==
        RETAINED_INPUT_SHA256 ||
        error("imported strict input table changed")
    schedule_path = joinpath(output, manifest["schedule_path"])
    file_sha256(schedule_path) == manifest["schedule_sha256"] ||
        error("frozen schedule changed")
    TOML.parsefile(schedule_path) == schedule_dictionary() ||
        error("frozen schedule values differ from executable constants")
    manifest
end

function input_lookup(output::AbstractString, manifest)
    path = joinpath(output, manifest["imported_input_path"])
    rows = validate_input_table(path)
    Dict((parse(Float64, row["snr_db"]),
          parse(Int, row["frame"])) => (;
        variance=parse(Float64, row["noise_variance"]),
        noise_sha256=row["noise_sha256"],
        received_sha256=row["received_sha256"],
        llr_sha256=row["llr_sha256"]) for row in rows)
end

"""Construct only the graph and known all-zero-channel symbols; no truth vector."""
function candidate_context_and_plan()
    _, code, _ = RTR.code_and_plan(CODED_BITS, INFORMATION_BITS)
    graph_hash = AWGN._sha_graph(code)
    graph_hash == GRAPH_SHA256 || error("registered graph hash differs")
    symbols = AWGN.qpsk_symbols(ones(Float64, CODED_BITS))
    plan = SOL.prepare_plan(code.check_vars, CODED_BITS)
    plan.edge_count == 30_600 ||
        error("registered Tanner edge count differs")
    (; symbols), plan
end

function input_packet(context, snr::Float64, frame::Int)
    variance = AWGN.noise_variance_from_ebn0(
        snr, INFORMATION_BITS / CODED_BITS)
    rng = MersenneTwister(AWGN.NOISE_SEED + frame)
    unit_noise = complex.(
        randn(rng, length(context.symbols)),
        randn(rng, length(context.symbols))) ./ sqrt(2.0)
    received = context.symbols .+ sqrt(variance) .* unit_noise
    llr = clamp.(
        AWGN.awgn_llrs(received, variance),
        -AWGN.LLR_CLIP, AWGN.LLR_CLIP)
    (; variance, llr,
       noise_sha256=AWGN._sha_vector(unit_noise),
       received_sha256=AWGN._sha_vector(received),
       llr_sha256=AWGN._sha_vector(llr))
end

function pack_bits(bits::AbstractVector{Bool})
    packed = zeros(UInt8, cld(length(bits), 8))
    @inbounds for index in eachindex(bits)
        bits[index] || continue
        byte = (index - 1) ÷ 8 + 1
        shift = (index - 1) % 8
        packed[byte] |= UInt8(1 << shift)
    end
    packed
end

function unpack_bits(bytes::Vector{UInt8}, count::Int)
    length(bytes) == cld(count, 8) ||
        error("packed bit width differs")
    bits = falses(count)
    @inbounds for index in 1:count
        byte = (index - 1) ÷ 8 + 1
        shift = (index - 1) % 8
        bits[index] = !iszero(bytes[byte] & UInt8(1 << shift))
    end
    bits
end

function terminal_metrics(plan, llr, result, arm)
    soft = result.soft_output
    length(soft) == plan.nbits ||
        error("terminal soft-output width differs")
    hard = SOL.hard_decision(soft)
    tie_count = count(iszero, soft)
    syndrome = SOL.syndrome_weight(plan, hard)
    syndrome == result.diagnostics.syndrome_weight ||
        error("independent syndrome differs from solver diagnostic")
    parity_valid = iszero(syndrome)

    local_parameters = if arm.persistent_state
        result.local_parameters
    else
        SOL.initialize_local_parameters(plan, result.u)
    end
    multipliers = if arm.persistent_state
        result.scaled_multipliers
    else
        zeros(Float64, plan.edge_count)
    end
    terminal = SOL.augmented_gradient(
        plan, llr, result.u, local_parameters, multipliers, arm)

    gradient_u_inf = maximum(abs, terminal.gradient_u)
    gradient_a_inf = maximum(abs, terminal.gradient_a)
    scaled_gradient_u_inf = maximum(abs, terminal.scaled_gradient_u)
    scaled_gradient_a_inf = maximum(abs, terminal.scaled_gradient_a)
    gradient_y_inf = maximum(abs, terminal.gradient_y)
    residual_inf = maximum(abs, terminal.residual)
    residual_rms = norm(terminal.residual) / sqrt(plan.edge_count)
    multiplier_rms =
        norm(multipliers) / sqrt(plan.edge_count)
    fractionality = mean(1.0 .- abs.(soft))
    saturation_count =
        count(value -> abs(value) >= 1.0 - 1.0e-12, soft)

    support_violation = terminal.exact_support_max_violation
    weight_sum_error = terminal.local_weight_sum_error
    minimum_even_weight = terminal.minimum_even_weight
    maximum_even_weight = terminal.maximum_even_weight
    minimum_local_entropy = terminal.minimum_local_entropy
    maximum_local_entropy = terminal.maximum_local_entropy
    mean_local_entropy = terminal.mean_local_entropy
    covariance_trace = terminal.minimum_covariance_trace
    all(isfinite, (
        terminal.objective, terminal.augmented_objective,
        terminal.terms.channel, terminal.terms.binary,
        terminal.consensus_terms.linear,
        terminal.consensus_terms.quadratic,
        gradient_u_inf, gradient_a_inf, scaled_gradient_u_inf,
        scaled_gradient_a_inf, gradient_y_inf, residual_inf,
        residual_rms, multiplier_rms, fractionality,
        support_violation, weight_sum_error, minimum_even_weight,
        maximum_even_weight, minimum_local_entropy,
        maximum_local_entropy, mean_local_entropy, covariance_trace)) ||
        error("terminal candidate metric became nonfinite")
    support_violation <= SUPPORT_TOLERANCE ||
        error("terminal local state violates exact support")
    weight_sum_error <= SUPPORT_TOLERANCE ||
        error("terminal local mixture weights do not sum to one")
    minimum_even_weight >= -SUPPORT_TOLERANCE ||
        error("terminal local mixture has a negative weight")

    diagnostic_values = [
        terminal.objective,
        terminal.augmented_objective,
        terminal.terms.channel,
        terminal.terms.binary,
        terminal.consensus_terms.linear,
        terminal.consensus_terms.quadratic,
        gradient_u_inf,
        gradient_a_inf,
        scaled_gradient_u_inf,
        scaled_gradient_a_inf,
        gradient_y_inf,
        residual_inf,
        residual_rms,
        multiplier_rms,
        fractionality,
        Float64(saturation_count),
        support_violation,
        weight_sum_error,
        minimum_even_weight,
        maximum_even_weight,
        minimum_local_entropy,
        maximum_local_entropy,
        mean_local_entropy,
        covariance_trace,
        Float64(syndrome),
        Float64(tie_count),
    ]
    diagnostic_sha256 = hash_values(diagnostic_values, hard)
    (; hard, syndrome_weight=syndrome, parity_valid, tie_count,
       hard_weight=count(hard), fractionality, saturation_count,
       objective_total=terminal.objective,
       augmented_objective=terminal.augmented_objective,
       channel_component=terminal.terms.channel,
       binary_component=terminal.terms.binary,
       consensus_linear_component=terminal.consensus_terms.linear,
       consensus_quadratic_component=terminal.consensus_terms.quadratic,
       gradient_u_inf, gradient_a_inf, gradient_y_inf,
       scaled_gradient_u_inf, scaled_gradient_a_inf,
       consensus_residual_inf=residual_inf,
       consensus_residual_rms=residual_rms,
       multiplier_rms,
       max_abs_u=maximum(abs, result.u),
       max_abs_local_parameter=maximum(abs, local_parameters),
       max_abs_scaled_multiplier=maximum(abs, multipliers),
       exact_support_max_violation=support_violation,
       local_weight_sum_error=weight_sum_error,
       minimum_even_weight, maximum_even_weight,
       minimum_local_entropy, maximum_local_entropy,
       mean_local_entropy,
       minimum_covariance_trace=covariance_trace,
       diagnostic_sha256)
end

function complete_work_counts(plan, result)
    work = result.work
    # The solver performs one terminal diagnostic evaluation. The runner
    # independently reevaluates the same analytical operator to record
    # gradient norms, producing the second diagnostic evaluation below.
    diagnostic_evaluations = work.diagnostic_evaluations + 1
    diagnostic_bit = diagnostic_evaluations * plan.nbits
    diagnostic_edge = diagnostic_evaluations * plan.edge_count
    diagnostic_check = diagnostic_evaluations * plan.nchecks
    diagnostic_patterns = diagnostic_check * work.pattern_count
    (;
        update_operator_evaluations=work.operator_evaluations,
        diagnostic_evaluations,
        total_operator_evaluations=
            work.operator_evaluations + diagnostic_evaluations,
        pattern_count=work.pattern_count,
        bit_coordinate_evaluations=
            work.bit_coordinate_evaluations + diagnostic_bit,
        edge_coordinate_evaluations=
            work.edge_coordinate_evaluations + diagnostic_edge,
        check_evaluations=
            work.check_evaluations + diagnostic_check,
        even_pattern_evaluations=
            work.even_pattern_evaluations + diagnostic_patterns,
        softmax_exponential_evaluations=
            work.softmax_exponential_evaluations + diagnostic_patterns,
        softmax_normalizations=
            work.softmax_normalizations + diagnostic_check,
        pattern_score_evaluations=
            work.pattern_score_evaluations + diagnostic_patterns,
        pattern_coordinate_visits=
            work.pattern_coordinate_visits +
            diagnostic_patterns * SOL.CHECK_DEGREE,
        covariance_action_coordinate_visits=
            work.covariance_action_coordinate_visits +
            diagnostic_patterns * SOL.CHECK_DEGREE,
        consensus_edge_visits=
            work.consensus_edge_visits + diagnostic_edge,
        scalar_state_updates=work.scalar_state_updates)
end

function decode_once(plan, llr, arm)
    peak_rss_before_bytes =
        isdefined(Sys, :maxrss) ? Int(Sys.maxrss()) : -1
    timed = @timed begin
        result = SOL.decode(plan, llr, arm)
        result.diagnostics.finite ||
            error("candidate returned nonfinite state")
        result.diagnostics.updates == SOL.FROZEN_UPDATES ||
            error("candidate update count differs")
        result.diagnostics.exact_support_max_violation <=
            SUPPORT_TOLERANCE ||
            error("candidate local state violates exact support")
        metrics = terminal_metrics(plan, llr, result, arm)
        (; result, metrics)
    end
    result = timed.value.result
    metrics = timed.value.metrics
    work = complete_work_counts(plan, result)
    peak_rss_after_bytes =
        isdefined(Sys, :maxrss) ? Int(Sys.maxrss()) : -1
    scientific_state_sha256 = SOL.scientific_sha256(result)
    soft_sha256 = hash_values(result.soft_output)
    u_sha256 = hash_values(result.u)
    local_state_sha256 = hash_values(result.local_parameters)
    multipliers_sha256 = hash_values(result.scaled_multipliers)
    hard_sha256 = hash_values(metrics.hard)
    occursin(r"^[0-9a-f]{64}$", result.trajectory_sha256) ||
        error("candidate trajectory digest is invalid")
    execution_sha256 = hash_values(
        [scientific_state_sha256, result.trajectory_sha256,
         metrics.diagnostic_sha256],
        [getproperty(work, name) for name in propertynames(work)])
    (; result, metrics, soft_sha256, u_sha256, local_state_sha256,
       multipliers_sha256, hard_sha256, scientific_state_sha256,
       trajectory_sha256=result.trajectory_sha256, execution_sha256,
       work, seconds=Float64(timed.time),
       allocated_bytes=Int(timed.bytes),
       gc_seconds=Float64(timed.gctime),
       peak_rss_before_bytes, peak_rss_after_bytes)
end

function require_replay(primary, replay, label::AbstractString)
    for field in (
        :soft_sha256, :u_sha256, :local_state_sha256,
        :multipliers_sha256, :hard_sha256,
        :scientific_state_sha256, :trajectory_sha256,
        :execution_sha256)
        getproperty(primary, field) == getproperty(replay, field) ||
            error("replay differs for $field at $label")
    end
    isequal(primary.result.soft_output, replay.result.soft_output) ||
        error("replay soft output differs at $label")
    isequal(primary.result.u, replay.result.u) ||
        error("replay unconstrained state differs at $label")
    isequal(primary.result.local_parameters,
            replay.result.local_parameters) ||
        error("replay local state differs at $label")
    isequal(primary.result.scaled_multipliers,
            replay.result.scaled_multipliers) ||
        error("replay multiplier state differs at $label")
    primary.metrics.hard == replay.metrics.hard ||
        error("replay hard-decision estimate differs at $label")
    primary.metrics.diagnostic_sha256 ==
        replay.metrics.diagnostic_sha256 ||
        error("replay terminal diagnostics differ at $label")
    true
end

function candidate(arm_text::String, output_input::AbstractString;
                   clock::Union{Nothing,CampaignClock}=nothing)
    require_single_thread()
    clock === nothing && error(
        "candidate arms may run only inside the single-process launch command")
    campaign = clock::CampaignClock
    require_wall(campaign, "candidate $arm_text start")
    arm_text in ARMS || error(
        "unsupported arm $arm_text; only 1001, 1011, 1101, and 1111 are runnable")
    arm_text in FORBIDDEN_OLD_ARMS &&
        error("refusing to rerun an already measured arm")
    output = abspath(output_input)
    manifest = require_frozen(output)
    lookup = input_lookup(output, manifest)
    context, plan = candidate_context_and_plan()
    arm = SOL.arm_from_label(arm_text)

    directory = joinpath(output, "candidate")
    mkpath(directory)
    csv_path =
        require_new_file(joinpath(directory, "arm_$arm_text.csv"))
    bits_path =
        require_new_file(joinpath(directory, "arm_$arm_text.bits"))
    receipt_path =
        require_new_file(joinpath(directory, "arm_$arm_text.receipt.toml"))
    rows = NamedTuple[]
    open(bits_path, "w") do bit_io
        case_index = 0
        for snr in SNR_DB, frame in FRAMES
            require_wall(
                campaign, "candidate $arm_text before case $(case_index + 1)")
            case_index += 1
            packet = input_packet(context, snr, frame)
            frozen = lookup[(snr, frame)]
            packet.variance == frozen.variance ||
                error("noise variance differs at $snr dB frame $frame")
            (packet.noise_sha256 == frozen.noise_sha256 &&
             packet.received_sha256 == frozen.received_sha256 &&
             packet.llr_sha256 == frozen.llr_sha256) ||
                error("input hashes differ at $snr dB frame $frame")

            primary = decode_once(plan, packet.llr, arm)
            require_wall(
                campaign, "candidate $arm_text after primary case $case_index")
            replay = decode_once(plan, packet.llr, arm)
            require_replay(
                primary, replay, "$arm_text $snr dB frame $frame")
            require_wall(
                campaign, "candidate $arm_text after repeated case $case_index")
            metrics = primary.metrics
            result = primary.result
            packed = pack_bits(metrics.hard)
            offset = position(bit_io)
            write(bit_io, packed)
            push!(rows, (;
                attempt_id=EXPERIMENT_ID, arm=arm_text,
                G=1, B=Int(arm.binary_attraction),
                P=Int(arm.persistent_state), E=1,
                snr_db=snr, frame,
                noise_variance=packet.variance,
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
                scientific_state_sha256=
                    primary.scientific_state_sha256,
                trajectory_sha256=primary.trajectory_sha256,
                execution_sha256=primary.execution_sha256,
                diagnostic_sha256=metrics.diagnostic_sha256,
                update_count=result.diagnostics.updates,
                stop_reason="update_cap",
                syndrome_weight=metrics.syndrome_weight,
                parity_valid=metrics.parity_valid,
                tie_count=metrics.tie_count,
                hard_weight=metrics.hard_weight,
                fractionality=metrics.fractionality,
                saturation_count=metrics.saturation_count,
                objective_total=metrics.objective_total,
                augmented_objective=metrics.augmented_objective,
                channel_component=metrics.channel_component,
                binary_component=metrics.binary_component,
                consensus_linear_component=
                    metrics.consensus_linear_component,
                consensus_quadratic_component=
                    metrics.consensus_quadratic_component,
                gradient_u_inf=metrics.gradient_u_inf,
                gradient_a_inf=metrics.gradient_a_inf,
                gradient_y_inf=metrics.gradient_y_inf,
                scaled_gradient_u_inf=
                    metrics.scaled_gradient_u_inf,
                scaled_gradient_a_inf=
                    metrics.scaled_gradient_a_inf,
                consensus_residual_inf=
                    metrics.consensus_residual_inf,
                consensus_residual_rms=
                    metrics.consensus_residual_rms,
                multiplier_rms=metrics.multiplier_rms,
                max_abs_u=metrics.max_abs_u,
                max_abs_local_parameter=
                    metrics.max_abs_local_parameter,
                max_abs_scaled_multiplier=
                    metrics.max_abs_scaled_multiplier,
                exact_support_max_violation=
                    metrics.exact_support_max_violation,
                local_weight_sum_error=
                    metrics.local_weight_sum_error,
                minimum_even_weight=metrics.minimum_even_weight,
                maximum_even_weight=metrics.maximum_even_weight,
                minimum_local_entropy=metrics.minimum_local_entropy,
                maximum_local_entropy=metrics.maximum_local_entropy,
                mean_local_entropy=metrics.mean_local_entropy,
                minimum_covariance_trace=
                    metrics.minimum_covariance_trace,
                update_operator_evaluations=
                    primary.work.update_operator_evaluations,
                diagnostic_evaluations=
                    primary.work.diagnostic_evaluations,
                total_operator_evaluations=
                    primary.work.total_operator_evaluations,
                pattern_count=primary.work.pattern_count,
                bit_coordinate_evaluations=
                    primary.work.bit_coordinate_evaluations,
                edge_coordinate_evaluations=
                    primary.work.edge_coordinate_evaluations,
                check_evaluations=
                    primary.work.check_evaluations,
                even_pattern_evaluations=
                    primary.work.even_pattern_evaluations,
                softmax_exponential_evaluations=
                    primary.work.softmax_exponential_evaluations,
                softmax_normalizations=
                    primary.work.softmax_normalizations,
                pattern_score_evaluations=
                    primary.work.pattern_score_evaluations,
                pattern_coordinate_visits=
                    primary.work.pattern_coordinate_visits,
                covariance_action_coordinate_visits=
                    primary.work.covariance_action_coordinate_visits,
                consensus_edge_visits=
                    primary.work.consensus_edge_visits,
                scalar_state_updates=
                    primary.work.scalar_state_updates,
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
            if case_index % 50 == 0
                println("candidate_progress arm=$arm_text " *
                        "cases=$case_index/$EXPECTED_CASES_PER_ARM")
                flush(stdout)
            end
        end
    end

    length(rows) == EXPECTED_CASES_PER_ARM ||
        error("candidate row count differs")
    require_wall(campaign, "candidate $arm_text before CSV write")
    write_csv(csv_path, rows)
    receipt = Dict{String,Any}(
        "schema_version" => 1,
        "experiment_id" => EXPERIMENT_ID,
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
    require_wall(campaign, "candidate $arm_text complete")
    println("candidate_complete arm=$arm_text rows=$(length(rows))")
    println("candidate_csv_sha256=", file_sha256(csv_path))
    true
end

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
    clock === nothing && error(
        "finalize may run only inside the single-process launch command")
    campaign = clock::CampaignClock
    require_wall(campaign, "candidate finalize start")
    output = abspath(output_input)
    manifest = require_frozen(output)
    artifact_hashes = Dict{String,String}()
    common_inputs = Dict{Tuple{Float64,Int},
        Tuple{String,String,String}}()
    for (arm, csv_path, bits_path, receipt_path) in
            candidate_files(output)
        all(isfile, (csv_path, bits_path, receipt_path)) ||
            error("candidate artifacts missing for arm $arm")
        receipt = TOML.parsefile(receipt_path)
        receipt["experiment_id"] == EXPERIMENT_ID ||
            error("candidate receipt experiment differs")
        receipt["arm"] == arm ||
            error("candidate receipt arm differs")
        receipt["rows"] == EXPECTED_CASES_PER_ARM ||
            error("candidate receipt row count differs for $arm")
        receipt["truth_opened"] == false ||
            error("candidate receipt says truth was opened")
        receipt["all_scientific_replays_equal"] == true ||
            error("candidate receipt contains replay mismatch")
        file_sha256(csv_path) == receipt["candidate_csv_sha256"] ||
            error("candidate CSV differs from receipt for $arm")
        file_sha256(bits_path) == receipt["candidate_bits_sha256"] ||
            error("candidate bit file differs from receipt for $arm")

        rows = read_csv(csv_path)
        length(rows) == EXPECTED_CASES_PER_ARM ||
            error("candidate CSV row count differs for $arm")
        expected = Set((snr, frame)
                       for snr in SNR_DB for frame in FRAMES)
        observed = Set{Tuple{Float64,Int}}()
        for row in rows
            row["attempt_id"] == EXPERIMENT_ID ||
                error("candidate attempt ID differs")
            row["arm"] == arm ||
                error("candidate CSV arm differs")
            row["G"] == "1" && row["E"] == "1" ||
                error("candidate row is not a G1E1 cell")
            row["replay_equal"] == "true" ||
                error("candidate replay mismatch")
            parse(Int, row["update_count"]) == SOL.FROZEN_UPDATES ||
                error("candidate update count differs")
            row["stop_reason"] == "update_cap" ||
                error("candidate stop reason differs")
            parse(Float64, row["exact_support_max_violation"]) <=
                SUPPORT_TOLERANCE ||
                error("candidate support violation exceeds tolerance")
            key = (
                parse(Float64, row["snr_db"]),
                parse(Int, row["frame"]))
            key in expected || error("unexpected candidate key $key")
            key in observed &&
                error("duplicate candidate key $key for $arm")
            push!(observed, key)
            row["input_freeze_sha256"] ==
                manifest["imported_input_sha256"] ||
                error("input-freeze hash differs")
            hashes = (
                row["noise_sha256"],
                row["received_sha256"],
                row["llr_sha256"])
            if haskey(common_inputs, key)
                common_inputs[key] == hashes ||
                    error("paired physical input differs at $key")
            else
                common_inputs[key] = hashes
            end
        end
        observed == expected ||
            error("candidate population differs for $arm")
        for artifact in (csv_path, bits_path, receipt_path)
            artifact_hashes[relpath(artifact, output)] =
                file_sha256(artifact)
        end
    end
    length(common_inputs) == EXPECTED_CASES_PER_ARM ||
        error("common input population differs")
    manifest_path = joinpath(output, "frozen_manifest.toml")
    commit = Dict{String,Any}(
        "schema_version" => 1,
        "experiment_id" => EXPERIMENT_ID,
        "committed_utc" => string(now(UTC)),
        "arms" => collect(ARMS),
        "forbidden_old_arms" => collect(FORBIDDEN_OLD_ARMS),
        "rows_per_arm" => EXPECTED_CASES_PER_ARM,
        "artifact_sha256" => artifact_hashes,
        "frozen_manifest_sha256" => file_sha256(manifest_path),
        "scientific_state_only_replay_equality" => true,
        "timing_allocation_and_peak_rss_excluded_from_replay_equality" =>
            true,
        "all_terminal_local_states_exact_support" => true,
        "campaign_wall_elapsed_seconds_before_commit" =>
            require_wall(campaign, "candidate commit"),
        "truth_opened" => false)
    path =
        require_new_file(joinpath(output, "candidate_commit.toml"))
    write_toml(path, commit)
    require_wall(campaign, "candidate commit complete")
    println("candidate_commit_sha256=", file_sha256(path))
    true
end

function launch(output_input::AbstractString)
    require_single_thread()
    output = abspath(output_input)
    isfile(joinpath(output, "frozen_manifest.toml")) ||
        error("freeze must complete before launch")
    for path in (
        joinpath(output, "candidate"),
        joinpath(output, "candidate_commit.toml"),
        joinpath(output, WALL_START_RECEIPT_NAME),
        joinpath(output, WALL_COMPLETE_RECEIPT_NAME),
        joinpath(output, WALL_FAILURE_RECEIPT_NAME))
        ispath(path) && error("fresh launch target already contains $(basename(path))")
    end
    clock = campaign_clock()
    start_path =
        require_new_file(joinpath(output, WALL_START_RECEIPT_NAME))
    write_toml(start_path, Dict{String,Any}(
        "schema_version" => 1,
        "experiment_id" => EXPERIMENT_ID,
        "started_utc" => string(now(UTC)),
        "start_monotonic_ns" => Int(clock.start_ns),
        "deadline_monotonic_ns" => Int(clock.deadline_ns),
        "boot_id" => clock.boot_id,
        "wall_limit_seconds" => WALL_LIMIT_SECONDS,
        "arms" => collect(ARMS),
        "truth_opened" => false))
    try
        require_wall(clock, "launch input verification start")
        manifest = require_frozen(output)
        input_lookup(output, manifest)
        require_wall(clock, "launch input verification complete")
        for arm in ARMS
            candidate(arm, output; clock=clock)
        end
        finalize(output; clock=clock)
        elapsed = require_wall(clock, "launch completion receipt")
        complete_path =
            require_new_file(joinpath(output, WALL_COMPLETE_RECEIPT_NAME))
        write_toml(complete_path, Dict{String,Any}(
            "schema_version" => 1,
            "experiment_id" => EXPERIMENT_ID,
            "completed_utc" => string(now(UTC)),
            "boot_id" => clock.boot_id,
            "wall_limit_seconds" => WALL_LIMIT_SECONDS,
            "elapsed_seconds" => elapsed,
            "within_wall" => true,
            "candidate_commit_sha256" =>
                file_sha256(joinpath(output, "candidate_commit.toml")),
            "truth_opened" => false))
        println("launch_complete elapsed_seconds=", elapsed)
        println("campaign_wall_complete_sha256=",
                file_sha256(complete_path))
        true
    catch error_value
        failure_path = joinpath(output, WALL_FAILURE_RECEIPT_NAME)
        if !ispath(failure_path)
            try
                write_toml(failure_path, Dict{String,Any}(
                    "schema_version" => 1,
                    "experiment_id" => EXPERIMENT_ID,
                    "failed_utc" => string(now(UTC)),
                    "boot_id" => clock.boot_id,
                    "wall_limit_seconds" => WALL_LIMIT_SECONDS,
                    "elapsed_seconds" => wall_elapsed_seconds(clock),
                    "error" => sprint(showerror, error_value),
                    "truth_opened" => false))
            catch
                # Preserve the original scientific failure.
            end
        end
        rethrow()
    end
end

function verify_candidate_commit(output::AbstractString)
    path = joinpath(output, "candidate_commit.toml")
    isfile(path) || error("candidate phase is not committed")
    commit = TOML.parsefile(path)
    commit["experiment_id"] == EXPERIMENT_ID ||
        error("commit ID differs")
    commit["arms"] == collect(ARMS) ||
        error("committed arms differ")
    commit["truth_opened"] == false ||
        error("candidate commit says truth was opened")
    for (_, csv_path, bits_path, receipt_path) in
            candidate_files(output)
        for artifact in (csv_path, bits_path, receipt_path)
            key = relpath(artifact, output)
            file_sha256(artifact) ==
                commit["artifact_sha256"][key] ||
                error("committed candidate artifact changed: $key")
        end
    end
    file_sha256(joinpath(output, "frozen_manifest.toml")) ==
        commit["frozen_manifest_sha256"] ||
        error("frozen manifest changed")
    commit
end

function verify_wall_completion(output::AbstractString)
    ispath(joinpath(output, WALL_FAILURE_RECEIPT_NAME)) &&
        error("campaign has a fail-closed wall receipt")
    path = joinpath(output, WALL_COMPLETE_RECEIPT_NAME)
    isfile(path) || error("single-process campaign wall did not complete")
    receipt = TOML.parsefile(path)
    receipt["experiment_id"] == EXPERIMENT_ID ||
        error("wall-completion experiment ID differs")
    receipt["within_wall"] == true ||
        error("campaign did not complete within registered wall")
    receipt["wall_limit_seconds"] == WALL_LIMIT_SECONDS ||
        error("wall-completion limit differs")
    receipt["elapsed_seconds"] <= WALL_LIMIT_SECONDS ||
        error("wall-completion elapsed time exceeds limit")
    receipt["candidate_commit_sha256"] ==
        file_sha256(joinpath(output, "candidate_commit.toml")) ||
        error("wall-completion candidate commit differs")
    path, receipt
end

function score(output_input::AbstractString)
    require_single_thread()
    output = abspath(output_input)
    require_frozen(output)
    verify_candidate_commit(output)
    verify_wall_completion(output)

    # This is the first protocol point allowed to open the transmitted word.
    truth_context = RTR.evaluation_context()
    truth_context.graph_hash == GRAPH_SHA256 ||
        error("scorer graph hash differs")
    transmitted = truth_context.transmitted
    payload_positions = truth_context.pilot.payload_positions
    length(transmitted) == CODED_BITS ||
        error("truth length differs")
    length(payload_positions) == INFORMATION_BITS ||
        error("payload length differs")

    rows_out = NamedTuple[]
    bytes_per_word = cld(CODED_BITS, 8)
    for (arm, csv_path, bits_path, _) in candidate_files(output)
        header, rows = read_csv_table(csv_path)
        open(bits_path, "r") do bit_io
            next_offset = 0
            for row in rows
                offset = parse(Int, row["hard_bit_offset"])
                count_bytes = parse(Int, row["hard_bit_bytes"])
                offset == next_offset ||
                    error("noncontiguous hard-bit offset")
                count_bytes == bytes_per_word ||
                    error("packed hard width differs")
                seek(bit_io, offset)
                hard = unpack_bits(
                    read(bit_io, count_bytes), CODED_BITS)
                next_offset += count_bytes
                hash_values(hard) == row["hard_sha256"] ||
                    error("packed hard estimate hash differs")
                coded_errors = count(hard .!= transmitted)
                information_errors = count(
                    hard[payload_positions] .!=
                    transmitted[payload_positions])
                parity_valid = row["parity_valid"] == "true"
                tie_count = parse(Int, row["tie_count"])
                exact_word = iszero(coded_errors)
                wrong_valid_word = parity_valid && !exact_word
                outcome_class = tie_count > 0 ? "tie" :
                    exact_word ? "exact_word" :
                    wrong_valid_word ? "wrong_valid_word" :
                    "parity_invalid"
                candidate_pairs = (
                    Symbol(column) => row[column] for column in header)
                push!(rows_out, (; candidate_pairs...,
                    coded_bit_errors=coded_errors,
                    information_bit_errors=information_errors,
                    exact_word, wrong_valid_word, outcome_class))
            end
            position(bit_io) == filesize(bits_path) ||
                error("candidate bit file has trailing bytes for $arm")
        end
    end
    length(rows_out) ==
        length(ARMS) * EXPECTED_CASES_PER_ARM ||
        error("scored population row count differs")
    path = require_new_file(joinpath(output, "scored_frames.csv"))
    write_csv(path, rows_out)
    receipt = Dict{String,Any}(
        "schema_version" => 1,
        "experiment_id" => EXPERIMENT_ID,
        "scored_rows" => length(rows_out),
        "scored_frames_sha256" => file_sha256(path),
        "candidate_commit_sha256" =>
            file_sha256(joinpath(output, "candidate_commit.toml")),
        "truth_opened_after_candidate_commit" => true,
        "scored_utc" => string(now(UTC)))
    receipt_path =
        require_new_file(joinpath(output, "scorer_receipt.toml"))
    write_toml(receipt_path, receipt)
    println("scored rows=$(length(rows_out)) " *
            "sha256=$(file_sha256(path))")
    true
end

function usage()
    println("usage:")
    println("  run_smooth_exact.jl gate")
    println("  run_smooth_exact.jl benchmark OUTPUT")
    println("  run_smooth_exact.jl freeze OUTPUT")
    println("  run_smooth_exact.jl launch OUTPUT")
    println("  run_smooth_exact.jl score OUTPUT")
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
    elseif command == "launch" && length(args) == 2
        launch(abspath(args[2]))
    elseif command == "score" && length(args) == 2
        score(abspath(args[2]))
    else
        usage()
        error("invalid command")
    end
end

if abspath(PROGRAM_FILE) == @__FILE__
    main()
end

end # module
