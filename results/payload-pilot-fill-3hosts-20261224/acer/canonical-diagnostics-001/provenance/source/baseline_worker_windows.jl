#!/usr/bin/env julia
module PilotGridBaselineWorker

using Dates, LinearAlgebra, Random, Serialization, SHA, Statistics, TOML
include(joinpath(@__DIR__, "speed01_acquisition.jl"))

const PILOTS = ("p07", "p10", "p12", "p18", "p20", "p22")
const RECEIVERS = ("standard_ofdm", "partial_fft")
const FRAME_GEOMETRY = Dict(
    (1024, "1/4") => (; n=10200, k=2550, symbols=5),
    (1024, "1/2") => (; n=10200, k=5100, symbols=5),
    (2048, "1/4") => (; n=12240, k=3060, symbols=3),
    (2048, "1/2") => (; n=12240, k=6120, symbols=3))
const DISK_RESERVE_BYTES = 10 * 1024^3
const ORIGINAL_GRID_SHA256 = "80c84757b5b55a5fd6bd31472b5a361d4914cb4df578e8dc19fb44d9a5341fa8"
const ARTIFACTS = ("input.toml", "state.jls", "standard_ofdm.toml", "partial_fft.toml")
call(f, args...; kwargs...) = Base.invokelatest(f, args...; kwargs...)
sha_file(path) = bytes2hex(open(SHA.sha256, path))
bits_sha(bits) = bytes2hex(SHA.sha256(UInt8.(bits)))
utcnow() = string(now(UTC))

function checked_integer(value, label)
    value isa Integer && !(value isa Bool) || error("$label must be an integer")
    Int(value)
end

function configuration_name(N, rate, pilot)
    haskey(FRAME_GEOMETRY, (N, rate)) || error("unsupported frame geometry")
    "n$N$(rate == "1/2" ? "-r05" : "")-$pilot"
end

function safe_case(record)
    pilot = String(record["pilot"])
    pilot in PILOTS || error("pilot outside the approved grid")
    h, red, snr, frame = (checked_integer(record[k], k) for k in ("hydrophone", "red", "snr_db", "frame"))
    h in 1:3 && red in 1:4 && snr in (10, 20, 30) && frame in 1:47 ||
        error("case outside the approved grid")
    N = checked_integer(record["N"], "N")
    rate = String(record["rate"])
    configuration = configuration_name(N, rate, pilot)
    payload_bits = checked_integer(record["payload_bits"], "payload_bits")
    0 < payload_bits <= FRAME_GEOMETRY[(N, rate)].k || error("invalid registered payload length")
    checked_integer(record["bp_iteration_limit"], "bp_iteration_limit") == 8 ||
        error("baseline BP iteration limit changed")
    denominator = rate == "1/4" ? 4 : 2
    id = "n$N-r$denominator-$pilot-snr$(lpad(snr, 2, '0'))-red$red-h$h-f$(lpad(frame, 2, '0'))"
    record["case_id"] == id || error("case identifier disagrees with its coordinates")
    record["configuration"] == configuration || error("configuration changed")
    (; case_id=id, pilot, configuration, h, red, snr, frame, N, rate, payload_bits)
end

function configuration_spec(settings, path, pilot)
    pilot in PILOTS || error("pilot outside the approved grid")
    N = checked_integer(settings.modem["nc"], "nc")
    n = checked_integer(settings.modem["ldpc_n"], "ldpc_n")
    k = checked_integer(settings.modem["ldpc_k"], "ldpc_k")
    rate = k > 0 && 4 * k == n ? "1/4" : k > 0 && 2 * k == n ? "1/2" : error("unsupported code rate")
    configuration = configuration_name(N, rate, pilot)
    basename(path) == configuration * ".toml" || error("configuration filename disagrees with its geometry")
    expected = FRAME_GEOMETRY[(N, rate)]
    n == expected.n && k == expected.k &&
        settings.modem["frame_ofdm_symbols"] == expected.symbols &&
        settings.modem["bp_iterations"] == 8 && settings.frames == 47 && settings.seed == 4 ||
        error("baseline configuration changed")
    payload_bits = checked_integer(settings.nbits, "configured payload_bits")
    0 < payload_bits <= expected.k && settings.config["campaign"]["payload_bits"] == payload_bits ||
        error("configured payload geometry changed")
    (; configuration, pilot, N, rate, payload_bits)
