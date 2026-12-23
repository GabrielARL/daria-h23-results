"""Offline streamed pilot-grid campaign for DARIA and IRIS."""

using Random, Statistics, Dates, TOML

include(joinpath(@__DIR__, "..", "experiments", "receiver-compatibility-n1024", "fixtures.jl"))
include(joinpath(@__DIR__, "..", "experiments", "receiver-compatibility-n1024", "daria_adapter.jl"))
include(joinpath(@__DIR__, "..", "experiments", "receiver-compatibility-n2048", "dispatch", "rate14-20261217", "implementation", "r14_worker_fixtures.jl"))
include(joinpath(@__DIR__, "..", "experiments", "receiver-compatibility-n1024", "iris_campaign.jl"))

const N1 = CompatibleN1024Fixtures
const N2 = CompatibleN2048Fixtures
const OUTPUT = abspath(get(ENV, "PILOT_GRID_OUTPUT", joinpath(@__DIR__, "..", "results", "pilot-grid-20261221")))
const DATA_ROOT = get(ENV, "DARIA_DATA_ROOT", "C:\\DARIA_H23\\inputs\\data")
const CONFIG_DIR = joinpath(@__DIR__, "..", "experiments", "pilot-grid-20261221", "configs")
const SNRS = (10, 20, 30)
const HYDROPHONES = (1, 2, 3)
const CAPTURES = 1:4
const FRAMES = 1:47
const PILOTS = ("p07", "p10", "p12", "p18", "p20", "p22")
const RECEIVERS = (:daria, :iris)
const JULIA_LOCK = ReentrantLock()
call(f, args...; kwargs...) = Base.invokelatest(f, args...; kwargs...)

mkpath(OUTPUT)
const CSV_PATH = joinpath(OUTPUT, "results.csv")
const PROGRESS_PATH = joinpath(OUTPUT, "progress.toml")

function csv_escape(x)
    s = string(x)
    occursin(r"[,\"\r\n]", s) ? "\"" * replace(s, "\"" => "\"\"") * "\"" : s
end

const HEADER = ["case_id", "configuration", "N", "rate", "receiver", "hydrophone", "red",
    "snr_db", "frame", "payload_bits", "payload_errors", "syndrome", "known_bits_valid",
    "strict_accepted", "numerical_status", "solve_seconds", "decode_seconds",
    "allocated_bytes", "gc_seconds", "completed_utc"]

if !isfile(CSV_PATH)
    open(CSV_PATH, "w") do io
        println(io, join(HEADER, ","))
    end
end
const DONE = Set{String}()
for line in eachline(CSV_PATH)
    startswith(line, "case_id,") && continue
    isempty(line) && continue
    fields = strip.(split(line, ','), ['"'])
    length(fields) >= 5 || continue
    fields[1] == "case_id" && continue
    push!(DONE, "$(fields[1])-$(fields[2])-$(fields[5])")
end

function write_row(row)
    lock(JULIA_LOCK)
    try
        open(CSV_PATH, "a") do io
            println(io, join(csv_escape.(row), ",")); flush(io)
        end
    finally
        unlock(JULIA_LOCK)
    end
end

function case_key_for(context, h, red, snr, frame, receiver)
    case_id = "$(context.pilot)-snr$(lpad(snr,2,'0'))-red$(red)-h$h-f$(lpad(frame,2,'0'))"
    "$(case_id)-$(context.configuration)-$(receiver)"
end

function config_path(n, rate, pilot)
    name = n == 1024 ? (rate == "1/4" ? "n1024-$pilot.toml" : "n1024-r05-$pilot.toml") :
        (rate == "1/4" ? "n2048-$pilot.toml" : "n2048-r05-$pilot.toml")
    joinpath(CONFIG_DIR, name)
end

function build_context(rt, path, n, rate, pilot)
    settings = call(rt.paper.support.read_configuration, path)
    receivers = call(rt.modules.replay.build_paper_receivers, settings)
    code = receivers.code
    graph = call(rt.modules.replay.paper_graph_evidence, code)
    plan = if n == 1024
        f = rt.modules.candidate
        pg = f.Curve.PhysicalPointNMS2PassRedCurvePilotGrid
        call(pg.prepare_registered_plan, receivers.jade, settings.nbits, settings.fc, settings.fs)
    else
        (; modem=receivers.jade, code,
            layouts=call(rt.core._frame_layouts, receivers.jade, settings.fs),
            payload_length=settings.nbits, fc=settings.fc, fs=settings.fs)
    end
    lfm_config = settings.config["lfm"]
    geometry = call(rt.paper.lfm.Geometry; fs=settings.fs,
        chirp_samples=Int(lfm_config["chirp_samples"]),
        guard_samples=Int(lfm_config["guard_samples"]),
        bandwidth=Float64(lfm_config["bandwidth_fraction"]))
    pilot_guard = call(rt.modules.replay.acquisition_guard, receivers.jade, settings, rt.paper.lfm)
    (; configuration=replace(basename(path), ".toml" => ""), pilot, settings, receivers,
        code, graph, plan, geometry, pilot_guard, n, rate)
