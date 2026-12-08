#!/usr/bin/env julia

module RunSmoothProductGBPEAWGN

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

const SOLVER_PATH = joinpath(@__DIR__, "smooth_product_solver.jl")
include(SOLVER_PATH)
using .SmoothProductGBPEAWGN
const SOL = SmoothProductGBPEAWGN

const EXPERIMENT_ID = "RQ3-GBPE-G1-PRODUCT-AWGN-001"
const GRAPH_SHA256 =
    "94d94376995c6eb9e21a5859dde6354d7233f61634b5dbdc91fd70653f5f6e2d"
const RETAINED_INPUT_PATH = "/home/gabiel/Documents/GitHub/bp-gd-runs/" *
    "rq3-check-local-factorial-awgn-001-20261110/strict_input_freeze.csv"
const RETAINED_INPUT_SHA256 =
    "a1b838f12e88a12965c94b4a90afa27a12951777265cce4a708f0694c605f8e3"
const CARD_PATH = joinpath(BP_GD_ROOT, "research",
    "rq3_gbpe_g1_product_awgn_001_card.md")
const TEST_PATH = joinpath(@__DIR__, "test_smooth_product.jl")
const ANALYSIS_PATH = joinpath(@__DIR__, "analyze_smooth_product.py")
const IMPLEMENTATION_PATH = joinpath(BP_GD_ROOT, "implementation",
    "g1b1p0e0_product_gd", "src", "G1B1P0E0ProductGD.jl")

const ARMS = ("1000", "1010", "1100", "1110")
const SNR_DB = (1.0, 1.25, 1.5, 1.75, 2.0)
const FRAMES = 1:200
const CODED_BITS = 10_200
const INFORMATION_BITS = 5_100
const EXPECTED_CASES_PER_ARM = length(SNR_DB) * length(FRAMES)

file_sha256(path::AbstractString) = open(io -> bytes2hex(sha256(io)), path)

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

function write_csv(path::AbstractString, rows, columns=propertynames(first(rows)))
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

function read_csv(path::AbstractString)
    lines = readlines(path)
    isempty(lines) && error("empty CSV: $path")
    header = split(first(lines), ',')
    rows = Dict{String,String}[]
    for (line_number, line) in enumerate(lines[2:end])
        isempty(line) && continue
        fields = split(line, ','; keepempty=true)
        length(fields) == length(header) ||
            error("CSV width differs at $path:$(line_number + 1)")
        push!(rows, Dict(header[index] => fields[index]
                         for index in eachindex(header)))
    end
    rows
end

function write_toml(path::AbstractString, value)
    open(path, "w") do io
        TOML.print(io, value; sorted=true)
    end
    path
end

function require_single_thread()
    Threads.nthreads() == 1 || error("scientific execution requires one Julia thread")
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

function source_paths()
    jade_sources = String[]
    for (root, _, files) in walkdir(joinpath(JADE_ROOT, "src"))
        append!(jade_sources, joinpath.(root, filter(name -> endswith(name, ".jl"), files)))
    end
    sort!(jade_sources)
    paths = unique(vcat(
        [@__FILE__, SOLVER_PATH, TEST_PATH, ANALYSIS_PATH, CARD_PATH,
         IMPLEMENTATION_PATH, REGISTERED_RUNNER, RTR.CORE_PATH,
         RTR.GENERATOR_PATH, joinpath(JADE_ROOT, "Project.toml"),
         joinpath(JADE_ROOT, "Manifest.toml")],
        jade_sources))
    all(isfile, paths) || error("one or more required sources are missing")
    paths
end

function source_manifest()
    Dict(abspath(path) => file_sha256(path) for path in source_paths())
end

function source_bundle_sha256(manifest=source_manifest())
    hash_values(["$(path)=$(manifest[path])" for path in sort!(collect(keys(manifest)))])
end

function archive_sources(output::AbstractString, paths=source_paths())
    directory = joinpath(output, "source")
    mkpath(directory)
    archived = Dict{String,Any}()
    for (index, path) in enumerate(paths)
        destination = joinpath(directory,
            @sprintf("%02d_%s", index, basename(path)))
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
        for field in ("noise_sha256", "received_sha256", "llr_sha256")
            length(row[field]) == 64 || error("invalid $field at $key")
        end
    end
    observed == expected || error("retained input population differs")
    rows
