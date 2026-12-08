#!/usr/bin/env julia

module RedReplaySupport

using Dates, Random, SHA, Statistics, TOML
using JunaCore
import MAT, SignalAnalysis
include(joinpath(@__DIR__, "replay.jl"))
include(joinpath(@__DIR__, "..", "receiver_schema.jl"))
using .ReplayLane

const M = JunaCore.Modulations
const S = ReceiverSchema
const RECEIVERS = ("standard", "partial_fft", "jade")
const FACADES = S.FACADES
const RETIRED_NOOP_OPTIONS = (
    "joint_steps", "joint_step_size", "joint_max_backtracks",
    "joint_logit_clip", "joint_parity_weight",
)
const RED_SHA256 = (
    "09556b49e453a351f72b5c71435aab0048f68a80ab3b926ca4353dab47e89c45",
    "0e42027cd51137e0c4519c7a9c109568ab513a5eece1abfc60b0073fe605f6eb",
    "e3e4e53e96ec361e3df492616ae3f024727f039b5e5b1405dd709c8265798179",
    "115ac3d1ae8b067858192f32a3fcfd073ee0220b3e2d0f5a6dc1dc7460bd27aa",
)
const FRAME_COLUMNS = (
    :capture, :hydrophone, :snr_db, :frame, :receiver, :snapshot,
    :channel_start_s, :channel_stop_s, :payload_seed, :noise_seed,
    :payload_sha256, :transmitted_sha256, :replayed_sha256, :noise_sha256,
    :received_sha256, :payload_bits, :transmit_samples, :transmit_seconds,
    :reference_power, :target_noise_power, :measured_noise_power,
    :status, :bit_errors, :decoded_bits, :frame_success, :decode_seconds,
    :cfo, :trace_file, :trace_sha256, :error,
)

const FRAME_TIMING_COLUMNS = (:raw_guarded_replay_sha256, :raw_guarded_replay_samples,
    :discarded_replay_guard_samples, :receiver_start_capture_sample, :receiver_input_samples)

sha_file(path) = open(path, "r") do io
    bytes2hex(SHA.sha256(io))
end
sha_signal(values) = bytes2hex(SHA.sha256(reinterpret(UInt8, ComplexF64.(values))))
sha_payload(bits) = bytes2hex(SHA.sha256(UInt8.(bits)))
sha_indices(values) = bytes2hex(SHA.sha256(join(Int.(vec(values)), ",")))

function frame_schema_version(receiver)
    receiver.ldpc_scope === :frame || return 2
    extended = receiver.pilot_placement === :outer_comb ||
        receiver.frame_ofdm_symbols != 0 || receiver.frame_crc_bits != 0 ||
        receiver.bp_iterations != 20 # Historical schema 3 used a fixed BP20 decoder.
    if extended
        receiver.pilot_placement in (:outer_comb, :before_encoding) &&
            receiver.compatibility_profile === :juna && receiver.ldpc_method === :frame_sparse ||
            throw(ArgumentError("extended frame campaign evidence requires pilot_placement=outer_comb or before_encoding, compatibility_profile=juna, and ldpc_method=frame_sparse"))
    end
    extended ? 4 : 3
end

# The manifest contains only JSON scalars, dictionaries, named tuples, and arrays.
# Keeping the small writer here avoids adding a runtime JSON package dependency.
function json_write(io, value)
    if value === nothing || value === missing
        print(io, "null")
    elseif value isa Bool
        print(io, value ? "true" : "false")
    elseif value isa Real
        isfinite(value) ? print(io, value) : print(io, "null")
    elseif value isa AbstractString || value isa Symbol
        print(io, '"')
        for c in string(value)
            if c == '"'; print(io, "\\\"")
            elseif c == '\\'; print(io, "\\\\")
            elseif c == '\n'; print(io, "\\n")
            elseif c == '\r'; print(io, "\\r")
            elseif c == '\t'; print(io, "\\t")
            elseif Int(c) < 32; print(io, "\\u", string(Int(c); base=16, pad=4))
            else; print(io, c)
            end
        end
        print(io, '"')
    elseif value isa NamedTuple || value isa AbstractDict
        print(io, '{')
        for (index, key) in enumerate(sort!(collect(keys(value)); by=string))
            index > 1 && print(io, ',')
            json_write(io, string(key)); print(io, ':'); json_write(io, value[key])
        end
        print(io, '}')
    elseif value isa Tuple || value isa AbstractArray
        print(io, '[')
        for (index, item) in enumerate(value)
            index > 1 && print(io, ',')
            json_write(io, item)
        end
        print(io, ']')
    else
        throw(ArgumentError("unsupported manifest/trace type $(typeof(value))"))
    end
end

function write_json(path, value)
    open(path, "w") do io
        json_write(io, value)
        println(io)
    end
end

function csv_field(value)
    text = value === nothing || value === missing ? "" : string(value)
    occursin(r"[\",\r\n]", text) ? "\"" * replace(text, '"' => "\"\"") * "\"" : text
end
write_row(io, row) = println(io, join(csv_field.(row), ','))

function required(table, key)
    haskey(table, key) || throw(ArgumentError("configuration is missing $key"))
    table[key]
end

