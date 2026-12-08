#!/usr/bin/env julia

module RunCheckLocalPersistenceSplitAWGN

using Dates
using LinearAlgebra
using Printf
using Random
using Serialization
using SHA
using TOML

const BP_GD_ROOT = realpath(joinpath(@__DIR__, "..", ".."))
const JADE_ROOT = "/home/gabiel/Documents/GitHub/JadeJcade"
const REGISTERED_RUNNER = joinpath(
    JADE_ROOT, "experiments", "jade_awgn", "run_trained_parity_admm_awgn.jl")
include(REGISTERED_RUNNER)
const RTR = RunTrainedParityADMMAWGN
const AWGN = RTR.AWGN

include(joinpath(@__DIR__, "persistence_split_solver.jl"))
using .CheckLocalPersistenceSplitAWGN
const SPLIT = CheckLocalPersistenceSplitAWGN
const FAC = SPLIT.FAC
const CLP = SPLIT.CLP

const ATTEMPT_ID = "RQ3-CHECK-LOCAL-PERSISTENCE-SPLIT-AWGN-001"
const GRAPH_SHA256 =
    "94d94376995c6eb9e21a5859dde6354d7233f61634b5dbdc91fd70653f5f6e2d"
const SCHEDULE_SHA256 =
    "8b18d95d1161cf3da6892801b9e5f1da7747cfd40034dba7cf24b6fb2ecc8e8f"
const SCHEDULE_PATH = "/home/gabiel/Documents/GitHub/JadeJcade-runs/" *
    "r3-trained-parity-admm-awgn-001/train/frozen_schedule.toml"
const CARD_PATH = joinpath(BP_GD_ROOT, "research",
    "rq3_check_local_persistence_split_awgn_001_card.md")
const SNRS = (1.25, 1.5)
const FRAMES = 225:424
const POPULATION_LABELS = collect(SPLIT.distinct_population_labels())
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
    Threads.nthreads() == 1 || error("scientific worker requires one Julia thread")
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
    arm = FAC.arm_from_label("111")
    FAC.scaled_schedule(Float64.(data["rho"]), Float64.(data["gamma"]),
                        Float64(data["tau"]), arm)
end

function source_paths()
    paths = [
        @__FILE__,
        joinpath(@__DIR__, "persistence_split_solver.jl"),
        joinpath(@__DIR__, "test_persistence_split.jl"),
        CARD_PATH,
        joinpath(BP_GD_ROOT, "experiments",
                 "rq3_check_local_factorial_awgn_001", "factorial_solver.jl"),
        joinpath(BP_GD_ROOT, "implementation", "check_local_parity_awgn",
                 "src", "CheckLocalParityAWGN.jl"),
        SCHEDULE_PATH,
    ]
    all(isfile, paths) || error("one or more frozen sources are missing")
    paths
end

source_manifest() = Dict(basename(path) => file_sha256(path)
                         for path in source_paths())

function physical_context()
    context = RTR.evaluation_context()
    context.graph_hash == GRAPH_SHA256 || error("graph hash differs")
    context.code.n == CODED_BITS || error("coded length differs")
    context.pilot.payload_count == INFORMATION_BITS ||
        error("information length differs")
    context
end

function make_packet(context, snr::Float64, frame::Int)
    variance = AWGN.noise_variance_from_ebn0(snr, RTR.EVAL_K / RTR.EVAL_N)
    rng = MersenneTwister(AWGN.NOISE_SEED + frame)
    unit_noise = complex.(randn(rng, length(context.symbols)),
                          randn(rng, length(context.symbols))) ./ sqrt(2.0)
    received = context.symbols .+ sqrt(variance) .* unit_noise
    llr = clamp.(AWGN.awgn_llrs(received, variance),
                 -AWGN.LLR_CLIP, AWGN.LLR_CLIP)
    (;
        snr_db=snr,
        frame,
        variance,
        llr,
        noise_sha256=AWGN._sha_vector(unit_noise),
        received_sha256=AWGN._sha_vector(received),
        llr_sha256=AWGN._sha_vector(llr),
    )
end