end

function validate_case_context(spec, context)
    derived = configuration_spec(context.settings, context.configuration * ".toml", context.pilot)
    all(getproperty(spec, key) == getproperty(derived, key)
        for key in (:configuration, :pilot, :N, :rate, :payload_bits)) ||
        error("case disagrees with its frozen configuration")
    context.N == derived.N && context.rate == derived.rate && context.payload_bits == derived.payload_bits ||
        error("context geometry changed")
    expected = FRAME_GEOMETRY[(spec.N, spec.rate)]
    context.code.n == expected.n && context.code.k == expected.k &&
        length(context.plan.layouts) == expected.symbols && context.plan.payload_length == spec.payload_bits ||
        error("context code or layout geometry changed")
    nothing
end

function validate_registered_cases(cases, registration)
    registration["schema_version"] == 2 &&
        registration["scope"] == "payload_pilot_fill_fresh_complete_points" &&
        registration["admitted_evidence_policy"] == "fresh_complete_point" &&
        registration["decoder_iterations"] == 8 || error("registration scope changed")
    planpath = String(registration["case_plan_path"])
    isabspath(planpath) && isfile(planpath) && !islink(planpath) &&
        sha_file(planpath) == registration["case_plan_sha256"] || error("registered case plan changed")
    plan = safe_case.(TOML.parsefile(planpath)["cases"])
    !isempty(plan) && allunique(x.case_id for x in plan) &&
        length(plan) == registration["input_cases"] &&
        2 * length(plan) == registration["receiver_decodes"] || error("case-plan population changed")
    byid = Dict(x.case_id => x for x in plan)
    !isempty(cases) && allunique(x.case_id for x in cases) &&
        all(get(byid, x.case_id, nothing) == x for x in cases) || error("batch is not a subset of the registered case plan")
    entries = registration["configurations"]
    allunique(x["configuration"] for x in entries) || error("duplicate registered configuration")
    configurations = Dict(String(x["configuration"]) => x for x in entries)
    Set(x.configuration for x in plan) == Set(keys(configurations)) || error("registered configuration scope differs")
    for spec in plan
        entry = configurations[spec.configuration]
        all(entry[string(key)] == getproperty(spec, key) for key in (:configuration, :pilot, :N, :rate, :payload_bits)) ||
            error("case plan disagrees with registered configuration")
    end
    for (configuration, entry) in configurations
        path = joinpath(registration["config_root"], configuration * ".toml")
        isfile(path) && !islink(path) && sha_file(path) == entry["configuration_sha256"] ||
            error("registered configuration source changed")
        raw = TOML.parsefile(path)
        settings = (; modem=raw["modem"], config=raw, nbits=raw["campaign"]["payload_bits"],
                     frames=raw["campaign"]["frames"], seed=raw["campaign"]["seed"])
        derived = configuration_spec(settings, path, entry["pilot"])
        all(entry[string(key)] == value for (key, value) in pairs(derived)) ||
            error("configuration manifest disagrees with its frozen source")
    end
    nothing
end

function verify_disk_reserve(output; available_bytes=diskstat(output).available)
    available_bytes >= DISK_RESERVE_BYTES || error("disk free space is below the 10 GiB reserve")
    nothing
end

function verify_files(entries)
    seen = Set{String}()
    for entry in entries
        path = String(entry["path"])
        isabspath(path) && isfile(path) && !islink(path) || error("not a regular absolute source: $path")
        path in seen && error("duplicate registered file: $path")
        push!(seen, path)
        filesize(path) == Int(entry["bytes"]) && sha_file(path) == entry["sha256"] ||
            error("registered file changed: $path")
    end
    !isempty(seen) || error("empty registered file closure")
    nothing
end

