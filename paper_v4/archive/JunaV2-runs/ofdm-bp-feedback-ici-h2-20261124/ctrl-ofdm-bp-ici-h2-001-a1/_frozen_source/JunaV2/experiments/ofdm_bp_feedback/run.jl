#!/usr/bin/env julia

module OFDMBPFeedbackExperiment

using Dates, FFTW, LinearAlgebra, Random, SHA, Statistics

include(joinpath(@__DIR__, "..", "two_lfm", "red_replay_support.jl"))
include(joinpath(@__DIR__, "frozen_frontend_d48370c.jl"))

const R = RedReplaySupport
const M = R.M
const J = R.JunaCore.Juna

const ATTEMPT_ID = "CTRL-OFDM-BP-CE-001-R2"
const RECEIVERS = ("standard", "standard_bp32", "ofdm_bp_feedback")
const HASH_COLUMNS = ("payload_sha256", "transmitted_sha256", "replayed_sha256",
    "noise_sha256", "received_sha256", "corrected_sha256")
const BASE_SOURCE_COMMIT = "623428a3a9e0437c7e3db04f1ab3a27f34660aaf"
const BASE_CONFIGURATION_SHA256 = "d1478b68d08fb2468b8b748a9dedf092bb9b5ac629d9a83840eb03c604666bba"
const CORE_IMPLEMENTATION_SHA256 = "bf3ea731116c2ceafb382a362ec6aff880876f0eac58085c5552d34004b27707"
const COMMON_IMPLEMENTATION_SHA256 = "37f3a41ce7f50a0b3430e7384ce9f72f1e8dd3e34f8f0c6630dfcf195a9b1429"
const FROZEN_FRONTEND_COMMIT = "d48370cee7130ed0e4751d73d4bbc7048ddf5e86"
const FROZEN_FRONTEND_SHA256 = "d0a6ab51affe5c35731eeffc2a32dab46436f36597d94c9c1ab0f60d6d15d522"
const RED1_SHA256 = "09556b49e453a351f72b5c71435aab0048f68a80ab3b926ca4353dab47e89c45"
const HISTORICAL_FRAMES_SHA256 = "c8e8918a7859d028963949937725094eca13d1def7b81e1d9765e57610d93337"
const ANCHOR_SNR = 16.0
const ANCHOR_STANDARD_ERRORS = 643
const ANCHOR_STANDARD_EXACT = 28
const HISTORICAL_PLATFORM = "x86_64-w64-mingw32"
const HISTORICAL_GENERATOR_SHA256 = "2128f35b71453e87c10dca73b6cdb4617c60863b3679eda6b9267733dd3941ac"
const HISTORICAL_PARITY_SHA256 = "0cc00137e77c1ec49a0326128a0c1fa80ad711b5554c185f4ea0415c69ab69de"
const HISTORICAL_SYSTEMATIC_PERMUTATION_SHA256 = "bc55aa9410c582b60fbeee8d053e61a33f7349c316f985860b74058395773622"
const HISTORICAL_INVERSE_PERMUTATION_SHA256 = "b8bdcbfdb4e42bd001b7338cb933b23c23319bc113e7d17f2937921a12f379e3"
const HISTORICAL_PILOT_BIT_INDICES_SHA256 = "157cdb7f82e6713ce40f8848dbc5d6b3c3b646ec685685e710451341cfa6fcbd"
const HISTORICAL_CODEWORD_MASK_SHA256 = "a7b685ec2ea971e08289977b6d67396a2f8c133b4e1d25ea76e2985d0621f7a7"
const HISTORICAL_MESSAGE_MASK_SHA256 = "9a14dcc1104faef3e20d64a5246848e0674395057c91cf95fabe1f54810cd2be"
const PORTABILITY_PROBE_LINUX_SHA256 = "8cb4985bf9fb9559c3cc91d422e9544903f2fbfc909fc597bc99541b25ff5f0a"
const PORTABILITY_PROBE_WINDOWS_SHA256 = "c5e3474775f60a8ecf4afaa90049bb385e6be29ed81495b2118e6db9695d9701"
const REFERENCE_POWER_MAX_ULP = 2
const FROZEN_PARAMETERS = (; feedback_updates=3, bp_iterations=8,
    extrinsic_damping=0.5, channel_damping=0.5, smoothing_radius=16,
    anchor_weight=1.0, data_weight_caps=(0.25, 0.5, 1.0), extrinsic_clip=20.0)
const HISTORICAL_SNAPSHOT_STARTS = [1, 99, 196, 294, 391, 489, 586, 684, 781,
    879, 976, 1074, 1172, 1269, 1367, 1464, 1562, 1659, 1757, 1854, 1952,
    2049, 2147, 2244, 2342, 2440, 2537, 2635, 2732, 2830, 2927, 3025, 3122,
    3220, 3317, 3415, 3513, 3610, 3708, 3805, 3903, 4000, 4098, 4195, 4293,
    4390, 4488]

function positive_float_ulp_distance(a, b)
    x, y = Float64(a), Float64(b)
    isfinite(x) && isfinite(y) && x >= 0 && y >= 0 ||
        error("ULP comparison requires finite nonnegative values")
    Int(abs(Int128(reinterpret(UInt64, x)) - Int128(reinterpret(UInt64, y))))
end

function csv_fields(line::AbstractString)
    fields = String[]
    buffer = IOBuffer()
    quoted = false
    index = firstindex(line)
    while index <= lastindex(line)
        char = line[index]
        if char == '"'
            next_index = nextind(line, index)
            if quoted && next_index <= lastindex(line) && line[next_index] == '"'
                write(buffer, '"')
                index = next_index
            else
                quoted = !quoted
            end
        elseif char == ',' && !quoted
            push!(fields, String(take!(buffer)))
        else
            write(buffer, char)
        end
        index = nextind(line, index)
    end
    quoted && error("unterminated quoted CSV field")
    push!(fields, String(take!(buffer)))
    fields
end

function read_csv(path)
    lines = readlines(path)
    isempty(lines) && error("empty CSV file: $path")
    header = csv_fields(first(lines))
    length(unique(header)) == length(header) || error("duplicate CSV header in $path")
    [begin
        values = csv_fields(line)
        length(values) == length(header) || error("CSV field count differs in $path")
        Dict(zip(header, values))
    end for line in Iterators.drop(lines, 1) if !isempty(line)]
