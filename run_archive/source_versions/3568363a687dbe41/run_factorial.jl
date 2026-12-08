#!/usr/bin/env julia

module RunCheckLocalFactorialAWGN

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
const TPA = RTR.TPA

include(joinpath(@__DIR__, "factorial_solver.jl"))
using .CheckLocalFactorialAWGN
const FAC = CheckLocalFactorialAWGN
const CLP = FAC.CLP

const STRICT_ID = "RQ3-CHECK-LOCAL-STRICT-FACTORIAL-AWGN-001"
const RETUNED_ID = "RQ3-CHECK-LOCAL-RETUNED-FACTORIAL-AWGN-001"
const GRAPH_SHA256 =
    "94d94376995c6eb9e21a5859dde6354d7233f61634b5dbdc91fd70653f5f6e2d"
const SCHEDULE_SHA256 =
    "8b18d95d1161cf3da6892801b9e5f1da7747cfd40034dba7cf24b6fb2ecc8e8f"
const SCHEDULE_PATH = "/home/gabiel/Documents/GitHub/JadeJcade-runs/" *
    "r3-trained-parity-admm-awgn-001/train/frozen_schedule.toml"
const STRICT_CARD = joinpath(BP_GD_ROOT, "research",
    "rq3_check_local_strict_factorial_awgn_001_card.md")
const RETUNED_CARD = joinpath(BP_GD_ROOT, "research",
    "rq3_check_local_retuned_factorial_awgn_001_card.md")
const ARMS = [lpad(string(value; base=2), 3, '0') for value in 0:7]
const STRICT_SNR = [1.0, 1.25, 1.5, 1.75, 2.0]
const STRICT_FRAMES = 1:200
const TUNING_FRAMES = 201:224
const RETUNED_SNR = [1.5]
const RHO_SCALES = [0.75, 1.0, 1.25]
const GAMMA_SCALES = [0.85, 1.0, 1.15]
const TAU_SCALES = [0.75, 1.0, 1.25]
const INFORMATION_BITS = 5_100
const CODED_BITS = 10_200

file_sha256(path::AbstractString) = open(io -> bytes2hex(sha256(io)), path)

function hash_values(values...)
    io = IOBuffer()
    for valueset in values
        if valueset isa AbstractArray{Bool}
            write(io, UInt8.(vec(valueset)))
        elseif valueset isa AbstractArray
            array = collect(vec(valueset))
            write(io, reinterpret(UInt8, array))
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

function write_csv(path::AbstractString, rows, columns)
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
    Threads.nthreads() == 1 || error("each scientific worker requires one Julia thread")
    BLAS.set_num_threads(1)
    BLAS.get_num_threads() == 1 || error("BLAS must use one thread")
    true
end

function require_new_file(path::AbstractString)
    ispath(path) && error("refusing to overwrite $path")
    mkpath(dirname(path))
    path
end

function schedule_data()
    isfile(SCHEDULE_PATH) || error("missing frozen schedule")
    file_sha256(SCHEDULE_PATH) == SCHEDULE_SHA256 ||
        error("frozen schedule file hash differs")
    data = TOML.parsefile(SCHEDULE_PATH)
    data["depth"] == 100 || error("schedule depth differs")
    (rho=Float64.(data["rho"]), gamma=Float64.(data["gamma"]),
     tau=Float64(data["tau"]))
end

function evaluation_context_and_plan()
    context = RTR.evaluation_context()
    context.graph_hash == GRAPH_SHA256 || error("graph hash differs")
    plan = CLP.prepare_plan(context.code.check_vars, context.code.n)
    plan.nbits == CODED_BITS || error("coded length differs")
    context.pilot.payload_count == INFORMATION_BITS ||
        error("information length differs")
    context, plan
end

function input_packet(context, snr::Float64, frame::Int; verify_retained::Bool)
    if verify_retained && snr in (1.0, 1.5, 2.0) && frame <= 200
        registered = RTR.evaluation_input(context, snr, frame)
        return (; registered.variance, registered.llr,
                noise_sha256=registered.hashes.noise,
                received_sha256=registered.hashes.received,
                llr_sha256=registered.hashes.llr)
    end
    variance = AWGN.noise_variance_from_ebn0(snr, RTR.EVAL_K / RTR.EVAL_N)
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

function source_paths()
    paths = [@__FILE__, joinpath(@__DIR__, "factorial_solver.jl"),
             joinpath(@__DIR__, "test_factorial.jl"),
             joinpath(@__DIR__, "analyze_factorial.py"), STRICT_CARD,
             RETUNED_CARD,
             joinpath(BP_GD_ROOT, "implementation", "check_local_parity_awgn",
                      "src", "CheckLocalParityAWGN.jl"),
             SCHEDULE_PATH]
    all(isfile, paths) || error("one or more frozen sources are missing")
    paths
end

function source_manifest()
    Dict(basename(path) => file_sha256(path) for path in source_paths())
end

