#!/usr/bin/env julia

module RunPhysicalBasisGaussianSPSpeedTerminal

using Dates
using FFTW
using LinearAlgebra
using Serialization
using SHA
using TOML
using JadeJcade

include(joinpath(@__DIR__, "..", "rebecca_fast_exact_01",
                 "run_paired_benchmark.jl"))
const P = RunRebeccaFastPairedBenchmark
const RC = JadeJcade.ReceiverCore

const ATTEMPT_ID = "R2-PHYSICAL-GAUSSIAN-SP-SPEED-002"
const SOURCE_ATTEMPT_ID = "R2-PHYSICAL-GAUSSIAN-SP-001"
const CASE_ID = P.CASE_ID
const ROOT = P.ROOT
const PACKAGE_ROOT = P.PACKAGE_ROOT
const EXPERIMENT = joinpath(
    ROOT, "experiments", "rebecca_physical_basis_gaussian_sp_speed_002")
const REFERENCE_EXPERIMENT = joinpath(
    ROOT, "experiments", "rebecca_physical_basis_gaussian_sp_001")
const DEFAULT_EVIDENCE = joinpath(PACKAGE_ROOT, "evidence", "terminal")
const REQUESTED_SWEEPS = 80
const PAYLOAD_BITS = 2024
const TIME_LIMIT_SECONDS = 120.0
const EXPECTED_SYNDROME = 3072
const EXPECTED_BASIS_SHA256 =
    "0e46d5ae663e7a7934b8a0a7a5fbb0d951e256aa4e2a2ea07f13e8fa8192264e"
const EXPECTED_REFERENCE_CORE_SHA256 =
    "d59256492c9672fdf6fc2a7cc3eeae4931d2a58c9fd5287ffb45411629a1b9b0"
const EXPECTED_REFERENCE_WRAPPER_SHA256 =
    "00a6e3301a7b272edbfc5471701f8509d161c2ffafc49056cc7d002acd54862c"

sha_file(path) = bytes2hex(open(SHA.sha256, path))

function sha_array(values::AbstractArray)
    if eltype(values) <: Union{Float64,ComplexF64,Int,Int64}
        return bytes2hex(SHA.sha256(reinterpret(UInt8, vec(values))))
    end
    bytes2hex(SHA.sha256(UInt8.(vec(values))))
end

function save_toml(path, value)
    mkpath(dirname(path))
    open(path, "w") do io
        TOML.print(io, value; sorted=true)
        flush(io)
    end
end

function save_serialized(path, value)
    mkpath(dirname(path))
    open(path, "w") do io
        serialize(io, value)
        flush(io)
    end
end

function parse_arguments(args)
    values = Dict(
        "out" => "",
        "evidence" => DEFAULT_EVIDENCE,
        "contention" => "true",
    )
    iseven(length(args)) || error("arguments must be --key value pairs")
    for index in 1:2:length(args)
        startswith(args[index], "--") || error("expected option name")
        key = args[index][3:end]
        haskey(values, key) || error("unsupported option --$key")
        values[key] = args[index + 1]
    end
    isempty(values["out"]) && error("--out is required")
    contention = lowercase(values["contention"]) in ("true", "yes", "1")
    (; out=abspath(values["out"]), evidence=abspath(values["evidence"]),
       contention)
end

function files_below(directory; suffix=nothing)
    result = String[]
    for (current, directories, files) in walkdir(directory)
        filter!(name -> name != "results", directories)
        for name in files
            suffix === nothing || endswith(name, suffix) || continue
            push!(result, joinpath(current, name))
        end
    end
    sort!(result)
end

function source_files()
    result = String[
        joinpath(ROOT, "Project.toml"),
        joinpath(ROOT, "Manifest.toml"),
        joinpath(ROOT, "experiments", "rebecca_fast_exact_01",
                 "run_paired_benchmark.jl"),
        joinpath(REFERENCE_EXPERIMENT, "physical_basis_gaussian_sp.jl"),
        joinpath(REFERENCE_EXPERIMENT, "receiver_extension.jl"),
        joinpath(REFERENCE_EXPERIMENT, "EXPERIMENT_CARD.md"),
        joinpath(EXPERIMENT, "physical_basis_gaussian_sp_speed.jl"),
        joinpath(EXPERIMENT, "receiver_extension.jl"),
        joinpath(EXPERIMENT, "test_speed_equivalence.jl"),
        joinpath(EXPERIMENT, "EXPERIMENT_CARD.md"),
        @__FILE__,
        joinpath(PACKAGE_ROOT, "vendor", "JunaCore", "src",
                 "FixedPathChannel.jl"),
    ]
    append!(result, files_below(joinpath(ROOT, "src"); suffix=".jl"))
    unique!(sort!(result))
    all(isfile, result) || error("source closure is incomplete")
    result
end

function source_hashes(files)
    Dict(relpath(path, PACKAGE_ROOT) => sha_file(path) for path in files)
end