function freeze_inputs(output::AbstractString)
    require_single_thread()
    mkpath(output)
    input_csv = require_new_file(joinpath(output, "input_freeze.csv"))
    packet_path = require_new_file(joinpath(output, "candidate_inputs.bin"))
    context = physical_context()
    cases = [make_packet(context, snr, frame) for snr in SNRS for frame in FRAMES]
    rows = [(;
        snr_db=case.snr_db,
        frame=case.frame,
        noise_variance=case.variance,
        noise_sha256=case.noise_sha256,
        received_sha256=case.received_sha256,
        llr_sha256=case.llr_sha256,
    ) for case in cases]
    write_csv(input_csv, rows, propertynames(first(rows)))
    frozen = (;
        nbits=context.code.n,
        check_vars=context.code.check_vars,
        cases,
    )
    open(packet_path, "w") do io
        serialize(io, frozen)
    end
    manifest = Dict{String,Any}(
        "schema_version" => 1,
        "attempt_id" => ATTEMPT_ID,
        "created_utc" => string(now(UTC)),
        "graph_sha256" => GRAPH_SHA256,
        "schedule_sha256" => SCHEDULE_SHA256,
        "snr_db" => collect(SNRS),
        "frames" => collect(FRAMES),
        "population_labels" => POPULATION_LABELS,
        "structural_alias" => Dict("Z1L0" => "Z0L0"),
        "input_freeze_sha256" => file_sha256(input_csv),
        "candidate_inputs_sha256" => file_sha256(packet_path),
        "source_sha256" => source_manifest(),
        "registered_launch" =>
            "identity; freeze; candidate Z0L0,Z0L1,Z1L1; finalize; score",
        "environment" => Dict(
            "julia_version" => string(VERSION),
            "julia_threads" => Threads.nthreads(),
            "blas_threads" => BLAS.get_num_threads(),
            "cpu" => Sys.CPU_NAME,
            "omp_threads" => get(ENV, "OMP_NUM_THREADS", "1"),
            "openblas_threads" => get(ENV, "OPENBLAS_NUM_THREADS", "1")),
        "candidate_boundary" => Dict(
            "serialized_packet_contains_graph_and_llrs_only" => true,
            "bp_calls" => 0,
            "normalized_min_sum_calls" => 0,
            "transmitted_word_read_by_candidate" => false,
            "payload_positions_read_by_candidate" => false),
    )
    manifest_path = require_new_file(joinpath(output, "frozen_manifest.toml"))
    write_toml(manifest_path, manifest)
    println("frozen_manifest_sha256=", file_sha256(manifest_path))
    println("input_freeze_sha256=", file_sha256(input_csv))
    println("candidate_inputs_sha256=", file_sha256(packet_path))
    true
end

function require_frozen(output::AbstractString)
    manifest_path = joinpath(output, "frozen_manifest.toml")
    isfile(manifest_path) || error("missing frozen manifest")
    manifest = TOML.parsefile(manifest_path)
    manifest["source_sha256"] == source_manifest() ||
        error("source changed after input freeze")
    file_sha256(joinpath(output, "input_freeze.csv")) ==
        manifest["input_freeze_sha256"] || error("input freeze changed")
    file_sha256(joinpath(output, "candidate_inputs.bin")) ==
        manifest["candidate_inputs_sha256"] || error("candidate packet changed")
    manifest
end

function load_candidate_inputs(output::AbstractString)
    require_frozen(output)
    frozen = open(deserialize, joinpath(output, "candidate_inputs.bin"))
    plan = CLP.prepare_plan(frozen.check_vars, frozen.nbits)
    plan.nbits == CODED_BITS || error("candidate graph length differs")
    length(frozen.cases) == length(SNRS) * length(FRAMES) ||
        error("candidate case count differs")
    plan, frozen.cases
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
                [arm.carry_replica, arm.carry_multiplier])
end