function freeze_inputs(output::AbstractString)
    require_single_thread()
    mkpath(output)
    strict_path = require_new_file(joinpath(output, "strict_input_freeze.csv"))
    tuning_path = require_new_file(joinpath(output, "tuning_input_freeze.csv"))
    context, _ = evaluation_context_and_plan()
    strict_rows = NamedTuple[]
    for snr in STRICT_SNR, frame in STRICT_FRAMES
        packet = input_packet(context, snr, frame; verify_retained=true)
        push!(strict_rows, (;
            snr_db=snr, frame, noise_variance=packet.variance,
            noise_sha256=packet.noise_sha256,
            received_sha256=packet.received_sha256,
            llr_sha256=packet.llr_sha256))
    end
    tuning_rows = NamedTuple[]
    for frame in TUNING_FRAMES
        packet = input_packet(context, 1.5, frame; verify_retained=false)
        push!(tuning_rows, (;
            snr_db=1.5, frame, noise_variance=packet.variance,
            noise_sha256=packet.noise_sha256,
            received_sha256=packet.received_sha256,
            llr_sha256=packet.llr_sha256))
    end
    columns = (:snr_db, :frame, :noise_variance, :noise_sha256,
               :received_sha256, :llr_sha256)
    write_csv(strict_path, strict_rows, columns)
    write_csv(tuning_path, tuning_rows, columns)
    manifest = Dict{String,Any}(
        "schema_version" => 1,
        "created_utc" => string(now(UTC)),
        "strict_attempt_id" => STRICT_ID,
        "retuned_attempt_id" => RETUNED_ID,
        "graph_sha256" => GRAPH_SHA256,
        "schedule_sha256" => SCHEDULE_SHA256,
        "finite_parity_weight" => FAC.FINITE_PARITY_WEIGHT,
        "strict_input_sha256" => file_sha256(strict_path),
        "tuning_input_sha256" => file_sha256(tuning_path),
        "source_sha256" => source_manifest(),
        "registered_launch" => Dict(
            "strict" => "timeout 7200; sequential arms 000:111; " *
                "candidate strict, finalize strict, score strict",
            "retuned" => "timeout 7200; sequential arms 000:111; " *
                "tune-candidate, tune-finalize, tune-score, " *
                "candidate retuned, finalize retuned, score retuned"),
        "environment" => Dict(
            "julia_version" => string(VERSION),
            "julia_threads" => Threads.nthreads(),
            "blas_threads" => BLAS.get_num_threads(),
            "cpu" => Sys.CPU_NAME,
            "omp_threads" => get(ENV, "OMP_NUM_THREADS", "1"),
            "openblas_threads" => get(ENV, "OPENBLAS_NUM_THREADS", "1")),
        "decoder_boundary" => Dict(
            "bp_calls" => 0,
            "normalized_min_sum_calls" => 0,
            "transmitted_word_read_by_candidate" => false),
    )
    manifest_path = require_new_file(joinpath(output, "frozen_manifest.toml"))
    write_toml(manifest_path, manifest)
    println("frozen_manifest_sha256=", file_sha256(manifest_path))
    println("strict_input_sha256=", file_sha256(strict_path))
    println("tuning_input_sha256=", file_sha256(tuning_path))
    true
end

function freeze_lookup(path::AbstractString)
    lookup = Dict{Tuple{Float64,Int},NamedTuple}()
    for row in read_csv(path)
        key = (parse(Float64, row["snr_db"]), parse(Int, row["frame"]))
        lookup[key] = (;
            noise_sha256=row["noise_sha256"],
            received_sha256=row["received_sha256"],
            llr_sha256=row["llr_sha256"])
    end
    lookup
end

function require_frozen(output::AbstractString)
    manifest_path = joinpath(output, "frozen_manifest.toml")
    isfile(manifest_path) || error("missing frozen manifest")
    manifest = TOML.parsefile(manifest_path)
    manifest["source_sha256"] == source_manifest() ||
        error("source changed after input freeze")
    file_sha256(joinpath(output, "strict_input_freeze.csv")) ==
        manifest["strict_input_sha256"] || error("strict input freeze changed")
    file_sha256(joinpath(output, "tuning_input_freeze.csv")) ==
        manifest["tuning_input_sha256"] || error("tuning input freeze changed")
    manifest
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
    bits = falses(count)
    @inbounds for index in 1:count
        byte = (index - 1) ÷ 8 + 1
        shift = (index - 1) % 8
        bits[index] = !iszero(bytes[byte] & UInt8(1 << shift))
    end
    bits
end

function scientific_hash(output, diagnostics, schedule, arm)
    hash_values(output.values, output.replicas, output.multipliers,
                diagnostics.hard, [diagnostics.syndrome_weight],
                schedule.rho, schedule.gamma, [schedule.tau, schedule.alpha],
                [arm.binary_attraction, arm.persistent_state,
                 arm.exact_local_support], [FAC.FINITE_PARITY_WEIGHT])
end