function copy_checked(source, destination)
    isfile(source) || error("missing source: $source")
    mkpath(dirname(destination))
    cp(source, destination; force=false)
    sha_file(source) == sha_file(destination) ||
        error("archived copy changed: $source")
end

function archive_sources(output, files)
    archive = joinpath(output, "source")
    for source in files
        relative = relpath(source, PACKAGE_ROOT)
        startswith(relative, "..") &&
            error("source lies outside package root: $source")
        copy_checked(source, joinpath(archive, relative))
    end
    archive
end

function archive_public_evidence(output, evidence)
    names = (
        "config.toml",
        "input_identity.toml",
        joinpath("inputs", "acquired_samples.bin"),
    )
    hashes = Dict{String,String}()
    for relative in names
        source = joinpath(evidence, relative)
        destination = joinpath(output, "evidence", relative)
        copy_checked(source, destination)
        hashes[relative] = sha_file(source)
    end
    hashes
end

function load_receivers(source_archive)
    runtime_archive = joinpath(source_archive, relpath(ROOT, PACKAGE_ROOT))
    old_container = Module(:PhysicalBasisGaussianSPReferenceTerminal)
    Base.include(old_container, joinpath(runtime_archive, "experiments",
        "rebecca_physical_basis_gaussian_sp_001", "receiver_extension.jl"))
    speed_container = Module(:PhysicalBasisGaussianSPSpeedTerminal)
    Base.include(speed_container, joinpath(runtime_archive, "experiments",
        "rebecca_physical_basis_gaussian_sp_speed_002", "receiver_extension.jl"))
    old = Base.invokelatest(
        getfield, old_container, :PhysicalBasisGaussianSPReceiver)
    speed = Base.invokelatest(
        getfield, speed_container, :PhysicalBasisGaussianSPSpeedReceiver)
    old, speed
end

function cpu_affinity()
    line = only(filter(line -> startswith(line, "Cpus_allowed_list:"),
                       readlines("/proc/self/status")))
    strip(split(line, ':'; limit=2)[2])
end

function cpu_sibling_list(affinity)
    path = joinpath("/sys/devices/system/cpu", "cpu$affinity", "topology",
                    "thread_siblings_list")
    isfile(path) ? strip(read(path, String)) : "unknown"
end

function process_snapshot(output)
    command = `ps -eo pid,ppid,psr,stat,etimes,comm,args --sort=pid`
    text = read(command, String)
    path = joinpath(output, "process_snapshot.txt")
    open(path, "w") do io
        write(io, text)
        flush(io)
    end
    competitors = String[]
    self = string(getpid())
    for line in split(text, '\n')
        stripped = strip(line)
        isempty(stripped) && continue
        occursin(r"(?i)(julia|cajode|rebecca|jade)", stripped) || continue
        fields = split(stripped; limit=2)
        !isempty(fields) && fields[1] == self && continue
        push!(competitors, stripped)
    end
    (; path, sha256=sha_file(path), competitors)
end

raw_equal(left::Float64, right::Float64) =
    reinterpret(UInt64, left) == reinterpret(UInt64, right)

function raw_equal(left::AbstractArray, right::AbstractArray)
    size(left) == size(right) || return false
    eltype(left) == eltype(right) || return false
    if eltype(left) <: Union{Float64,ComplexF64,Int,Int64}
        return reinterpret(UInt8, vec(left)) ==
               reinterpret(UInt8, vec(right))
    end
    left == right
end

function require_raw(label, left::AbstractArray, right::AbstractArray)
    raw_equal(left, right) || error("raw IEEE mismatch at $label")
    nothing
end

function require_raw(label, left::Float64, right::Float64)
    raw_equal(left, right) || error("raw IEEE mismatch at $label")
    nothing
end

function require_equal(label, left, right)
    left == right || error("mismatch at $label: $left != $right")
    nothing
end

function message_snapshot(messages)
    (; lch=copy(messages.lch), posterior=copy(messages.posterior),
       bits=BitVector(messages.bits), q=copy(messages.q.data),
       q_offsets=copy(messages.q.offsets), r=copy(messages.r.data),
       r_offsets=copy(messages.r.offsets),
       check_buffer=copy(messages.check_buffer),
       syndrome=messages.syndrome, sweeps=messages.sweeps,
       rebases=messages.rebases)
end

function compare_messages(reference, candidate, label)
    require_raw("$label/lch", reference.lch, candidate.lch)
    require_raw("$label/posterior", reference.posterior, candidate.posterior)
    require_equal("$label/bits", reference.bits, candidate.bits)
    require_raw("$label/q", reference.q.data, candidate.q.data)
    require_raw("$label/q_offsets", reference.q.offsets,
                candidate.q.offsets)
    require_raw("$label/r", reference.r.data, candidate.r.data)
    require_raw("$label/r_offsets", reference.r.offsets,
                candidate.r.offsets)
    require_raw("$label/check_buffer", reference.check_buffer,
                candidate.check_buffer)
    require_equal("$label/syndrome", reference.syndrome, candidate.syndrome)
    require_equal("$label/sweeps", reference.sweeps, candidate.sweeps)
    require_equal("$label/rebases", reference.rebases, candidate.rebases)
    nothing
