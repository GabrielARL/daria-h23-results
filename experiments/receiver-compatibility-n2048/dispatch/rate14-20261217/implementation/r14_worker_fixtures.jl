module CompatibleN2048Fixtures
using LinearAlgebra, Random, SHA, Statistics, TOML
const BASE = normpath(joinpath(@__DIR__, "..", "..", "..", "..", "receiver-compatibility-n1024"))
const REPOSITORY_ROOT = normpath(joinpath(@__DIR__, "..", "..", "..", "..", ".."))
include(joinpath(BASE, "fixtures.jl"))
const Legacy = CompatibleN1024Fixtures
const input_digest = Legacy.input_digest
const score_word = Legacy.score_word
const PAYLOAD_BITS = Dict("p025" => 2744, "p05" => 2432, "p15" => 1208)
const KNOWN_BITS = Dict("p025" => 300, "p05" => 612, "p15" => 1836)
const CONFIG_SHA = Dict("p025" => "4ed84a63c68184d71bc52432477829f230b21200dcaf6d012602f3eab500b7f6",
    "p05" => "c8e56dfab2d8fd0e13456542731c069e27ca4695d79e9f554bc9a50facf7e258",
    "p15" => "55c7f0ae0e532af2b78f12f5465c76f220405ffdcb3b5229151141f1925a4566")
const GRAPH_SHA = "49e4096f9b26e40f9510a9f72c3fa1c988c457f8001c28765cbc6f9f33672997"
sha_file(path) = bytes2hex(open(sha256, path))
load_runtime(; kwargs...) = Base.invokelatest(Legacy.load_runtime; kwargs...)
const receiver_context = Legacy.receiver_context

"""Direct frozen configuration path; never the N1024 Rebecca authenticated fixture."""
function configuration_context(runtime, pilot)
    haskey(PAYLOAD_BITS, pilot) || error("Unknown quarter-rate pilot")
    get!(runtime.contexts, "n2048/r14/" * pilot) do
        replay = runtime.modules.replay
        support, lfm = runtime.paper.support, runtime.paper.lfm
        configuration = "n2048-" * pilot
        path = joinpath(@__DIR__, "..", "configs", configuration * ".toml")
        sha_file(path) == CONFIG_SHA[pilot] || error("Quarter-rate configuration changed")
        settings = Base.invokelatest(support.read_configuration, path)
        Base.invokelatest(replay.check_geometry, settings)
        receivers = Base.invokelatest(replay.build_paper_receivers, settings)
        code = receivers.code
        code.n == 12240 && code.k == 3060 || error("Quarter-rate LDPC geometry differs")
        settings.modem["nc"] == 2048 && settings.modem["np"] == 512 &&
            settings.nbits == PAYLOAD_BITS[pilot] || error("Quarter-rate modem geometry differs")
        graph = Base.invokelatest(replay.paper_graph_evidence, code)
        graph.parity_sha256 == GRAPH_SHA || error("Quarter-rate graph identity differs")
        layouts = Base.invokelatest(runtime.core._frame_layouts, receivers.jade, settings.fs)
        length(layouts) == 3 || error("Quarter-rate frame must have three symbols")
        plan = (; modem=receivers.jade, code, layouts, payload_length=settings.nbits,
            fc=settings.fc, fs=settings.fs)
        lfm_config = settings.config["lfm"]
        geometry = Base.invokelatest(lfm.Geometry; fs=settings.fs, chirp_samples=Int(lfm_config["chirp_samples"]),
            guard_samples=Int(lfm_config["guard_samples"]), bandwidth=Float64(lfm_config["bandwidth_fraction"]))
        pilot_guard = Base.invokelatest(replay.acquisition_guard, receivers.jade, settings, lfm)
        (; configuration, pilot, settings, receivers, code, graph, plan, geometry, pilot_guard)
    end
end

"""All source/configuration/type/graph guards precede the first physical array."""
function validate_all_contexts(runtime)
    jadejcade = Base.invokelatest(getproperty, runtime.modules.replay, :JadeJcade)
    receiver_core = Base.invokelatest(getproperty, jadejcade, :ReceiverCore)
    receiver_core === runtime.core || error("Mixed receiver type universes")
    modulation_type = Base.invokelatest(getproperty, runtime.core, :Modulation)
    for pilot in ("p025", "p05", "p15")
        context = configuration_context(runtime, pilot)
        isa(context.receivers.jade, modulation_type) || error("Foreign modem type")
        fixture = (; runtime, context, case=(; waveform=ComplexF64[], noise_power=0., case_id="geometry-only"))
        rc = receiver_context(fixture)
        count(rc.fixed) == KNOWN_BITS[pilot] || error("Quarter-rate known-bit coordinates differ")
        PAYLOAD_BITS[pilot] + count(rc.fixed) + 16 == 3060 || error("Quarter-rate information partition differs")
    end
    println("R14_INPUT_GEOMETRY_AND_TYPE_GATES_PASSED"); flush(stdout)
    nothing