function decode_once(plan, llr, schedule, arm)
    timed = @timed begin
        output = FAC.decode(plan, llr, schedule, arm)
        diagnostics = FAC.terminal_diagnostics(plan, llr, output,
                                               schedule, arm)
        (; output, diagnostics)
    end
    result = timed.value
    output = result.output
    diagnostics = result.diagnostics
    (;
        output, diagnostics,
        soft_sha256=hash_values(output.values),
        replicas_sha256=hash_values(output.replicas),
        multipliers_sha256=hash_values(output.multipliers),
        hard_sha256=hash_values(diagnostics.hard),
        trace_sha256=scientific_hash(output, diagnostics, schedule, arm),
        seconds=Float64(timed.time), allocated_bytes=Int(timed.bytes),
    )
end

function require_replay(primary, replay, label)
    for field in (:soft_sha256, :replicas_sha256, :multipliers_sha256,
                  :hard_sha256, :trace_sha256)
        getproperty(primary, field) == getproperty(replay, field) ||
            error("replay differs for $field at $label")
    end
    primary.diagnostics.hard == replay.diagnostics.hard ||
        error("replay hard word differs at $label")
    true
end

function selected_scales(output::AbstractString, arm_label::String,
                         tier::String)
    tier == "strict" && return (rho=1.0, gamma=1.0, tau=1.0)
    path = joinpath(output, "tuning", "selected_arm_$arm_label.toml")
    isfile(path) || error("missing retuned selection for arm $arm_label")
    data = TOML.parsefile(path)
    (rho=Float64(data["rho_scale"]), gamma=Float64(data["gamma_scale"]),
     tau=Float64(data["tau_scale"]))
end

function candidate_population(tier::String, arm_text::String,
                              output::AbstractString)
    require_single_thread()
    require_frozen(output)
    arm_text in ARMS || error("unknown arm $arm_text")
    tier in ("strict", "retuned") || error("unknown tier $tier")
    arm = FAC.arm_from_label(arm_text)
    base = schedule_data()
    scales = selected_scales(output, arm_text, tier)
    schedule = FAC.scaled_schedule(base.rho, base.gamma, base.tau, arm;
        rho_scale=scales.rho, gamma_scale=scales.gamma, tau_scale=scales.tau)
    context, plan = evaluation_context_and_plan()
    freeze = freeze_lookup(joinpath(output, "strict_input_freeze.csv"))
    snrs = tier == "strict" ? STRICT_SNR : RETUNED_SNR
    directory = joinpath(output, tier, "candidate")
    mkpath(directory)
    csv_path = require_new_file(joinpath(directory, "arm_$arm_text.csv"))
    bin_path = require_new_file(joinpath(directory, "arm_$arm_text.bits"))
    rows = NamedTuple[]
    open(bin_path, "w") do bit_io
        for snr in snrs, frame in STRICT_FRAMES
            packet = input_packet(context, snr, frame; verify_retained=true)
            frozen = freeze[(snr, frame)]
            (packet.noise_sha256 == frozen.noise_sha256 &&
             packet.received_sha256 == frozen.received_sha256 &&
             packet.llr_sha256 == frozen.llr_sha256) ||
                error("input differs from freeze at $snr dB frame $frame")
            primary = decode_once(plan, packet.llr, schedule, arm)
            replay = decode_once(plan, packet.llr, schedule, arm)
            require_replay(primary, replay, "$tier arm $arm_text $snr dB frame $frame")
            packed = pack_bits(primary.diagnostics.hard)
            offset = position(bit_io)
            write(bit_io, packed)
            push!(rows, (;
                attempt_id=tier == "strict" ? STRICT_ID : RETUNED_ID,
                tier, arm=arm_text,
                B=Int(arm.binary_attraction),
                P=Int(arm.persistent_state),
                E=Int(arm.exact_local_support),
                snr_db=snr, frame, noise_variance=packet.variance,
                graph_sha256=GRAPH_SHA256,
                schedule_sha256=SCHEDULE_SHA256,
                rho_scale=scales.rho, gamma_scale=scales.gamma,
                tau_scale=scales.tau,
                finite_parity_weight=FAC.FINITE_PARITY_WEIGHT,
                noise_sha256=packet.noise_sha256,
                received_sha256=packet.received_sha256,
                llr_sha256=packet.llr_sha256,
                soft_sha256=primary.soft_sha256,
                replicas_sha256=primary.replicas_sha256,
                multipliers_sha256=primary.multipliers_sha256,
                hard_sha256=primary.hard_sha256,
                trace_sha256=primary.trace_sha256,
                replay_trace_sha256=replay.trace_sha256,
                replay_equal=true,
                update_count=100, stop_reason="update_cap",
                syndrome_weight=primary.diagnostics.syndrome_weight,
                parity_valid=primary.diagnostics.parity_valid,
                tie_count=primary.diagnostics.tie_count,
                fractionality=primary.diagnostics.fractionality,
                primal_rms=primary.diagnostics.primal_rms,
                soft_parity_distance=primary.diagnostics.soft_parity_distance,
                replica_parity_distance=primary.diagnostics.replica_parity_distance,
                multiplier_rms=primary.diagnostics.multiplier_rms,
                channel_component=primary.diagnostics.channel_component,
                binary_component=primary.diagnostics.binary_component,
                primary_seconds=primary.seconds,
                replay_seconds=replay.seconds,
                primary_allocated_bytes=primary.allocated_bytes,
                replay_allocated_bytes=replay.allocated_bytes,
                hard_bit_offset=offset, hard_bit_bytes=length(packed)))
            if frame % 25 == 0
                @printf("%s arm=%s snr=%.2f frame=%d/%d\n",
                        tier, arm_text, snr, frame, last(STRICT_FRAMES))
                flush(stdout)
            end
        end
    end
    columns = propertynames(first(rows))
    write_csv(csv_path, rows, columns)
    receipt = Dict{String,Any}(
        "attempt_id" => tier == "strict" ? STRICT_ID : RETUNED_ID,
        "tier" => tier, "arm" => arm_text, "rows" => length(rows),
        "csv_sha256" => file_sha256(csv_path),
        "bits_sha256" => file_sha256(bin_path),
        "all_replay_equal" => true,
        "completed_utc" => string(now(UTC)))
    write_toml(require_new_file(joinpath(directory,
        "arm_$arm_text.receipt.toml")), receipt)
    println("complete tier=$tier arm=$arm_text rows=$(length(rows))")
    true