end

function known_bits_valid(bits, problem)
    @inbounds for bit in eachindex(problem.fixed)
        problem.fixed[bit] || continue
        bits[bit] == problem.fixed_bits[bit] || return false
    end
    true
end

function message_hashes(messages)
    Dict{String,Any}(
        "lch_sha256" => sha_array(messages.lch),
        "posterior_sha256" => sha_array(messages.posterior),
        "bits_sha256" => sha_array(messages.bits),
        "q_sha256" => sha_array(messages.q.data),
        "q_offsets_sha256" => sha_array(messages.q.offsets),
        "r_sha256" => sha_array(messages.r.data),
        "r_offsets_sha256" => sha_array(messages.r.offsets),
        "check_buffer_sha256" => sha_array(messages.check_buffer),
    )
end

function materialize_problem(speed_receiver, frozen)
    before = copy(frozen.waveform)
    received = RC._require_finite_waveform(RC._complex_waveform(frozen.waveform))
    modem = deepcopy(frozen.modem)
    code = RC._code(modem)
    layouts = RC._frame_layouts(modem, frozen.settings.fs)
    observations = RC._frame_observations(modem, received, length(layouts))
    native, acquisition, selected = Base.invokelatest(
        getfield(speed_receiver, :_candidate_problem), modem, code, layouts,
        observations)
    frozen.waveform == before || error("problem materialization changed waveform")
    speed = getfield(speed_receiver, :PB)
    problem = speed.from_joint_cz_problem(native)
    (; problem, acquisition, selected)
end

function compare_sweep_diagnostics(reference, candidate, sweep)
    require_equal("sweep $sweep/syndrome", reference.syndrome,
                  candidate.syndrome)
    require_equal("sweep $sweep/hard_flips", reference.hard_flips,
                  candidate.hard_flips)
    for field in (:posterior_rms_change, :max_message_change,
                  :edge_fixed_point_rms, :edge_fixed_point_max)
        require_raw("sweep $sweep/$field", getproperty(reference, field),
                    getproperty(candidate, field))
    end
    nothing
end