end

function parse_integer_selector(text::AbstractString)
    values = Int[]
    for token in split(text, ',')
        pieces = split(strip(token), ':')
        if length(pieces) == 1
            push!(values, parse(Int, pieces[1]))
        elseif length(pieces) == 2
            append!(values, parse(Int, pieces[1]):parse(Int, pieces[2]))
        elseif length(pieces) == 3
            append!(values, parse(Int, pieces[1]):parse(Int, pieces[2]):parse(Int, pieces[3]))
        else
            error("invalid integer selector: $token")
        end
    end
    !isempty(values) && allunique(values) || error("selector must contain distinct integers")
    values
end

function parse_snr_selector(text::AbstractString)
    values = Float64.(parse_integer_selector(text))
    all(isfinite, values) || error("SNR selector contains a non-finite value")
    values
end

function parse_arguments(args)
    length(args) >= 5 || error("usage: run.jl CONFIG DATA_DIR OUTPUT CAPTURE HYDROPHONE " *
        "--frames=1:47 --snrs=16 --receivers=standard,standard_bp32,ofdm_bp_feedback " *
        "--baseline-frames=FILE")
    config_path, data_dir, output = args[1:3]
    capture = parse(Int, args[4])
    hydrophone = parse(Int, args[5])
    options = Dict{String,String}()
    for argument in args[6:end]
        startswith(argument, "--") && occursin('=', argument) || error("invalid option $argument")
        key, value = split(argument, '='; limit=2)
        haskey(options, key) && error("duplicate option $key")
        options[key] = value
    end
    required = ("--frames", "--snrs", "--receivers", "--baseline-frames")
    all(haskey(options, key) for key in required) || error("missing one of $(join(required, ", "))")
    unknown = setdiff(keys(options), required)
    isempty(unknown) || error("unknown options: $(join(sort!(collect(unknown)), ", "))")
    frames = parse_integer_selector(options["--frames"])
    snrs = parse_snr_selector(options["--snrs"])
    receivers = Tuple(strip.(split(options["--receivers"], ',')))
    receivers == RECEIVERS || error("the frozen experiment requires receivers=$(join(RECEIVERS, ','))")
    (; config_path=abspath(config_path), data_dir=abspath(data_dir), output=abspath(output),
       capture, hydrophone, frames, snrs, receivers,
       baseline_frames=abspath(options["--baseline-frames"]))
end

function check_protocol(arguments, settings)
    arguments.capture == 1 && arguments.hydrophone == 2 ||
        error("the frozen protocol is Red 1, hydrophone 2")
    settings.configuration_sha256 == BASE_CONFIGURATION_SHA256 ||
        error("configuration differs from the frozen N1024 rate-1/4 5% pilot configuration")
    settings.frames == 47 || error("the frozen configuration must retain 47 frame positions")
    arguments.frames == collect(1:47) || error("the measured protocol requires all 47 frame positions")
    arguments.snrs == [ANCHOR_SNR] || error(
        "this phase is the 16 dB anchor only; the extension must import its authenticated rows")
    all(snr -> snr in settings.snrs, arguments.snrs) || error("selected SNR is outside the configuration")
    isfile(arguments.baseline_frames) || error("missing historical baseline: $(arguments.baseline_frames)")
    R.sha_file(arguments.baseline_frames) == HISTORICAL_FRAMES_SHA256 ||
        error("historical baseline CSV differs from the frozen reference")
    "anchor"
end

function baseline_rows(path, capture, hydrophone, frames, snrs)
    wanted_frames, wanted_snrs = Set(frames), Set(snrs)
    selected = Dict{Tuple{Int,Float64},Dict{String,String}}()
    for row in read_csv(path)
        get(row, "receiver", "") == "standard" || continue
        parse(Int, row["capture"]) == capture || continue
        parse(Int, row["hydrophone"]) == hydrophone || continue
        frame, snr = parse(Int, row["frame"]), parse(Float64, row["snr_db"])
        frame in wanted_frames && snr in wanted_snrs || continue
        key = (frame, snr)
        haskey(selected, key) && error("duplicate historical Standard row $key")
        selected[key] = row
    end
    expected = Set((frame, snr) for frame in frames for snr in snrs)
    Set(keys(selected)) == expected || error("historical Standard rows do not cover the selected matrix")
    selected
end

function make_receivers(settings)
    options = R.constructor_options(settings.modem)
    standard = R.JunaCore.JunaStandard.Modulation(; options...)
    standard_bp32 = R.JunaCore.JunaStandard.Modulation(; merge(options, Dict(:bp_iterations => 32))...)
    feedback = R.JunaCore.JunaStandard.Modulation(; merge(options, Dict(:bp_iterations => 8))...)
    all(receiver -> isvalid(receiver, settings.fc, settings.fs),
        (standard, standard_bp32, feedback)) || error("invalid receiver geometry")
    standard.bp_iterations == 8 && standard_bp32.bp_iterations == 32 && feedback.bp_iterations == 8 ||
        error("decoder budgets differ from the frozen protocol")
    (; standard, standard_bp32, feedback)
end

function payload_metrics(receiver, code, lpost_metric, nbits)
    length(lpost_metric) == code.n || error("candidate codeword metric count differs from LDPC length")
    metrics = Vector{Float64}(undef, nbits)
    J._write_payload_metrics!(metrics, 1, receiver, code, lpost_metric, nbits)
    all(isfinite, metrics) || error("candidate returned non-finite payload metrics")
    metrics
end

function metric_crc_valid(receiver, code, lpost_metric, nbits)
    receiver.frame_crc_bits == 0 && return nothing
    framed = Vector{Float64}(undef, nbits + receiver.frame_crc_bits)
    J._write_payload_metrics!(framed, 1, receiver, code, lpost_metric, length(framed))
    J._frame_crc_valid(framed .> 0, receiver.frame_crc_bits)
end

function outcome_from_metrics(metrics, bits, elapsed, cfo=0.0)
    errors = count((metrics .> 0) .!= bits)
    (; status="decoded", bit_errors=errors, decoded_bits=length(bits),
       frame_success=errors == 0, decode_seconds=elapsed, cfo=Float64(cfo), error="")