end

function candidate_files(output::AbstractString, tier::String)
    directory = joinpath(output, tier, "candidate")
    [(arm,
      joinpath(directory, "arm_$arm.csv"),
      joinpath(directory, "arm_$arm.bits"),
      joinpath(directory, "arm_$arm.receipt.toml")) for arm in ARMS]
end

function finalize_candidates(tier::String, output::AbstractString)
    require_frozen(output)
    files = candidate_files(output, tier)
    expected_rows = (tier == "strict" ? length(STRICT_SNR) : 1) *
                    length(STRICT_FRAMES)
    common_inputs = Dict{Tuple{Float64,Int},NamedTuple}()
    artifact_hashes = Dict{String,String}()
    for (arm, csv_path, bin_path, receipt_path) in files
        all(isfile, (csv_path, bin_path, receipt_path)) ||
            error("candidate artifacts missing for arm $arm")
        receipt = TOML.parsefile(receipt_path)
        receipt["rows"] == expected_rows || error("row count differs for $arm")
        file_sha256(csv_path) == receipt["csv_sha256"] || error("CSV changed")
        file_sha256(bin_path) == receipt["bits_sha256"] || error("bits changed")
        rows = read_csv(csv_path)
        length(rows) == expected_rows || error("candidate row count differs")
        for row in rows
            key = (parse(Float64, row["snr_db"]), parse(Int, row["frame"]))
            value = (noise=row["noise_sha256"], received=row["received_sha256"],
                     llr=row["llr_sha256"])
            if haskey(common_inputs, key)
                common_inputs[key] == value || error("arm input mismatch at $key")
            else
                common_inputs[key] = value
            end
            row["replay_equal"] == "true" || error("replay mismatch")
        end
        artifact_hashes[basename(csv_path)] = file_sha256(csv_path)
        artifact_hashes[basename(bin_path)] = file_sha256(bin_path)
        artifact_hashes[basename(receipt_path)] = file_sha256(receipt_path)
    end
    expected_inputs = expected_rows
    length(common_inputs) == expected_inputs || error("input population differs")
    commit = Dict{String,Any}(
        "schema_version" => 1,
        "attempt_id" => tier == "strict" ? STRICT_ID : RETUNED_ID,
        "tier" => tier,
        "committed_utc" => string(now(UTC)),
        "arms" => ARMS,
        "rows_per_arm" => expected_rows,
        "scientific_trace_only_replay_equality" => true,
        "timing_allocation_and_memory_excluded_from_replay_equality" => true,
        "artifact_sha256" => artifact_hashes,
        "frozen_manifest_sha256" =>
            file_sha256(joinpath(output, "frozen_manifest.toml")))
    path = require_new_file(joinpath(output, tier, "candidate_commit.toml"))
    write_toml(path, commit)
    println("candidate_commit_sha256=", file_sha256(path))
    true
end

function verify_candidate_commit(tier::String, output::AbstractString)
    path = joinpath(output, tier, "candidate_commit.toml")
    isfile(path) || error("candidate phase is not committed")
    commit = TOML.parsefile(path)
    for (_, csv_path, bin_path, receipt_path) in candidate_files(output, tier)
        for artifact in (csv_path, bin_path, receipt_path)
            file_sha256(artifact) == commit["artifact_sha256"][basename(artifact)] ||
                error("committed candidate artifact changed: $artifact")
        end
    end
    commit
end