function run_raw_equivalence(speed_receiver, frozen)
    fixture = materialize_problem(speed_receiver, frozen)
    problem = fixture.problem
    speed = getfield(speed_receiver, :PB)
    reference = getfield(speed, :Reference)
    options = reference.Options(iterations=REQUESTED_SWEEPS)
    options.iterations == REQUESTED_SWEEPS && options.early_exit &&
        options.minimum_iterations == 2 && options.message_damping == 1.0 &&
        options.channel_natural_damping == 1.0 && options.llr_clip == 50.0 &&
        options.precision_jitter == 1e-10 ||
        error("frozen receiver options changed")

    reference_workspace = reference._Workspace(problem)
    candidate_workspace = speed._Workspace(problem, PAYLOAD_BITS)
    reference_belief = reference.GaussianChannelBelief(problem)
    candidate_belief = speed.GaussianChannelBelief(problem)
    reference_messages = RC.PersistentEdge._initialize_messages_applied(
        problem, reference_workspace.channel_llrs)
    candidate_messages = RC.PersistentEdge._initialize_messages_applied(
        problem, candidate_workspace.channel_llrs)
    compare_messages(reference_messages, candidate_messages, "initial")

    records = Dict{String,Any}[]
    for sweep_index in 1:REQUESTED_SWEEPS
        reference._coded_cavity_llrs!(reference_workspace.bit_cavity_llrs,
                                      reference_messages, problem)
        reference._coded_cavity_llrs!(candidate_workspace.bit_cavity_llrs,
                                      candidate_messages, problem)
        require_raw("sweep $sweep_index/cavity_llrs",
                    reference_workspace.bit_cavity_llrs,
                    candidate_workspace.bit_cavity_llrs)
        speed._bipolar_means!(candidate_workspace.bit_means,
                              candidate_workspace.bit_cavity_llrs)

        reference_gaussian = reference._update_gaussian_channel!(
            reference_belief, problem, reference_workspace.bit_cavity_llrs,
            reference_workspace, options)
        candidate_gaussian = speed._update_gaussian_channel!(
            candidate_belief, problem, candidate_workspace.bit_means,
            candidate_workspace, options)
        for (name, left, right) in (
                ("precision", reference_belief.precision,
                 candidate_belief.precision),
                ("information", reference_belief.information,
                 candidate_belief.information),
                ("mean", reference_belief.mean, candidate_belief.mean),
                ("covariance", reference_belief.covariance,
                 candidate_belief.covariance),
                ("target_precision", reference_workspace.target_precision,
                 candidate_workspace.target_precision),
                ("target_information", reference_workspace.target_information,
                 candidate_workspace.target_information))
            require_raw("sweep $sweep_index/$name", left, right)
        end
        require_raw("sweep $sweep_index/precision_change",
                    reference_gaussian.precision_change,
                    candidate_gaussian.precision_change)
        require_raw("sweep $sweep_index/information_change",
                    reference_gaussian.information_change,
                    candidate_gaussian.information_change)
        require_equal("sweep $sweep_index/jitter", reference_gaussian.jitter,
                      candidate_gaussian.jitter)
        require_equal("sweep $sweep_index/Gaussian update count",
                      reference_belief.updates, candidate_belief.updates)

        reference_evaluations = reference.covariance_aware_llrs!(
            reference_workspace.channel_llrs, problem, reference_belief,
            reference_workspace.bit_cavity_llrs, reference_workspace;
            llr_clip=options.llr_clip)
        candidate_evaluations = speed._covariance_aware_llrs_from_means!(
            candidate_workspace.channel_llrs, problem, candidate_belief,
            candidate_workspace; llr_clip=options.llr_clip)
        require_equal("sweep $sweep_index/conditional_evaluations",
                      reference_evaluations, candidate_evaluations)
        require_raw("sweep $sweep_index/channel_llrs",
                    reference_workspace.channel_llrs,
                    candidate_workspace.channel_llrs)

        RC.PersistentEdge._rebase_applied_messages!(
            reference_messages, problem, reference_workspace.channel_llrs;
            retention=1.0, factor_counting_weight=1.0)
        RC.PersistentEdge._rebase_applied_messages!(
            candidate_messages, problem, candidate_workspace.channel_llrs;
            retention=1.0, factor_counting_weight=1.0)
        reference_sweep = RC.PersistentEdge.message_sweep!(
            reference_messages, problem; check_rule=:sum_product,
            damping=options.message_damping, factor_counting_weight=1.0)
        candidate_sweep = speed._message_sweep!(
            candidate_messages, problem, candidate_workspace;
            damping=options.message_damping, factor_counting_weight=1.0)
        compare_messages(reference_messages, candidate_messages,
                         "sweep $sweep_index")
        compare_sweep_diagnostics(reference_sweep, candidate_sweep,
                                  sweep_index)

        reference_crc = reference._crc_gate(
            problem, reference_messages.posterior, PAYLOAD_BITS)
        candidate_crc = speed._crc_gate!(
            candidate_workspace, problem, candidate_messages.posterior,
            PAYLOAD_BITS)
        require_equal("sweep $sweep_index/CRC", reference_crc, candidate_crc)
        reference_known = known_bits_valid(reference_messages.bits, problem)
        candidate_known = known_bits_valid(candidate_messages.bits, problem)
        require_equal("sweep $sweep_index/known_bits", reference_known,
                      candidate_known)
        reference_trace = real(tr(reference_belief.covariance))
        candidate_trace = real(tr(candidate_belief.covariance))
        reference_offdiag = reference._offdiagonal_norm(
            reference_belief.covariance)
        candidate_offdiag = speed._offdiagonal_norm(
            candidate_belief.covariance)
        require_raw("sweep $sweep_index/covariance_trace", reference_trace,
                    candidate_trace)
        require_raw("sweep $sweep_index/covariance_offdiagonal",
                    reference_offdiag, candidate_offdiag)

        hashes = message_hashes(reference_messages)
        merge!(hashes, Dict(
            "sweep" => sweep_index,
            "precision_sha256" => sha_array(reference_belief.precision),
            "information_sha256" => sha_array(reference_belief.information),
            "mean_sha256" => sha_array(reference_belief.mean),
            "covariance_sha256" => sha_array(reference_belief.covariance),
            "channel_llrs_sha256" =>
                sha_array(reference_workspace.channel_llrs),
            "conditional_evaluations" => reference_evaluations,
            "syndrome" => reference_messages.syndrome,
            "known_bits_valid" => reference_known,
            "crc_valid" => reference_crc,
            "precision_change" => reference_gaussian.precision_change,
            "information_change" => reference_gaussian.information_change,
            "precision_jitter" => reference_gaussian.jitter,
            "posterior_rms_change" =>
                reference_sweep.posterior_rms_change,
            "max_message_change" => reference_sweep.max_message_change,
            "edge_fixed_point_rms" =>
                reference_sweep.edge_fixed_point_rms,
            "edge_fixed_point_max" =>
                reference_sweep.edge_fixed_point_max,
            "hard_flips" => reference_sweep.hard_flips,
            "covariance_trace" => reference_trace,
            "covariance_offdiagonal_norm" => reference_offdiag,
        ))
        push!(records, hashes)
    end

    require_equal("raw terminal syndrome", reference_messages.syndrome,
                  EXPECTED_SYNDROME)
    require_equal("raw terminal known bits",
                  known_bits_valid(reference_messages.bits, problem), true)
    terminal_crc = reference._crc_gate(
        problem, reference_messages.posterior, PAYLOAD_BITS)
    require_equal("raw terminal CRC", terminal_crc, false)
    reference._basis_sha256(problem) == EXPECTED_BASIS_SHA256 ||
        error("physical basis identity changed")

    state = (;
        reference_messages=message_snapshot(reference_messages),
        candidate_messages=message_snapshot(candidate_messages),
        reference_channel=(; precision=copy(reference_belief.precision),
            information=copy(reference_belief.information),
            mean=copy(reference_belief.mean),
            covariance=copy(reference_belief.covariance),
            llrs=copy(reference_workspace.channel_llrs)),
        candidate_channel=(; precision=copy(candidate_belief.precision),
            information=copy(candidate_belief.information),
            mean=copy(candidate_belief.mean),
            covariance=copy(candidate_belief.covariance),
            llrs=copy(candidate_workspace.channel_llrs)),
        per_sweep=records)
    summary = Dict{String,Any}(
        "passed" => true,
        "sweeps_compared" => REQUESTED_SWEEPS,
        "comparison" => "raw IEEE-754 bytes after every complete sweep",
        "posterior_compared" => true,
        "q_compared" => true,
        "r_compared" => true,
        "gaussian_precision_compared" => true,
        "gaussian_information_compared" => true,
        "gaussian_mean_compared" => true,
        "gaussian_covariance_compared" => true,
        "channel_llrs_compared" => true,
        "crc_compared" => true,
        "all_sweep_diagnostics_compared" => true,
        "basis_sha256" => EXPECTED_BASIS_SHA256,
        "terminal_syndrome" => reference_messages.syndrome,
        "terminal_known_bits_valid" => true,
        "terminal_crc_valid" => terminal_crc,
        "per_sweep" => records,
    )
    (; problem, state, summary)