end

function standard_channel_metrics(receiver, code, waveform, settings)
    layouts = J._frame_layouts(receiver, settings.fs)
    observations = J._frame_observations(receiver, waveform, length(layouts))
    likelihood = J._effective_baseline_likelihood(receiver)
    if likelihood === :legacy
        carriers = [J._sum_branches(parts) for parts in observations]
        equalized = [J._residual_pilot_equalize(receiver, layout, copy(received))
            for (layout, received) in zip(layouts, carriers)]
        return first(J._frame_channel_metrics_from_equalized(
            receiver, code, layouts, equalized))
    elseif likelihood === :pilot_variance
        return J._baseline_likelihood_metrics(
            receiver, code, layouts, observations, :standard).metrics
    end
    error("unsupported Standard likelihood $likelihood")
end

function decode_standard(receiver, bits, waveform, settings)
    started = time_ns()
    metrics, cfo = M.demodulate(receiver, length(bits), copy(waveform), settings.fc, settings.fs)
    elapsed = (time_ns() - started) / 1e9
    trace = J.receiver_trace(receiver)
    length(trace) == 1 || error("Standard receiver must record exactly one frame trace")
    entry = only(trace)
    code = J._code(receiver)
    channel_metrics = standard_channel_metrics(receiver, code, waveform, settings)
    scratch = J._bp_scratch(receiver, code)
    lpost_metric = -copy(scratch.lpost)
    applied_channel_information = copy(scratch.lch)
    fixed_known_coordinate_valid =
        J._ofdm_bp_feedback_known_bits_valid(receiver, code, lpost_metric)
    decoder_syndrome = Int(entry.decoder_syndrome)
    decoder_valid = Bool(entry.decoder_valid)
    crc_valid = entry.crc_valid
    strict = decoder_valid && fixed_known_coordinate_valid && crc_valid === true
    (; outcome=outcome_from_metrics(metrics, bits, elapsed, cfo), metrics, channel_metrics,
       lpost_metric,
       applied_channel_information, trace,
       decoder_calls=Int(entry.decoder_calls), decoder_iterations=Int(entry.decoder_iterations),
       decoder_syndrome, decoder_valid, fixed_known_coordinate_valid, crc_valid, strict)
end

function check_round0_equivalence(standard, feedback, context)
    feedback.round0_channel_metrics == standard.channel_metrics ||
        error("feedback round 0 channel metrics differ from Standard BP8 $context")
    feedback.round0_applied_channel_information == standard.applied_channel_information ||
        error("feedback round 0 decoder input differs from Standard BP8 $context")
    feedback.round0_lpost_metric == standard.lpost_metric ||
        error("feedback round 0 posterior differs from Standard BP8 $context")
    feedback.round0_metrics == standard.metrics ||
        error("feedback round 0 payload metrics differ from Standard BP8 $context")
    feedback.round0_decoder_syndrome == standard.decoder_syndrome ||
        error("feedback round 0 syndrome differs from Standard BP8 $context")
    feedback.round0_decoder_valid == standard.decoder_valid ||
        error("feedback round 0 decoder validity differs from Standard BP8 $context")
    feedback.round0_fixed_known_coordinate_valid == standard.fixed_known_coordinate_valid ||
        error("feedback round 0 fixed-coordinate result differs from Standard BP8 $context")
    isequal(feedback.round0_crc_valid, standard.crc_valid) ||
        error("feedback round 0 CRC result differs from Standard BP8 $context")
    feedback.round0_strict == standard.strict ||
        error("feedback round 0 strict-acceptance result differs from Standard BP8 $context")
    nothing
end

function candidate_property(candidate, primary::Symbol, fallback::Symbol)
    hasproperty(candidate, primary) && return getproperty(candidate, primary)
    hasproperty(candidate, fallback) && return getproperty(candidate, fallback)
    error("feedback candidate lacks $primary and $fallback")
end

function total_iterations(value)
    value isa Integer && return Int(value)
    value isa AbstractArray && all(item -> item isa Integer, value) && return sum(Int.(value))
    error("invalid decoder-iteration diagnostic")
end

const TRACE_ARRAY_RAW_DIGEST_ENCODING = "julia-isbits-native-bytes-v1"
const TRACE_ARRAY_TEXT_DIGEST_ENCODING = "julia-scalar-text-v1"

function trace_array_digest(values::AbstractArray)
    context = SHA.SHA2_256_CTX()
    if values isa Array && isbitstype(eltype(values))
        byte_order = Base.ENDIAN_BOM == 0x04030201 ? "little" : "big"
        header = "eltype=$(eltype(values));size=$(join(size(values), 'x'));" *
            "encoding=$TRACE_ARRAY_RAW_DIGEST_ENCODING;byte_order=$byte_order;"
        SHA.update!(context, codeunits(header))
        SHA.update!(context, reinterpret(UInt8, vec(values)))
        return (; sha256=bytes2hex(SHA.digest!(context)),
            encoding=TRACE_ARRAY_RAW_DIGEST_ENCODING, byte_order)
    end

    # Generic fallback for packed or non-isbits arrays. Stream the same scalar
    # representation through a bounded buffer rather than constructing one
    # large string.
    io = IOBuffer(sizehint=64 * 1024)
    flush_hash_buffer!() = position(io) == 0 ? nothing :
        (SHA.update!(context, take!(io)); nothing)
    print(io, "eltype=", eltype(values), ";size=", join(size(values), 'x'), ';')
    for value in values
        if value isa Complex
            print(io, real(value), ',', imag(value), ';')
        else
            print(io, value, ';')
        end
        position(io) >= 64 * 1024 && flush_hash_buffer!()
    end
    flush_hash_buffer!()
    (; sha256=bytes2hex(SHA.digest!(context)),
       encoding=TRACE_ARRAY_TEXT_DIGEST_ENCODING, byte_order=nothing)
end

trace_array_sha256(values::AbstractArray) = trace_array_digest(values).sha256