function read_configuration(path; smoke=false)
    config_bytes = read(path)
    configuration_sha256 = bytes2hex(SHA.sha256(config_bytes))
    config = TOML.parse(String(config_bytes))
    receiver_schema_version = S.schema_version(config)
    campaign = required(config, "campaign")
    modem = S.normalize_options(required(config, "modem"))
    legacy_noop_options = Dict(key => pop!(modem, key) for key in RETIRED_NOOP_OPTIONS
                               if haskey(modem, key))
    receiver_schema_version >= 2 && !isempty(legacy_noop_options) &&
        throw(ArgumentError("schema-v2 configurations must not set retired joint options"))
    receiver_options = S.normalize_receiver_options(config)
    unsupported_receivers = sort!(collect(setdiff(Set(keys(receiver_options)), Set(RECEIVERS))))
    isempty(unsupported_receivers) || throw(ArgumentError(
        "two-LFM configurations do not support receiver options for: $(join(unsupported_receivers, ", "))"))
    required(campaign, "configuration_status") in ("experiment", "wiring_example") ||
        throw(ArgumentError("campaign.configuration_status must be experiment or wiring_example"))
    get(campaign, "noise", nothing) == "awgn" || throw(ArgumentError(
        "campaign.noise must explicitly be awgn; this runner does not use red_noise.mat"))
    frames = required(campaign, "frames")
    frames isa Integer && !(frames isa Bool) && frames > 0 ||
        throw(ArgumentError("campaign.frames must be a positive integer"))
    configured_snrs = required(campaign, "snr_db")
    configured_snrs isa AbstractVector && !isempty(configured_snrs) &&
        all(value -> value isa Real && !(value isa Bool) && isfinite(value) &&
                     isinteger(value) && typemin(Int) < value < typemax(Int), configured_snrs) &&
        all(diff(configured_snrs) .> 0) || throw(ArgumentError(
        "campaign.snr_db must be nonempty, strictly increasing finite integer dB values"))
    smoke_snr = get(campaign, "smoke_snr_db", 12.0)
    smoke_snr isa Real && !(smoke_snr isa Bool) && isfinite(smoke_snr) &&
        isinteger(smoke_snr) && (!haskey(campaign, "smoke_snr_db") || smoke_snr in configured_snrs) ||
        throw(ArgumentError("campaign.smoke_snr_db must select a configured integer SNR"))
    for key in ("modem_fs", "modem_fc", "payload_bits")
        value = required(campaign, key)
        value isa Real && isfinite(value) && value > 0 ||
            throw(ArgumentError("campaign.$key must be positive and finite"))
    end
    required(campaign, "payload_bits") isa Integer ||
        throw(ArgumentError("campaign.payload_bits must be an integer"))
    required(campaign, "seed") isa Integer || throw(ArgumentError("campaign.seed must be an integer"))
    for key in ("nc", "np", "bw", "dc0", "bpc", "pilot_ratio", "inner_pilot_ratio",
                "ldpc_k", "ldpc_n", "ldpc_npc", "partial_fft_parts", "partial_fft_nbands",
                "sync", "sync_profile")
        required(modem, key)
    end
    if modem["sync"] !== true
        modem["sync"] === false && get(modem, "ldpc_scope", "block") == "frame" &&
            get(campaign, "timing", nothing) == "known_frame_start" || throw(ArgumentError(
            "without synchronization, frame-wide replay must explicitly declare campaign.timing=known_frame_start"))
    end
    if get(modem, "pilot_placement", "outer_comb") == "before_encoding"
        reference = required(campaign, "pilot_fraction_reference")
        reference in ("input_bits", "coded_bits") || throw(ArgumentError(
            "campaign.pilot_fraction_reference must be input_bits or coded_bits"))
        fraction = required(campaign, "pilot_fraction")
        fraction isa Real && isfinite(fraction) && 0 < fraction < 1 ||
            throw(ArgumentError("campaign.pilot_fraction must be in (0,1)"))
        denominator = modem[reference == "input_bits" ? "ldpc_k" : "ldpc_n"]
        isapprox(fraction * denominator, modem["inner_pilot_ratio"] * modem["ldpc_k"]; atol=1e-10, rtol=0) ||
            throw(ArgumentError("requested pilot fraction differs from configured known input bits"))
    end
    for (receiver, options) in receiver_options
        overlap = intersect(keys(options), keys(modem))
        isempty(overlap) || throw(ArgumentError("receiver $receiver overrides shared fields: $overlap"))
    end
    (; config, configuration_sha256, receiver_schema_version, receiver_options,
       legacy_noop_options,
       campaign, modem, frames=smoke ? 1 : Int(frames),
       snrs=smoke ? [Float64(smoke_snr)] : Float64.(configured_snrs),
       captures=smoke ? [1] : collect(1:4), hydrophones=smoke ? [1] : collect(1:3),
       smoke, fs=Float64(campaign["modem_fs"]), fc=Float64(campaign["modem_fc"]),
       nbits=Int(campaign["payload_bits"]), seed=Int(campaign["seed"]))
end

function constructor_options(options)
    normalized = S.normalize_options(options)
    foreach(key -> pop!(normalized, key, nothing), RETIRED_NOOP_OPTIONS)
    symbols = ("sync_profile", "compatibility_profile", "ldpc_method", "pilot_placement", "ldpc_scope",
               "partial_fft_combiner", "baseline_likelihood", "receiver6_algorithm", "receiver6_selection")
    fields = Set(fieldnames(JunaCore.Juna.Modulation))
    result = Dict{Symbol,Any}()
    for (key, value) in normalized
        canonical = Symbol(key)
        selected = if canonical in fields
            canonical
        else
            legacy = get(S.CANONICAL_TO_LEGACY_OPTION, key, key)
            Symbol(legacy) in fields ? Symbol(legacy) : canonical
        end
        result[selected] = key in symbols ? Symbol(value) : value
    end
    result
end

function receiver_setting(receiver, canonical)
    name = String(canonical)
    property = Symbol(name)
    hasproperty(receiver, property) && return getproperty(receiver, property)
    legacy = get(S.CANONICAL_TO_LEGACY_OPTION, name, nothing)
    legacy === nothing && throw(ArgumentError("receiver has no setting $name"))
    getproperty(receiver, Symbol(legacy))
end

receiver_mode(receiver) = Symbol(S.canonical_receiver_name(receiver.mode))

function code_configuration(receiver)
    (; k=receiver.ldpc_k, n=receiver.ldpc_n, npc=receiver.ldpc_npc,
       method=JunaCore.Juna._code_method(receiver),
       seed=JunaCore.Juna._code_seed(receiver, receiver.ldpc_k, receiver.ldpc_n, receiver.ldpc_npc),
       no4cycle=receiver.ldpc_no4cycle, compatibility_profile=receiver.compatibility_profile)