end

function capture_context(rt, context, h, red)
    record = deepcopy(rt.record)
    record["population"]["hydrophone"] = h
    record["paths"]["data_root"] = DATA_ROOT
    call(rt.worker.capture_context, record, rt.modules, rt.paper, context, red)
end

function frame_clean(rt, context, cc, h, red, frame)
    replay = rt.modules.replay
    support, lfm = rt.paper.support, rt.paper.lfm
    settings, capture = context.settings, cc.capture
    payload_seed = call(replay.gate_payload_seed, settings.seed, red, frame)
    noise_seed = call(replay.gate_noise_seed, settings.seed, red, h, frame)
    bits = rand(MersenneTwister(payload_seed), Bool, settings.nbits)
    payload = call(replay.JadeJcade.modulate, context.receivers.jade, bits, settings.fc, settings.fs)
    transmitted = call(lfm.wrap, payload, context.geometry)
    channel_input = call(support.channel_input, transmitted, capture.fs, settings.fs)
    apply_capture = call(getproperty, support, :apply_capture)
    guarded = call(apply_capture, capture, channel_input; snapshot=cc.schedule.starts[frame])
    replayed = call(support.modem_output, guarded, capture.fs, settings.fs)
    power = mean(abs2, replayed)
    unit = randn(MersenneTwister(noise_seed), ComplexF64, length(replayed))
    (; bits, transmitted, replayed, power, unit, payload_seed, noise_seed)
end

function decode_one(rt, context, clean, h, red, snr, frame, receiver)
    support, lfm = rt.paper.support, rt.paper.lfm
    noise_power = clean.power / 10.0^(Float64(snr) / 10.0)
    received = clean.replayed + sqrt(noise_power) .* clean.unit
    acquired = call(lfm.acquire, received, context.geometry; fc=context.settings.fc,
        pilot_guard=context.pilot_guard)
    acquired.diagnostics.acquired || error("acquisition failed")
    case_id = "$(context.pilot)-snr$(lpad(snr,2,'0'))-red$(red)-h$h-f$(lpad(frame,2,'0'))"
    case_key = case_key_for(context, h, red, snr, frame, receiver)
    case_key in DONE && return
    fixture = (; runtime=rt, context,
        case=(; waveform=acquired.waveform, noise_power, case_id,
            diagnostics=acquired.diagnostics),
        identity=Dict("snr_db" => Float64(snr)), truth=clean.bits, rate=context.rate)
    started = time()
    result = if context.n == 1024
        ctx = call(N1.decoder_context, fixture; iterations=50)
        receiver === :daria ? call(CompatibleDARIA.decode_variant, :speed_s2, ctx; optimized=true) :
            begin
                ic = call(IRISCampaign.prepare_context, fixture, Dict{Symbol,Any}())
                call(IRISCampaign.IA.decode_variant, :iris_bp, ic; optimized=true)
            end
    else
        ctx = call(decoder_context_grid, fixture; iterations=50)
        receiver === :daria ? call(CompatibleDARIA.decode_variant, :speed_s2, ctx; optimized=true) :
            begin
                ic = call(IRISCampaign.prepare_context, fixture, Dict{Symbol,Any}())
                call(IRISCampaign.IA.decode_variant, :iris_bp, ic; optimized=true)
            end
    end
    payload_errors = count(result.payload .!= clean.bits)
    syndrome = hasproperty(result, :syndrome) ? result.syndrome : -1
    known = hasproperty(result, :known_bits_valid) ? result.known_bits_valid : false
    numerical = hasproperty(result, :numerical_status) ? result.numerical_status : :unknown
    strict = payload_errors == 0 && syndrome == 0 && known
    elapsed = time() - started
    allocated = hasproperty(result, :allocated_bytes) ? result.allocated_bytes : missing
    gc = hasproperty(result, :gc_seconds) ? result.gc_seconds : missing
    solve = hasproperty(result, :solve_seconds) && result.solve_seconds !== nothing ? result.solve_seconds : missing
    write_row((case_id, context.configuration, context.n, context.rate, receiver, h, red, snr,
        frame, length(clean.bits), payload_errors, syndrome, known, strict, numerical, solve,
        elapsed, allocated, gc, string(now(UTC))))
    push!(DONE, case_key)
    nothing
end