function decode_once(plan, llr, schedule, arm)
    timed = @timed begin
        output = SPLIT.decode(plan, llr, schedule, arm)
        diagnostics = SPLIT.terminal_diagnostics(plan, llr, output,
                                                 schedule, arm)
        (; output, diagnostics)
    end
    result = timed.value
    output = result.output
    diagnostics = result.diagnostics
    (;
        output,
        diagnostics,
        soft_sha256=hash_values(output.values),
        replicas_sha256=hash_values(output.replicas),
        multipliers_sha256=hash_values(output.multipliers),
        hard_sha256=hash_values(diagnostics.hard),
        trace_sha256=scientific_hash(output, diagnostics, schedule, arm),
        seconds=Float64(timed.time),
        allocated_bytes=Int(timed.bytes),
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

function candidate_population(label::String, output::AbstractString)
    require_single_thread()
    label in POPULATION_LABELS || error("unknown or aliased population label $label")
    plan, cases = load_candidate_inputs(output)
    schedule = schedule_data()
    arm = SPLIT.arm_from_label(label)
    directory = joinpath(output, "candidate")
    mkpath(directory)
    csv_path = require_new_file(joinpath(directory, "arm_$label.csv"))
    bin_path = require_new_file(joinpath(directory, "arm_$label.bits"))
    rows = NamedTuple[]
    open(bin_path, "w") do bit_io
        for (case_index, packet) in enumerate(cases)
            AWGN._sha_vector(packet.llr) == packet.llr_sha256 ||
                error("serialized LLR differs at $(packet.snr_db) frame $(packet.frame)")
            primary = decode_once(plan, packet.llr, schedule, arm)
            replay = decode_once(plan, packet.llr, schedule, arm)
            require_replay(primary, replay,
                "$label $(packet.snr_db) dB frame $(packet.frame)")
            packed = pack_bits(primary.diagnostics.hard)
            offset = position(bit_io)
            write(bit_io, packed)
            push!(rows, (;
                attempt_id=ATTEMPT_ID,
                arm=label,
                carry_replica=arm.carry_replica,
                carry_multiplier=arm.carry_multiplier,
                snr_db=packet.snr_db,
                frame=packet.frame,
                noise_variance=packet.variance,
                graph_sha256=GRAPH_SHA256,
                schedule_sha256=SCHEDULE_SHA256,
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
                update_count=length(schedule.rho),
                stop_reason="update_cap",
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
                hard_bit_offset=offset,
                hard_bit_bytes=length(packed)))
            if case_index % 25 == 0
                @printf("arm=%s case=%d/%d snr=%.2f frame=%d\n",
                        label, case_index, length(cases), packet.snr_db,
                        packet.frame)
                flush(stdout)
            end
        end
    end
    write_csv(csv_path, rows, propertynames(first(rows)))
    receipt = Dict{String,Any}(
        "attempt_id" => ATTEMPT_ID,
        "arm" => label,
        "rows" => length(rows),
        "csv_sha256" => file_sha256(csv_path),
        "bits_sha256" => file_sha256(bin_path),
        "all_replay_equal" => true,
        "completed_utc" => string(now(UTC)))
    write_toml(require_new_file(joinpath(directory,
        "arm_$label.receipt.toml")), receipt)
    println("complete arm=$label rows=$(length(rows))")
    true
end

function candidate_files(output::AbstractString)
    directory = joinpath(output, "candidate")
    [(label,
      joinpath(directory, "arm_$label.csv"),
      joinpath(directory, "arm_$label.bits"),
      joinpath(directory, "arm_$label.receipt.toml"))
     for label in POPULATION_LABELS]
end

function finalize_candidates(output::AbstractString)
    require_frozen(output)
    expected_rows = length(SNRS) * length(FRAMES)
    common_inputs = Dict{Tuple{Float64,Int},NamedTuple}()
    artifact_hashes = Dict{String,String}()
    for (label, csv_path, bin_path, receipt_path) in candidate_files(output)
        all(isfile, (csv_path, bin_path, receipt_path)) ||
            error("candidate artifacts missing for arm $label")
        receipt = TOML.parsefile(receipt_path)
        receipt["rows"] == expected_rows || error("row count differs for $label")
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
    length(common_inputs) == expected_rows || error("input population differs")
    commit = Dict{String,Any}(
        "schema_version" => 1,
        "attempt_id" => ATTEMPT_ID,
        "committed_utc" => string(now(UTC)),
        "population_labels" => POPULATION_LABELS,
        "structural_alias" => Dict("Z1L0" => "Z0L0"),
        "rows_per_arm" => expected_rows,
        "scientific_trace_only_replay_equality" => true,
        "timing_allocation_and_memory_excluded_from_replay_equality" => true,
        "artifact_sha256" => artifact_hashes,
        "frozen_manifest_sha256" =>
            file_sha256(joinpath(output, "frozen_manifest.toml")))
    path = require_new_file(joinpath(output, "candidate_commit.toml"))
    write_toml(path, commit)
    println("candidate_commit_sha256=", file_sha256(path))
    true
end

function verify_candidate_commit(output::AbstractString)
    path = joinpath(output, "candidate_commit.toml")
    isfile(path) || error("candidate phase is not committed")
    commit = TOML.parsefile(path)
    for (_, csv_path, bin_path, receipt_path) in candidate_files(output)
        for artifact in (csv_path, bin_path, receipt_path)
            file_sha256(artifact) == commit["artifact_sha256"][basename(artifact)] ||
                error("committed candidate artifact changed: $artifact")
        end
    end
    commit
end

function score_candidates(output::AbstractString)
    verify_candidate_commit(output)
    context = physical_context()
    transmitted = context.transmitted
    payload_positions = context.pilot.payload_positions
    rows_out = NamedTuple[]
    bytes_per_word = cld(CODED_BITS, 8)
    for (label, csv_path, bin_path, _) in candidate_files(output)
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
                    attempt_id=ATTEMPT_ID,
                    arm=label,
                    carry_replica=row["carry_replica"] == "true",
                    carry_multiplier=row["carry_multiplier"] == "true",
                    snr_db=parse(Float64, row["snr_db"]),
                    frame=parse(Int, row["frame"]),
                    coded_bit_errors=coded_errors,
                    information_bit_errors=information_errors,
                    exact_word,
                    parity_valid,
                    wrong_valid_word,
                    outcome_class,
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
    path = require_new_file(joinpath(output, "scored_frames.csv"))
    write_csv(path, rows_out, propertynames(first(rows_out)))
    receipt = Dict{String,Any}(
        "attempt_id" => ATTEMPT_ID,
        "scored_rows" => length(rows_out),
        "scored_frames_sha256" => file_sha256(path),
        "candidate_commit_sha256" =>
            file_sha256(joinpath(output, "candidate_commit.toml")),
        "truth_opened_after_candidate_commit" => true,
        "scored_utc" => string(now(UTC)))
    write_toml(require_new_file(joinpath(output, "scorer_receipt.toml")), receipt)
    println("scored rows=$(length(rows_out)) sha256=$(file_sha256(path))")
    true
end

function identity_gate()
    require_single_thread()
    context = physical_context()
    plan = CLP.prepare_plan(context.code.check_vars, context.code.n)
    schedule = schedule_data()
    packet = make_packet(context, 1.5, 1)
    for (label, old_label) in (("Z0L0", "101"), ("Z1L1", "111"))
        arm = SPLIT.arm_from_label(label)
        explicit = SPLIT.decode_explicit(plan, packet.llr, schedule, arm)
        old = FAC.decode(plan, packet.llr, schedule, FAC.arm_from_label(old_label))
        for field in (:values, :replicas, :multipliers)
            getproperty(explicit, field) == getproperty(old, field) ||
                error("endpoint identity differs for $label field $field")
        end
    end
    reset = SPLIT.decode_explicit(plan, packet.llr, schedule,
                                  SPLIT.arm_from_label("Z0L0"))
    replica_only = SPLIT.decode_explicit(plan, packet.llr, schedule,
                                         SPLIT.arm_from_label("Z1L0"))
    for field in (:values, :replicas, :multipliers)
        getproperty(reset, field) == getproperty(replica_only, field) ||
            error("structural alias differs for field $field")
    end
    println("identity gates passed: Z0L0=101, Z1L0=Z0L0, Z1L1=111")
    true
end

function usage()
    println("usage:")
    println("  run_persistence_split.jl identity")
    println("  run_persistence_split.jl freeze OUTPUT")
    println("  run_persistence_split.jl candidate Z0L0|Z0L1|Z1L1 OUTPUT")
    println("  run_persistence_split.jl finalize OUTPUT")
    println("  run_persistence_split.jl score OUTPUT")
end

function main(args=ARGS)
    isempty(args) && (usage(); return 1)
    command = args[1]
    if command == "identity" && length(args) == 1
        identity_gate()
    elseif command == "freeze" && length(args) == 2
        freeze_inputs(abspath(args[2]))
    elseif command == "candidate" && length(args) == 3
        candidate_population(args[2], abspath(args[3]))
    elseif command == "finalize" && length(args) == 2
        finalize_candidates(abspath(args[2]))
    elseif command == "score" && length(args) == 2
        score_candidates(abspath(args[2]))
    else
        usage()
        return 1
    end
    0
end

end # module

if abspath(PROGRAM_FILE) == @__FILE__
    exit(RunCheckLocalPersistenceSplitAWGN.main())
end