end

function receiver_names(names=RECEIVERS)
    S.receiver_names(names; allowed=RECEIVERS)
end

function receivers(settings; names=RECEIVERS)
    selected = receiver_names(names)
    result = []
    for name in selected
        facade = FACADES[name]
        isdefined(JunaCore, facade) || throw(ArgumentError("missing public receiver $facade"))
        options = merge(constructor_options(settings.modem),
            constructor_options(get(settings.receiver_options, name, Dict())))
        receiver = getfield(JunaCore, facade).Modulation(; options...)
        # Reject unsupported evidence configurations before code construction or replay.
        frame_schema_version(receiver)
        if !isempty(result)
            frame_schema_version(receiver) == frame_schema_version(first(result)) ||
                throw(ArgumentError("all receivers must share the frame evidence schema"))
            code_configuration(receiver) == code_configuration(first(result)) ||
                error("$name changes the shared LDPC construction specification")
            # The code graph, H, generator and permutations are read-only. Decoder scratch
            # remains owned by each receiver; only expensive identical construction is reused.
            receiver.code = JunaCore.Juna._code(first(result))
        end
        isvalid(receiver, settings.fc, settings.fs) || throw(ArgumentError(
            "invalid $name configuration at fc=$(settings.fc), fs=$(settings.fs)"))
        push!(result, receiver)
    end
    result
end

function check_inputs(data_dir)
    entries = []
    for capture in 1:4
        path = abspath(joinpath(data_dir, "red_$capture.mat"))
        isfile(path) && !islink(path) || throw(ArgumentError("missing regular input $path"))
        digest = sha_file(path)
        digest == RED_SHA256[capture] || throw(ArgumentError("capture hash differs: $path"))
        push!(entries, (; capture, path, sha256=digest, bytes=filesize(path)))
    end
    entries
end

function capture_data(path)
    data = MAT.matread(path)
    size(data["h_hat"]) == (768, 3, 4588) || error("unexpected Red h_hat geometry")
    size(data["phi_hat"]) == (3, 917600) || error("unexpected Red phi_hat geometry")
    p = data["params"]
    p["fs_delay"] == 19200 && p["fs_time"] == 96 && p["fc"] == 25000 ||
        error("unexpected Red sampling parameters")
    data
end

function channel_input(transmitted, capture_fs, modem_fs)
    capture_fs == modem_fs && return ComplexF64.(transmitted)
    result = vec(SignalAnalysis.resample(ComplexF64.(transmitted), capture_fs / modem_fs; dims=1))
    abs(length(result) / capture_fs - length(transmitted) / modem_fs) <= 1 / capture_fs + eps() ||
        error("resampling changed transmitted duration by more than one capture sample")
    all(isfinite, result) || error("resampling produced non-finite channel input")
    result
end
function modem_output(replayed, capture_fs, modem_fs)
    capture_fs == modem_fs && return ComplexF64.(replayed)
    result = vec(SignalAnalysis.resample(ComplexF64.(replayed), modem_fs / capture_fs; dims=1))
    abs(length(result) / modem_fs - length(replayed) / capture_fs) <= 1 / modem_fs + eps() ||
        error("resampling changed received duration by more than one modem sample")
    all(isfinite, result) || error("resampling produced non-finite modem output")
    result
end

function receiver_replay_origin(settings, guarded, support)
    known_start = settings.modem["sync"] === false
    discarded = known_start ? support.pre_guard_samples : 0
    known_start && get(settings.campaign, "timing", nothing) != "known_frame_start" &&
        error("receiver origin requires an explicit known-frame-start timing convention")
    known_start && discarded+1 != support.nominal_output_start_index &&
        error("recorded nominal replay origin differs from its guard offset")
    0 <= discarded < length(guarded) || error("invalid replay origin")
    # Restrict the receiver window to nominal time zero. Do not estimate a
    # waveform peak, correct propagation delay, or consult the payload.
    (; samples=@view(guarded[discarded+1:end]), discarded,
       receiver_start_capture_sample=discarded+1)
end

function snapshots(capture, channel_samples, count)
    last_start = capture_snapshot_limit(capture, channel_samples)
    last_start >= count || throw(ArgumentError("capture cannot supply $count distinct positions"))
    starts = count == 1 ? [1] : round.(Int, range(1, last_start; length=count))
    allunique(starts) || throw(ArgumentError("repeated channel snapshot"))
    support = [replay_support(capture, channel_samples; snapshot=start) for start in starts]
    (; starts, support,
       overlapping_windows=any(support[i].replay_support_end_seconds >
                               support[i + 1].replay_support_start_seconds
                               for i in 1:length(support)-1))
end

function decode(receiver, bits, received, settings)
    started = time_ns()
    try
        metrics, cfo = M.demodulate(receiver, length(bits), received, settings.fc, settings.fs)
        elapsed = (time_ns() - started) / 1e9
        length(metrics) == length(bits) || error("decoded metric count differs from payload")
        all(isfinite, metrics) && isfinite(cfo) || error("non-finite decoder output")
        errors = count((metrics .> 0) .!= bits)
        (; status="decoded", bit_errors=errors, decoded_bits=length(bits),
           frame_success=errors == 0, decode_seconds=elapsed, cfo=Float64(cfo), error="")
    catch exception
        exception isa InterruptException && rethrow()
        (; status="decode_error", bit_errors=nothing, decoded_bits=0,
           frame_success=false, decode_seconds=(time_ns() - started) / 1e9,
           cfo=nothing, error=sprint(showerror, exception))
    end
end

