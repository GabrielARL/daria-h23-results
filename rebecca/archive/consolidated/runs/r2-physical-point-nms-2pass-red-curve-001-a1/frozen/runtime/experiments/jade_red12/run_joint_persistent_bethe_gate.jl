#!/usr/bin/env julia

# Paired gate for the experimental joint persistent-message solver.  The gate
# keeps the exact regular dc=4, dv=3, N=1024, 5 % pilot experiment while
# allowing a Red capture and hydrophone to be selected.  JADE and the
# experimental solver receive the same acquired waveform in one Julia process;
# their execution order alternates across conditions.

include(joinpath(@__DIR__, "run_check_degree_curve.jl"))
isdefined(@__MODULE__, :JointPersistentBethe) ||
    include(joinpath(@__DIR__, "joint_persistent_bethe.jl"))

isdefined(@__MODULE__, :JointPersistentBethe) ||
    error("joint_persistent_bethe.jl did not define JointPersistentBethe")

const BETHE_CHECK_DEGREE = 4
const BETHE_VARIABLE_DEGREE = 3
const BETHE_DEFAULT_FRAMES = [1]
const BETHE_DEFAULT_SNRS = [18.0]
const BETHE_ALLOWED_FRAMES = collect(1:47)
const BETHE_ALLOWED_SNRS = collect(0.0:2.0:18.0)
const BETHE_USAGE =
    "usage: run_joint_persistent_bethe_gate.jl CONFIG DATA_DIR OUTPUT " *
    "[--capture N] [--hydrophone N] " *
    "[--frames LIST] [--snrs LIST] [--frame-shard INDEX/COUNT] " *
    "[--joint-iterations N] [--message-damping X] [--message-retention X] " *
    "[--factor-counting-weight X] " *
    "[--belief-damping X] [--channel-extrinsic-scale X] " *
    "[--channel-step-size X] [--channel-update-interval N] [--temperature X] " *
    "[--channel-llr-scale X] [--normalized-minsum-alpha X] " *
    "[--variance-weight X] " *
    "[--channel-mode gradient|frozen_response|frozen_likelihood] " *
    "[--check-rule sum_product|normalized_min_sum] " *
    "[--include-variance true|false]"

function gate_parse_bool(raw::AbstractString, option::AbstractString)
    value = lowercase(strip(raw))
    value == "true" && return true
    value == "false" && return false
    throw(ArgumentError("$option must be true or false"))
end

function gate_parse_rule(raw::AbstractString)
    rule = Symbol(lowercase(strip(raw)))
    rule in (:sum_product, :normalized_min_sum) || throw(ArgumentError(
        "--check-rule must be sum_product or normalized_min_sum"))
    rule
end

function gate_parse_channel_mode(raw::AbstractString)
    mode = Symbol(lowercase(strip(raw)))
    mode in (:gradient, :frozen_response, :frozen_likelihood) ||
        throw(ArgumentError(
            "--channel-mode must be gradient, frozen_response, or frozen_likelihood"))
    mode
end

function gate_label_number(value::Real)
    text = string(Float64(value))
    replace(text, "-" => "m", "+" => "", "." => "p")
end

function gate_receiver_label(rule, channel_mode, channel_llr_scale,
                             normalized_minsum_alpha, variance_weight)
    base = "joint_persistent_$(String(rule))"
    default_profile = channel_mode === :gradient &&
        channel_llr_scale == 1.0 && normalized_minsum_alpha == 0.8 &&
        variance_weight == 1.0
    default_profile && return base
    calibration = [String(channel_mode),
        "llr$(gate_label_number(channel_llr_scale))"]
    rule === :normalized_min_sum && push!(calibration,
        "alpha$(gate_label_number(normalized_minsum_alpha))")
    push!(calibration, "var$(gate_label_number(variance_weight))")
    string(base, "_", join(calibration, "_"))
end

gate_expected_schedule(channel_update_interval, channel_mode) =
    JointPersistentBethe._schedule_label(channel_update_interval, channel_mode)

gate_payload_seed(seed::Integer, capture_id::Integer, frame::Integer) =
    seed + 100_000 * capture_id + frame

gate_noise_seed(seed::Integer, capture_id::Integer, hydrophone::Integer,
                frame::Integer) =
    seed + 10_000_000 + 100_000 * capture_id + 1_000 * hydrophone + frame

function gate_r2_v1_parameters()
    options = JointPersistentBethe._PERSISTENT_EDGE_R2_V1_PROFILE
    (; joint_iterations=options.iterations,
       message_damping=options.message_damping,
       message_retention=options.message_retention,
       factor_counting_weight=options.factor_counting_weight,
       belief_damping=options.belief_damping,
       channel_extrinsic_scale=options.channel_extrinsic_scale,
       channel_step_size=options.channel_step_size,
       channel_update_interval=options.channel_update_interval,
       temperature=options.temperature,
       channel_llr_scale=options.channel_llr_scale,
       normalized_minsum_alpha=options.normalized_minsum_alpha,
       variance_weight=options.variance_weight,
       channel_mode=options.channel_mode,
       check_rule=options.check_rule,
       include_variance=options.include_variance)
end

function gate_trace_audit_contract(parameters)
    (; decoding_route=:persistent_edges,
       profile=:r2_v1,
       profile_parameters=JointPersistentBethe._r2_v1_trace_parameters(
           JointPersistentBethe._PERSISTENT_EDGE_R2_V1_PROFILE),
       expected_message_state_initializations=1,
       expected_message_state_resets=0,
       expected_terminal_message_sweeps=0,
       expected_external_bp_calls=0,
       expected_terminal_bp_calls=0,
       expected_decoder_vjp_calls=0,
       expected_polynomial_bit_gradient_calls=0,
       expected_fallback_used=false,
       expected_output_source=:persistent_belief_posterior,
       expected_check_rule=parameters.check_rule,
       expected_schedule=gate_expected_schedule(
           parameters.channel_update_interval, parameters.channel_mode))
end

function gate_source_state(support)
    base = degree_source_state(support)
    files = copy(base.files)
    archived = Set(file.relative_path for file in files)
    for relative_path in (
        joinpath("experiments", "jade_red12", "joint_persistent_bethe.jl"),
        joinpath("experiments", "jade_red12",
                 "run_joint_persistent_bethe_gate.jl"),
    )
        relative_path in archived && continue
        path = joinpath(REPOSITORY_ROOT, relative_path)
        isfile(path) || error("missing gate source: $path")
        push!(files, (; path, relative_path,
            sha256=support.sha_file(path),
            archive=joinpath("source", "JadeJcade", relative_path)))
    end
    sort!(files; by=file -> file.relative_path)
    status = git_output(REPOSITORY_ROOT, "status", "--porcelain=v1",
                        "--untracked-files=all")
    (; head=git_output(REPOSITORY_ROOT, "rev-parse", "HEAD"),
       dirty=!isempty(status), status, files)