function score_candidates(tier::String, output::AbstractString)
    verify_candidate_commit(tier, output)
    context, _ = evaluation_context_and_plan()
    transmitted = context.transmitted
    payload_positions = context.pilot.payload_positions
    rows_out = NamedTuple[]
    bytes_per_word = cld(CODED_BITS, 8)
    for (arm, csv_path, bin_path, _) in candidate_files(output, tier)
        rows = read_csv(csv_path)
        open(bin_path, "r") do bit_io
            for row in rows
                offset = parse(Int, row["hard_bit_offset"])
                count_bytes = parse(Int, row["hard_bit_bytes"])
                count_bytes == bytes_per_word || error("packed hard width differs")
                seek(bit_io, offset)
                hard = unpack_bits(read(bit_io, count_bytes), CODED_BITS)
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
                    attempt_id=row["attempt_id"], tier, arm,
                    B=parse(Int, row["B"]), P=parse(Int, row["P"]),
                    E=parse(Int, row["E"]),
                    snr_db=parse(Float64, row["snr_db"]),
                    frame=parse(Int, row["frame"]),
                    coded_bit_errors=coded_errors,
                    information_bit_errors=information_errors,
                    exact_word, parity_valid, wrong_valid_word, outcome_class,
                    update_count=parse(Int, row["update_count"]),
                    stop_reason=row["stop_reason"],
                    syndrome_weight=parse(Int, row["syndrome_weight"]),
                    tie_count,
                    fractionality=parse(Float64, row["fractionality"]),
                    primal_rms=parse(Float64, row["primal_rms"]),
                    soft_parity_distance=parse(Float64,
                                               row["soft_parity_distance"]),
                    replica_parity_distance=parse(Float64,
                        row["replica_parity_distance"]),
                    multiplier_rms=parse(Float64, row["multiplier_rms"]),
                    channel_component=parse(Float64, row["channel_component"]),
                    binary_component=parse(Float64, row["binary_component"]),
                    primary_seconds=parse(Float64, row["primary_seconds"]),
                    replay_seconds=parse(Float64, row["replay_seconds"]),
                    primary_allocated_bytes=parse(Int,
                                                   row["primary_allocated_bytes"]),
                    replay_allocated_bytes=parse(Int,
                                                   row["replay_allocated_bytes"]),
                    replay_equal=row["replay_equal"] == "true",
                    graph_sha256=row["graph_sha256"],
                    schedule_sha256=row["schedule_sha256"],
                    noise_sha256=row["noise_sha256"],
                    received_sha256=row["received_sha256"],
                    llr_sha256=row["llr_sha256"],
                    soft_sha256=row["soft_sha256"],
                    replicas_sha256=row["replicas_sha256"],
                    multipliers_sha256=row["multipliers_sha256"],
                    hard_sha256=row["hard_sha256"],
                    trace_sha256=row["trace_sha256"]))
            end
        end
    end
    path = require_new_file(joinpath(output, tier, "scored_frames.csv"))
    write_csv(path, rows_out, propertynames(first(rows_out)))
    receipt = Dict{String,Any}(
        "attempt_id" => tier == "strict" ? STRICT_ID : RETUNED_ID,
        "tier" => tier, "scored_rows" => length(rows_out),
        "scored_frames_sha256" => file_sha256(path),
        "candidate_commit_sha256" =>
            file_sha256(joinpath(output, tier, "candidate_commit.toml")),
        "truth_opened_after_candidate_commit" => true,
        "scored_utc" => string(now(UTC)))
    write_toml(require_new_file(joinpath(output, tier, "scorer_receipt.toml")),
               receipt)
    println("scored tier=$tier rows=$(length(rows_out)) sha256=$(file_sha256(path))")
    true
end

function tuning_score(exact_words::Int, information_errors::Int,
                      rho_scale::Float64, gamma_scale::Float64,
                      tau_scale::Float64)
    distances = (abs(rho_scale - 1.0), abs(gamma_scale - 1.0),
                 abs(tau_scale - 1.0))
    total_distance = sum(distances)
    (-exact_words, information_errors, total_distance,
     distances..., rho_scale, gamma_scale, tau_scale)
end

function tuning_candidate_files(output::AbstractString)
    directory = joinpath(output, "tuning", "candidate")
    [(arm,
      joinpath(directory, "arm_$arm.csv"),
      joinpath(directory, "arm_$arm.bits"),
      joinpath(directory, "arm_$arm.receipt.toml")) for arm in ARMS]
end