end

function source_boundary_gate()
    runner_source = read(@__FILE__, String)
    candidate_start = findfirst("function candidate_context_and_plan", runner_source)
    candidate_stop = findfirst("function candidate_files", runner_source)
    candidate_start === nothing && error("candidate adapter start not found")
    candidate_stop === nothing && error("candidate adapter end not found")
    candidate_start.start < candidate_stop.start ||
        error("candidate adapter boundary is inverted")
    source = read(SOLVER_PATH, String) * "\n" *
        runner_source[candidate_start.start:(candidate_stop.start - 1)]
    forbidden = Pair{String,Regex}[
        "BP decoder call" => r"\bbp_?decode\w*\s*\(",
        "normalized-min-sum call" => r"\bnormalized_?min_?sum\w*\s*\(",
        "min-sum call" => r"\bmin_?sum\w*\s*\(",
        "sum-product call" => r"\bsum_?product\w*\s*\(",
        "projector call" => r"\bproject(?:ion|or)?\w*\s*\(",
        "transmitted-word access" => r"\btransmitted(?:_word|_bits)?\b",
    ]
    for (label, pattern) in forbidden
        occursin(pattern, source) && error("$label found in candidate solver")
    end
    true
end

function run_gate()
    require_single_thread()
    source_boundary_gate()
    command = `$(Base.julia_cmd()) --startup-file=no --threads=1 $TEST_PATH`
    environment = copy(ENV)
    environment["OMP_NUM_THREADS"] = "1"
    environment["OPENBLAS_NUM_THREADS"] = "1"
    run(setenv(command, environment))
    println("gate_pass experiment_id=$EXPERIMENT_ID")
    true
end

function schedule_dictionary()
    schedule = SOL.frozen_schedule()
    Dict{String,Any}(
        "schema_version" => 1,
        "updates" => schedule.updates,
        "parity_weight" => schedule.parity_weight,
        "binary_weight_when_B1" => schedule.binary_weight,
        "eta_u" => schedule.eta_u,
        "eta_v" => schedule.eta_v,
        "rho" => schedule.rho,
        "gamma" => schedule.gamma,
        "initialization_scale" => schedule.initialization_scale,
        "snr_db" => collect(SNR_DB),
        "frames_first" => first(FRAMES),
        "frames_last" => last(FRAMES),
        "allowed_arms" => collect(ARMS))
end

function freeze(output_input::AbstractString)
    require_single_thread()
    run_gate()
    validate_input_table(RETAINED_INPUT_PATH)
    output = require_empty_output(output_input)

    source_hashes = source_manifest()
    archived = archive_sources(output)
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
        "source_bundle_sha256" => source_bundle_sha256(source_hashes),
        "source_archive" => archived,
        "gate" => Dict(
            "synthetic_source_tests_passed" => true,
            "candidate_boundary_audit_passed" => true,
            "awgn_population_cases_opened" => 0),
        "registered_launch" => Dict(
            "gate" => "julia --startup-file=no --threads=1 " *
                "experiments/rq3_gbpe_smooth_product_awgn_001/" *
                "run_smooth_product.jl gate",
            "freeze" => "julia --startup-file=no --threads=1 " *
                "experiments/rq3_gbpe_smooth_product_awgn_001/" *
                "run_smooth_product.jl freeze OUTPUT",
            "candidate" => "sequential arms 1000,1010,1100,1110; " *
                "candidate ARM OUTPUT; timeout 10800 seconds for the full launch",
            "finalize" => "finalize OUTPUT only after all four arm receipts exist",
            "score" => "score OUTPUT only after candidate_commit.toml exists"),
        "environment" => Dict(
            "julia_version" => string(VERSION),
            "julia_threads" => Threads.nthreads(),
            "blas_threads" => BLAS.get_num_threads(),
            "cpu" => Sys.CPU_NAME,
            "word_size" => Sys.WORD_SIZE,
            "kernel" => string(Sys.KERNEL),
            "machine" => string(Sys.MACHINE),
            "omp_threads" => get(ENV, "OMP_NUM_THREADS", "1"),
            "openblas_threads" => get(ENV, "OPENBLAS_NUM_THREADS", "1")),
        "candidate_boundary" => Dict(
            "bp_calls" => 0,
            "normalized_min_sum_calls" => 0,
            "projector_calls" => 0,
            "transmitted_word_read_by_candidate" => false,
            "syndrome_dependent_stopping" => false,
            "fixed_update_count" => SOL.FROZEN_UPDATES))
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
    manifest["experiment_id"] == EXPERIMENT_ID || error("experiment ID differs")
    manifest["graph_sha256"] == GRAPH_SHA256 || error("graph hash differs")
    current_sources = source_manifest()
    current_sources == manifest["source_sha256"] ||
        error("source changed after freeze")
    source_bundle_sha256(current_sources) == manifest["source_bundle_sha256"] ||
        error("source bundle digest differs")
    imported = joinpath(output, manifest["imported_input_path"])
    file_sha256(imported) == manifest["imported_input_sha256"] ==
        RETAINED_INPUT_SHA256 || error("imported strict input table changed")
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
    Dict((parse(Float64, row["snr_db"]), parse(Int, row["frame"])) => (;
        variance=parse(Float64, row["noise_variance"]),
        noise_sha256=row["noise_sha256"],
        received_sha256=row["received_sha256"],
        llr_sha256=row["llr_sha256"]) for row in rows)