function source_evidence()
    package = dirname(dirname(pathof(JunaCore)))
    repository = dirname(package)
    files = sort(vcat([joinpath(root, file) for (root, _, files) in walkdir(joinpath(package, "src"))
                        for file in files if endswith(file, ".jl")],
                     [joinpath(root, file) for (root, _, files) in walkdir(joinpath(package, "tools", "ldpc"))
                        for file in files],
                     [joinpath(@__DIR__, file) for file in readdir(@__DIR__)
                        if endswith(file, ".jl") || endswith(file, ".py") ||
                           (endswith(file, ".toml") && file != "Manifest.toml")],
                     [joinpath(package, "Project.toml")]))
    git(arguments...) = try
        readchomp(pipeline(`git -C $repository $arguments`; stderr=devnull))
    catch
        "unavailable"
    end
    (; package_root=package, repository, commit=git("rev-parse", "HEAD"),
       dirty_state=git("status", "--porcelain=v1", "--untracked-files=all"),
       files=[(; path=abspath(path), sha256=sha_file(path),
                 archive=startswith(abspath(path), abspath(@__DIR__) * "/") ?
                    "source/experiment/" * relpath(path, @__DIR__) :
                    "source/JunaCore/" * relpath(path, package)) for path in files])
end

function environment_evidence()
    project = Base.active_project()
    project === nothing && error("the experiment needs an explicit Julia project")
    manifest = joinpath(dirname(project), "Manifest.toml")
    isfile(manifest) || error("resolve the experiment in an external environment before running")
    hostname = try
        readchomp(`hostname`)
    catch
        get(ENV, "COMPUTERNAME", get(ENV, "HOSTNAME", "unavailable"))
    end
    (; julia=string(VERSION), machine=Sys.MACHINE, kernel=string(Sys.KERNEL), hostname,
       threads=Threads.nthreads(), project,
       files=[(; path, sha256=sha_file(path), archive="environment/" * basename(path))
              for path in (project, manifest)])
end

function resolved_parameters(value)
    value === nothing && return nothing
    if value isa Real || value isa AbstractString || value isa Symbol ||
       value isa AbstractArray{<:Real}
        return value
    end
    omitted = (:code, :layout, :bp_scratch, :trace, :last_trace)
    Dict(string(field) => resolved_parameters(getfield(value, field))
         for field in fieldnames(typeof(value)) if !(field in omitted) &&
             !endswith(string(field), "_trace"))
end

function code_evidence(receiver)
    if hasfield(typeof(receiver), :code)
        code = getfield(receiver, :code)
        code === nothing && error("receiver did not build its LDPC code during warmup")
        column_degrees = Int.(vec(sum(code.H; dims=1)))
        row_degrees = Int.(vec(sum(code.H; dims=2)))
        histogram(values) = Dict(string(value) => count(==(value), values) for value in unique(values))
        evidence = (; k=code.k, n=code.n, npc=code.npc, method=code.method,
           seed=code.seed, no4cycle=code.no4cycle,
           code_rate=code.k / code.n, parity_shape=collect(size(code.H)),
           generator_shape=collect(size(code.gen)), graph_edges=sum(column_degrees),
           variable_degree_histogram=histogram(column_degrees), check_degree_histogram=histogram(row_degrees),
           parity_sha256=sha_payload(vec(code.H)), generator_sha256=sha_payload(vec(code.gen)),
           matrix_hash_encoding="column-major bytes, 0=false and 1=true",
           index_hash_encoding="comma-separated decimal 1-based indices, UTF-8, no final newline",
           systematic_permutation=code.icols, inverse_systematic_permutation=code.invperm,
           systematic_permutation_sha256=sha_indices(code.icols),
           inverse_systematic_permutation_sha256=sha_indices(code.invperm))
        if code.method == "frame_sparse"
            # This builder chooses npc distinct checks per message column;
            # identity parity columns have degree one. It does not remove cycles.
            evidence = merge(evidence, (; degree_scope="message_columns", no4cycle_enforced=false))
        end
        if receiver.ldpc_scope === :frame
            owners = zeros(Int, code.n)
            for (symbol, layout) in enumerate(receiver.layout), bit in layout.bit_indices
                owners[bit] == 0 || error("codeword bit appears in more than one OFDM symbol")
                owners[bit] = symbol
            end
            all(>(0), owners) || error("frame codeword mapping omits bits")
            crossing = count(check -> length(unique(owners[check])) > 1, code.check_vars)
            return merge(evidence, (; check_variables=code.check_vars,
                codeword_symbol_indices=owners, cross_symbol_checks=crossing))
        end
        evidence
    elseif hasfield(typeof(receiver), :base)
        code_evidence(getfield(receiver, :base))
    else
        error("cannot record LDPC identity for $(typeof(receiver))")
    end
end

function pilot_evidence(receiver)
    receiver.ldpc_scope === :frame && return frame_pilot_evidence(receiver)
    code, layout = receiver.code, receiver.layout
    placement = receiver.pilot_placement
    message_positions = JunaCore.Juna._message_pilot_positions(receiver, code.k)
    known_codeword_indices = [code.invperm[code.n - code.k + position] for position in message_positions]
    message_mask, codeword_mask = falses(code.k), falses(code.n)
    message_mask[message_positions] .= true
    codeword_mask[known_codeword_indices] .= true
    bit_indices = vec(layout.bit_indices)
    bpc = Int(receiver.bpc)
    known_per_tone = [count(index -> index > 0 && codeword_mask[index], column)
                      for column in eachcol(layout.bit_indices)]
    known_symbols = layout.coded_idx[findall(==(bpc), known_per_tone)]
    outer_count = placement === :before_encoding ? 0 : length(layout.pilot_idx)
    filler_count = placement === :before_encoding ? 0 : length(layout.data_idx) - length(layout.coded_idx)
    if placement === :before_encoding
        sort(bit_indices) == collect(1:code.n) || error("codeword-to-tone mapping is not a permutation")
        Set(known_symbols) == Set(layout.pilot_idx) || error("known coded symbols differ from pilot tones")
        layout.active == layout.coded_idx || error("before-encoding mode adds non-codeword carriers")
        sum(known_per_tone) == bpc * length(known_symbols) || error("known bits are not complete symbols")
    end
    (; placement, bits_per_carrier=bpc, input_bits=code.k, coded_bits=code.n,
       known_input_bits=length(message_positions), known_coded_bits=length(known_codeword_indices),
       payload_bits_per_block=code.k - length(message_positions),
       input_pilot_fraction=length(message_positions) / code.k,
       coded_pilot_fraction=length(known_codeword_indices) / code.n,
       known_coded_symbols=length(known_symbols), partial_known_coded_symbols=count(x -> 0 < x < bpc, known_per_tone),
       outer_comb_symbols=outer_count, filler_symbols=filler_count,
       null_carriers=Int(receiver.nc) - length(layout.active),
       known_message_positions=message_positions, known_codeword_indices,
       known_message_bits=[JunaCore.Juna._known_inner_bit(receiver, position) for position in message_positions],
       message_mask=Int.(message_mask), codeword_mask=Int.(codeword_mask),
       message_mask_sha256=sha_payload(message_mask), codeword_mask_sha256=sha_payload(codeword_mask),
       bit_indices, bit_indices_shape=collect(size(layout.bit_indices)),
       bit_indices_sha256=sha_indices(bit_indices), coded_carriers=layout.coded_idx,
       active_carriers=layout.active, pilot_carriers=layout.pilot_idx,
       known_coded_carriers=known_symbols,
       index_hash_encoding="comma-separated decimal 1-based indices, UTF-8, no final newline",
       mask_hash_encoding="one byte per bit, 0=unknown and 1=known")