end

function capture_solved()
    result = Ref{Any}(nothing)
    observer = function(stage, data)
        stage === :solved && (result[] = data.result)
        nothing
    end
    result, observer
end

function trace_history_equal(reference, candidate)
    for field in (
            :syndrome_history, :known_bits_history, :crc_history,
            :posterior_rms_history, :message_change_history,
            :precision_change_history, :information_change_history,
            :covariance_trace_history, :covariance_offdiagonal_history)
        left = getproperty(reference, field)
        right = getproperty(candidate, field)
        if left isa AbstractArray{<:Union{Float64,ComplexF64}}
            require_raw("wrapper trace/$field", left, right)
        else
            require_equal("wrapper trace/$field", left, right)
        end
    end
    require_equal("wrapper trace/audit", reference.audit, candidate.audit)
    nothing
end

function compare_core_results(reference, candidate, label)
    compare_messages(reference.messages, candidate.messages, "$label/messages")
    require_equal("$label/decoder_bits", reference.decoder_bits,
                  candidate.decoder_bits)
    for field in (:posterior, :metrics, :channel_mean, :channel_covariance,
                  :channel_precision, :channel_information)
        require_raw("$label/$field", getproperty(reference, field),
                    getproperty(candidate, field))
    end
    for field in (:valid, :status, :syndrome, :known_bits_valid, :crc_valid)
        require_equal("$label/$field", getproperty(reference, field),
                      getproperty(candidate, field))
    end
    trace_history_equal(reference.trace, candidate.trace)
    nothing
end

function compare_wrapper_outputs(reference, candidate; label="wrapper")
    compare_messages(reference.messages, candidate.messages, "$label/messages")
    require_equal("$label/payload", reference.payload, candidate.payload)
    for field in (:usable_output, :numerical_valid, :status, :syndrome,
                  :known_bits_valid, :crc_valid, :certificate_valid)
        require_equal("$label/$field", getproperty(reference, field),
                      getproperty(candidate, field))
    end
    for field in (:posterior, :channel_mean, :channel_covariance)
        require_raw("$label/$field", getproperty(reference, field),
                    getproperty(candidate, field))
    end
    trace_history_equal(reference.trace, candidate.trace)
    require_equal("$label/basis_sha256", reference.trace.basis_sha256,
                  candidate.trace.basis_sha256)
    require_equal("$label/acquisition_candidates",
                  reference.trace.acquisition_candidates,
                  candidate.trace.acquisition_candidates)
    nothing
end

function validate_terminal(outcome, label)
    outcome.status === :iteration_limit ||
        error("$label terminal status changed")
    outcome.syndrome == EXPECTED_SYNDROME ||
        error("$label expected syndrome $EXPECTED_SYNDROME, got $(outcome.syndrome)")
    outcome.known_bits_valid || error("$label known-coordinate gate failed")
    outcome.crc_valid === false || error("$label expected invalid CRC")
    !outcome.certificate_valid || error("$label unexpectedly certified")
    outcome.usable_output && outcome.numerical_valid ||
        error("$label returned nonfinite state")
    outcome.trace.audit.sum_product_sweeps == REQUESTED_SWEEPS ||
        error("$label did not complete $REQUESTED_SWEEPS sweeps")
    outcome.trace.basis_sha256 == EXPECTED_BASIS_SHA256 ||
        error("$label basis identity changed")
    nothing
end