function verify_lock(registration)
    lockpath = String(registration["lock_path"])
    isabspath(lockpath) && isfile(lockpath) && !islink(lockpath) ||
        error("invalid numerical lock path")
    if Sys.iswindows()
        ownerpath = String(get(registration, "lock_owner_file", ""))
        token = String(get(registration, "lock_token", ""))
        isfile(ownerpath) && !isempty(token) && read(ownerpath, String) == token ||
            error("Windows numerical lock owner is absent or changed")
        return nothing
    end
    fd = parse(Int, get(ENV, "PILOT_BASELINE_LOCK_FD", "-1"))
    fd >= 3 || error("missing inherited numerical-lock descriptor")
    fdpath = "/proc/self/fd/$fd"
    realpath(fdpath) == realpath(lockpath) || error("inherited descriptor is not the registered numerical lock")
    expected = (registration["lock_device"], registration["lock_inode"])
    (stat(lockpath).device, stat(lockpath).inode) == expected &&
        (stat(fdpath).device, stat(fdpath).inode) == expected || error("numerical lock inode changed")
    info = read("/proc/self/fdinfo/$fd", String)
    occursin(r"lock:\s+\d+:\s+FLOCK\s+ADVISORY\s+WRITE\s+", info) ||
        error("the inherited descriptor does not hold an exclusive flock")
    ccall(:flock, Cint, (Cint, Cint), fd, 2 | 4) == 0 || error("exclusive numerical lock lost")
    (stat(lockpath).device, stat(lockpath).inode) == expected || error("numerical lock pathname changed")
    nothing
end

function fsync_directory(path)
    Sys.iswindows() && return nothing
    fd = ccall(:open, Cint, (Cstring, Cint), path, 0 | 0x10000)
    fd >= 0 || error("cannot open directory for durability: $path")
    try
        ccall(:fsync, Cint, (Cint,), fd) == 0 || error("directory fsync failed")
    finally
        ccall(:close, Cint, (Cint,), fd)
    end
end

function sync_file(io, path)
    status = if Sys.iswindows()
        ccall((:_commit, "msvcrt"), Cint, (Cint,), Base.fd(io))
    else
        ccall(:fsync, Cint, (Cint,), Base.fd(io))
    end
    status == 0 || error("file sync failed: $path")
end

function atomic_new(writer, path)
    ispath(path) && error("refusing to overwrite $path")
    temp, io = mktemp(dirname(path); cleanup=false)
    try
        writer(io)
        flush(io)
        sync_file(io, path)
        close(io)
        ispath(path) && error("destination appeared while writing: $path")
        mv(temp, path; force=false)
        fsync_directory(dirname(path))
    finally
        isopen(io) && close(io)
        # A failed temporary file is intentionally retained for diagnosis.
    end
    path
end

write_toml(path, value) = atomic_new(io -> TOML.print(io, value; sorted=true), path)

function toml_safe(value)
    value isa NamedTuple && return Dict(string(k) => toml_safe(v) for (k,v) in pairs(value))
    value isa AbstractDict && return Dict(string(k) => toml_safe(v) for (k,v) in pairs(value))
    value isa Tuple && return toml_safe(collect(value))
    value isa AbstractArray && return [toml_safe(v) for v in value]
    value isa Symbol && return string(value)
    value === nothing && return "not_reported"
    value === missing && return "not_reported"
    value
end

function validate_complete(directory, run_sha, id)
    marker_path = joinpath(directory, "complete.toml")
    isfile(marker_path) || error("unfinished case exists; explicit recovery review required: $directory")
    marker = TOML.parsefile(marker_path)
    marker["schema_version"] == 1 && marker["status"] == "complete" &&
        marker["run_sha256"] == run_sha && marker["case_id"] == id || error("foreign completion marker")
    Set(keys(marker["artifacts"])) == Set(ARTIFACTS) || error("completion artifact set changed")
    for name in ARTIFACTS
        path = joinpath(directory, name)
        isfile(path) && !islink(path) && sha_file(path) == marker["artifacts"][name] ||
            error("completed artifact changed: $name")
    end
    input = TOML.parsefile(joinpath(directory,"input.toml"))
    input["case_id"] == id && input["run_sha256"] == run_sha || error("foreign input receipt")
    for receiver in RECEIVERS
        receipt = TOML.parsefile(joinpath(directory, receiver*".toml"))
        receipt["receiver"] == receiver && receipt["case_id"] == id &&
            receipt["run_sha256"] == run_sha &&
            receipt["state_sha256"] == marker["artifacts"]["state.jls"] &&
            receipt["input_sha256"] == marker["artifacts"]["input.toml"] || error("foreign receiver receipt")
    end
    marker