end

function gate_uses_r2_v1(parameters)
    options = JointPersistentBethe._PERSISTENT_EDGE_R2_V1_PROFILE
    parameters.joint_iterations == options.iterations &&
        parameters.message_damping == options.message_damping &&
        parameters.message_retention == options.message_retention &&
        parameters.factor_counting_weight == options.factor_counting_weight &&
        parameters.belief_damping == options.belief_damping &&
        parameters.channel_extrinsic_scale == options.channel_extrinsic_scale &&
        parameters.channel_step_size == options.channel_step_size &&
        parameters.channel_update_interval == options.channel_update_interval &&
        parameters.temperature == options.temperature &&
        parameters.channel_llr_scale == options.channel_llr_scale &&
        parameters.normalized_minsum_alpha == options.normalized_minsum_alpha &&
        parameters.variance_weight == options.variance_weight &&
        parameters.channel_mode === options.channel_mode &&
        parameters.check_rule === options.check_rule &&
        parameters.include_variance === options.include_variance
end

function build_gate_receivers(settings, production_route::Bool)
    options = degree_options(settings, BETHE_CHECK_DEGREE)
    jade = JadeJcade.Jade.Modulation(; options...)
    joint = JadeJcade.Jade.Modulation(; options...,
        decoding_route=production_route ? :persistent_edges : :bp_feedback)
    code = DEGREE_CORE._code(jade)
    joint.code = code
    isvalid(jade, settings.fc, settings.fs) || error("invalid JADE geometry")
    isvalid(joint, settings.fc, settings.fs) ||
        error("invalid persistent-edge geometry")
    jade.decoding_route === :bp_feedback || error("JADE is not using BP feedback")
    joint.decoding_route ===
        (production_route ? :persistent_edges : :bp_feedback) ||
        error("persistent-edge gate selected the wrong decoding route")
    DEGREE_CORE._code(joint) === code ||
        error("paired receivers do not share one code object")
    (; jade, joint, code)
end

function gate_result_property(value, names::Tuple; required=true, default=nothing)
    for name in names
        if value isa AbstractDict
            haskey(value, name) && return value[name]
            text_name = String(name)
            haskey(value, text_name) && return value[text_name]
        elseif hasproperty(value, name)
            return getproperty(value, name)
        end
    end
    required && error("joint solver result lacks any of $(collect(names))")
    default
end

function unpack_gate_result(value)
    if value isa NamedTuple || !(value isa Tuple)
        metrics = gate_result_property(
            value, (:metrics, :payload_metrics, :llrs, :output))
        cfo = gate_result_property(
            value, (:cfo, :frequency_offset_hz, :residual_cfo))
        trace = gate_result_property(
            value, (:trace, :solver_trace, :diagnostics);
            required=false, default=nothing)
        return metrics, cfo, trace
    end
    length(value) in (2, 3) || error(
        "joint solver must return a NamedTuple or a 2/3-tuple")
    metrics, cfo = value[1], value[2]
    trace = length(value) == 3 ? value[3] : nothing
    metrics, cfo, trace
end

function gate_trace_property(trace, names::Tuple; default=nothing)
    trace === nothing && return default
    gate_result_property(trace, names; required=false, default)
end