end

function frame_pilot_evidence(receiver)
    code, layouts = receiver.code, receiver.layout
    positions = JunaCore.Juna._message_pilot_positions(receiver, code.k)
    known = [code.invperm[code.n - code.k + p] for p in positions]
    message_mask, codeword_mask = falses(code.k), falses(code.n)
    message_mask[positions] .= true
    codeword_mask[known] .= true
    bpc = Int(receiver.bpc)
    before_encoding = receiver.pilot_placement === :before_encoding
    extended = frame_schema_version(receiver) == 4
    symbols = map(enumerate(layouts)) do (symbol, layout)
        bits = vec(layout.bit_indices)
        known_per_tone = [count(bit -> codeword_mask[bit], column) for column in eachcol(layout.bit_indices)]
        known_carriers = layout.coded_idx[findall(==(bpc), known_per_tone)]
        partial_known = count(value -> 0 < value < bpc, known_per_tone)
        if before_encoding
            known_carriers == layout.pilot_idx || error("frame known symbols differ from pilot tones")
            sum(known_per_tone) == bpc * length(known_carriers) || error("frame has partial known symbols")
            layout.active == layout.coded_idx || error("frame has non-codeword carriers")
        else
            receiver.pilot_placement === :outer_comb || error("unknown frame pilot placement")
            isempty(intersect(layout.pilot_idx, layout.coded_idx)) ||
                error("outer pilot overlaps a coded carrier")
        end
        evidence = (; ofdm_symbol=symbol, bit_indices=bits, bit_indices_shape=collect(size(layout.bit_indices)),
            bit_indices_sha256=sha_indices(bits), coded_carriers=layout.coded_idx,
            active_carriers=layout.active, pilot_carriers=layout.pilot_idx,
            known_coded_carriers=known_carriers, known_coded_symbols=length(known_carriers),
            partial_known_coded_symbols=partial_known, null_carriers=Int(receiver.nc)-length(layout.active))
        if extended
            outer = before_encoding ? Int[] : copy(layout.pilot_idx)
            filler = before_encoding ? Int[] : copy(layout.data_idx[length(layout.coded_idx)+1:end])
            return merge(evidence, (; outer_pilot_carriers=outer, filler_carriers=filler,
                outer_comb_symbols=length(outer), filler_symbols=length(filler)))
        end
        evidence
    end
    bits = vcat([symbol.bit_indices for symbol in symbols]...)
    sort(bits) == collect(1:code.n) || error("frame mapping is not a full codeword permutation")
    outer_count = before_encoding ? 0 : sum(length(layout.pilot_idx) for layout in layouts)
    filler_count = before_encoding ? 0 : sum(length(layout.data_idx)-length(layout.coded_idx) for layout in layouts)
    evidence = (; ldpc_scope=:frame, placement=receiver.pilot_placement, bits_per_carrier=bpc,
       input_bits=code.k, coded_bits=code.n, ofdm_symbols_per_frame=length(layouts),
       codewords_per_frame=1, known_input_bits=length(positions), known_coded_bits=length(known),
       payload_bits_per_codeword=M.bitspersymbol(receiver), input_pilot_fraction=length(positions)/code.k,
       coded_pilot_fraction=length(known)/code.n,
       known_coded_symbols=sum(symbol.known_coded_symbols for symbol in symbols),
       partial_known_coded_symbols=sum(symbol.partial_known_coded_symbols for symbol in symbols),
       outer_comb_symbols=outer_count, filler_symbols=filler_count,
       null_carriers=first(symbols).null_carriers, known_message_positions=positions,
       known_codeword_indices=known,
       known_message_bits=[JunaCore.Juna._known_inner_bit(receiver, p) for p in positions],
       message_mask=Int.(message_mask), codeword_mask=Int.(codeword_mask),
       message_mask_sha256=sha_payload(message_mask), codeword_mask_sha256=sha_payload(codeword_mask),
       bit_indices=bits, bit_indices_shape=[bpc, length(first(layouts).coded_idx), length(layouts)],
       bit_indices_sha256=sha_indices(bits), symbol_layouts=symbols,
       index_hash_encoding="comma-separated decimal 1-based indices, UTF-8, no final newline",
       mask_hash_encoding="one byte per bit, 0=unknown and 1=known")
    extended ? merge(evidence, (; frame_crc_bits=receiver.frame_crc_bits,
        nonpilot_input_bits=code.k-length(positions))) : evidence
end

function archive_files(output, entries)
    for entry in entries
        destination = joinpath(output, entry.archive)
        mkpath(dirname(destination))
        cp(entry.path, destination)
        sha_file(destination) == entry.sha256 || error("source changed while archiving $(entry.path)")
    end
end