end

function build_context(rt, path, pilot)
    # Reconstruction follows tools/run_pilot_grid_campaign.jl (pinned above).
    # A physical DARIA problem is not needed by either public baseline decoder.
    settings = call(rt.paper.support.read_configuration, path)
    spec = configuration_spec(settings, path, pilot)
    receivers = call(rt.modules.replay.build_paper_receivers, settings)
    code = receivers.code
    graph = call(rt.modules.replay.paper_graph_evidence, code)
    baselines = call(rt.modules.replay.paper_baselines, settings, code)
    layouts = call(rt.core._frame_layouts, receivers.jade, settings.fs)
    expected = FRAME_GEOMETRY[(spec.N, spec.rate)]
    code.n == expected.n && code.k == expected.k && length(layouts) == expected.symbols ||
        error("constructed baseline geometry changed")
    plan = (; modem=receivers.jade, code, layouts, payload_length=settings.nbits, fc=settings.fc, fs=settings.fs)
    cfg = settings.config["lfm"]
    geometry = call(rt.paper.lfm.Geometry; fs=settings.fs, chirp_samples=Int(cfg["chirp_samples"]),
        guard_samples=Int(cfg["guard_samples"]), bandwidth=Float64(cfg["bandwidth_fraction"]))
    pilot_guard = call(rt.modules.replay.acquisition_guard, receivers.jade, settings, rt.paper.lfm)
    (; spec..., settings, receivers, code, graph, baselines, plan, geometry, pilot_guard)
end

function build_capture(rt, context, registration, h, red)
    record = deepcopy(rt.record)
    record["population"]["hydrophone"] = h
    record["paths"]["data_root"] = String(registration["data_root"])
    cc = call(rt.worker.capture_context, record, rt.modules, rt.paper, context, red)
    pinned = only(filter(x -> Int(x["capture"]) == red, registration["capture_files"]))
    cc.capture_entry.sha256 == pinned["sha256"] || error("capture selection differs from registration")
    cc
end

function clean_frame(rt, context, cc, h, red, frame)
    replay = rt.modules.replay
    support, lfm = rt.paper.support, rt.paper.lfm
    settings, capture = context.settings, cc.capture
    payload_seed = call(replay.gate_payload_seed, settings.seed, red, frame)
    noise_seed = call(replay.gate_noise_seed, settings.seed, red, h, frame)
    bits = rand(MersenneTwister(payload_seed), Bool, settings.nbits)
    payload = call(replay.JadeJcade.modulate, context.receivers.jade, bits, settings.fc, settings.fs)
    # The two baselines must encode the same transmitted samples as the grid.
    for receiver in context.baselines
        call(replay.JadeJcade.modulate, receiver, bits, settings.fc, settings.fs) == payload ||
            error("baseline transmitter differs from the pilot grid")
    end
    transmitted = call(lfm.wrap, payload, context.geometry)
    channel_input = call(support.channel_input, transmitted, capture.fs, settings.fs)
    guarded = call(support.apply_capture, capture, channel_input; snapshot=cc.schedule.starts[frame])
    replayed = call(support.modem_output, guarded, capture.fs, settings.fs)
    power = mean(abs2, replayed)
    isfinite(power) && power > 0 || error("invalid replay power")
    unit = randn(MersenneTwister(noise_seed), ComplexF64, length(replayed))
    (; bits, transmitted, replayed, power, unit, payload_seed, noise_seed)
end