function compact_trace(value)
    if value isa NamedTuple
        names = propertynames(value)
        NamedTuple{names}(Tuple(compact_trace(getproperty(value, name)) for name in names))
    elseif value isa AbstractDict
        Dict(string(key) => compact_trace(item) for (key, item) in value)
    elseif value isa AbstractArray
        if length(value) > 64 || eltype(value) <: Complex
            digest = trace_array_digest(value)
            (; omitted=true, length=length(value), size=collect(size(value)),
               element_type=string(eltype(value)), sha256=digest.sha256,
               digest_encoding=digest.encoding, byte_order=digest.byte_order)
        else
            [compact_trace(item) for item in value]
        end
    elseif value isa Tuple
        [compact_trace(item) for item in value]
    elseif value isa Complex
        (; real=real(value), imag=imag(value))
    elseif value isa Symbol
        string(value)
    else
        value
    end
end

function decode_feedback(receiver, bits, waveform, settings, parameters)
    receiver.sync && error("the paired replay expects already corrected samples and sync=false")
    receiver.receiver_trace = NamedTuple[]
    started = time_ns()
    code, layouts = J._code(receiver), J._frame_layouts(receiver, settings.fs)
    observations = J._frame_observations(receiver, waveform, length(layouts))
    candidate = J._ofdm_bp_feedback_candidate(receiver, code, layouts, observations;
        payload_nbits=length(bits), parameters)
    elapsed = (time_ns() - started) / 1e9
    guarded_lpost = candidate_property(candidate, :guarded_lpost_metric, :lpost_metric)
    raw_lpost = candidate_property(candidate, :raw_lpost_metric, :guarded_lpost_metric)
    round0_lpost = getproperty(candidate, :round0_lpost_metric)
    round0_applied = copy(first(candidate.rounds).applied)
    round0_channel_metrics = copy(candidate.round0_metrics)
    guarded_metrics = payload_metrics(receiver, code, guarded_lpost, length(bits))
    raw_metrics = payload_metrics(receiver, code, raw_lpost, length(bits))
    round0_metrics = payload_metrics(receiver, code, round0_lpost, length(bits))
    decoder_calls = Int(candidate.decoder_calls)
    decoder_iterations = total_iterations(candidate.decoder_iterations)
    decoder_calls <= 4 || error("feedback candidate exceeded four decoder calls")
    decoder_iterations <= 32 || error("feedback candidate exceeded 32 decoder iterations")
    raw_crc_valid = metric_crc_valid(receiver, code, raw_lpost, length(bits))
    guarded_crc_valid = metric_crc_valid(receiver, code, guarded_lpost, length(bits))
    round0_crc_valid = metric_crc_valid(receiver, code, round0_lpost, length(bits))
    guarded_record = only(record for record in candidate.rounds
                          if record.round == candidate.guarded_round)
    raw_record = last(candidate.rounds)
    round0_record = first(candidate.rounds)
    feedback_updates_executed = count(record -> record.round > 0, candidate.rounds)
    feedback_active_updates = count(record -> record.round > 0 &&
        record.channel_change > 0 && record.llr_change > 0, candidate.rounds)
    guarded_record.crc == guarded_crc_valid || error("guarded CRC diagnostic differs")
    raw_record.crc == raw_crc_valid || error("raw CRC diagnostic differs")
    round0_record.crc == round0_crc_valid || error("round-zero CRC diagnostic differs")
    trace = (; receiver="ofdm_bp_feedback", attempt_id=ATTEMPT_ID, output="guarded",
        guarded_round=Int(candidate.guarded_round), decoder_calls, decoder_iterations,
        feedback_updates_executed, feedback_active_updates,
        guarded_reason=string(candidate.guarded_reason), round0_crc_valid, raw_crc_valid,
        guarded_crc_valid, guarded_decoder_syndrome=Int(guarded_record.syndrome),
        guarded_decoder_valid=Bool(guarded_record.valid),
        guarded_fixed_known_coordinate_valid=Bool(guarded_record.fixed),
        guarded_strict=Bool(guarded_record.strict), raw_decoder_syndrome=Int(raw_record.syndrome),
        raw_decoder_valid=Bool(raw_record.valid),
        raw_fixed_known_coordinate_valid=Bool(raw_record.fixed), raw_strict=Bool(raw_record.strict),
        rounds=compact_trace(candidate.rounds))
    (; outcome=outcome_from_metrics(guarded_metrics, bits, elapsed), metrics=guarded_metrics,
       raw_metrics, round0_metrics, round0_lpost_metric=round0_lpost, trace,
       round0_channel_metrics,
       round0_applied_channel_information=round0_applied,
       decoder_calls, decoder_iterations,
       guarded_round=Int(candidate.guarded_round), raw_crc_valid, guarded_crc_valid,
       round0_crc_valid, guarded_decoder_syndrome=Int(guarded_record.syndrome),
       guarded_decoder_valid=Bool(guarded_record.valid),
       guarded_fixed_known_coordinate_valid=Bool(guarded_record.fixed),
       guarded_strict=Bool(guarded_record.strict), raw_decoder_syndrome=Int(raw_record.syndrome),
       raw_decoder_valid=Bool(raw_record.valid),
       raw_fixed_known_coordinate_valid=Bool(raw_record.fixed), raw_strict=Bool(raw_record.strict),
       round0_decoder_syndrome=Int(round0_record.syndrome),
       round0_decoder_valid=Bool(round0_record.valid),
       round0_fixed_known_coordinate_valid=Bool(round0_record.fixed),
       round0_strict=Bool(round0_record.strict), feedback_updates_executed,
       feedback_active_updates)
end