end

function payload_from_word(core, plan, word)
    length(word) == plan.code.n || throw(DimensionMismatch("decoder word length differs"))
    metrics = ifelse.(word, 1.0, -1.0)
    values = Vector{Float64}(undef, plan.payload_length)
    endpoint = Base.invokelatest(core._write_payload_metrics!, values, 1, plan.modem, plan.code, metrics, plan.payload_length)
    endpoint == plan.payload_length + 1 || error("decoder payload is incomplete")
    BitVector(values .> 0)
end

function decoder_context(fixture; cache=Dict{Symbol,Any}(), iterations=50,
                         repo_root=get(ENV, "DARIA_REPO_ROOT", REPOSITORY_ROOT))
    fixture.rate in ("1/4", "1/2") || error("pilot-grid worker requires rate 1/4 or 1/2")
    rt = fixture.runtime; core = rt.core; plan = fixture.context.plan; waveform = fixture.case.waveform
    received = Base.invokelatest(core._require_finite_waveform, Base.invokelatest(core._complex_waveform, waveform))
    observations = Base.invokelatest(core._frame_observations, plan.modem, received, length(plan.layouts))
    candidates = Base.invokelatest(core._joint_cz_acquisition_candidates, plan.modem, plan.layouts, observations)
    isempty(candidates) && error("residual CFO acquisition returned no candidate")
    selected = argmin([(x.pilot_score, abs(x.cfo), x.cfo) for x in candidates])
    problem = Base.invokelatest(core._joint_cz_materialize_candidate, plan.modem, plan.code, plan.layouts,
        observations, core._joint_cz_problem, candidates[selected])
    Base.invokelatest(core._joint_cz_release_unretained_spectra!, candidates, [selected])
    seed = Base.invokelatest(core._joint_cz_initial_state, problem, zeros(problem.nbits))
    raw_llr = Base.invokelatest(core._joint_cz_channel_llrs, problem, seed)
    all(isfinite, raw_llr) || error("nonfinite canonical LLRs")
    initial_b = Float64.(raw_llr .< 0); llr = clamp.(raw_llr, -20.0, 20.0)
    initial_b[problem.fixed] .= Float64.(problem.fixed_bits[problem.fixed])
    expected_k = fixture.rate == "1/4" ? 3060 : 6120
    problem.nbits == 12240 && plan.code.k == expected_k || error("R14 LDPC geometry changed")
    accept_word = word -> Bool(Base.invokelatest(core._frame_crc_valid_from_metrics, plan.modem, plan.code,
        ifelse.(word, 1.0, -1.0), plan.payload_length))
    extract = word -> payload_from_word(core, plan, word)
    diagnostics = fixture.case.diagnostics; geometry = fixture.context.geometry
    diagnostics.acquired || error("front-end acquisition failed")
    diagnostics.payload_samples == geometry.payload_samples || error("front-end payload geometry changed")
    frontend = (; input_samples=Int(diagnostics.input_samples), payload_start=Int(geometry.payload_start),
        payload_samples=Int(geometry.payload_samples), fs=Float64(geometry.fs), timing_samples=Float64(diagnostics.timing_samples),
        time_scale=Float64(diagnostics.time_scale), frequency_offset_hz=Float64(diagnostics.frequency_offset_hz))
    (; cajode=rt.cajode, core, modules=rt.modules, plan, receiver=plan.modem, code=plan.code,
       original_receiver=fixture.context.receivers.jade, waveform, noise_power=fixture.case.noise_power,
       problem, initial_b, channel_llr=llr, llr, raw_channel_llr=raw_llr, terminal_llr_clip=20.0,
       check_vars=problem.code.check_vars, fixed=problem.fixed, fixedmask=problem.fixed,
       fixed_bits=problem.fixed_bits, fixedbits=problem.fixed_bits, accept_word,
       payload_from_word=extract, payload_length=plan.payload_length, fc=plan.fc, fs=plan.fs,
       iterations, frontend, repo_root, cache, case_id=fixture.case.case_id,
       configuration_id=fixture.context.configuration, snr_db=Float64(fixture.identity["snr_db"]))
end
end