end

"""Construct only the graph and known all-zero-channel symbols; no truth vector."""
function candidate_context_and_plan()
    modem, code, _ = RTR.code_and_plan(CODED_BITS, INFORMATION_BITS)
    graph_hash = AWGN._sha_graph(code)
    graph_hash == GRAPH_SHA256 || error("registered graph hash differs")
    symbols = AWGN.qpsk_symbols(ones(Float64, CODED_BITS))
    plan = SOL.prepare_plan(code.check_vars, CODED_BITS)
    plan.edge_count == 30_600 || error("registered Tanner edge count differs")
    (; symbols, code), plan
end

function input_packet(context, snr::Float64, frame::Int)
    variance = AWGN.noise_variance_from_ebn0(snr, INFORMATION_BITS / CODED_BITS)
    rng = MersenneTwister(AWGN.NOISE_SEED + frame)
    unit_noise = complex.(randn(rng, length(context.symbols)),
                          randn(rng, length(context.symbols))) ./ sqrt(2.0)
    received = context.symbols .+ sqrt(variance) .* unit_noise
    llr = clamp.(AWGN.awgn_llrs(received, variance),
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
    length(bytes) == cld(count, 8) || error("packed bit width differs")
    bits = falses(count)
    @inbounds for index in 1:count
        byte = (index - 1) ÷ 8 + 1
        shift = (index - 1) % 8
        bits[index] = !iszero(bytes[byte] & UInt8(1 << shift))
    end
    bits
end

function shared_product_parity_sum(plan, soft)
    total = 0.0
    @inbounds for check in 1:plan.nchecks
        product = 1.0
        for edge in plan.check_offsets[check]:(plan.check_offsets[check + 1] - 1)
            product *= soft[plan.edge_bits[edge]]
        end
        total += 1.0 - product
    end
    total
end

function replica_product_parity_sum(plan, replicas)
    isempty(replicas) && return 0.0
    total = 0.0
    @inbounds for check in 1:plan.nchecks
        product = 1.0
        for edge in plan.check_offsets[check]:(plan.check_offsets[check + 1] - 1)
            product *= replicas[edge]
        end
        total += 1.0 - product
    end
    total
end

function terminal_metrics(plan, llr, result, arm)
    soft = result.soft_output
    hard = SOL.hard_decision(soft)
    tie_count = count(iszero, soft)
    syndrome = SOL.syndrome_weight(plan, hard)
    syndrome == result.diagnostics.syndrome_weight ||
        error("independent syndrome differs from solver diagnostic")
    parity_valid = iszero(syndrome)
    replicas = isempty(result.v) ? Float64[] : tanh.(result.v)

    if arm.persistent_state
        terminal = SOL.p1_augmented_gradient(
            plan, llr, result.u, result.v, result.scaled_multipliers, arm)
        gradient_u_inf = maximum(abs, terminal.gradient_u)
        gradient_v_inf = maximum(abs, terminal.gradient_v)
        scaled_gradient_u_inf = maximum(abs, terminal.scaled_gradient_u)
        scaled_gradient_v_inf = maximum(abs, terminal.scaled_gradient_v)
        consensus_rms = norm(terminal.residual) / sqrt(plan.edge_count)
        multiplier_rms = norm(result.scaled_multipliers) / sqrt(plan.edge_count)
        objective_total = terminal.primal_objective
        augmented_objective = terminal.augmented_objective
        terms = terminal.primal_terms
    else
        terminal = SOL.p0_objective_gradient(plan, llr, result.u, arm)
        gradient_u_inf = maximum(abs, terminal.gradient_u)
        gradient_v_inf = 0.0
        scaled_gradient_u_inf = maximum(abs, terminal.scaled_gradient_u)
        scaled_gradient_v_inf = 0.0
        consensus_rms = 0.0
        multiplier_rms = 0.0
        objective_total = terminal.objective
        augmented_objective = terminal.objective
        terms = terminal.terms
    end

    fractionality = mean(1.0 .- abs.(soft))
    saturation_count = count(value -> abs(value) >= 1.0 - 1.0e-12, soft)
    shared_sum = shared_product_parity_sum(plan, soft)
    replica_sum = replica_product_parity_sum(plan, replicas)
    diagnostic_values = [objective_total, augmented_objective,
        terms.channel, terms.parity, terms.binary, gradient_u_inf,
        gradient_v_inf, scaled_gradient_u_inf, scaled_gradient_v_inf,
        consensus_rms, multiplier_rms, fractionality,
        Float64(saturation_count), shared_sum, replica_sum,
        Float64(syndrome), Float64(tie_count)]
    diagnostic_sha256 = hash_values(diagnostic_values, hard)
    (; hard, replicas, syndrome_weight=syndrome, parity_valid, tie_count,
       fractionality, saturation_count, objective_total, augmented_objective,
       channel_component=terms.channel, parity_component=terms.parity,
       binary_component=terms.binary, gradient_u_inf, gradient_v_inf,
       scaled_gradient_u_inf, scaled_gradient_v_inf, consensus_rms,
       multiplier_rms, shared_product_parity_sum=shared_sum,
       replica_product_parity_sum=replica_sum, diagnostic_sha256)
end

function decode_once(plan, llr, arm)
    peak_rss_before_bytes = isdefined(Sys, :maxrss) ? Int(Sys.maxrss()) : -1
    timed = @timed begin
        result = SOL.decode(plan, llr, arm)
        result.diagnostics.finite || error("candidate returned nonfinite state")
        result.diagnostics.updates == SOL.FROZEN_UPDATES ||
            error("candidate update count differs")
        metrics = terminal_metrics(plan, llr, result, arm)
        (; result, metrics)
    end
    result = timed.value.result
    metrics = timed.value.metrics
    peak_rss_after_bytes = isdefined(Sys, :maxrss) ? Int(Sys.maxrss()) : -1
    scientific_state_sha256 = SOL.scientific_sha256(result)
    soft_sha256 = hash_values(result.soft_output)
    u_sha256 = hash_values(result.u)
    local_state_sha256 = hash_values(result.v)
    replicas_sha256 = hash_values(metrics.replicas)
    multipliers_sha256 = hash_values(result.scaled_multipliers)
    hard_sha256 = hash_values(metrics.hard)
    execution_sha256 = hash_values(
        [scientific_state_sha256, metrics.diagnostic_sha256],
        [result.work.operator_evaluations,
         result.work.total_operator_edge_visits,
         result.work.scalar_state_updates])
    (; result, metrics, soft_sha256, u_sha256, local_state_sha256,
       replicas_sha256, multipliers_sha256, hard_sha256,
       scientific_state_sha256, execution_sha256,
       seconds=Float64(timed.time), allocated_bytes=Int(timed.bytes),
       gc_seconds=Float64(timed.gctime),
       peak_rss_before_bytes, peak_rss_after_bytes)
end

function require_replay(primary, replay, label::AbstractString)
    for field in (:soft_sha256, :u_sha256, :local_state_sha256,
                  :replicas_sha256, :multipliers_sha256, :hard_sha256,
                  :scientific_state_sha256, :execution_sha256)
        getproperty(primary, field) == getproperty(replay, field) ||
            error("replay differs for $field at $label")
    end
    isequal(primary.result.soft_output, replay.result.soft_output) ||
        error("replay soft output differs at $label")
    isequal(primary.result.u, replay.result.u) ||
        error("replay u state differs at $label")
    isequal(primary.result.v, replay.result.v) ||
        error("replay local state differs at $label")
    isequal(primary.result.scaled_multipliers,
            replay.result.scaled_multipliers) ||
        error("replay multiplier state differs at $label")
    primary.metrics.hard == replay.metrics.hard ||
        error("replay hard word differs at $label")
    true
end

function candidate(arm_text::String, output_input::AbstractString)
    require_single_thread()
    arm_text in ARMS || error(
        "unsupported arm $arm_text; only 1000, 1010, 1100, and 1110 are runnable")
    output = abspath(output_input)
    manifest = require_frozen(output)
    lookup = input_lookup(output, manifest)
    context, plan = candidate_context_and_plan()
    arm = SOL.arm_from_label(arm_text)

    directory = joinpath(output, "candidate")
    mkpath(directory)
    csv_path = require_new_file(joinpath(directory, "arm_$arm_text.csv"))
    bits_path = require_new_file(joinpath(directory, "arm_$arm_text.bits"))
    rows = NamedTuple[]
    open(bits_path, "w") do bit_io
        for snr in SNR_DB, frame in FRAMES
            packet = input_packet(context, snr, frame)
            frozen = lookup[(snr, frame)]
            packet.variance == frozen.variance ||
                error("noise variance differs at $snr dB frame $frame")
            (packet.noise_sha256 == frozen.noise_sha256 &&
             packet.received_sha256 == frozen.received_sha256 &&
             packet.llr_sha256 == frozen.llr_sha256) ||
                error("input hashes differ at $snr dB frame $frame")

            primary = decode_once(plan, packet.llr, arm)
            replay = decode_once(plan, packet.llr, arm)
            require_replay(primary, replay, "$arm_text $snr dB frame $frame")
            metrics = primary.metrics
            result = primary.result
            packed = pack_bits(metrics.hard)
            offset = position(bit_io)
            write(bit_io, packed)
            push!(rows, (;
                attempt_id=EXPERIMENT_ID, arm=arm_text,
                G=1, B=Int(arm.binary_attraction),
                P=Int(arm.persistent_state), E=0,
                snr_db=snr, frame, noise_variance=packet.variance,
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
                replicas_sha256=primary.replicas_sha256,
                multipliers_sha256=primary.multipliers_sha256,
                hard_sha256=primary.hard_sha256,
                scientific_state_sha256=primary.scientific_state_sha256,
                execution_sha256=primary.execution_sha256,
                replay_scientific_state_sha256=
                    replay.scientific_state_sha256,
                replay_execution_sha256=replay.execution_sha256,
                replay_equal=true,
                update_count=result.diagnostics.updates,
                stop_reason="update_cap",
                syndrome_weight=metrics.syndrome_weight,
                parity_valid=metrics.parity_valid,
                tie_count=metrics.tie_count,
                fractionality=metrics.fractionality,
                saturation_count=metrics.saturation_count,
                objective_total=metrics.objective_total,
                augmented_objective=metrics.augmented_objective,
                channel_component=metrics.channel_component,
                parity_component=metrics.parity_component,
                binary_component=metrics.binary_component,
                gradient_u_inf=metrics.gradient_u_inf,
                gradient_v_inf=metrics.gradient_v_inf,
                scaled_gradient_u_inf=metrics.scaled_gradient_u_inf,
                scaled_gradient_v_inf=metrics.scaled_gradient_v_inf,
                consensus_rms=metrics.consensus_rms,
                multiplier_rms=metrics.multiplier_rms,
                product_parity_sum=metrics.shared_product_parity_sum,
                replica_product_parity_sum=
                    metrics.replica_product_parity_sum,
                operator_sweeps=result.work.operator_evaluations,
                diagnostic_evaluations=
                    result.work.diagnostic_evaluations + 1,
                edge_visits=result.work.total_operator_edge_visits,
                scalar_state_updates=result.work.scalar_state_updates,
                primary_seconds=primary.seconds,
                replay_seconds=replay.seconds,
                primary_allocated_bytes=primary.allocated_bytes,
                replay_allocated_bytes=replay.allocated_bytes,
                primary_gc_seconds=primary.gc_seconds,
                replay_gc_seconds=replay.gc_seconds,
                primary_peak_rss_before_bytes=primary.peak_rss_before_bytes,
                primary_peak_rss_after_bytes=primary.peak_rss_after_bytes,
                replay_peak_rss_before_bytes=replay.peak_rss_before_bytes,
                replay_peak_rss_after_bytes=replay.peak_rss_after_bytes,
                hard_bit_offset=offset,
                hard_bit_bytes=length(packed)))
            if frame % 25 == 0
                @printf("arm=%s snr=%.2f frame=%d/%d\n",
                        arm_text, snr, frame, last(FRAMES))
                flush(stdout)
            end
        end
    end

    length(rows) == EXPECTED_CASES_PER_ARM || error("candidate row count differs")
    write_csv(csv_path, rows)
    receipt = Dict{String,Any}(
        "schema_version" => 1,
        "experiment_id" => EXPERIMENT_ID,
        "arm" => arm_text,
        "rows" => length(rows),
        "csv_sha256" => file_sha256(csv_path),
        "bits_sha256" => file_sha256(bits_path),
        "all_replay_equal" => true,
        "scientific_state_only_replay_equality" => true,
        "telemetry_excluded_from_replay_equality" => true,
        "bp_calls" => 0,
        "normalized_min_sum_calls" => 0,
        "projector_calls" => 0,
        "truth_opened" => false,
        "completed_utc" => string(now(UTC)))
    receipt_path = require_new_file(joinpath(
        directory, "arm_$arm_text.receipt.toml"))
    write_toml(receipt_path, receipt)
    println("candidate_complete arm=$arm_text rows=$(length(rows))")
    true
end

function candidate_files(output::AbstractString)
    directory = joinpath(output, "candidate")
    [(arm, joinpath(directory, "arm_$arm.csv"),
      joinpath(directory, "arm_$arm.bits"),
      joinpath(directory, "arm_$arm.receipt.toml")) for arm in ARMS]
end

function finalize(output_input::AbstractString)
    output = abspath(output_input)
    manifest = require_frozen(output)
    common_inputs = Dict{Tuple{Float64,Int},NamedTuple}()
    artifact_hashes = Dict{String,String}()
    bytes_per_word = cld(CODED_BITS, 8)
    for (arm, csv_path, bits_path, receipt_path) in candidate_files(output)
        all(isfile, (csv_path, bits_path, receipt_path)) ||
            error("candidate artifacts missing for arm $arm")
        receipt = TOML.parsefile(receipt_path)
        receipt["arm"] == arm || error("candidate receipt arm differs")
        receipt["rows"] == EXPECTED_CASES_PER_ARM ||
            error("candidate receipt row count differs for $arm")
        receipt["all_replay_equal"] == true || error("replay failure for $arm")
        file_sha256(csv_path) == receipt["csv_sha256"] || error("CSV changed")
        file_sha256(bits_path) == receipt["bits_sha256"] || error("bits changed")
        filesize(bits_path) == EXPECTED_CASES_PER_ARM * bytes_per_word ||
            error("packed hard-decision file size differs for $arm")
        rows = read_csv(csv_path)
        length(rows) == EXPECTED_CASES_PER_ARM || error("row count differs")
        observed = Set{Tuple{Float64,Int}}()
        expected = Set((snr, frame) for snr in SNR_DB for frame in FRAMES)
        for row in rows
            row["arm"] == arm || error("candidate CSV arm differs")
            key = (parse(Float64, row["snr_db"]), parse(Int, row["frame"]))
            key in observed && error("duplicate candidate key $key for $arm")
            push!(observed, key)
            row["replay_equal"] == "true" || error("replay differs for $arm")
            row["graph_sha256"] == GRAPH_SHA256 || error("graph hash differs")
            row["input_freeze_sha256"] == manifest["imported_input_sha256"] ||
                error("input-freeze hash differs")
            row["schedule_sha256"] == manifest["schedule_sha256"] ||
                error("schedule hash differs")
            row["source_sha256"] == manifest["source_bundle_sha256"] ||
                error("source hash differs")
            value = (noise=row["noise_sha256"],
                     received=row["received_sha256"], llr=row["llr_sha256"])
            if haskey(common_inputs, key)
                common_inputs[key] == value || error("arm input differs at $key")
            else
                common_inputs[key] = value
            end
        end
        observed == expected || error("candidate population differs for $arm")
        for artifact in (csv_path, bits_path, receipt_path)
            artifact_hashes[relpath(artifact, output)] = file_sha256(artifact)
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
        "rows_per_arm" => EXPECTED_CASES_PER_ARM,
        "artifact_sha256" => artifact_hashes,
        "frozen_manifest_sha256" => file_sha256(manifest_path),
        "scientific_state_only_replay_equality" => true,
        "timing_allocation_and_peak_rss_excluded_from_replay_equality" => true,
        "truth_opened" => false)
    path = require_new_file(joinpath(output, "candidate_commit.toml"))
    write_toml(path, commit)
    println("candidate_commit_sha256=", file_sha256(path))
    true