function audit_joint_gate_trace(trace, parameters)
    trace === nothing && error("joint solver returned no audit trace")
    gate_result_property(trace, (:joint_cz_algorithm,)) ===
        :single_loop_persistent_messages ||
        error("joint solver trace reports the wrong algorithm")
    gate_result_property(trace, (:check_rule,)) === parameters.check_rule ||
        error("joint solver trace reports the wrong check rule")
    formulation = JointPersistentBethe._formulation_metadata(
        JointPersistentBethe.Options(;
            check_rule=parameters.check_rule,
            factor_counting_weight=parameters.factor_counting_weight,
            message_retention=parameters.message_retention,
            channel_extrinsic_scale=parameters.channel_extrinsic_scale,
            channel_llr_scale=parameters.channel_llr_scale,
            normalized_minsum_alpha=parameters.normalized_minsum_alpha,
            variance_weight=parameters.variance_weight,
            channel_mode=parameters.channel_mode))
    gate_result_property(trace, (:formulation,)) === formulation.formulation ||
        error("joint solver trace reports the wrong formulation")
    gate_result_property(trace, (:unified_free_energy_consistent,)) ===
        formulation.unified_free_energy_consistent || error(
        "joint solver trace reports the wrong free-energy consistency status")
    gate_result_property(trace, (:factor_counting_weight,)) ==
        parameters.factor_counting_weight || error(
        "joint solver outer trace reports the wrong factor counting weight")
    gate_result_property(trace, (:channel_llr_scale,)) ==
        parameters.channel_llr_scale || error(
        "joint solver outer trace reports the wrong channel LLR scale")
    gate_result_property(trace, (:normalized_minsum_alpha,)) ==
        parameters.normalized_minsum_alpha || error(
        "joint solver outer trace reports the wrong normalized-min-sum scale")
    gate_result_property(trace, (:variance_weight,)) ==
        parameters.variance_weight || error(
        "joint solver outer trace reports the wrong variance weight")
    gate_result_property(trace, (:channel_mode,)) === parameters.channel_mode ||
        error("joint solver outer trace reports the wrong channel mode")
    expected_messages = formulation.message_passing
    gate_result_property(trace, (:message_passing,)) === expected_messages ||
        error("joint solver trace reports the wrong persistent-message rule")
    gate_result_property(trace, (:bp_free,)) === false ||
        error("joint solver must not claim to be BP-free")
    gate_result_property(trace, (:external_bp_calls,)) == 0 ||
        error("joint solver called the external BP entry point")
    gate_result_property(trace, (:terminal_bp_calls,)) == 0 ||
        error("joint solver called terminal BP")
    gate_result_property(trace, (:decoder_vjp_calls,)) == 0 ||
        error("joint solver differentiated through the decoder")
    gate_result_property(trace, (:polynomial_bit_gradient_calls,)) == 0 ||
        error("joint solver used the polynomial bit gradient")
    gate_result_property(trace, (:fallback_used,)) === false ||
        error("joint solver used a fallback")
    gate_result_property(trace, (:output_source,)) ===
        :persistent_belief_posterior ||
        error("joint solver returned an unexpected output source")
    if gate_uses_r2_v1(parameters)
        gate_result_property(trace, (:decoding_route,)) === :persistent_edges ||
            error("frozen profile did not use the public persistent-edge route")
        gate_result_property(trace, (:profile,)) === :r2_v1 ||
            error("frozen profile trace did not identify R2-V1")
        expected_profile = JointPersistentBethe._r2_v1_trace_parameters(
            JointPersistentBethe._PERSISTENT_EDGE_R2_V1_PROFILE)
        gate_result_property(trace, (:profile_parameters,)) == expected_profile ||
            error("frozen profile trace parameters changed")
    end
    gate_result_property(trace, (:channel_update_interval,)) ==
        parameters.channel_update_interval || error(
        "joint solver outer trace reports the wrong channel update interval")
    expected_schedule = gate_expected_schedule(
        parameters.channel_update_interval, parameters.channel_mode)
    gate_result_property(trace, (:schedule,)) === expected_schedule ||
        error("joint solver outer trace reports the wrong schedule")
    selected = gate_result_property(trace, (:selected_solver_trace,))
    gate_result_property(selected, (:persistent_messages,)) === true ||
        error("joint solver did not retain persistent messages")
    gate_result_property(selected, (:message_state_initializations,)) == 1 ||
        error("joint solver initialized its message state more than once")
    gate_result_property(selected, (:message_state_resets,)) == 0 ||
        error("joint solver reset its persistent message state")
    gate_result_property(selected, (:terminal_message_sweeps,)) == 0 ||
        error("joint solver appended terminal message sweeps")
    gate_result_property(selected, (:no_decoder_entrypoint,)) === true ||
        error("joint solver used a decoder entry point")
    gate_result_property(selected, (:no_decoder_vjp,)) === true ||
        error("joint solver used a decoder VJP")
    gate_result_property(selected, (:no_terminal_sweeps,)) === true ||
        error("joint solver appended terminal message sweeps")
    gate_result_property(selected, (:no_polynomial_bit_gradient,)) === true ||
        error("joint solver used the polynomial bit gradient internally")
    gate_result_property(selected, (:include_variance,)) ===
        parameters.include_variance ||
        error("joint solver variance setting differs from the requested setting")
    gate_result_property(selected, (:message_retention,)) ==
        parameters.message_retention ||
        error("joint solver message retention differs from the requested setting")
    gate_result_property(selected, (:factor_counting_weight,)) ==
        parameters.factor_counting_weight || error(
        "joint solver factor counting weight differs from the requested setting")
    gate_result_property(selected, (:channel_llr_scale,)) ==
        parameters.channel_llr_scale || error(
        "joint solver channel LLR scale differs from the requested setting")
    gate_result_property(selected, (:normalized_minsum_alpha,)) ==
        parameters.normalized_minsum_alpha || error(
        "joint solver normalized-min-sum scale differs from the requested setting")
    gate_result_property(selected, (:variance_weight,)) ==
        parameters.variance_weight || error(
        "joint solver variance weight differs from the requested setting")
    gate_result_property(selected, (:channel_mode,)) === parameters.channel_mode ||
        error("joint solver channel mode differs from the requested setting")
    gate_result_property(selected, (:formulation,)) === formulation.formulation ||
        error("joint solver inner trace reports the wrong formulation")
    gate_result_property(selected, (:unified_free_energy_consistent,)) ===
        formulation.unified_free_energy_consistent || error(
        "joint solver inner trace reports the wrong free-energy consistency status")
    gate_result_property(selected, (:belief_damping,)) ==
        parameters.belief_damping ||
        error("joint solver belief damping differs from the requested setting")
    gate_result_property(selected, (:channel_extrinsic_scale,)) ==
        parameters.channel_extrinsic_scale ||
        error("joint solver channel extrinsic scale differs from the requested setting")
    gate_result_property(selected, (:channel_step_size,)) ==
        parameters.channel_step_size ||
        error("joint solver channel step size differs from the requested setting")
    gate_result_property(selected, (:channel_update_interval,)) ==
        parameters.channel_update_interval || error(
        "joint solver channel update interval differs from the requested setting")
    gate_result_property(selected, (:schedule,)) === expected_schedule ||
        error("joint solver trace reports the wrong schedule")
    gate_result_property(selected, (:requested_iterations,)) ==
        parameters.joint_iterations ||
        error("joint solver iteration budget differs from the requested budget")
    sweeps = gate_result_property(selected, (:message_sweeps,))
    1 <= sweeps <= parameters.joint_iterations ||
        error("joint solver message-sweep count is out of range")
    gate_result_property(selected, (:likelihood_rebases,)) == sweeps ||
        error("joint solver did not rebase its persistent messages once per sweep")
    refresh_history = gate_result_property(
        selected, (:channel_likelihood_refresh_history,))
    length(refresh_history) == sweeps ||
        error("joint solver omitted its per-sweep likelihood refresh schedule")
    expected_refreshes = parameters.channel_mode === :frozen_likelihood ?
        falses(sweeps) : trues(sweeps)
    refresh_history == expected_refreshes || error(
        "joint solver likelihood refresh history differs from its channel mode")
    attempted_history = gate_result_property(
        selected, (:channel_update_attempted_history,))
    length(attempted_history) == sweeps ||
        error("joint solver omitted its per-sweep channel update schedule")
    expected_attempts = parameters.channel_mode === :gradient ?
        [iteration % parameters.channel_update_interval == 0
         for iteration in 1:sweeps] : falses(sweeps)
    attempted_history == expected_attempts ||
        error("joint solver channel update history differs from the requested schedule")
    gate_result_property(selected, (:channel_updates_attempted,)) ==
        count(identity, expected_attempts) ||
        error("joint solver channel update attempt count is inconsistent")
    accepted_history = gate_result_property(selected, (:channel_steps_accepted,))
    length(accepted_history) == sweeps ||
        error("joint solver omitted its per-sweep channel acceptance history")
    all(!accepted || attempted for (accepted, attempted) in
        zip(accepted_history, attempted_history)) ||
        error("joint solver accepted an unscheduled channel update")
    step_sizes = gate_result_property(selected, (:channel_step_sizes,))
    objective_before = gate_result_property(selected, (:objective_before_channel,))
    objective_after = gate_result_property(selected, (:objective_after_channel,))
    all(attempted || (step_sizes[index] == 0 &&
                      objective_before[index] == objective_after[index])
        for (index, attempted) in enumerate(attempted_history)) ||
        error("joint solver changed the channel trace on a skipped update")
    length(gate_result_property(selected, (:edge_fixed_point_rms_history,))) == sweeps ||
        error("joint solver omitted its per-sweep edge residuals")
    nothing