function arm_row(context, receiver_name, outcome, receiver_trace, output)
    trace_path = joinpath(output, receiver_trace)
    (; capture=context.capture, hydrophone=context.hydrophone, snr_db=context.snr,
       frame=context.frame, receiver=receiver_name, snapshot=context.snapshot,
       payload_seed=context.payload_seed, noise_seed=context.noise_seed,
       payload_bits=context.payload_bits, payload_sha256=context.payload_sha256,
       transmitted_sha256=context.transmitted_sha256,
       received_sha256=context.received_sha256, corrected_sha256=context.corrected_sha256,
       noise_sha256=context.noise_sha256, replayed_sha256=context.replayed_sha256,
       transmit_samples=length(context.tx), transmit_seconds=length(context.tx) / context.fs,
       received_samples=length(context.received), reference_power=context.power,
       noise_power=mean(abs2, context.noise), acquisition_seconds=context.acquisition_seconds,
       acquired=context.acquired.diagnostics.acquired,
       timing_samples=context.acquired.diagnostics.timing_samples,
       time_scale=context.acquired.diagnostics.time_scale,
       frequency_offset_hz=context.acquired.diagnostics.frequency_offset_hz,
       selected_candidate_id="legacy_single_arrival", data_pilots_used=false,
       trace_file=context.trace_file,
       trace_sha256=R.sha_file(joinpath(output, context.trace_file)),
       receiver_trace, receiver_trace_sha256=R.sha_file(trace_path),
       evaluated=true, assumed_from_snr_db=nothing, outcome...)
end

function write_sha256s(output)
    excluded = Set(("SHA256SUMS", "validation.json"))
    files = sort([joinpath(root, file) for (root, _, names) in walkdir(output) for file in names
                  if relpath(joinpath(root, file), output) ∉ excluded])
    open(joinpath(output, "SHA256SUMS"), "w") do io
        for path in files
            println(io, R.sha_file(path), "  ", relpath(path, output))
        end
    end
end