end

function verify_candidate_commit(output::AbstractString)
    path = joinpath(output, "candidate_commit.toml")
    isfile(path) || error("candidate phase is not committed")
    commit = TOML.parsefile(path)
    commit["experiment_id"] == EXPERIMENT_ID || error("commit ID differs")
    commit["arms"] == collect(ARMS) || error("committed arms differ")
    for (_, csv_path, bits_path, receipt_path) in candidate_files(output)
        for artifact in (csv_path, bits_path, receipt_path)
            key = relpath(artifact, output)
            file_sha256(artifact) == commit["artifact_sha256"][key] ||
                error("committed candidate artifact changed: $key")
        end
    end
    file_sha256(joinpath(output, "frozen_manifest.toml")) ==
        commit["frozen_manifest_sha256"] || error("frozen manifest changed")
    commit
end

function score(output_input::AbstractString)
    output = abspath(output_input)
    require_frozen(output)
    verify_candidate_commit(output)

    # This is the first point in the protocol that opens the transmitted word.
    truth_context = RTR.evaluation_context()
    truth_context.graph_hash == GRAPH_SHA256 || error("scorer graph hash differs")
    transmitted = truth_context.transmitted
    payload_positions = truth_context.pilot.payload_positions
    length(transmitted) == CODED_BITS || error("truth length differs")
    length(payload_positions) == INFORMATION_BITS || error("payload length differs")

    rows_out = NamedTuple[]
    bytes_per_word = cld(CODED_BITS, 8)
    for (arm, csv_path, bits_path, _) in candidate_files(output)
        rows = read_csv(csv_path)
        open(bits_path, "r") do bit_io
            next_offset = 0
            for row in rows
                offset = parse(Int, row["hard_bit_offset"])
                count_bytes = parse(Int, row["hard_bit_bytes"])
                offset == next_offset || error("noncontiguous hard-bit offset")
                count_bytes == bytes_per_word || error("packed hard width differs")
                seek(bit_io, offset)
                hard = unpack_bits(read(bit_io, count_bytes), CODED_BITS)
                next_offset += count_bytes
                hash_values(hard) == row["hard_sha256"] ||
                    error("packed hard word hash differs")
                coded_errors = count(hard .!= transmitted)
                information_errors = count(
                    hard[payload_positions] .!= transmitted[payload_positions])
                parity_valid = row["parity_valid"] == "true"
                tie_count = parse(Int, row["tie_count"])
                exact_word = iszero(coded_errors)
                wrong_valid_word = parity_valid && !exact_word
                outcome_class = tie_count > 0 ? "tie" :
                    exact_word ? "exact_word" :
                    wrong_valid_word ? "wrong_valid_word" : "parity_invalid"
                push!(rows_out, (;
                    attempt_id=row["attempt_id"], arm,
                    G=parse(Int, row["G"]), B=parse(Int, row["B"]),
                    P=parse(Int, row["P"]), E=parse(Int, row["E"]),
                    snr_db=parse(Float64, row["snr_db"]),
                    frame=parse(Int, row["frame"]),
                    coded_bit_errors=coded_errors,
                    information_bit_errors=information_errors,
                    exact_word, wrong_valid_word, outcome_class,
                    update_count=parse(Int, row["update_count"]),
                    stop_reason=row["stop_reason"],
                    syndrome_weight=parse(Int, row["syndrome_weight"]),
                    parity_valid, tie_count,
                    fractionality=parse(Float64, row["fractionality"]),
                    saturation_count=parse(Int, row["saturation_count"]),
                    objective_total=parse(Float64, row["objective_total"]),
                    augmented_objective=
                        parse(Float64, row["augmented_objective"]),
                    channel_component=parse(Float64, row["channel_component"]),
                    parity_component=parse(Float64, row["parity_component"]),
                    binary_component=parse(Float64, row["binary_component"]),
                    gradient_u_inf=parse(Float64, row["gradient_u_inf"]),
                    gradient_v_inf=parse(Float64, row["gradient_v_inf"]),
                    scaled_gradient_u_inf=
                        parse(Float64, row["scaled_gradient_u_inf"]),
                    scaled_gradient_v_inf=
                        parse(Float64, row["scaled_gradient_v_inf"]),
                    consensus_rms=parse(Float64, row["consensus_rms"]),
                    multiplier_rms=parse(Float64, row["multiplier_rms"]),
                    product_parity_sum=
                        parse(Float64, row["product_parity_sum"]),
                    replica_product_parity_sum=
                        parse(Float64, row["replica_product_parity_sum"]),
                    operator_sweeps=parse(Int, row["operator_sweeps"]),
                    diagnostic_evaluations=
                        parse(Int, row["diagnostic_evaluations"]),
                    edge_visits=parse(Int, row["edge_visits"]),
                    scalar_state_updates=
                        parse(Int, row["scalar_state_updates"]),
                    primary_seconds=parse(Float64, row["primary_seconds"]),
                    replay_seconds=parse(Float64, row["replay_seconds"]),
                    primary_allocated_bytes=
                        parse(Int, row["primary_allocated_bytes"]),
                    replay_allocated_bytes=
                        parse(Int, row["replay_allocated_bytes"]),
                    primary_gc_seconds=
                        parse(Float64, row["primary_gc_seconds"]),
                    replay_gc_seconds=parse(Float64, row["replay_gc_seconds"]),
                    primary_peak_rss_before_bytes=
                        parse(Int, row["primary_peak_rss_before_bytes"]),
                    primary_peak_rss_after_bytes=
                        parse(Int, row["primary_peak_rss_after_bytes"]),
                    replay_peak_rss_before_bytes=
                        parse(Int, row["replay_peak_rss_before_bytes"]),
                    replay_peak_rss_after_bytes=
                        parse(Int, row["replay_peak_rss_after_bytes"]),
                    replay_equal=row["replay_equal"] == "true",
                    graph_sha256=row["graph_sha256"],
                    input_freeze_sha256=row["input_freeze_sha256"],
                    schedule_sha256=row["schedule_sha256"],
                    source_sha256=row["source_sha256"],
                    noise_sha256=row["noise_sha256"],
                    received_sha256=row["received_sha256"],
                    llr_sha256=row["llr_sha256"],
                    soft_sha256=row["soft_sha256"],
                    u_sha256=row["u_sha256"],
                    local_state_sha256=row["local_state_sha256"],
                    replicas_sha256=row["replicas_sha256"],
                    multipliers_sha256=row["multipliers_sha256"],
                    hard_sha256=row["hard_sha256"],
                    scientific_state_sha256=row["scientific_state_sha256"],
                    execution_sha256=row["execution_sha256"]))
            end
            next_offset == filesize(bits_path) ||
                error("packed hard-decision file contains trailing bytes")
        end
    end
    length(rows_out) == length(ARMS) * EXPECTED_CASES_PER_ARM ||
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
    receipt_path = require_new_file(joinpath(output, "scorer_receipt.toml"))
    write_toml(receipt_path, receipt)
    println("scored rows=$(length(rows_out)) sha256=$(file_sha256(path))")
    true
end

function usage()
    println("usage:")
    println("  run_smooth_product.jl gate")
    println("  run_smooth_product.jl freeze OUTPUT")
    println("  run_smooth_product.jl candidate ARM OUTPUT")
    println("  run_smooth_product.jl finalize OUTPUT")
    println("  run_smooth_product.jl score OUTPUT")
end

function main(args=ARGS)
    isempty(args) && (usage(); return 1)
    command = args[1]
    if command == "gate" && length(args) == 1
        run_gate()
    elseif command == "freeze" && length(args) == 2
        freeze(abspath(args[2]))
    elseif command == "candidate" && length(args) == 3
        candidate(args[2], abspath(args[3]))
    elseif command == "finalize" && length(args) == 2
        finalize(abspath(args[2]))
    elseif command == "score" && length(args) == 2
        score(abspath(args[2]))
    else
        usage()
        return 1
    end
    0
end

end # module

if abspath(PROGRAM_FILE) == @__FILE__
    exit(RunSmoothProductGBPEAWGN.main())
end