function raw_decode(rt, context, receiver, name, waveform)
    # This is the numerical boundary of the pinned four_decode function, with
    # truth-based scoring removed until durable result readback below.
    receiver.receiver_trace = nothing
    working = copy(waveform)
    timed = @timed call(rt.modules.replay.JadeJcade.demodulate, receiver,
        context.settings.nbits, working, context.settings.fc, context.settings.fs)
    working == waveform || error("baseline modified its input waveform")
    metrics, cfo = timed.value
    length(metrics) == context.settings.nbits && all(isfinite, metrics) && isfinite(cfo) ||
        error("invalid public baseline output")
    trace = deepcopy(only(call(rt.modules.replay.JadeJcade.receiver_trace, receiver)))
    trace.mode === (name == "standard_ofdm" ? :standard : :pfft) || error("baseline mode changed")
    trace.bp_iterations == 8 || error("baseline BP iteration limit changed")
    bp = receiver.bp_scratch
    (; metrics=copy(metrics), cfo=Float64(cfo), trace, word=BitVector(bp.bits),
        channel_llr=copy(bp.lch), posterior_llr=copy(bp.lpost), seconds=timed.time,
        allocated_bytes=timed.bytes, gc_seconds=timed.gctime)
end

function acquire_registered(lfm, received, geometry, registration; fc, pilot_guard)
    mode = get(registration, "acquisition_mode", "native")
    mode == "native" && return call(lfm.acquire, received, geometry; fc, pilot_guard)
    mode == "speed01" || error("unregistered acquisition mode")
    path = joinpath(registration["implementation_root"], "speed01_acquisition.jl")
    registration["acquisition_file"] == path && sha_file(path) == registration["acquisition_sha256"] ||
        error("optimized acquisition source differs from registration")
    call(Speed01Acquisition.acquire, lfm, received, geometry; fc, pilot_guard)
end

function validate_raw(raw, context, score_context)
    length(raw.word) == context.code.n && length(raw.channel_llr) == context.code.n &&
        length(raw.posterior_llr) == context.code.n || error("saved codeword geometry changed")
    all(isfinite, raw.channel_llr) && all(isfinite, raw.posterior_llr) &&
        all(isfinite, raw.metrics) && isfinite(raw.cfo) || error("saved numerical output is not finite")
    raw.word == (raw.posterior_llr .< 0) || error("saved posterior/codeword mismatch")
    payload = call(score_context.payload_from_word, raw.word)
    payload == (raw.metrics .> 0) || error("saved public metrics disagree with the codeword")
    syndrome = count(check -> isodd(count(i -> raw.word[i], check)), context.code.check_vars)
    syndrome == Int(raw.trace.decoder_syndrome) && (syndrome == 0) == Bool(raw.trace.decoder_valid) ||
        error("saved trace disagrees with parity recomputation")
    crc = Bool(call(score_context.accept_word, raw.word))
    crc == Bool(raw.trace.crc_valid) || error("saved trace disagrees with CRC recomputation")
    known = raw.word[score_context.fixed] == score_context.fixed_bits[score_context.fixed]
    (; payload, syndrome, crc, known)
end