function run_wrapper_equivalence(old_receiver, speed_receiver, frozen)
    old_decoder = getfield(old_receiver, :decode_physical_basis_gaussian_sp)
    speed_decoder = getfield(
        speed_receiver, :decode_physical_basis_gaussian_sp_speed)
    old = getfield(old_receiver, :PB)
    speed = getfield(speed_receiver, :PB)
    old_options = old.Options(iterations=REQUESTED_SWEEPS)
    speed_options = speed.Options(iterations=REQUESTED_SWEEPS)
    old_result, old_observer = capture_solved()
    speed_result, speed_observer = capture_solved()
    before = copy(frozen.waveform)
    reference = Base.invokelatest(old_decoder, frozen.modem, frozen.waveform,
        frozen.settings.nbits, frozen.settings.fc, frozen.settings.fs;
        options=old_options, time_limit=TIME_LIMIT_SECONDS,
        observer=old_observer)
    frozen.waveform == before || error("reference wrapper changed waveform")
    candidate = Base.invokelatest(speed_decoder, frozen.modem, frozen.waveform,
        frozen.settings.nbits, frozen.settings.fc, frozen.settings.fs;
        options=speed_options, time_limit=TIME_LIMIT_SECONDS,
        observer=speed_observer)
    frozen.waveform == before || error("speed wrapper changed waveform")
    old_result[] === nothing && error("reference observer missed core result")
    speed_result[] === nothing && error("speed observer missed core result")
    validate_terminal(reference, "reference wrapper")
    validate_terminal(candidate, "speed wrapper")
    compare_wrapper_outputs(reference, candidate)
    compare_core_results(old_result[], speed_result[], "wrapper core")
    (; reference, candidate, reference_core=old_result[],
       candidate_core=speed_result[])
end

function output_snapshot(outcome)
    (; payload=BitVector(outcome.payload), messages=message_snapshot(outcome.messages),
       posterior=copy(outcome.posterior),
       channel_mean=copy(outcome.channel_mean),
       channel_covariance=copy(outcome.channel_covariance),
       status=outcome.status, syndrome=outcome.syndrome,
       known_bits_valid=outcome.known_bits_valid,
       crc_valid=outcome.crc_valid,
       certificate_valid=outcome.certificate_valid,
       numerical_valid=outcome.numerical_valid, trace=outcome.trace)
end

function solve_seconds(outcome)
    hasproperty(outcome.trace, :solve_seconds) ||
        error("candidate solve timing missing")
    Float64(outcome.trace.solve_seconds)
end

function artifact_hashes(output)
    result = Dict{String,String}()
    for (directory, _, files) in walkdir(output), name in sort(files)
        relative = relpath(joinpath(directory, name), output)
        relative == "completion.toml" && continue
        result[relative] = sha_file(joinpath(directory, name))
    end
    result
end