end

function joint_gate_decode(receiver, bits, waveform, settings, parameters)
    working = copy(waveform)
    options = JointPersistentBethe.Options(
        iterations=parameters.joint_iterations,
        message_damping=parameters.message_damping,
        message_retention=parameters.message_retention,
        factor_counting_weight=parameters.factor_counting_weight,
        belief_damping=parameters.belief_damping,
        channel_extrinsic_scale=parameters.channel_extrinsic_scale,
        channel_step_size=parameters.channel_step_size,
        channel_update_interval=parameters.channel_update_interval,
        temperature=parameters.temperature,
        channel_llr_scale=parameters.channel_llr_scale,
        normalized_minsum_alpha=parameters.normalized_minsum_alpha,
        variance_weight=parameters.variance_weight,
        channel_mode=parameters.channel_mode,
        check_rule=parameters.check_rule,
        include_variance=parameters.include_variance)
    production_route = gate_uses_r2_v1(parameters)
    timed = if production_route
        @timed JadeJcade.demodulate(
            receiver, length(bits), working, settings.fc, settings.fs)
    else
        @timed JointPersistentBethe.demodulate(
            receiver, length(bits), working, settings.fc, settings.fs;
            options)
    end
    working == waveform || error("joint solver modified its input waveform")
    metrics, cfo, trace = if production_route
        values = timed.value
        length(values) == 2 || error(
            "public persistent-edge route returned the wrong result shape")
        values[1], values[2], only(JadeJcade.receiver_trace(receiver))
    else
        unpack_gate_result(timed.value)
    end
    audit_joint_gate_trace(trace, parameters)
    metrics isa AbstractVector || error("joint solver metrics are not a vector")
    length(metrics) == length(bits) || error(
        "joint solver returned $(length(metrics)) metrics for $(length(bits)) bits")
    all(isfinite, metrics) && isfinite(cfo) ||
        error("joint solver returned nonfinite output")
    decoded = metrics .> 0
    errors = count(decoded .!= bits)
    syndrome_raw = gate_trace_property(
        trace, (:output_syndrome, :selected_syndrome, :syndrome,
                :decoder_syndrome))
    crc_raw = gate_trace_property(
        trace, (:crc_valid, :output_crc_valid, :selected_crc_valid))
    known_raw = gate_trace_property(
        trace, (:known_bits_valid, :selected_known_bits_valid,
                :fixed_bits_valid, :pilots_valid))
    codeword_raw = gate_trace_property(
        trace, (:codeword_valid, :output_codeword_valid))
    syndrome = syndrome_raw === nothing ? nothing : Int(syndrome_raw)
    crc_valid = crc_raw === nothing ? nothing : Bool(crc_raw)
    known_bits_valid = known_raw === nothing ? nothing : Bool(known_raw)
    codeword_valid = if codeword_raw !== nothing
        Bool(codeword_raw)
    elseif syndrome !== nothing && known_bits_valid !== nothing
        syndrome == 0 && known_bits_valid
    else
        nothing
    end
    strict_accepted = errors == 0 && syndrome == 0 && crc_valid === true &&
        known_bits_valid === true && codeword_valid === true
    (; decoded, errors, crc_valid, syndrome, codeword_valid, known_bits_valid,
       trace, cfo=Float64(cfo), seconds=timed.time,
       allocated_bytes=timed.bytes, strict_accepted)
end

function jade_gate_decode(receiver, bits, waveform, settings)
    outcome = degree_decode("jade_bp", receiver, bits, waveform, settings)
    (; outcome.decoded, outcome.errors, outcome.crc_valid, outcome.syndrome,
       outcome.codeword_valid, outcome.known_bits_valid, outcome.trace,
       outcome.cfo, outcome.seconds, outcome.allocated_bytes,
       outcome.strict_accepted)
end

function gate_aggregate(rows, receiver_names)
    result = NamedTuple[]
    for snr in sort(unique(row.snr_db for row in rows)), receiver in receiver_names
        group = filter(row -> row.snr_db == snr && row.receiver == receiver, rows)
        isempty(group) && continue
        decoded_bits = sum(row.decoded_bits for row in group)
        bit_errors = sum(row.bit_errors for row in group)
        times = [row.decode_seconds for row in group]
        allocations = [row.allocated_bytes for row in group]
        syndrome_observed = count(row.output_syndrome !== nothing for row in group)
        push!(result, (; check_degree=BETHE_CHECK_DEGREE,
            variable_degree=BETHE_VARIABLE_DEGREE, snr_db=snr, receiver,
            frames=length(group), bit_errors, decoded_bits,
            payload_ber=bit_errors / decoded_bits,
            exact_frames=count(row.frame_success for row in group),
            packet_success_rate=count(row.frame_success for row in group) / length(group),
            crc_valid_frames=count(row.crc_valid === true for row in group),
            syndrome_observed_frames=syndrome_observed,
            syndrome_valid_frames=count(row.output_syndrome == 0 for row in group),
            strict_accepted_frames=count(row.strict_accepted for row in group),
            strict_packet_success_rate=count(row.strict_accepted for row in group) /
                length(group),
            decode_seconds_mean=mean(times), decode_seconds_median=median(times),
            allocated_bytes_mean=mean(allocations),
            allocated_bytes_median=median(allocations)))
    end
    result
end