function decoder_context_grid(fixture; cache=Dict{Symbol,Any}(), iterations=50,
                              repo_root=get(ENV, "DARIA_REPO_ROOT", N2.REPOSITORY_ROOT))
    rt = fixture.runtime; core = rt.core; plan = fixture.context.plan
    waveform = fixture.case.waveform
    received = call(core._require_finite_waveform, call(core._complex_waveform, waveform))
    observations = call(core._frame_observations, plan.modem, received, length(plan.layouts))
    candidates = call(core._joint_cz_acquisition_candidates, plan.modem, plan.layouts, observations)
    isempty(candidates) && error("residual CFO acquisition returned no candidate")
    selected = argmin([(x.pilot_score, abs(x.cfo), x.cfo) for x in candidates])
    problem = call(core._joint_cz_materialize_candidate, plan.modem, plan.code, plan.layouts,
        observations, core._joint_cz_problem, candidates[selected])
    call(core._joint_cz_release_unretained_spectra!, candidates, [selected])
    seed = call(core._joint_cz_initial_state, problem, zeros(problem.nbits))
    raw_llr = call(core._joint_cz_channel_llrs, problem, seed)
    all(isfinite, raw_llr) || error("nonfinite canonical LLRs")
    initial_b = Float64.(raw_llr .< 0); llr = clamp.(raw_llr, -20.0, 20.0)
    initial_b[problem.fixed] .= Float64.(problem.fixed_bits[problem.fixed])
    expected_k = fixture.rate == "1/4" ? 3060 : 6120
    problem.nbits == 12240 && plan.code.k == expected_k || error("N2048 LDPC geometry changed")
    accept_word = word -> Bool(call(core._frame_crc_valid_from_metrics, plan.modem, plan.code,
        ifelse.(word, 1.0, -1.0), plan.payload_length))
    extract = word -> N2.payload_from_word(core, plan, word)
    diagnostics = fixture.case.diagnostics; geometry = fixture.context.geometry
    diagnostics.acquired || error("front-end acquisition failed")
    diagnostics.payload_samples == geometry.payload_samples || error("front-end payload geometry changed")
    frontend = (; input_samples=Int(diagnostics.input_samples), payload_start=Int(geometry.payload_start),
        payload_samples=Int(diagnostics.payload_samples), fs=Float64(geometry.fs),
        timing_samples=Float64(diagnostics.timing_samples), time_scale=Float64(diagnostics.time_scale),
        frequency_offset_hz=Float64(diagnostics.frequency_offset_hz))
    (; cajode=rt.cajode, core, modules=rt.modules, plan, receiver=plan.modem,
       code=plan.code, original_receiver=fixture.context.receivers.jade, waveform,
       noise_power=fixture.case.noise_power, problem, initial_b, channel_llr=llr,
       llr, raw_channel_llr=raw_llr, terminal_llr_clip=20.0,
       check_vars=problem.code.check_vars, fixed=problem.fixed, fixedmask=problem.fixed,
       fixed_bits=problem.fixed_bits, fixedbits=problem.fixed_bits,
       accept_word, payload_from_word=extract, payload_length=plan.payload_length,
       fc=plan.fc, fs=plan.fs, iterations, frontend, repo_root, cache,
       case_id=fixture.case.case_id, configuration_id=fixture.context.configuration,
       snr_db=Float64(fixture.identity["snr_db"]))
end

function main()
    VERSION == v"1.12.6" || error("Julia version changed")
    rt = N1.load_runtime(; package_root=get(ENV, "DARIA_PACKAGE_ROOT", "C:\\DARIA_H23"))
    Base.include(rt.modules.candidate.Curve,
        joinpath(@__DIR__, "..", "experiments", "pilot-grid-20261221", "runtime",
            "rebecca_physical_point_nms_2pass_pilot_grid_001", "geometry_generalized_receiver.jl"))
    total = length(PILOTS) * 2 * 2 * 3 * 4 * 47 * 3 * 2
    stop_after = parse(Int, get(ENV, "PILOT_GRID_STOP_AFTER", string(total)))
    start_config = get(ENV, "PILOT_GRID_START_CONFIG", "")
    receiver_filter = get(ENV, "PILOT_GRID_ONLY_RECEIVER", "")
    started = isempty(start_config)
    done = length(DONE)
    for n in (1024, 2048), rate in ("1/4", "1/2"), pilot in PILOTS
        path = config_path(n, rate, pilot)
        isfile(path) || error("missing config $path")
        configuration_name = replace(basename(path), ".toml" => "")
        if !started
            configuration_name == start_config || continue
            started = true
        end
        context = build_context(rt, path, n, rate, pilot)
        for h in HYDROPHONES, red in CAPTURES
            cc = capture_context(rt, context, h, red)
            for frame in FRAMES
                selected_receivers = isempty(receiver_filter) ? RECEIVERS :
                    (Symbol(receiver_filter),)
                complete_frame = all(case_key_for(context, h, red, snr, frame, receiver) in DONE
                    for snr in SNRS, receiver in selected_receivers)
                complete_frame && continue
                clean = frame_clean(rt, context, cc, h, red, frame)
                for snr in SNRS, receiver in selected_receivers
                    decode_one(rt, context, clean, h, red, snr, frame, receiver)
                    done += 1
                    println("COMPLETE $done/$total $(context.configuration) $receiver H$h Red$red SNR$snr F$frame")
                    flush(stdout)
                    GC.gc(true)
                    done >= stop_after && return
                end
            end
        end
    end
    open(PROGRESS_PATH, "w") do io
        TOML.print(io, Dict("status" => "complete", "cases" => done,
            "completed_utc" => string(now(UTC))); sorted=true)
    end
end

main()