function tune_candidate_arm(arm_text::String, output::AbstractString)
    require_single_thread()
    require_frozen(output)
    arm_text in ARMS || error("unknown arm")
    directory = joinpath(output, "tuning", "candidate")
    mkpath(directory)
    csv_path = require_new_file(joinpath(directory, "arm_$arm_text.csv"))
    bin_path = require_new_file(joinpath(directory, "arm_$arm_text.bits"))
    arm = FAC.arm_from_label(arm_text)
    base = schedule_data()
    context, plan = evaluation_context_and_plan()
    freeze = freeze_lookup(joinpath(output, "tuning_input_freeze.csv"))
    rows = NamedTuple[]
    open(bin_path, "w") do bit_io
        candidate_index = 0
        for rho_scale in RHO_SCALES, gamma_scale in GAMMA_SCALES,
            tau_scale in TAU_SCALES
            candidate_index += 1
            schedule = FAC.scaled_schedule(base.rho, base.gamma, base.tau, arm;
                rho_scale, gamma_scale, tau_scale)
            for frame in TUNING_FRAMES
                packet = input_packet(context, 1.5, frame; verify_retained=false)
                frozen = freeze[(1.5, frame)]
                (packet.noise_sha256 == frozen.noise_sha256 &&
                 packet.received_sha256 == frozen.received_sha256 &&
                 packet.llr_sha256 == frozen.llr_sha256) ||
                    error("tuning input differs from freeze")
                primary = decode_once(plan, packet.llr, schedule, arm)
                replay = decode_once(plan, packet.llr, schedule, arm)
                require_replay(primary, replay,
                    "tuning arm $arm_text candidate $candidate_index frame $frame")
                packed = pack_bits(primary.diagnostics.hard)
                offset = position(bit_io)
                write(bit_io, packed)
                push!(rows, (;
                    attempt_id=RETUNED_ID,
                    arm=arm_text, B=Int(arm.binary_attraction),
                    P=Int(arm.persistent_state),
                    E=Int(arm.exact_local_support), candidate_index,
                    rho_scale, gamma_scale, tau_scale, snr_db=1.5, frame,
                    noise_sha256=packet.noise_sha256,
                    received_sha256=packet.received_sha256,
                    llr_sha256=packet.llr_sha256,
                    soft_sha256=primary.soft_sha256,
                    replicas_sha256=primary.replicas_sha256,
                    multipliers_sha256=primary.multipliers_sha256,
                    hard_sha256=primary.hard_sha256,
                    trace_sha256=primary.trace_sha256,
                    replay_trace_sha256=replay.trace_sha256,
                    replay_equal=true, update_count=100,
                    stop_reason="update_cap",
                    parity_valid=primary.diagnostics.parity_valid,
                    syndrome_weight=primary.diagnostics.syndrome_weight,
                    tie_count=primary.diagnostics.tie_count,
                    fractionality=primary.diagnostics.fractionality,
                    primal_rms=primary.diagnostics.primal_rms,
                    soft_parity_distance=primary.diagnostics.soft_parity_distance,
                    replica_parity_distance=
                        primary.diagnostics.replica_parity_distance,
                    multiplier_rms=primary.diagnostics.multiplier_rms,
                    primary_seconds=primary.seconds,
                    replay_seconds=replay.seconds,
                    hard_bit_offset=offset, hard_bit_bytes=length(packed)))
            end
            @printf("tuning-candidate arm=%s candidate=%d/27 rho=%.2f gamma=%.2f tau=%.2f\n",
                    arm_text, candidate_index, rho_scale, gamma_scale, tau_scale)
            flush(stdout)
        end
    end
    write_csv(csv_path, rows, propertynames(first(rows)))
    receipt = Dict{String,Any}(
        "attempt_id" => RETUNED_ID, "stage" => "tuning_candidate",
        "arm" => arm_text, "rows" => length(rows),
        "csv_sha256" => file_sha256(csv_path),
        "bits_sha256" => file_sha256(bin_path),
        "all_replay_equal" => true,
        "completed_utc" => string(now(UTC)))
    write_toml(require_new_file(joinpath(directory,
        "arm_$arm_text.receipt.toml")), receipt)
    println("tuning candidate complete arm=$arm_text rows=$(length(rows))")
    true
end