function run_case(rt, fixtures, context, cc, clean, spec, registration, run_sha, output)
    validate_case_context(spec, context)
    length(clean.bits) == spec.payload_bits || error("reconstructed payload length differs from the case plan")
    verify_disk_reserve(output)
    directory = joinpath(output, "cases", spec.case_id)
    if ispath(directory)
        validate_complete(directory, run_sha, spec.case_id)
        println("REUSE $(spec.case_id)"); flush(stdout)
        return
    end
    mkdir(directory)
    support, lfm = rt.paper.support, rt.paper.lfm
    noise_power = clean.power / 10.0^(Float64(spec.snr) / 10.0)
    noise = sqrt(noise_power) .* clean.unit
    received = clean.replayed + noise
    started = time_ns()
    acquired = acquire_registered(lfm, received, context.geometry, registration; fc=context.settings.fc,
        pilot_guard=context.pilot_guard)
    acquisition_seconds = (time_ns()-started)/1e9
    geometry = Dict("fs" => Float64(context.geometry.fs),
        "payload_samples" => Int(context.geometry.payload_samples),
        "packet_samples" => Int(context.geometry.packet_samples),
        "payload_start" => Int(context.geometry.payload_start),
        "chirp_samples" => Int(context.geometry.chirp_samples),
        "guard_samples" => Int(context.geometry.guard_samples))
    input = Dict{String,Any}("schema_version"=>1, "run_sha256"=>run_sha, "case_id"=>spec.case_id,
        "configuration"=>spec.configuration, "pilot"=>spec.pilot, "N"=>spec.N, "rate"=>spec.rate, "bp_iteration_limit"=>8,
        "hydrophone"=>spec.h, "red"=>spec.red, "snr_db"=>spec.snr, "frame"=>spec.frame,
        "payload_bits"=>length(clean.bits), "snapshot"=>cc.schedule.starts[spec.frame],
        "payload_seed"=>clean.payload_seed, "noise_seed"=>clean.noise_seed,
        "capture_sha256"=>cc.capture_entry.sha256,
        "configuration_sha256"=>sha_file(joinpath(registration["config_root"], spec.configuration*".toml")),
        "graph_sha256"=>context.graph.parity_sha256,
        "payload_sha256"=>call(support.sha_payload, clean.bits),
        "transmitted_sha256"=>call(support.sha_signal, clean.transmitted),
        "replayed_sha256"=>call(support.sha_signal, clean.replayed),
        "noise_sha256"=>call(support.sha_signal, noise), "received_sha256"=>call(support.sha_signal, received),
        "corrected_sha256"=>call(support.sha_signal, acquired.waveform),
        "reference_power"=>clean.power, "noise_power"=>noise_power, "geometry"=>geometry,
        "acquisition"=>toml_safe(acquired.diagnostics), "acquisition_seconds"=>acquisition_seconds,
        "reconstruction_source_sha256"=>ORIGINAL_GRID_SHA256,
        "sample_identity_basis"=>"deterministic_grid_reconstruction_no_archived_grid_sample_hashes")
    inputpath = joinpath(directory,"input.toml")
    write_toml(inputpath,input)
    acquired.diagnostics.acquired || error("acquisition failed before baseline decoding; identity and diagnostics retained in input.toml")
    raw = Dict(name=>raw_decode(rt, context, receiver, name, acquired.waveform)
        for (name,receiver) in zip(RECEIVERS,context.baselines))
    state = (; schema_version=1, run_sha256=run_sha, case_id=spec.case_id,
        input_sha256=sha_file(inputpath), input=deepcopy(input), raw)
    statepath = joinpath(directory,"state.jls")
    atomic_new(io -> serialize(io,state), statepath)
    statesha = sha_file(statepath)
    saved = open(deserialize,statepath)
    isequal(state,saved) && sha_file(statepath) == statesha || error("durable baseline state readback differs")
    fixture = (; runtime=rt,context,case=(;waveform=acquired.waveform,noise_power,case_id=spec.case_id),rate=spec.rate)
    score_context = call(fixtures.receiver_context,fixture)
    for name in RECEIVERS
        result = saved.raw[name]
        checked = validate_raw(result,context,score_context)
        # First use of payload truth for scoring occurs after state readback.
        errors = count(checked.payload .!= clean.bits)
        receipt = Dict{String,Any}("schema_version"=>1, "status"=>"complete", "case_id"=>spec.case_id,
            "run_sha256"=>run_sha, "receiver"=>name, "payload_bits"=>length(clean.bits),
            "payload_errors"=>errors, "syndrome"=>checked.syndrome, "crc_valid"=>checked.crc,
            "known_bits_valid"=>checked.known, "numerical_status"=>"passed",
            "strict_accepted"=>(errors==0 && checked.crc && checked.syndrome==0 && Bool(result.trace.decoder_valid)),
            "exact_payload"=>(errors==0), "input_sha256"=>saved.input_sha256,
            "state_sha256"=>statesha, "word_sha256"=>bits_sha(result.word),
            "decoded_payload_sha256"=>bits_sha(checked.payload), "decode_seconds"=>result.seconds,
            "solve_seconds"=>0.0, "configuration"=>spec.configuration, "pilot"=>spec.pilot,
            "N"=>spec.N, "rate"=>spec.rate, "hydrophone"=>spec.h, "red"=>spec.red,
            "snr_db"=>spec.snr, "frame"=>spec.frame,
            "allocated_bytes"=>result.allocated_bytes, "gc_seconds"=>result.gc_seconds,
            "bp_iteration_limit"=>8, "decoder_iterations"=>Int(result.trace.decoder_iterations),
            "saved_state_readback_exact"=>true, "completed_utc"=>utcnow())
        write_toml(joinpath(directory,name*".toml"),receipt)
    end
    artifacts = Dict(name=>sha_file(joinpath(directory,name)) for name in ARTIFACTS)
    write_toml(joinpath(directory,"complete.toml"), Dict("schema_version"=>1,"status"=>"complete",
        "case_id"=>spec.case_id,"run_sha256"=>run_sha,"artifacts"=>artifacts,"completed_utc"=>utcnow()))
    validate_complete(directory,run_sha,spec.case_id)
    println("COMPLETE $(spec.case_id) receivers=2"); flush(stdout)
    nothing