function record_trace(receiver, name, outcome, path)
    if name in ("standard", "partial_fft") && receiver.ldpc_scope !== :frame
        trace = (; receiver=name, refinement_objective=string(M.refinement_objective(receiver)))
    elseif isdefined(JunaCore.Juna, :receiver_trace)
        trace = JunaCore.Juna.receiver_trace(receiver)
    elseif outcome.status == "decode_error"
        trace = (; receiver=name, status="decoder_failed_before_trace", error=outcome.error)
    else
        error("$name requires JunaCore.Juna.receiver_trace(receiver)")
    end
    write_json(path, trace)
end

function make_output(path)
    repository = realpath(joinpath(@__DIR__, "../.."))
    output = abspath(path)
    current = output
    while !ispath(current)
        current = dirname(current)
    end
    existing = realpath(current)
    (existing == repository || startswith(existing, repository * "/")) &&
        throw(ArgumentError("experiment outputs must be outside the repository"))
    ispath(output) && throw(ArgumentError("output already exists: $output"))
    mkpath(output)
    mkpath(joinpath(output, "traces"))
    output
end

function geometry_evidence(settings, receiver, pilot, transmit_samples::Integer, channel_samples::Integer)
    frame_coding = receiver.ldpc_scope === :frame
    layout = frame_coding ? first(receiver.layout) : receiver.layout
    geometry = (; payload_bits=settings.nbits,
        payload_bits_per_block=M.bitspersymbol(receiver),
        blocks_per_frame=cld(settings.nbits, M.bitspersymbol(receiver)),
        transmit_samples=transmit_samples, transmit_seconds=transmit_samples / settings.fs,
        channel_input_samples=channel_samples, active_carriers=length(layout.active),
        outer_pilots=pilot.outer_comb_symbols, known_coded_pilots=pilot.known_coded_symbols,
        filler_symbols=pilot.filler_symbols, null_carriers=pilot.null_carriers,
        known_input_bits=pilot.known_input_bits, known_coded_bits=pilot.known_coded_bits,
        bands=length(layout.bands),
        partial_fft_parts=Int(receiver.partial_fft_parts), ldpc_n=receiver.ldpc_n)
    if frame_coding
        symbols = length(receiver.layout)
        sync_samples = JunaCore.Juna._sync_overhead(receiver, settings.fs)
        occupied_samples = symbols * (Int(receiver.nc)+Int(receiver.np)) + sync_samples
        settings.nbits <= pilot.payload_bits_per_codeword || error("payload exceeds the single frame codeword")
        geometry = (; payload_bits=settings.nbits, ldpc_scope=:frame,
            payload_bits_per_codeword=pilot.payload_bits_per_codeword, codewords_per_frame=1,
            ofdm_symbols_per_frame=symbols, blocks_per_frame=symbols,
            frame_duration_s=receiver.frame_duration_s, sync_samples,
            occupied_samples, trailing_padding_samples=transmit_samples-occupied_samples,
            transmit_samples=transmit_samples, transmit_seconds=transmit_samples/settings.fs,
            channel_input_samples=channel_samples, active_carriers=length(layout.active),
            outer_pilots=pilot.outer_comb_symbols, known_coded_pilots=pilot.known_coded_symbols,
            filler_symbols=pilot.filler_symbols,
            null_carriers=pilot.null_carriers, known_input_bits=pilot.known_input_bits,
            known_coded_bits=pilot.known_coded_bits, bands=length(layout.bands),
            partial_fft_parts=Int(receiver.partial_fft_parts), ldpc_n=receiver.ldpc_n)
        if frame_schema_version(receiver) == 4
            geometry = merge(geometry, (; frame_crc_bits=receiver.frame_crc_bits,
                frame_ofdm_symbols_requested=receiver.frame_ofdm_symbols))
        end
    end
    geometry
end