function finalize_tuning(output::AbstractString)
    require_frozen(output)
    expected_rows = length(RHO_SCALES) * length(GAMMA_SCALES) *
                    length(TAU_SCALES) * length(TUNING_FRAMES)
    common_inputs = Dict{Int,NamedTuple}()
    artifacts = Dict{String,String}()
    for (arm, csv_path, bin_path, receipt_path) in tuning_candidate_files(output)
        all(isfile, (csv_path, bin_path, receipt_path)) ||
            error("tuning candidate artifacts missing for arm $arm")
        receipt = TOML.parsefile(receipt_path)
        receipt["rows"] == expected_rows || error("tuning row count differs")
        file_sha256(csv_path) == receipt["csv_sha256"] || error("tuning CSV changed")
        file_sha256(bin_path) == receipt["bits_sha256"] || error("tuning bits changed")
        rows = read_csv(csv_path)
        length(rows) == expected_rows || error("tuning rows differ")
        combinations = Set{Tuple{Int,Int}}()
        for row in rows
            frame = parse(Int, row["frame"])
            candidate_index = parse(Int, row["candidate_index"])
            push!(combinations, (candidate_index, frame))
            value = (noise=row["noise_sha256"], received=row["received_sha256"],
                     llr=row["llr_sha256"])
            if haskey(common_inputs, frame)
                common_inputs[frame] == value ||
                    error("tuning input mismatch at frame $frame")
            else
                common_inputs[frame] = value
            end
            row["replay_equal"] == "true" || error("tuning replay mismatch")
        end
        length(combinations) == expected_rows || error("duplicate tuning key")
        for artifact in (csv_path, bin_path, receipt_path)
            artifacts[basename(artifact)] = file_sha256(artifact)
        end
    end
    Set(keys(common_inputs)) == Set(TUNING_FRAMES) ||
        error("tuning frame set differs")
    commit = Dict{String,Any}(
        "schema_version" => 1, "attempt_id" => RETUNED_ID,
        "stage" => "tuning_candidate_commit",
        "committed_utc" => string(now(UTC)), "arms" => ARMS,
        "rows_per_arm" => expected_rows,
        "scientific_trace_only_replay_equality" => true,
        "artifact_sha256" => artifacts,
        "frozen_manifest_sha256" =>
            file_sha256(joinpath(output, "frozen_manifest.toml")))
    path = require_new_file(joinpath(output, "tuning", "candidate_commit.toml"))
    write_toml(path, commit)
    println("tuning_candidate_commit_sha256=", file_sha256(path))
    true
end

function verify_tuning_commit(output::AbstractString)
    path = joinpath(output, "tuning", "candidate_commit.toml")
    isfile(path) || error("tuning candidate phase is not committed")
    commit = TOML.parsefile(path)
    for (_, csv_path, bin_path, receipt_path) in tuning_candidate_files(output)
        for artifact in (csv_path, bin_path, receipt_path)
            file_sha256(artifact) == commit["artifact_sha256"][basename(artifact)] ||
                error("committed tuning artifact changed")
        end
    end
    commit
end

function score_and_select_tuning(output::AbstractString)
    verify_tuning_commit(output)
    context, _ = evaluation_context_and_plan()
    bytes_per_word = cld(CODED_BITS, 8)
    scored = NamedTuple[]
    summaries = NamedTuple[]
    selected_dictionary = Dict{String,Any}()
    for (arm, csv_path, bin_path, _) in tuning_candidate_files(output)
        raw_rows = read_csv(csv_path)
        arm_scored = NamedTuple[]
        open(bin_path, "r") do bit_io
            for row in raw_rows
                seek(bit_io, parse(Int, row["hard_bit_offset"]))
                count_bytes = parse(Int, row["hard_bit_bytes"])
                count_bytes == bytes_per_word || error("tuning hard width differs")
                hard = unpack_bits(read(bit_io, count_bytes), CODED_BITS)
                hash_values(hard) == row["hard_sha256"] ||
                    error("tuning packed hard hash differs")
                coded_errors = count(hard .!= context.transmitted)
                information_errors = count(
                    hard[context.pilot.payload_positions] .!=
                    context.transmitted[context.pilot.payload_positions])
                scored_row = (;
                    arm, candidate_index=parse(Int, row["candidate_index"]),
                    rho_scale=parse(Float64, row["rho_scale"]),
                    gamma_scale=parse(Float64, row["gamma_scale"]),
                    tau_scale=parse(Float64, row["tau_scale"]),
                    frame=parse(Int, row["frame"]),
                    exact_word=iszero(coded_errors), coded_bit_errors=coded_errors,
                    information_bit_errors=information_errors,
                    parity_valid=row["parity_valid"] == "true",
                    syndrome_weight=parse(Int, row["syndrome_weight"]),
                    trace_sha256=row["trace_sha256"],
                    llr_sha256=row["llr_sha256"])
                push!(scored, scored_row); push!(arm_scored, scored_row)
            end
        end
        arm_summaries = NamedTuple[]
        for candidate_index in 1:27
            candidate_rows = filter(row -> row.candidate_index == candidate_index,
                                    arm_scored)
            length(candidate_rows) == length(TUNING_FRAMES) ||
                error("tuning candidate frame count differs")
            first_row = first(candidate_rows)
            summary = (;
                arm, candidate_index,
                rho_scale=first_row.rho_scale,
                gamma_scale=first_row.gamma_scale,
                tau_scale=first_row.tau_scale,
                frames=length(candidate_rows),
                exact_words=count(row -> row.exact_word, candidate_rows),
                coded_bit_errors=sum(row.coded_bit_errors for row in candidate_rows),
                information_bit_errors=sum(row.information_bit_errors
                                           for row in candidate_rows))
            push!(summaries, summary); push!(arm_summaries, summary)
        end
        ordered = sort(arm_summaries; by=row -> tuning_score(
            row.exact_words, row.information_bit_errors,
            row.rho_scale, row.gamma_scale, row.tau_scale))
        selected = first(ordered)
        selection = Dict{String,Any}(
            "attempt_id" => RETUNED_ID, "arm" => arm,
            "rho_scale" => selected.rho_scale,
            "gamma_scale" => selected.gamma_scale,
            "tau_scale" => selected.tau_scale,
            "development_frames" => collect(TUNING_FRAMES),
            "development_snr_db" => 1.5,
            "exact_words" => selected.exact_words,
            "information_bit_errors" => selected.information_bit_errors,
            "selection_order" => ["maximum exact words",
                "minimum information-bit errors",
                "minimum L1 distance to one", "absolute rho distance",
                "absolute gamma distance", "absolute tau distance",
                "rho scale", "gamma scale", "tau scale"])
        selected_path = require_new_file(joinpath(
            output, "tuning", "selected_arm_$arm.toml"))
        write_toml(selected_path, selection)
        selected_dictionary[arm] = selection
        println("selected arm=$arm rho=$(selected.rho_scale) " *
                "gamma=$(selected.gamma_scale) tau=$(selected.tau_scale) " *
                "exact=$(selected.exact_words)/24 info=$(selected.information_bit_errors)")
    end
    scored_path = require_new_file(joinpath(output, "tuning", "scored_frames.csv"))
    summary_path = require_new_file(joinpath(output, "tuning", "candidates.csv"))
    write_csv(scored_path, scored, propertynames(first(scored)))
    write_csv(summary_path, summaries, propertynames(first(summaries)))
    freeze = Dict{String,Any}(
        "schema_version" => 1, "attempt_id" => RETUNED_ID,
        "selected" => selected_dictionary,
        "scored_frames_sha256" => file_sha256(scored_path),
        "candidates_sha256" => file_sha256(summary_path),
        "candidate_commit_sha256" =>
            file_sha256(joinpath(output, "tuning", "candidate_commit.toml")),
        "truth_opened_after_candidate_commit" => true,
        "frozen_utc" => string(now(UTC)))
    path = require_new_file(joinpath(output, "tuning", "frozen_parameters.toml"))
    write_toml(path, freeze)
    println("tuning_frozen_parameters_sha256=", file_sha256(path))
    true