function run_joint_persistent_bethe_gate(
        config_path, data_dir, output_path;
        frames=BETHE_DEFAULT_FRAMES, snrs=BETHE_DEFAULT_SNRS,
        frame_shard=(1, 1), capture_id=1, hydrophone=1,
        joint_iterations=80, message_damping=1.0,
        message_retention=0.9,
        factor_counting_weight=1.0,
        belief_damping=1.0, channel_extrinsic_scale=0.5,
        channel_step_size=0.1, channel_update_interval=2,
        temperature=1.0, channel_llr_scale=1.0,
        normalized_minsum_alpha=0.8, variance_weight=1.0,
        channel_mode=:gradient, check_rule=:normalized_min_sum,
        include_variance=true)
    expected_julia = VersionNumber(PLAN["julia_version"])
    VERSION == expected_julia || error(
        "joint persistent-message gate requires Julia $expected_julia, found $VERSION")
    Threads.nthreads() == 1 ||
        error("joint persistent-message gate requires one Julia thread")
    capture_id in (1, 2, 3, 4) ||
        error("capture must be 1, 2, 3 or 4")
    hydrophone in (1, 2, 3) ||
        error("hydrophone must be 1, 2 or 3")
    BLAS.set_num_threads(1)
    FFTW.set_num_threads(1)
    runtime_root = realpath(dirname(dirname(pathof(JadeJcade))))
    runtime_root == realpath(REPOSITORY_ROOT) || error(
        "loaded JadeJcade from $runtime_root, expected $(realpath(REPOSITORY_ROOT))")
    joint_iterations > 0 || error("joint iterations must be positive")
    0 < message_damping <= 1 || error("message damping must be in (0,1]")
    0 < message_retention <= 1 || error("message retention must be in (0,1]")
    isfinite(factor_counting_weight) && 0 < factor_counting_weight <= 1 ||
        error("factor counting weight must be in (0,1]")
    0 < belief_damping <= 1 || error("belief damping must be in (0,1]")
    0 <= channel_extrinsic_scale <= 1 ||
        error("channel extrinsic scale must be in [0,1]")
    channel_step_size > 0 || error("channel step size must be positive")
    channel_update_interval isa Integer && channel_update_interval > 0 || error(
        "channel update interval must be a positive integer")
    temperature > 0 || error("temperature must be positive")
    isfinite(channel_llr_scale) && channel_llr_scale > 0 ||
        error("channel LLR scale must be finite and positive")
    isfinite(normalized_minsum_alpha) && normalized_minsum_alpha > 0 ||
        error("normalized-min-sum scale must be finite and positive")
    isfinite(variance_weight) && variance_weight >= 0 ||
        error("variance weight must be finite and nonnegative")
    channel_mode = gate_parse_channel_mode(String(channel_mode))
    check_rule = gate_parse_rule(String(check_rule))

    sonique_value = get(ENV, "SONIQUE_ROOT", "")
    isempty(sonique_value) && error("set SONIQUE_ROOT to the pinned Sonique checkout")
    sonique_root = abspath(sonique_value)
    sonique_commit = require_clean_revision(
        sonique_root, EXPECTED_SONIQUE; label="Sonique")
    expected_base = strip(get(ENV, "JADEJCADE_SOURCE_BASE", ""))
    repository_head = require_clean_revision(
        REPOSITORY_ROOT; label="JadeJcade")
    isempty(expected_base) || repository_head == expected_base || error(
        "source base differs from JADEJCADE_SOURCE_BASE=$expected_base")
    paper = load_paper_support(sonique_root)
    Base.invokelatest(run_joint_persistent_bethe_gate_loaded,
        config_path, data_dir, output_path, paper, sonique_root, sonique_commit;
        frames, snrs, frame_shard, capture_id, hydrophone,
        joint_iterations, message_damping,
        message_retention, factor_counting_weight,
        belief_damping, channel_extrinsic_scale, channel_step_size,
        channel_update_interval,
        temperature, channel_llr_scale, normalized_minsum_alpha,
        variance_weight, channel_mode, check_rule, include_variance)
end