function main(args=ARGS)
    options = parse_arguments(args)
    VERSION == v"1.12.6" || error("Julia 1.12.6 required")
    Threads.nthreads() == 1 || error("one Julia thread required")
    get(ENV, "OMP_NUM_THREADS", "") == "1" ||
        error("OMP_NUM_THREADS=1 required")
    get(ENV, "OPENBLAS_NUM_THREADS", "") == "1" ||
        error("OPENBLAS_NUM_THREADS=1 required")
    BLAS.set_num_threads(1)
    FFTW.set_num_threads(1)
    BLAS.get_num_threads() == 1 || error("one BLAS thread required")
    affinity = cpu_affinity()
    occursin(r"^\d+$", affinity) ||
        error("runner must be pinned to one logical CPU, got $affinity")
    ispath(options.out) &&
        error("refusing to replace existing output: $(options.out)")

    files = source_files()
    before_hashes = source_hashes(files)
    sha_file(joinpath(REFERENCE_EXPERIMENT,
        "physical_basis_gaussian_sp.jl")) == EXPECTED_REFERENCE_CORE_SHA256 ||
        error("retained reference core changed")
    sha_file(joinpath(REFERENCE_EXPERIMENT, "receiver_extension.jl")) ==
        EXPECTED_REFERENCE_WRAPPER_SHA256 ||
        error("retained reference wrapper changed")

    # This loader authenticates the archived truth artifact by hash as part of
    # the frozen case receipt. This runner never deserializes or inspects it.
    frozen = P.load_frozen_case((; evidence=options.evidence))
    frozen.settings.nbits == PAYLOAD_BITS || error("payload length changed")
    P.sha_signal(frozen.waveform) == P.CORRECTED_WAVEFORM_SHA256 ||
        error("corrected waveform changed")

    mkpath(options.out)
    status = "execution_failed"
    failure = ""
    result = Dict{String,Any}()
    started = now(UTC)
    public_evidence_hashes = Dict{String,String}()
    try
        archive = archive_sources(options.out, files)
        public_evidence_hashes = archive_public_evidence(
            options.out, options.evidence)
        old_receiver, speed_receiver = load_receivers(archive)

        raw = Base.invokelatest(run_raw_equivalence, speed_receiver, frozen)
        save_serialized(joinpath(options.out, "equivalence",
                                 "raw_terminal_state.bin"), raw.state)
        save_toml(joinpath(options.out, "equivalence",
                           "raw_per_sweep.toml"), raw.summary)

        wrappers = Base.invokelatest(
            run_wrapper_equivalence, old_receiver, speed_receiver, frozen)
        save_serialized(joinpath(options.out, "equivalence",
                                 "reference_wrapper_state.bin"),
                        output_snapshot(wrappers.reference))
        save_serialized(joinpath(options.out, "equivalence",
                                 "speed_wrapper_state.bin"),
                        output_snapshot(wrappers.candidate))
        wrapper_summary = Dict{String,Any}(
            "passed" => true,
            "full_output_compared" => true,
            "core_result_compared" => true,
            "payload_sha256" => sha_array(wrappers.candidate.payload),
            "posterior_sha256" => sha_array(wrappers.candidate.posterior),
            "q_sha256" => sha_array(wrappers.candidate.messages.q.data),
            "r_sha256" => sha_array(wrappers.candidate.messages.r.data),
            "channel_mean_sha256" =>
                sha_array(wrappers.candidate.channel_mean),
            "channel_covariance_sha256" =>
                sha_array(wrappers.candidate.channel_covariance),
            "terminal_status" => String(wrappers.candidate.status),
            "syndrome" => wrappers.candidate.syndrome,
            "known_bits_valid" => wrappers.candidate.known_bits_valid,
            "crc_valid" => wrappers.candidate.crc_valid,
            "certificate_valid" => wrappers.candidate.certificate_valid,
        )
        save_toml(joinpath(options.out, "equivalence", "wrapper.toml"),
                  wrapper_summary)

        speed_decoder = Base.invokelatest(
            getfield, speed_receiver,
            :decode_physical_basis_gaussian_sp_speed)
        speed = Base.invokelatest(getfield, speed_receiver, :PB)
        speed_options = Base.invokelatest(getfield, speed, :Options)
        receiver_options = Base.invokelatest(
            speed_options; iterations=REQUESTED_SWEEPS)

        # The protocol permits exactly one complete, untimed candidate warm-up
        # after the equivalence gates and before the single measured call.
        warmup = Base.invokelatest(speed_decoder, frozen.modem, frozen.waveform,
            frozen.settings.nbits, frozen.settings.fc, frozen.settings.fs;
            options=receiver_options, time_limit=TIME_LIMIT_SECONDS)
        validate_terminal(warmup, "warmup")
        compare_wrapper_outputs(wrappers.candidate, warmup; label="warmup")
        save_serialized(joinpath(options.out, "warmup", "state.bin"),
                        output_snapshot(warmup))
        save_toml(joinpath(options.out, "warmup", "receipt.toml"), Dict(
            "completed" => true,
            "status" => String(warmup.status),
            "syndrome" => warmup.syndrome,
            "known_bits_valid" => warmup.known_bits_valid,
            "crc_valid" => warmup.crc_valid,
            "certificate_valid" => warmup.certificate_valid,
            "solve_seconds" => solve_seconds(warmup),
        ))

        snapshot = process_snapshot(options.out)
        GC.gc(true)
        waveform_before = copy(frozen.waveform)
        measured = @timed Base.invokelatest(
            speed_decoder, frozen.modem, frozen.waveform,
            frozen.settings.nbits, frozen.settings.fc, frozen.settings.fs;
            options=receiver_options, time_limit=TIME_LIMIT_SECONDS)
        outcome = measured.value
        frozen.waveform == waveform_before ||
            error("measured candidate changed frozen waveform")
        validate_terminal(outcome, "measured candidate")
        compare_wrapper_outputs(warmup, outcome; label="measured repeatability")
        save_serialized(joinpath(options.out, "measured", "state.bin"),
                        output_snapshot(outcome))

        allocation_count = Base.gc_alloc_count(measured.gcstats)
        measurement = Dict{String,Any}(
            "attempt_id" => ATTEMPT_ID,
            "source_attempt_id" => SOURCE_ATTEMPT_ID,
            "case_id" => CASE_ID,
            "timed_full_candidate_calls" => 1,
            "untimed_post_equivalence_warmups" => 1,
            "end_to_end_seconds" => measured.time,
            "seconds_per_1000_payload_bits" =>
                measured.time * 1000 / PAYLOAD_BITS,
            "solve_seconds" => solve_seconds(outcome),
            "allocated_bytes" => measured.bytes,
            "allocation_count" => allocation_count,
            "gc_seconds" => measured.gctime,
            "compile_seconds" => measured.compile_time,
            "recompile_seconds" => measured.recompile_time,
            "lock_conflicts" => measured.lock_conflicts,
            "status" => String(outcome.status),
            "completed_sweeps" => outcome.trace.audit.sum_product_sweeps,
            "syndrome" => outcome.syndrome,
            "known_bits_valid" => outcome.known_bits_valid,
            "crc_valid" => outcome.crc_valid,
            "certificate_valid" => outcome.certificate_valid,
            "numerical_valid" => outcome.numerical_valid,
            "basis_sha256" => outcome.trace.basis_sha256,
            "posterior_sha256" => sha_array(outcome.posterior),
            "q_sha256" => sha_array(outcome.messages.q.data),
            "r_sha256" => sha_array(outcome.messages.r.data),
            "channel_mean_sha256" => sha_array(outcome.channel_mean),
            "channel_covariance_sha256" =>
                sha_array(outcome.channel_covariance),
            "raw_per_sweep_equivalence_passed" => true,
            "full_wrapper_equivalence_passed" => true,
            "warmup_repeatability_passed" => true,
            "cpu_affinity" => affinity,
            "cpu_thread_siblings" => cpu_sibling_list(affinity),
            "julia_threads" => Threads.nthreads(),
            "blas_threads" => BLAS.get_num_threads(),
            "fftw_threads" => 1,
            "omp_threads" => get(ENV, "OMP_NUM_THREADS", "unset"),
            "openblas_threads" =>
                get(ENV, "OPENBLAS_NUM_THREADS", "unset"),
            "contention_disclosed" => options.contention,
            "active_competing_processes" => snapshot.competitors,
            "process_snapshot_sha256" => snapshot.sha256,
            "historical_reference_seconds" => 7.258344006,
            "historical_reference_allocated_bytes" => 43124072,
            "allocation_gate_passed" => measured.bytes < 43124072,
            "contended_speed_gate_passed" => measured.time < 7.258344006,
            "claim_boundary" =>
                "one invalid Red anchor output; mechanical timing only, no BER or successful-decoder claim",
        )
        save_toml(joinpath(options.out, "measurement.toml"), measurement)
        result = measurement
        allocation_passed = Bool(measurement["allocation_gate_passed"])
        speed_passed = Bool(measurement["contended_speed_gate_passed"])
        status = allocation_passed && speed_passed ? "passed" :
            !allocation_passed && !speed_passed ? "performance_gates_failed" :
            !allocation_passed ? "allocation_gate_failed" :
            "contended_speed_gate_failed"
    catch error
        failure = sprint(showerror, error, catch_backtrace())
    end

    source_unchanged = try
        source_hashes(files) == before_hashes
    catch
        false
    end
    source_unchanged || begin
        status = "source_changed"
        isempty(failure) && (failure = "source closure changed during run")
    end
    manifest = Dict{String,Any}(
        "schema_version" => 1,
        "attempt_id" => ATTEMPT_ID,
        "source_attempt_id" => SOURCE_ATTEMPT_ID,
        "case_id" => CASE_ID,
        "status" => status,
        "failure" => failure,
        "started_utc" => string(started),
        "finished_utc" => string(now(UTC)),
        "source_root" => PACKAGE_ROOT,
        "source_hashes" => before_hashes,
        "source_unchanged" => source_unchanged,
        "public_evidence_hashes" => public_evidence_hashes,
        "configuration_sha256" => P.CONFIG_SHA256,
        "graph_sha256" => P.GRAPH_SHA256,
        "serialized_waveform_sha256" => P.SERIALIZED_WAVEFORM_SHA256,
        "corrected_waveform_sha256" => P.CORRECTED_WAVEFORM_SHA256,
        "truth_policy" =>
            "frozen loader authenticated the truth artifact hash; runner never deserialized, inspected, scored, or selected with truth",
        "julia_version" => string(VERSION),
        "julia_threads" => Threads.nthreads(),
        "blas_threads" => BLAS.get_num_threads(),
        "fftw_threads" => 1,
        "omp_threads" => get(ENV, "OMP_NUM_THREADS", "unset"),
        "openblas_threads" => get(ENV, "OPENBLAS_NUM_THREADS", "unset"),
        "cpu_affinity" => affinity,
        "cpu_thread_siblings" => cpu_sibling_list(affinity),
        "contention_disclosed" => options.contention,
        "timing_protocol" =>
            "raw 80-sweep equivalence, full-wrapper equivalence, one untimed candidate warmup, GC outside timing, exactly one timed full candidate call",
        "timing_boundary" =>
            "complete receiver call including acquisition, physical-problem construction, 80 sweeps, certificate, and payload reconstruction",
        "expected_terminal_syndrome" => EXPECTED_SYNDROME,
        "expected_terminal_crc_valid" => false,
        "campaign_launch_authorized" => false,
        "result" => result,
    )
    save_toml(joinpath(options.out, "manifest.toml"), manifest)
    completion = Dict{String,Any}(
        "schema_version" => 1,
        "attempt_id" => ATTEMPT_ID,
        "case_id" => CASE_ID,
        "status" => status,
        "failure" => failure,
        "source_unchanged" => source_unchanged,
        "manifest_sha256" => sha_file(joinpath(options.out, "manifest.toml")),
        "artifact_hashes" => artifact_hashes(options.out),
    )
    save_toml(joinpath(options.out, "completion.toml"), completion)
    println("physical-basis Gaussian-SP speed terminal: $status; $(options.out)")
    isempty(failure) || println(stderr, failure)
    status == "passed" ? 0 : 2
end

end # module

if abspath(PROGRAM_FILE) == @__FILE__
    exit(RunPhysicalBasisGaussianSPSpeedTerminal.main())
end