end

function identity_gate()
    require_single_thread()
    context, plan = evaluation_context_and_plan()
    base = schedule_data()
    arm = FAC.arm_from_label("111")
    schedule = FAC.scaled_schedule(base.rho, base.gamma, base.tau, arm)
    raw = RTR.load_schedule(SCHEDULE_PATH)
    for snr in (1.0, 1.5, 2.0)
        packet = input_packet(context, snr, 1; verify_retained=true)
        modular = FAC.decode(plan, packet.llr, schedule, arm)
        registered = TPA.forward(context.plan, packet.llr, raw; alpha=0.8)
        hash_values(modular.values) == hash_values(registered.soft) ||
            error("baseline soft state differs at $snr dB")
        hash_values(modular.replicas) == hash_values(registered.z) ||
            error("baseline replica state differs at $snr dB")
        hash_values(modular.multipliers) == hash_values(registered.multipliers) ||
            error("baseline multiplier state differs at $snr dB")
        modular_hard = CLP.hard_decision(plan, modular.values).estimate
        registered_hard = TPA.hard_terminal(context.plan, registered.soft).word
        modular_hard == registered_hard || error("baseline hard word differs")
        println("identity_pass snr=$snr soft_sha256=$(hash_values(modular.values))")
    end
    true
end

function usage()
    println("usage:")
    println("  run_factorial.jl identity")
    println("  run_factorial.jl freeze OUTPUT")
    println("  run_factorial.jl candidate strict|retuned ARM OUTPUT")
    println("  run_factorial.jl finalize strict|retuned OUTPUT")
    println("  run_factorial.jl score strict|retuned OUTPUT")
    println("  run_factorial.jl tune-candidate ARM OUTPUT")
    println("  run_factorial.jl tune-finalize OUTPUT")
    println("  run_factorial.jl tune-score OUTPUT")
end

function main(args=ARGS)
    isempty(args) && (usage(); return 1)
    command = args[1]
    if command == "identity" && length(args) == 1
        identity_gate()
    elseif command == "freeze" && length(args) == 2
        freeze_inputs(abspath(args[2]))
    elseif command == "candidate" && length(args) == 4
        candidate_population(args[2], args[3], abspath(args[4]))
    elseif command == "finalize" && length(args) == 3
        finalize_candidates(args[2], abspath(args[3]))
    elseif command == "score" && length(args) == 3
        score_candidates(args[2], abspath(args[3]))
    elseif command == "tune-candidate" && length(args) == 3
        tune_candidate_arm(args[2], abspath(args[3]))
    elseif command == "tune-finalize" && length(args) == 2
        finalize_tuning(abspath(args[2]))
    elseif command == "tune-score" && length(args) == 2
        score_and_select_tuning(abspath(args[2]))
    else
        usage()
        return 1
    end
    0
end

end # module

if abspath(PROGRAM_FILE) == @__FILE__
    exit(RunCheckLocalFactorialAWGN.main())
end