function run_joint_persistent_bethe_gate_loaded(
        config_path, data_dir, output_path, paper, sonique_root, sonique_commit;
        frames, snrs, frame_shard, capture_id, hydrophone,
        joint_iterations, message_damping,
        message_retention, factor_counting_weight,
        belief_damping, channel_extrinsic_scale, channel_step_size,
        channel_update_interval,
        temperature, channel_llr_scale, normalized_minsum_alpha,
        variance_weight, channel_mode, check_rule, include_variance)
    support, lfm = paper.support, paper.lfm
    config_path = abspath(config_path)
    settings = support.read_configuration(config_path)
    check_geometry(settings)
    basename(config_path) == "n1024-p05.toml" ||
        error("gate is fixed to n1024-p05")
    support.sha_file(config_path) == EXPECTED_CONFIG_SHA256 ||
        error("configuration hash changed")
    settings.nbits == 2024 || error("payload size changed")
    capture_id in (1, 2, 3, 4) ||
        error("capture must be 1, 2, 3 or 4")
    hydrophone in (1, 2, 3) ||
        error("hydrophone must be 1, 2 or 3")
    capture_entry = selected_capture(data_dir, capture_id, support)
    capture_id != 1 || capture_entry.sha256 == EXPECTED_CAPTURE_SHA256 ||
        error("wrong Red-1 capture")

    requested_frames = sort!(unique(Int.(collect(frames))))
    requested_snrs = sort!(unique(Float64.(collect(snrs))))
    !isempty(requested_frames) && all(in(BETHE_ALLOWED_FRAMES), requested_frames) ||
        error("frames must be a nonempty subset of 1:47")
    !isempty(requested_snrs) && all(in(BETHE_ALLOWED_SNRS), requested_snrs) ||
        error("SNRs must be a nonempty subset of 0:2:18")
    shard_index, shard_count = frame_shard
    1 <= shard_index <= shard_count || error("invalid frame shard")
    shard_frames = requested_frames[shard_index:shard_count:end]
    !isempty(shard_frames) || error("frame shard is empty")

    parameters = (; joint_iterations=Int(joint_iterations),
        message_damping=Float64(message_damping),
        message_retention=Float64(message_retention),
        factor_counting_weight=Float64(factor_counting_weight),
        belief_damping=Float64(belief_damping),
        channel_extrinsic_scale=Float64(channel_extrinsic_scale),
        channel_step_size=Float64(channel_step_size),
        channel_update_interval=Int(channel_update_interval),
        temperature=Float64(temperature),
        channel_llr_scale=Float64(channel_llr_scale),
        normalized_minsum_alpha=Float64(normalized_minsum_alpha),
        variance_weight=Float64(variance_weight),
        channel_mode,
        check_rule, include_variance=Bool(include_variance))
    production_route = gate_uses_r2_v1(parameters)
    joint_label = gate_receiver_label(
        check_rule, channel_mode, parameters.channel_llr_scale,
        parameters.normalized_minsum_alpha, parameters.variance_weight)
    receiver_names = ("jade_bp", joint_label)
    source = gate_source_state(support)
    receivers = build_gate_receivers(settings, production_route)
    jade, joint = receivers.jade, receivers.joint
    graph = graph_evidence(jade, support, BETHE_CHECK_DEGREE)
    graph_evidence(joint, support, BETHE_CHECK_DEGREE) == graph ||
        error("paired graph evidence differs")
    jade_layout = layout_evidence(jade, settings.fs, support)
    joint_layout = layout_evidence(joint, settings.fs, support)
    jade_layout == joint_layout || error("paired bit layouts differ")
    physical_layout = physical_layout_evidence(jade, settings.fs, support)

    lfm_config = settings.config["lfm"]
    geometry = lfm.Geometry(fs=settings.fs,
        chirp_samples=Int(lfm_config["chirp_samples"]),
        guard_samples=Int(lfm_config["guard_samples"]),
        bandwidth=Float64(lfm_config["bandwidth_fraction"]))
    pilot_guard = acquisition_guard(jade, settings, lfm)
    warmup_seed = settings.seed + 27_404
    warm_bits = rand(MersenneTwister(warmup_seed), Bool, settings.nbits)
    warm_payload = JadeJcade.modulate(jade, warm_bits, settings.fc, settings.fs)
    JadeJcade.modulate(joint, warm_bits, settings.fc, settings.fs) == warm_payload ||
        error("paired receivers changed the clean transmitted waveform")
    length(warm_payload) == 9_600 || error("modem waveform length changed")
    warm_tx = lfm.wrap(warm_payload, geometry)
    warm = lfm.acquire([zeros(ComplexF64, 40); warm_tx;
        zeros(ComplexF64, 256)], geometry; fc=settings.fc, pilot_guard)
    warm.diagnostics.acquired || error("clean two-LFM acquisition failed")
    jade_warm = jade_gate_decode(jade, warm_bits, warm.waveform, settings)
    jade_warm.errors == 0 && jade_warm.strict_accepted ||
        error("JADE clean roundtrip failed")
    joint_warm = joint_gate_decode(
        joint, warm_bits, warm.waveform, settings, parameters)
    joint_warm.errors == 0 && joint_warm.strict_accepted || error(
        "joint persistent-message clean roundtrip failed: " *
        "errors=$(joint_warm.errors), strict=$(joint_warm.strict_accepted)")

    data = support.capture_data(capture_entry.path)
    capture = support.capture_from_dict(
        data; receiver=hydrophone, name="red_$(capture_id)")
    channel_samples = length(support.channel_input(warm_tx, capture.fs, settings.fs))
    schedule = support.snapshots(capture, channel_samples, settings.frames)
    contexts = NamedTuple[]
    for frame in shard_frames
        payload_seed = gate_payload_seed(settings.seed, capture_id, frame)
        noise_seed = gate_noise_seed(
            settings.seed, capture_id, hydrophone, frame)
        bits = rand(MersenneTwister(payload_seed), Bool, settings.nbits)
        payload = JadeJcade.modulate(jade, bits, settings.fc, settings.fs)
        JadeJcade.modulate(joint, bits, settings.fc, settings.fs) == payload ||
            error("paired receivers changed the waveform on frame $frame")
        transmitted = lfm.wrap(payload, geometry)
        channel_input = support.channel_input(transmitted, capture.fs, settings.fs)
        guarded = support.apply_capture(
            capture, channel_input; snapshot=schedule.starts[frame])
        replayed = support.modem_output(guarded, capture.fs, settings.fs)
        reference_power = mean(abs2, replayed)
        isfinite(reference_power) && reference_power > 0 ||
            error("invalid replay power")
        unit_noise = randn(MersenneTwister(noise_seed), ComplexF64,
                           length(replayed))
        push!(contexts, (; frame, payload_seed, noise_seed, bits,
            transmitted, replayed, reference_power, unit_noise,
            payload_sha256=support.sha_payload(bits),
            transmitted_sha256=support.sha_signal(transmitted),
            replayed_sha256=support.sha_signal(replayed)))
    end

    output = make_output(output_path, (REPOSITORY_ROOT, sonique_root))
    support.archive_files(output, source.files)
    environment = support.environment_evidence()
    support.archive_files(output, environment.files)
    cp(config_path, joinpath(output, "config.toml"))
    manifest = (; schema_version=1,
        study="joint-persistent-message-bethe-gate-red$(capture_id)-" *
            "h$(hydrophone)-dc4-dv3",
        created_utc=string(now(UTC)), source,
        paper_source_commit=sonique_commit, input=capture_entry,
        base_configuration=basename(config_path),
        base_configuration_sha256=support.sha_file(config_path),
        matrix=(; check_degree=BETHE_CHECK_DEGREE,
            variable_degree=BETHE_VARIABLE_DEGREE,
            capture=capture_id, hydrophone,
            frames=shard_frames, population_frames=requested_frames,
            snr_db=requested_snrs, receivers=collect(receiver_names),
            expected_rows=length(shard_frames) * length(requested_snrs) * 2,
            frame_shard=(; index=shard_index, count=shard_count),
            payload_bits=settings.nbits),
        solver=(; parameters...,
            decoding_route=production_route ? :persistent_edges :
                :experimental_custom_candidate,
            profile=production_route ? :r2_v1 : :custom), graph,
        trace_audit=production_route ?
            gate_trace_audit_contract(parameters) : nothing,
        receiver_profiles=(; jade_bp=receiver_profile(jade),
            joint_physical_profile=receiver_profile(joint)),
        frame_layout=jade_layout, physical_layout,
        replay=(; channel="Red measured replay", capture_fs=capture.fs,
            modem_fs=settings.fs, carrier_frequency_hz=settings.fc,
            schedule_starts=schedule.starts,
            paired_received_waveform=true, shared_unit_noise_across_snr=true,
            same_process_timing=true, compilation_warmup="clean two-LFM frame",
            execution_order="alternated by frame and SNR"),
        seeds=(; warmup=warmup_seed,
            payload="seed + 100000 * capture + frame",
            noise="seed + 10000000 + 100000 * capture + " *
                "1000 * hydrophone + frame"),
        runtime=(; julia_version=string(VERSION),
            julia_executable=joinpath(Sys.BINDIR, Base.julia_exename()),
            active_project=Base.active_project(), julia_threads=Threads.nthreads()),
        environment, command=copy(ARGS))
    manifest_path = joinpath(output, "manifest.json")
    support.write_json(manifest_path, manifest)

    columns = (
        :check_degree, :variable_degree, :configuration, :capture, :hydrophone,
        :snr_db, :frame, :receiver, :snapshot, :payload_seed, :noise_seed,
        :payload_bits, :payload_sha256, :transmitted_sha256, :replayed_sha256,
        :noise_sha256, :received_sha256, :corrected_sha256, :transmit_samples,
        :transmit_seconds, :received_samples, :reference_power, :noise_power,
        :acquired, :timing_samples, :time_scale, :frequency_offset_hz,
        :selected_candidate_id, :data_pilots_used, :status, :bit_errors,
        :decoded_bits, :frame_success, :crc_valid, :syndrome_valid,
        :output_syndrome, :codeword_valid, :known_bits_valid,
        :strict_accepted, :decode_seconds, :allocated_bytes, :cfo,
        :decoder_trace, :decoder_trace_sha256, :lfm_trace,
        :lfm_trace_sha256, :error)
    rows = NamedTuple[]
    frames_path = joinpath(output, "frames.csv")
    expected = manifest.matrix.expected_rows
    open(frames_path, "w") do io
        support.write_row(io, columns)
        for snr in requested_snrs, context in contexts
            noise_power = context.reference_power / 10^(snr / 10)
            noise = sqrt(noise_power) .* context.unit_noise
            received = context.replayed + noise
            acquired = lfm.acquire(received, geometry; fc=settings.fc, pilot_guard)
            acquired.diagnostics.acquired || error(
                "two-LFM acquisition failed on frame $(context.frame), SNR $snr")
            lfm_trace = "traces/f$(context.frame)_s$(Int(snr))_lfm.json"
            support.write_json(joinpath(output, lfm_trace), acquired.diagnostics)
            common = (; check_degree=BETHE_CHECK_DEGREE,
                variable_degree=BETHE_VARIABLE_DEGREE,
                configuration="n1024-p05", capture=capture_id, hydrophone,
                snr_db=snr, frame=context.frame,
                snapshot=schedule.starts[context.frame],
                payload_seed=context.payload_seed, noise_seed=context.noise_seed,
                payload_bits=settings.nbits,
                payload_sha256=context.payload_sha256,
                transmitted_sha256=context.transmitted_sha256,
                replayed_sha256=context.replayed_sha256,
                noise_sha256=support.sha_signal(noise),
                received_sha256=support.sha_signal(received),
                corrected_sha256=support.sha_signal(acquired.waveform),
                transmit_samples=length(context.transmitted),
                transmit_seconds=length(context.transmitted) / settings.fs,
                received_samples=length(received),
                reference_power=context.reference_power, noise_power,
                acquired=true,
                timing_samples=property_or(acquired.diagnostics, :timing_samples),
                time_scale=property_or(acquired.diagnostics, :time_scale),
                frequency_offset_hz=property_or(
                    acquired.diagnostics, :frequency_offset_hz),
                selected_candidate_id=property_or(
                    acquired.diagnostics, :selected_candidate_id),
                data_pilots_used=property_or(
                    acquired.diagnostics, :data_pilots_used, false))
            joint_first = isodd(context.frame + Int(snr / 2))
            order = joint_first ? (joint_label, "jade_bp") : ("jade_bp", joint_label)
            outcomes = Dict{String,Any}()
            for name in order
                outcomes[name] = name == "jade_bp" ?
                    jade_gate_decode(jade, context.bits, acquired.waveform, settings) :
                    joint_gate_decode(
                        joint, context.bits, acquired.waveform, settings, parameters)
            end
            for name in receiver_names
                outcome = outcomes[name]
                trace_path = "traces/f$(context.frame)_s$(Int(snr))_$(name).json"
                trace_payload = name == "jade_bp" ? outcome.trace :
                    (; receiver=name, solver=parameters, solver_trace=outcome.trace)
                support.write_json(joinpath(output, trace_path), trace_payload)
                row = (; common..., receiver=name, status="decoded",
                    bit_errors=outcome.errors, decoded_bits=length(context.bits),
                    frame_success=outcome.errors == 0,
                    crc_valid=outcome.crc_valid,
                    syndrome_valid=outcome.syndrome == 0,
                    output_syndrome=outcome.syndrome,
                    codeword_valid=outcome.codeword_valid,
                    known_bits_valid=outcome.known_bits_valid,
                    strict_accepted=outcome.strict_accepted,
                    decode_seconds=outcome.seconds,
                    allocated_bytes=outcome.allocated_bytes,
                    cfo=outcome.cfo, decoder_trace=trace_path,
                    decoder_trace_sha256=support.sha_file(
                        joinpath(output, trace_path)), lfm_trace,
                    lfm_trace_sha256=support.sha_file(joinpath(output, lfm_trace)),
                    error="")
                support.write_row(io,
                    Tuple(getproperty(row, column) for column in columns))
                push!(rows, row)
            end
            println("dc=4,dv=3 frame=$(context.frame) SNR=$(Int(snr)) dB; " *
                    "$(length(rows))/$expected rows")
            flush(stdout)
        end
    end
    length(rows) == expected || error("incomplete joint persistent-message gate")
    aggregates = gate_aggregate(rows, receiver_names)
    aggregate_path = joinpath(output, "aggregate.csv")
    open(aggregate_path, "w") do io
        support.write_row(io, keys(first(aggregates)))
        foreach(row -> support.write_row(io, values(row)), aggregates)
    end

    final_source = gate_source_state(support)
    final_source == source || error("numerical source changed during the run")
    require_clean_revision(sonique_root, sonique_commit; label="Sonique")
    support.sha_file(config_path) == EXPECTED_CONFIG_SHA256 ||
        error("configuration changed during the run")
    support.sha_file(capture_entry.path) == capture_entry.sha256 ||
        error("capture changed during the run")
    completion = (; status="complete", finished_utc=string(now(UTC)),
        rows=length(rows), aggregate_rows=length(aggregates),
        frames=shard_frames, snr_db=requested_snrs, solver=manifest.solver,
        capture=capture_id, hydrophone,
        trace_audit=(; passed=true,
            receiver=joint_label,
            audited_rows=length(shard_frames) * length(requested_snrs),
            warmup_invocations=1,
            contract=manifest.trace_audit),
        graph_sha256=graph.parity_sha256,
        manifest_sha256=support.sha_file(manifest_path),
        frames_sha256=support.sha_file(frames_path),
        aggregate_sha256=support.sha_file(aggregate_path), source=final_source)
    support.write_json(joinpath(output, "completion.json"), completion)
    println("Completed joint persistent-message gate: $output")
    output