end

function run_loaded_cases(rt, fixtures, cases, registration, run_sha, output, registration_path)
    active_configuration=nothing; context=nothing
    capture_key=nothing; cc=nothing; frame_key=nothing; clean=nothing
    for spec in cases
        verify_lock(registration)
        verify_disk_reserve(output)
        if spec.configuration!=active_configuration
            context=nothing; cc=nothing; clean=nothing
            capture_key=nothing; frame_key=nothing
            GC.gc(true)
            context=build_context(rt,joinpath(registration["config_root"],spec.configuration*".toml"),spec.pilot)
            active_configuration=spec.configuration
        end
        validate_case_context(spec, context)
        ck=(spec.configuration,spec.h,spec.red)
        if ck!=capture_key
            cc=build_capture(rt,context,registration,spec.h,spec.red)
            capture_key=ck; frame_key=nothing; clean=nothing
        end
        fk=(ck,spec.frame)
        if fk!=frame_key
            clean=clean_frame(rt,context,cc,spec.h,spec.red,spec.frame)
            frame_key=fk
        end
        run_case(rt,fixtures,context,cc,clean,spec,registration,run_sha,output)
        GC.gc(false)
    end
    verify_files(registration["source_files"])
    sha_file(registration_path)==run_sha || error("registration changed during worker execution")
    verify_lock(registration)
end

function main(args=ARGS)
    length(args)==4 && args[1]=="--registration" && args[3]=="--case-list" ||
        error("usage: baseline_worker.jl --registration RUN/registration.toml --case-list BATCH.toml")
    VERSION==v"1.12.6" && Threads.nthreads()==1 || error("registered Julia 1.12.6 single-thread runtime required")
    registration_path, batch_path = abspath(args[2]), abspath(args[4])
    registration = TOML.parsefile(registration_path)
    registration["schema_version"]==2 || error("registration schema changed")
    verify_lock(registration)
    verify_files(registration["source_files"])
    verify_files(registration["capture_files"])
    run_sha = sha_file(registration_path)
    cases = safe_case.(TOML.parsefile(batch_path)["cases"])
    !isempty(cases) && allunique(x.case_id for x in cases) || error("empty/duplicate case batch")
    validate_registered_cases(cases, registration)
    output = realpath(registration["output_root"])
    realpath(dirname(registration_path))==output || error("registration belongs to another output root")
    mkpath(joinpath(output,"cases"))
    verify_disk_reserve(output)
    BLAS.set_num_threads(1)
    fixturefile=joinpath(registration["source_root"],"fixtures.jl")
    Base.include(@__MODULE__,fixturefile)
    fixtures = call(getfield,@__MODULE__,:CompatibleN1024Fixtures)
    rt = call(fixtures -> fixtures.load_runtime(; package_root=registration["package_root"]),fixtures)
    # Julia 1.12 also tracks the world age of newly defined module bindings.
    # Enter the whole driver after all dynamic runtime includes, so resolving
    # support.apply_capture and similar bindings happens in the latest world,
    # not only the later method invocation passed through call(...).
    call(run_loaded_cases,rt,fixtures,cases,registration,run_sha,output,registration_path)
end

end # module

if abspath(PROGRAM_FILE)==@__FILE__
    PilotGridBaselineWorker.main()
end