function run(settings, config_path, data_dir, output; preflight=false)
    inputs = check_inputs(data_dir)
    source = source_evidence()
    environment = environment_evidence()
    methods = receivers(settings)
    println("Input hashes verified; checking clean payload-exact warmup for retained receivers")
    flush(stdout)
    resolved = Dict(name => resolved_parameters(receiver) for (name, receiver) in zip(RECEIVERS, methods))
    settings.fc == 25000 || throw(ArgumentError("Red replay requires modem_fc=25000"))
    warm_bits = rand(MersenneTwister(settings.seed), Bool, settings.nbits)
    warm_tx = M.modulate(first(methods), warm_bits, settings.fc, settings.fs)
    length(warm_tx) == M.signallength(first(methods), settings.nbits, settings.fc, settings.fs) ||
        error("transmit sample count disagrees with public signallength")
    for (name, receiver) in zip(RECEIVERS, methods)
        M.modulate(receiver, warm_bits, settings.fc, settings.fs) == warm_tx ||
            error("$name changes the shared transmitted waveform")
        result = decode(receiver, warm_bits, warm_tx, settings)
        result.frame_success || error("$name fails the clean payload-exact warmup: $(result.error)")
        println("Clean warmup passed: $name")
        flush(stdout)
    end
    channel_samples = length(channel_input(warm_tx, 19200.0, settings.fs))
    codes = Dict(name => code_evidence(receiver) for (name, receiver) in zip(RECEIVERS, methods))
    all(code == first(values(codes)) for code in values(codes)) ||
        error("receivers did not construct the same LDPC code")
    pilots = Dict(name => pilot_evidence(receiver) for (name, receiver) in zip(RECEIVERS, methods))
    all(pilot == first(values(pilots)) for pilot in values(pilots)) ||
        error("receivers did not construct identical pilot masks and codeword mappings")
    all(methods[i].bp_scratch !== methods[j].bp_scratch for i in eachindex(methods) for j in (i+1):length(methods)) ||
        error("receivers unexpectedly share mutable decoder scratch")
    frame_coding = first(methods).ldpc_scope === :frame
    geometry = geometry_evidence(settings, first(methods), pilots["standard"], length(warm_tx), channel_samples)
    schedules = []
    for capture_id in settings.captures
        data = capture_data(inputs[capture_id].path)
        for hydrophone in settings.hydrophones
            capture = capture_from_dict(data; receiver=hydrophone, name="red_$capture_id")
            schedule = snapshots(capture, channel_samples, settings.frames)
            push!(schedules, (; capture=capture_id, hydrophone, schedule...))
            println("Replay support checked: red$capture_id h$hydrophone, ",
                "$(length(schedule.starts)) distinct positions, overlapping=$(schedule.overlapping_windows)")
            flush(stdout)
        end
    end
    println("Preflight passed: $(length(schedules)) paths, $(settings.frames) positions/path, ",
            "$(length(warm_tx)) transmit samples, $channel_samples capture samples")
    sha_file(config_path) == settings.configuration_sha256 || error("configuration changed during preflight")
    for entry in inputs
        sha_file(entry.path) == entry.sha256 || error("input changed during preflight: $(entry.path)")
    end
    preflight && return nothing
    output = make_output(output)
    archive_files(output, source.files)
    archive_files(output, environment.files)
    expected = length(schedules) * settings.frames * length(settings.snrs) * length(RECEIVERS)
    schema_version = frame_schema_version(first(methods))
    manifest = (; schema_version, scope=settings.smoke ? "smoke" : "full",
        created_utc=string(now(UTC)), configuration=settings.config,
        configuration_sha256=settings.configuration_sha256, source, inputs, environment,
        resolved_receivers=resolved, ldpc_codes=codes, pilot_layouts=pilots, geometry,
        replay=(; capture_fs=19200.0, capture_fc=25000.0, snapshot_rate=96.0,
            modem_fs=settings.fs, modem_fc=settings.fc, tap_count=768, snapshots=4588,
            phase_samples=917600, tap_order="reversed stored h_hat axis",
            interpolation="not-a-knot cubic taps and measured phi_hat phase/delay warp",
            boundary_guards="delay offsets extend their endpoint values into added zero-signal guards; measured tap/phase reads remain within support",
            rate_conversion="SignalAnalysis.resample at modem/capture rate ratio; no passband conversion",
            receiver_origin=first(methods).sync ? "guarded replay buffer followed by preamble acquisition" :
                "recorded nominal input-frame origin; discard pre_guard_samples before resampling; retain channel delays and remaining tail"),
        matrix=(; captures=settings.captures, hydrophones=settings.hydrophones,
            snr_db=settings.snrs, frames=settings.frames, receivers=collect(RECEIVERS),
            frame_rows=expected, aggregate_rows=expected ÷ settings.frames),
        noise=(; model="complex_awgn", snr_reference=first(methods).sync ?
                "mean power of complete noiseless replay waveform including guards and tail" :
                "mean power of noiseless receiver window from nominal frame origin including remaining tail",
            pairing="identical received waveform across receivers; common unit noise across SNR points",
            correlation="frame channel windows may overlap; measured channel states are not independent"),
        metrics=(; ber="decoded payload bit errors / successfully returned payload bits",
            ber_bounds="decode errors are erasures; lower/upper bounds include all scheduled payload bits",
            psr="exact complete payload recoveries / scheduled frames",
            goodput="exactly recovered payload bits / sum of transmitted frame durations including synchronization and guard",
            timing="public demodulate wall seconds after clean roundtrip warmup; separate from airtime goodput"),
        schedules, command=copy(ARGS), warmup="one clean payload-exact frame per receiver")
    manifest_path = joinpath(output, "manifest.json")
    write_json(manifest_path, manifest)
    cp(config_path, joinpath(output, "config.toml"))
    sha_file(joinpath(output, "config.toml")) == settings.configuration_sha256 ||
        error("configuration changed while archiving")
    records = NamedTuple[]
    frame_columns = frame_coding ? (FRAME_COLUMNS..., FRAME_TIMING_COLUMNS...) : FRAME_COLUMNS
    open(joinpath(output, "frames.csv"), "w") do io
        write_row(io, frame_columns)
        for capture_id in settings.captures
            data = capture_data(inputs[capture_id].path)
            for hydrophone in settings.hydrophones
                capture = capture_from_dict(data; receiver=hydrophone, name="red_$capture_id")
                schedule = only(s for s in schedules if s.capture == capture_id && s.hydrophone == hydrophone)
                for frame in 1:settings.frames
                    payload_seed = settings.seed + 100_000 * capture_id + frame
                    noise_seed = settings.seed + 10_000_000 + 100_000 * capture_id + 1_000 * hydrophone + frame
                    bits = rand(MersenneTwister(payload_seed), Bool, settings.nbits)
                    tx = M.modulate(first(methods), bits, settings.fc, settings.fs)
                    for (name, receiver) in zip(RECEIVERS, methods)
                        M.modulate(receiver, bits, settings.fc, settings.fs) == tx ||
                            error("$name changes the shared transmitted waveform")
                    end
                    length(tx) == length(warm_tx) || error("frame length changed")
                    input = channel_input(tx, capture.fs, settings.fs)
                    support = schedule.support[frame]
                    guarded = apply_capture(capture, input; snapshot=schedule.starts[frame])
                    length(guarded) == support.guarded_output_samples || error("raw replay length differs from support")
                    origin = receiver_replay_origin(settings, guarded, support)
                    clean = modem_output(origin.samples, capture.fs, settings.fs)
                    timing = (; raw_guarded_replay_sha256=sha_signal(guarded), raw_guarded_replay_samples=length(guarded),
                        discarded_replay_guard_samples=origin.discarded,
                        receiver_start_capture_sample=origin.receiver_start_capture_sample,
                        receiver_input_samples=length(clean))
                    power = mean(abs2, clean)
                    isfinite(power) && power > 0 || error("nonpositive or nonfinite replay power")
                    rng = MersenneTwister(noise_seed)
                    unit_noise = (randn(rng, length(clean)) .+ im .* randn(rng, length(clean))) ./ sqrt(2)
                    for snr in settings.snrs
                        target_noise_power = power / 10.0^(snr / 10)
                        noise = sqrt(target_noise_power) .* unit_noise
                        received = clean .+ noise
                        common = (; capture=capture_id, hydrophone, snr_db=snr, frame,
                            snapshot=schedule.starts[frame],
                            channel_start_s=support.replay_support_start_seconds,
                            channel_stop_s=support.replay_support_end_seconds,
                            payload_seed, noise_seed, payload_sha256=sha_payload(bits),
                            transmitted_sha256=sha_signal(tx), replayed_sha256=sha_signal(clean),
                            noise_sha256=sha_signal(noise), received_sha256=sha_signal(received),
                            payload_bits=length(bits), transmit_samples=length(tx),
                            transmit_seconds=length(tx) / settings.fs, reference_power=power,
                            target_noise_power, measured_noise_power=mean(abs2, noise))
                        for (name, receiver) in zip(RECEIVERS, methods)
                            outcome = decode(receiver, bits, copy(received), settings)
                            trace_file = "traces/red$(capture_id)_h$(hydrophone)_s$(Int(snr))_f$(frame)_$(name).json"
                            record_trace(receiver, name, outcome, joinpath(output, trace_file))
                            row = (; common..., receiver=name, outcome..., trace_file,
                                   trace_sha256=sha_file(joinpath(output, trace_file)))
                            frame_coding && (row = merge(row, timing))
                            write_row(io, (getproperty(row, key) for key in frame_columns))
                            push!(records, row)
                        end
                        flush(io)
                    end
                    println("red$capture_id h$hydrophone frame $frame/$(settings.frames); $(length(records))/$expected records")
                    flush(stdout)
                end
            end
        end
    end
    length(records) == expected || error("incomplete campaign")
    for entry in source.files
        sha_file(entry.path) == entry.sha256 || error("source changed during campaign: $(entry.path)")
    end
    for entry in environment.files
        sha_file(entry.path) == entry.sha256 || error("environment changed during campaign: $(entry.path)")
    end
    sha_file(config_path) == settings.configuration_sha256 || error("configuration changed during campaign")
    for entry in inputs
        sha_file(entry.path) == entry.sha256 || error("input changed during campaign: $(entry.path)")
    end
    aggregates = aggregate(records)
    open(joinpath(output, "aggregate.csv"), "w") do io
        write_row(io, keys(first(aggregates)))
        for row in aggregates; write_row(io, values(row)); end
    end
    write_json(joinpath(output, "completion.json"), (; schema_version,
        status="complete", finished_utc=string(now(UTC)), frame_rows=length(records),
        aggregate_rows=length(aggregates), manifest_sha256=sha_file(manifest_path),
        frames_sha256=sha_file(joinpath(output, "frames.csv")),
        aggregate_sha256=sha_file(joinpath(output, "aggregate.csv"))))
    println("Campaign files written: $output; validate the package before treating it as complete evidence.")
    output