function run_experiment(arguments)
    VERSION == v"1.12.6" || error("the frozen paired experiment requires Julia 1.12.6")
    Threads.nthreads() == 1 || error("the frozen paired experiment requires one Julia thread")
    BLAS.set_num_threads(1)
    FFTW.set_num_threads(1)
    R.sha_file(joinpath(@__DIR__, "frozen_frontend_d48370c.jl")) == FROZEN_FRONTEND_SHA256 ||
        error("frozen two-LFM frontend differs from commit $FROZEN_FRONTEND_COMMIT")
    repository = realpath(joinpath(@__DIR__, "..", ".."))
    core_path = joinpath(repository, "JunaCore", "src", "juna", "ofdm_bp_feedback.jl")
    R.sha_file(core_path) == CORE_IMPLEMENTATION_SHA256 ||
        error("OFDM feedback implementation differs from the frozen protocol")
    common_path = joinpath(repository, "JunaCore", "src", "juna", "common.jl")
    R.sha_file(common_path) == COMMON_IMPLEMENTATION_SHA256 ||
        error("shared BP implementation differs from the optimized protocol")
    settings = R.read_configuration(arguments.config_path)
    scope = check_protocol(arguments, settings)
    historical = baseline_rows(arguments.baseline_frames, arguments.capture,
        arguments.hydrophone, arguments.frames, arguments.snrs)
    inputs = R.check_inputs(arguments.data_dir)
    inputs[1].sha256 == RED1_SHA256 || error("Red 1 capture hash differs")
    receivers = make_receivers(settings)
    parameters = J._ofdm_bp_feedback_parameters()
    parameters == FROZEN_PARAMETERS || error("feedback parameters differ from the frozen protocol")

    warm_bits = rand(MersenneTwister(settings.seed), Bool, settings.nbits)
    warm_tx = M.modulate(receivers.standard, warm_bits, settings.fc, settings.fs)
    receivers.standard_bp32.code = receivers.standard.code
    receivers.feedback.code = receivers.standard.code
    M.modulate(receivers.standard_bp32, warm_bits, settings.fc, settings.fs) == warm_tx ||
        error("Standard BP32 changes the transmitted waveform")
    M.modulate(receivers.feedback, warm_bits, settings.fc, settings.fs) == warm_tx ||
        error("feedback arm changes the transmitted waveform")
    lfm = settings.config["lfm"]
    geometry = TwoLFM.Geometry(; fs=settings.fs, chirp_samples=Int(lfm["chirp_samples"]),
        guard_samples=Int(lfm["guard_samples"]), bandwidth=Float64(lfm["bandwidth_fraction"]))
    warm_packet = TwoLFM.wrap(warm_tx, geometry)
    warm_acquired = TwoLFM.acquire([zeros(ComplexF64, 40); warm_packet; zeros(ComplexF64, 256)],
        geometry; fc=settings.fc)
    warm_acquired.diagnostics.acquired || error("clean frozen two-LFM acquisition failed")
    warm_standard = decode_standard(receivers.standard, warm_bits, warm_acquired.waveform, settings)
    warm_standard.outcome.frame_success || error("Standard BP8 clean warmup failed")
    warm_bp32 = decode_standard(receivers.standard_bp32, warm_bits, warm_acquired.waveform, settings)
    warm_bp32.outcome.frame_success || error("Standard BP32 clean warmup failed")
    warm_feedback = decode_feedback(receivers.feedback, warm_bits, warm_acquired.waveform,
        settings, parameters)
    warm_feedback.outcome.frame_success || error("feedback clean warmup failed")
    check_round0_equivalence(warm_standard, warm_feedback, "in clean warmup")

    code = R.code_evidence(receivers.standard)
    pilot = R.pilot_evidence(receivers.standard)
    code.generator_sha256 == HISTORICAL_GENERATOR_SHA256 ||
        error("LDPC generator differs from the historical Standard code")
    code.parity_sha256 == HISTORICAL_PARITY_SHA256 ||
        error("LDPC parity matrix differs from the historical Standard code")
    code.systematic_permutation_sha256 == HISTORICAL_SYSTEMATIC_PERMUTATION_SHA256 ||
        error("LDPC systematic permutation differs from the historical Standard code")
    code.inverse_systematic_permutation_sha256 == HISTORICAL_INVERSE_PERMUTATION_SHA256 ||
        error("LDPC inverse permutation differs from the historical Standard code")
    pilot.bit_indices_sha256 == HISTORICAL_PILOT_BIT_INDICES_SHA256 ||
        error("pilot-bit indices differ from the historical Standard layout")
    pilot.codeword_mask_sha256 == HISTORICAL_CODEWORD_MASK_SHA256 ||
        error("coded-bit pilot mask differs from the historical Standard layout")
    pilot.message_mask_sha256 == HISTORICAL_MESSAGE_MASK_SHA256 ||
        error("message pilot mask differs from the historical Standard layout")
    capture_data = R.capture_data(inputs[arguments.capture].path)
    capture = R.capture_from_dict(capture_data; receiver=arguments.hydrophone,
        name="red_$(arguments.capture)")
    channel_samples = length(R.channel_input(warm_packet, capture.fs, settings.fs))
    schedule = R.snapshots(capture, channel_samples, settings.frames)
    schedule.starts == HISTORICAL_SNAPSHOT_STARTS ||
        error("snapshot schedule differs from the historical Standard rows")

    source = R.source_evidence()
    source.commit == BASE_SOURCE_COMMIT ||
        error("repository base commit differs from the frozen protocol")
    environment = R.environment_evidence()
    own_names = ("run.jl", "frozen_frontend_d48370c.jl", "compare.py", "validate.py",
        "Project.toml", "README.md", "experiment_card.md")
    own = [(; path=joinpath(@__DIR__, name), sha256=R.sha_file(joinpath(@__DIR__, name)),
        archive="source/ofdm_bp_feedback/" * name) for name in own_names]
    for relative in (joinpath("JunaTest", "test", "ofdm_bp_feedback.jl"),
                     joinpath("JunaTest", "test", "suites.toml"))
        path = joinpath(repository, relative)
        push!(own, (; path, sha256=R.sha_file(path), archive="source/" * relative))
    end
    reference = (; path=arguments.baseline_frames, sha256=R.sha_file(arguments.baseline_frames),
        archive="reference/historical_frames.csv")
    output = R.make_output(arguments.output)
    R.archive_files(output, source.files)
    R.archive_files(output, environment.files)
    R.archive_files(output, own)
    R.archive_files(output, [reference])
    cp(arguments.config_path, joinpath(output, "config.toml"))

    expected_rows = length(arguments.frames) * length(arguments.snrs) * length(RECEIVERS)
    manifest = (; schema_version=1, study="ofdm_bp_feedback", attempt_id=ATTEMPT_ID,
        scope, created_utc=string(now(UTC)), machine=gethostname(),
        configuration=settings.config, configuration_sha256=settings.configuration_sha256,
        source, experiment_source=own, environment, inputs,
        frozen_frontend=(; commit=FROZEN_FRONTEND_COMMIT, sha256=FROZEN_FRONTEND_SHA256,
            line_endings="LF-normalized source; historical archive used CRLF bytes",
            acquisition="single-arrival two-LFM frontend used by the historical Standard rows"),
        baseline_reference=(; source_path=arguments.baseline_frames, sha256=reference.sha256,
            archive=reference.archive),
        matrix=(; capture=arguments.capture, hydrophone=arguments.hydrophone,
            frame_indices=arguments.frames, snr_db=arguments.snrs,
            receivers=collect(RECEIVERS), frame_rows=expected_rows),
        geometry=(; fs=geometry.fs, packet_samples=geometry.packet_samples,
            frame_seconds=1.0, chirp_samples_each=geometry.chirp_samples,
            guard_samples_each=geometry.guard_samples, payload_start=geometry.payload_start,
            payload_samples=geometry.payload_samples, tail_start=geometry.tail_start,
            ofdm_symbols=settings.modem["frame_ofdm_symbols"], payload_bits=settings.nbits,
            ofdm_pilot_fraction=pilot.coded_pilot_fraction),
        ldpc_code=code, pilot_layout=pilot, schedule,
        arms=(; standard=(; bp_calls=1, bp_iterations_per_call=8),
            standard_bp32=(; bp_calls=1, bp_iterations_per_call=32),
            ofdm_bp_feedback=(; bp_calls_max=4, bp_iterations_per_call=8,
                bp_iterations_total_max=32, parameters=R.resolved_parameters(parameters),
                reported_output="guarded", diagnostic_output="terminal raw round")),
        pairing=(; hash_columns=collect(HASH_COLUMNS), historical_standard_rerun=true,
            within_run_exact_pairing=true,
            historical_hashes_role="cross-platform diagnostic only",
            historical_platform=HISTORICAL_PLATFORM, current_platform=Sys.MACHINE,
            portability_probe=(; source_commit=FROZEN_FRONTEND_COMMIT, frame=1,
                linux_transmitted_sha256=PORTABILITY_PROBE_LINUX_SHA256,
                windows_transmitted_sha256=PORTABILITY_PROBE_WINDOWS_SHA256,
                linux_probe_matches_r2=true),
            historical_standard_anchor_errors=ANCHOR_STANDARD_ERRORS,
            historical_standard_anchor_exact_frames=ANCHOR_STANDARD_EXACT,
            noise_sha256_semantics="scaled added-AWGN samples, not the normalized draw"),
        snr_definition=(; quantity="nominal sample SNR",
            numerator="mean squared magnitude of the replayed clean samples",
            denominator="target added-AWGN mean power before finite-draw fluctuation",
            realized_noise_power_recorded=true, eb_n0=false),
        acquisition=(; uses_payload_decisions=false, uses_decoder_feedback=false,
            data_pilots_used=false, implementation="frozen_frontend_d48370c.jl"),
        command=copy(ARGS))
    R.write_json(joinpath(output, "manifest.json"), manifest)

    contexts = NamedTuple[]
    mismatches = NamedTuple[]
    reference_power_diagnostics = NamedTuple[]
    for frame in arguments.frames
        payload_seed = settings.seed + 100_000 * arguments.capture + frame
        noise_seed = settings.seed + 10_000_000 + 100_000 * arguments.capture +
            1000 * arguments.hydrophone + frame
        bits = rand(MersenneTwister(payload_seed), Bool, settings.nbits)
        payload = M.modulate(receivers.standard, bits, settings.fc, settings.fs)
        M.modulate(receivers.standard_bp32, bits, settings.fc, settings.fs) == payload ||
            error("Standard BP32 changes frame $frame waveform")
        M.modulate(receivers.feedback, bits, settings.fc, settings.fs) == payload ||
            error("feedback arm changes frame $frame waveform")
        tx = TwoLFM.wrap(payload, geometry)
        input = R.channel_input(tx, capture.fs, settings.fs)
        guarded = R.apply_capture(capture, input; snapshot=schedule.starts[frame])
        clean = R.modem_output(guarded, capture.fs, settings.fs)
        power = mean(abs2, clean)
        power > 0 && isfinite(power) || error("invalid replay energy")
        unit = randn(MersenneTwister(noise_seed), ComplexF64, length(clean))
        for snr in arguments.snrs
            noise = sqrt(power / 10^(snr / 10)) * unit
            received = clean + noise
            started = time_ns()
            acquired = TwoLFM.acquire(received, geometry; fc=settings.fc)
            acquisition_seconds = (time_ns() - started) / 1e9
            trace_file = "traces/f$(frame)_s$(Int(snr))_lfm.json"
            R.write_json(joinpath(output, trace_file), acquired.diagnostics)
            hashes = (; payload_sha256=R.sha_payload(bits), transmitted_sha256=R.sha_signal(tx),
                replayed_sha256=R.sha_signal(clean), noise_sha256=R.sha_signal(noise),
                received_sha256=R.sha_signal(received),
                corrected_sha256=R.sha_signal(acquired.waveform))
            historical_row = historical[(frame, snr)]
            historical_power = parse(Float64, historical_row["reference_power"])
            power_ulp_distance = positive_float_ulp_distance(power, historical_power)
            push!(reference_power_diagnostics,
                (; frame, snr_db=snr, historical=historical_power, current=power,
                   ulp_distance=power_ulp_distance))
            for column in HASH_COLUMNS
                actual = string(getproperty(hashes, Symbol(column)))
                expected = historical_row[column]
                actual == expected || push!(mismatches,
                    (; frame, snr_db=snr, column, expected, actual))
            end
            push!(contexts, (; capture=arguments.capture, hydrophone=arguments.hydrophone,
                frame, snr, snapshot=schedule.starts[frame], payload_seed, noise_seed,
                payload_bits=settings.nbits, bits, tx, clean, power, unit, noise, received,
                acquired, acquisition_seconds, trace_file, fs=settings.fs, hashes...))
        end
    end
    payload_mismatch_count = count(item -> item.column == "payload_sha256", mismatches)
    reference_power_mismatch_count = count(
        item -> item.ulp_distance > REFERENCE_POWER_MAX_ULP, reference_power_diagnostics)
    reference_power_max_ulp_observed = maximum(item.ulp_distance for item in reference_power_diagnostics)
    input_gate = (; status=payload_mismatch_count == 0 && reference_power_mismatch_count == 0 ?
            "pass" : "fail",
        pairing_status="pass",
        pairing_method="one shared payload, replay, scaled-noise, received, and corrected-sample context for all three rerun arms",
        historical_status=isempty(mismatches) ? "byte_exact" : "platform_byte_drift",
        historical_hashes_role="diagnostic_only",
        historical_platform=HISTORICAL_PLATFORM, current_platform=Sys.MACHINE,
        compared_rows=length(contexts), compared_hashes=length(contexts) * length(HASH_COLUMNS),
        historical_mismatch_count=length(mismatches), payload_mismatch_count,
        historical_mismatches=mismatches,
        reference_power_max_ulp_allowed=REFERENCE_POWER_MAX_ULP,
        reference_power_max_ulp_observed, reference_power_mismatch_count,
        reference_power_diagnostics)
    R.write_json(joinpath(output, "input_gate.json"), input_gate)
    payload_mismatch_count == 0 ||
        error("payload hashes differ from the historical Standard rows")
    reference_power_mismatch_count == 0 ||
        error("replayed reference power differs from the historical rows by more than two ULP")
    all(context -> context.acquired.diagnostics.acquired, contexts) ||
        error("frozen two-LFM acquisition failed for a selected frame")

    records = NamedTuple[]
    pairs = NamedTuple[]
    standard_reference_mismatches = NamedTuple[]
    open(joinpath(output, "frames.csv"), "w") do frame_io
        open(joinpath(output, "paired.csv"), "w") do pair_io
            for context in contexts
                standard = decode_standard(receivers.standard, context.bits,
                    context.acquired.waveform, settings)
                standard_bp32 = decode_standard(receivers.standard_bp32, context.bits,
                    context.acquired.waveform, settings)
                feedback = decode_feedback(receivers.feedback, context.bits,
                    context.acquired.waveform, settings, parameters)
                check_round0_equivalence(standard, feedback,
                    "at frame $(context.frame), $(context.snr) dB")

                traces = Dict(
                    "standard" => standard.trace,
                    "standard_bp32" => standard_bp32.trace,
                    "ofdm_bp_feedback" => feedback.trace,
                )
                results = Dict(
                    "standard" => standard.outcome,
                    "standard_bp32" => standard_bp32.outcome,
                    "ofdm_bp_feedback" => feedback.outcome,
                )
                for receiver_name in RECEIVERS
                    receiver_trace = "traces/f$(context.frame)_s$(Int(context.snr))_$(receiver_name).json"
                    R.write_json(joinpath(output, receiver_trace), traces[receiver_name])
                    row = arm_row(context, receiver_name, results[receiver_name], receiver_trace, output)
                    isempty(records) && R.write_row(frame_io, keys(row))
                    R.write_row(frame_io, values(row))
                    push!(records, row)
                end

                historical_row = historical[(context.frame, context.snr)]
                historical_errors = parse(Int, historical_row["bit_errors"])
                historical_exact = lowercase(historical_row["frame_success"]) == "true"
                standard_matches = historical_errors == standard.outcome.bit_errors &&
                    historical_exact == standard.outcome.frame_success
                standard_matches || push!(standard_reference_mismatches,
                    (; frame=context.frame, snr_db=context.snr,
                       expected_errors=historical_errors, actual_errors=standard.outcome.bit_errors,
                       expected_exact=historical_exact, actual_exact=standard.outcome.frame_success))
                raw_errors = count((feedback.raw_metrics .> 0) .!= context.bits)
                round0_errors = count((feedback.round0_metrics .> 0) .!= context.bits)
                pair = (; capture=context.capture, hydrophone=context.hydrophone,
                    snr_db=context.snr, frame=context.frame,
                    payload_sha256=context.payload_sha256,
                    transmitted_sha256=context.transmitted_sha256,
                    replayed_sha256=context.replayed_sha256,
                    noise_sha256=context.noise_sha256,
                    received_sha256=context.received_sha256,
                    corrected_sha256=context.corrected_sha256,
                    all_sample_hashes_match=true, historical_standard_matches=standard_matches,
                    standard_bit_errors=standard.outcome.bit_errors,
                    standard_bp32_bit_errors=standard_bp32.outcome.bit_errors,
                    ofdm_bp_feedback_bit_errors=feedback.outcome.bit_errors,
                    feedback_raw_bit_errors=raw_errors,
                    feedback_round0_bit_errors=round0_errors,
                    feedback_minus_standard_errors=feedback.outcome.bit_errors-standard.outcome.bit_errors,
                    feedback_minus_standard_bp32_errors=feedback.outcome.bit_errors-standard_bp32.outcome.bit_errors,
                    standard_exact=standard.outcome.frame_success,
                    standard_bp32_exact=standard_bp32.outcome.frame_success,
                    ofdm_bp_feedback_exact=feedback.outcome.frame_success,
                    feedback_raw_exact=raw_errors == 0, feedback_round0_exact=round0_errors == 0,
                    standard_decoder_calls=standard.decoder_calls,
                    standard_decoder_iterations=standard.decoder_iterations,
                    standard_decoder_syndrome=standard.decoder_syndrome,
                    standard_decoder_valid=standard.decoder_valid,
                    standard_fixed_known_coordinate_valid=standard.fixed_known_coordinate_valid,
                    standard_crc_valid=standard.crc_valid, standard_strict=standard.strict,
                    standard_bp32_decoder_calls=standard_bp32.decoder_calls,
                    standard_bp32_decoder_iterations=standard_bp32.decoder_iterations,
                    standard_bp32_decoder_syndrome=standard_bp32.decoder_syndrome,
                    standard_bp32_decoder_valid=standard_bp32.decoder_valid,
                    standard_bp32_fixed_known_coordinate_valid=
                        standard_bp32.fixed_known_coordinate_valid,
                    standard_bp32_crc_valid=standard_bp32.crc_valid,
                    standard_bp32_strict=standard_bp32.strict,
                    feedback_decoder_calls=feedback.decoder_calls,
                    feedback_decoder_iterations=feedback.decoder_iterations,
                    feedback_updates_executed=feedback.feedback_updates_executed,
                    feedback_active_updates=feedback.feedback_active_updates,
                    feedback_guarded_round=feedback.guarded_round,
                    feedback_guarded_decoder_syndrome=feedback.guarded_decoder_syndrome,
                    feedback_guarded_decoder_valid=feedback.guarded_decoder_valid,
                    feedback_guarded_fixed_known_coordinate_valid=
                        feedback.guarded_fixed_known_coordinate_valid,
                    feedback_guarded_strict=feedback.guarded_strict,
                    feedback_raw_decoder_syndrome=feedback.raw_decoder_syndrome,
                    feedback_raw_decoder_valid=feedback.raw_decoder_valid,
                    feedback_raw_fixed_known_coordinate_valid=
                        feedback.raw_fixed_known_coordinate_valid,
                    feedback_raw_strict=feedback.raw_strict,
                    feedback_round0_decoder_syndrome=feedback.round0_decoder_syndrome,
                    feedback_round0_decoder_valid=feedback.round0_decoder_valid,
                    feedback_round0_fixed_known_coordinate_valid=
                        feedback.round0_fixed_known_coordinate_valid,
                    feedback_round0_strict=feedback.round0_strict,
                    feedback_round0_crc_valid=feedback.round0_crc_valid,
                    feedback_raw_crc_valid=feedback.raw_crc_valid,
                    feedback_guarded_crc_valid=feedback.guarded_crc_valid)
                isempty(pairs) && R.write_row(pair_io, keys(pair))
                R.write_row(pair_io, values(pair))
                push!(pairs, pair)
                flush(frame_io)
                flush(pair_io)
            end
        end
    end
    length(records) == expected_rows || error("incomplete receiver-row matrix")
    R.write_json(joinpath(output, "standard_reference_gate.json"),
        (; status=isempty(standard_reference_mismatches) ? "pass" : "diagnostic_mismatch",
           role="cross-platform reproduction diagnostic only",
           historical_platform=HISTORICAL_PLATFORM, current_platform=Sys.MACHINE,
           compared_rows=length(contexts), mismatch_count=length(standard_reference_mismatches),
           mismatches=standard_reference_mismatches))

    aggregates = R.aggregate(records)
    open(joinpath(output, "aggregate.csv"), "w") do io
        R.write_row(io, keys(first(aggregates)))
        foreach(row -> R.write_row(io, values(row)), aggregates)
    end
    completion = (; schema_version=1, status="complete", attempt_id=ATTEMPT_ID,
        finished_utc=string(now(UTC)), frame_rows=length(records), paired_rows=length(pairs),
        aggregate_rows=length(aggregates), acquisition_failures=0, decode_errors=0,
        manifest_sha256=R.sha_file(joinpath(output, "manifest.json")),
        frames_sha256=R.sha_file(joinpath(output, "frames.csv")),
        paired_sha256=R.sha_file(joinpath(output, "paired.csv")),
        aggregate_sha256=R.sha_file(joinpath(output, "aggregate.csv")))
    R.write_json(joinpath(output, "completion.json"), completion)

    for entry in [source.files; environment.files; own; [reference]]
        R.sha_file(entry.path) == entry.sha256 || error("source changed during run: $(entry.path)")
    end
    for entry in inputs
        R.sha_file(entry.path) == entry.sha256 || error("capture changed during run: $(entry.path)")
    end
    R.sha_file(arguments.config_path) == settings.configuration_sha256 ||
        error("configuration changed during run")

    python = get(ENV, "PYTHON", "python3")
    Base.run(`$python $(joinpath(@__DIR__, "compare.py")) $output`)
    write_sha256s(output)
    Base.run(`$python $(joinpath(@__DIR__, "validate.py")) $output`)
    println("Completed and validated: $output")
    output
end

function main(args=ARGS)
    run_experiment(parse_arguments(args))
end

end # module OFDMBPFeedbackExperiment

if abspath(PROGRAM_FILE) == @__FILE__
    OFDMBPFeedbackExperiment.main()
end