end

function parse_joint_persistent_bethe_gate_args(args)
    args in (["--help"], ["-h"]) && return (; help=true)
    values = String[]
    frames = copy(BETHE_DEFAULT_FRAMES)
    snrs = copy(BETHE_DEFAULT_SNRS)
    frame_shard = (1, 1)
    capture_id = 1
    hydrophone = 1
    joint_iterations = 80
    message_damping = 1.0
    message_retention = 0.9
    factor_counting_weight = 1.0
    belief_damping = 1.0
    channel_extrinsic_scale = 0.5
    channel_step_size = 0.1
    channel_update_interval = 2
    temperature = 1.0
    channel_llr_scale = 1.0
    normalized_minsum_alpha = 0.8
    variance_weight = 1.0
    channel_mode = :gradient
    check_rule = :normalized_min_sum
    include_variance = true
    index = 1
    while index <= length(args)
        argument = args[index]
        if argument == "--frames"
            index < length(args) || error("--frames requires a comma-separated list")
            frames = parse.(Int, split(args[index + 1], ','))
            index += 2
        elseif argument == "--snrs"
            index < length(args) || error("--snrs requires a comma-separated list")
            snrs = parse.(Float64, split(args[index + 1], ','))
            index += 2
        elseif argument == "--frame-shard"
            index < length(args) || error("--frame-shard requires INDEX/COUNT")
            parts = split(args[index + 1], '/')
            length(parts) == 2 || error("--frame-shard requires INDEX/COUNT")
            frame_shard = (parse(Int, parts[1]), parse(Int, parts[2]))
            index += 2
        elseif argument == "--capture"
            index < length(args) || error("--capture requires a value")
            capture_id = parse(Int, args[index + 1])
            index += 2
        elseif argument == "--hydrophone"
            index < length(args) || error("--hydrophone requires a value")
            hydrophone = parse(Int, args[index + 1])
            index += 2
        elseif argument == "--joint-iterations"
            index < length(args) || error("--joint-iterations requires a value")
            joint_iterations = parse(Int, args[index + 1])
            index += 2
        elseif argument == "--message-damping"
            index < length(args) || error("--message-damping requires a value")
            message_damping = parse(Float64, args[index + 1])
            index += 2
        elseif argument == "--message-retention"
            index < length(args) || error("--message-retention requires a value")
            message_retention = parse(Float64, args[index + 1])
            index += 2
        elseif argument == "--factor-counting-weight"
            index < length(args) ||
                error("--factor-counting-weight requires a value")
            factor_counting_weight = parse(Float64, args[index + 1])
            index += 2
        elseif argument == "--belief-damping"
            index < length(args) || error("--belief-damping requires a value")
            belief_damping = parse(Float64, args[index + 1])
            index += 2
        elseif argument == "--channel-extrinsic-scale"
            index < length(args) ||
                error("--channel-extrinsic-scale requires a value")
            channel_extrinsic_scale = parse(Float64, args[index + 1])
            index += 2
        elseif argument == "--channel-step-size"
            index < length(args) || error("--channel-step-size requires a value")
            channel_step_size = parse(Float64, args[index + 1])
            index += 2
        elseif argument == "--channel-update-interval"
            index < length(args) ||
                error("--channel-update-interval requires a value")
            channel_update_interval = parse(Int, args[index + 1])
            index += 2
        elseif argument == "--temperature"
            index < length(args) || error("--temperature requires a value")
            temperature = parse(Float64, args[index + 1])
            index += 2
        elseif argument == "--channel-llr-scale"
            index < length(args) || error("--channel-llr-scale requires a value")
            channel_llr_scale = parse(Float64, args[index + 1])
            index += 2
        elseif argument == "--normalized-minsum-alpha"
            index < length(args) ||
                error("--normalized-minsum-alpha requires a value")
            normalized_minsum_alpha = parse(Float64, args[index + 1])
            index += 2
        elseif argument == "--variance-weight"
            index < length(args) || error("--variance-weight requires a value")
            variance_weight = parse(Float64, args[index + 1])
            index += 2
        elseif argument == "--channel-mode"
            index < length(args) || error("--channel-mode requires a value")
            channel_mode = gate_parse_channel_mode(args[index + 1])
            index += 2
        elseif argument == "--check-rule"
            index < length(args) || error("--check-rule requires a value")
            check_rule = gate_parse_rule(args[index + 1])
            index += 2
        elseif argument == "--include-variance"
            index < length(args) || error("--include-variance requires true or false")
            include_variance = gate_parse_bool(
                args[index + 1], "--include-variance")
            index += 2
        else
            push!(values, argument)
            index += 1
        end
    end
    length(values) == 3 || error(BETHE_USAGE)
    (; help=false, config=values[1], data_dir=values[2], output=values[3],
       frames, snrs, frame_shard, capture_id, hydrophone,
       joint_iterations, message_damping,
       message_retention, factor_counting_weight,
       belief_damping, channel_extrinsic_scale, channel_step_size,
       channel_update_interval,
       temperature, channel_llr_scale, normalized_minsum_alpha,
       variance_weight, channel_mode, check_rule, include_variance)
end

if abspath(PROGRAM_FILE) == @__FILE__
    parsed = parse_joint_persistent_bethe_gate_args(ARGS)
    if parsed.help
        println(BETHE_USAGE)
    else
        run_joint_persistent_bethe_gate(
            parsed.config, parsed.data_dir, parsed.output;
            frames=parsed.frames, snrs=parsed.snrs,
            frame_shard=parsed.frame_shard,
            capture_id=parsed.capture_id, hydrophone=parsed.hydrophone,
            joint_iterations=parsed.joint_iterations,
            message_damping=parsed.message_damping,
            message_retention=parsed.message_retention,
            factor_counting_weight=parsed.factor_counting_weight,
            belief_damping=parsed.belief_damping,
            channel_extrinsic_scale=parsed.channel_extrinsic_scale,
            channel_step_size=parsed.channel_step_size,
            channel_update_interval=parsed.channel_update_interval,
            temperature=parsed.temperature,
            channel_llr_scale=parsed.channel_llr_scale,
            normalized_minsum_alpha=parsed.normalized_minsum_alpha,
            variance_weight=parsed.variance_weight,
            channel_mode=parsed.channel_mode,
            check_rule=parsed.check_rule,
            include_variance=parsed.include_variance)
    end
end