end

function aggregate(records)
    rows = NamedTuple[]
    keys = sort(unique((r.capture, r.hydrophone, r.snr_db, r.receiver) for r in records))
    for (capture, hydrophone, snr_db, receiver) in keys
        group = filter(r -> (r.capture, r.hydrophone, r.snr_db, r.receiver) ==
                            (capture, hydrophone, snr_db, receiver), records)
        total_bits = sum(r.payload_bits for r in group)
        decoded_bits = sum(r.decoded_bits for r in group)
        bit_errors = sum(something(r.bit_errors, 0) for r in group)
        exact_frames = count(r.frame_success for r in group)
        delivered_bits = sum(r.frame_success ? r.payload_bits : 0 for r in group)
        transmit_seconds = sum(r.transmit_seconds for r in group)
        times = [r.decode_seconds for r in group]
        push!(rows, (; capture, hydrophone, snr_db, receiver, frames=length(group),
            decoded_frames=count(r.status == "decoded" for r in group),
            decode_errors=count(r.status != "decoded" for r in group), total_bits,
            decoded_bits, bit_errors, decoded_ber=decoded_bits == 0 ? nothing : bit_errors / decoded_bits,
            ber_lower=bit_errors / total_bits,
            ber_upper=(bit_errors + total_bits - decoded_bits) / total_bits,
            exact_frames, psr=exact_frames / length(group), delivered_bits, transmit_seconds,
            configured_rate_bps=total_bits / transmit_seconds,
            payload_goodput_bps=delivered_bits / transmit_seconds,
            decode_seconds_mean=mean(times), decode_seconds_median=median(times),
            decode_seconds_max=maximum(times)))
    end
    rows
end

function main(args=ARGS)
    options = Dict{String,String}()
    flags = Set{String}()
    index = 1
    while index <= length(args)
        arg = args[index]
        if arg in ("--preflight", "--smoke", "--help")
            push!(flags, arg)
        elseif arg in ("--config", "--data-dir", "--output")
            index += 1
            index <= length(args) || error("missing value for $arg")
            options[arg] = args[index]
        else
            error("unknown argument $arg")
        end
        index += 1
    end
    if "--help" in flags
        println("run.jl --config FILE --data-dir DIR [--output EXTERNAL_DIR] [--preflight | --smoke]")
        return
    end
    for option in ("--config", "--data-dir")
        haskey(options, option) || error("required option $option")
    end
    settings = read_configuration(options["--config"]; smoke="--smoke" in flags)
    settings.campaign["configuration_status"] == "wiring_example" &&
        !("--smoke" in flags || "--preflight" in flags) && error(
            "the wiring example cannot launch a full sweep; provide the chosen experiment configuration")
    default_output = joinpath(homedir(), ".local", "share", "JunaV2", "experiments",
        "red12_" * Dates.format(now(UTC), "yyyymmddTHHMMSS") * "_" * string(getpid()))
    run(settings, options["--config"], options["--data-dir"],
        get(options, "--output", default_output); preflight="--preflight" in flags)
end

end # module Red12Campaign

if abspath(PROGRAM_FILE) == @__FILE__
    Red12Campaign.main()
end
