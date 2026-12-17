module CompatibleN2048Fixtures
using LinearAlgebra, Random, SHA, Statistics, TOML
const BASE=normpath(joinpath(@__DIR__,"..","receiver-compatibility-n1024"))
include(joinpath(BASE,"fixtures.jl"))
const Legacy=CompatibleN1024Fixtures
const REPOSITORY_ROOT=normpath(joinpath(@__DIR__,"..",".."))
const PAYLOAD_BITS=Dict("p025"=>5804,"p05"=>5492,"p15"=>4268)
const KNOWN_BITS=Dict("p025"=>300,"p05"=>612,"p15"=>1836)
const CONFIG_SHA=Dict("p025"=>"2e35fc85c42a862bb01a188399259636170da0c1a91306b4be9d74a8a45f8153",
    "p05"=>"f1cda1796544e866a73bad486f31cd9e84fd2657ee48f857e6349a9ae5c6e948",
    "p15"=>"ad765479f4e22ce43ddd718b79568266de938046a69ca7fd824c34323023157b")
sha_file(path)=bytes2hex(open(sha256,path))
load_runtime(;kwargs...)=Base.invokelatest(Legacy.load_runtime;kwargs...)
const input_digest=Legacy.input_digest
const payload_from_word=Legacy.payload_from_word
const score_word=Legacy.score_word
const receiver_context=Legacy.receiver_context
function validate_geometry(modem,payload,pilot)
    haskey(PAYLOAD_BITS,pilot) || throw(ArgumentError("Unknown N2048 pilot"))
    for (key,value) in (("nc",2048),("np",512),("ldpc_n",12240),("ldpc_k",6120),("frame_ofdm_symbols",3))
        modem[key]==value || error("N2048 geometry differs at $key")
    end
    payload==PAYLOAD_BITS[pilot] || error("N2048 payload differs")
    true
end
function authenticated_fixture(args...;kwargs...)
    error("Canonical N2048 inputs must be delivered and pinned before decoding; local reconstruction is disabled")
end

function configuration_context(runtime, pilot)
    replay = runtime.modules.replay
    support, lfm = runtime.paper.support, runtime.paper.lfm
    haskey(PAYLOAD_BITS,pilot) || throw(ArgumentError("Unknown N2048 pilot"))
    configuration = "n2048-r05-$pilot"
    config_path = joinpath(@__DIR__,"configs",configuration*".toml")
    sha_file(config_path)==CONFIG_SHA[pilot] || error("N2048 runtime configuration changed")
    settings = Base.invokelatest(support.read_configuration, config_path)
    Base.invokelatest(replay.check_geometry, settings)
    receivers = Base.invokelatest(replay.build_paper_receivers, settings)
    code = receivers.code
    validate_geometry(settings.modem,settings.nbits,pilot)
    code.n==12240 && code.k==6120 || error("N2048 code geometry changed")
    graph = Base.invokelatest(replay.paper_graph_evidence, code)
    layouts = Base.invokelatest(runtime.core._frame_layouts, receivers.jade, settings.fs)
    plan = (; modem=receivers.jade, code, layouts, payload_length=settings.nbits,
            fc=settings.fc, fs=settings.fs)
    lfm_config = settings.config["lfm"]
    geometry = Base.invokelatest(lfm.Geometry; fs=settings.fs,
        chirp_samples=Int(lfm_config["chirp_samples"]),
        guard_samples=Int(lfm_config["guard_samples"]),
        bandwidth=Float64(lfm_config["bandwidth_fraction"]))
    pilot_guard = Base.invokelatest(replay.acquisition_guard, receivers.jade, settings, lfm)
    (; configuration, pilot, settings, receivers, code, graph, plan, geometry, pilot_guard)
end


function decoder_context(fixture; cache=Dict{Symbol,Any}(), iterations=50,
                         repo_root=get(ENV,"DARIA_REPO_ROOT",REPOSITORY_ROOT))
    rt=fixture.runtime; core=rt.core; plan=fixture.context.plan
    waveform=fixture.case.waveform
    received=core._require_finite_waveform(core._complex_waveform(waveform))
    observations=core._frame_observations(plan.modem,received,length(plan.layouts))
    candidates=core._joint_cz_acquisition_candidates(plan.modem,plan.layouts,observations)
    isempty(candidates) && error("residual CFO acquisition returned no candidate")
    selected=argmin([(x.pilot_score,abs(x.cfo),x.cfo) for x in candidates])
    problem=core._joint_cz_materialize_candidate(plan.modem,plan.code,plan.layouts,
                    observations,core._joint_cz_problem,candidates[selected])
    core._joint_cz_release_unretained_spectra!(candidates,[selected])
    seed=core._joint_cz_initial_state(problem,zeros(problem.nbits))
    raw_llr=core._joint_cz_channel_llrs(problem,seed)
    all(isfinite,raw_llr) || error("nonfinite canonical LLRs")
    initial_b=Float64.(raw_llr .< 0)
    # The archived smooth decoder runners register this likelihood cap. Use
    # exactly the same terminal likelihood for every standalone decoder. DARIA
    # retains its original raw likelihood initialization and objective.
    llr=clamp.(raw_llr,-20.0,20.0)
    initial_b[problem.fixed].=Float64.(problem.fixed_bits[problem.fixed])
    fixture.rate=="1/2" || error("N2048 requires rate1/2")
    expected_k = 6120
    problem.nbits==12240 && plan.code.k==expected_k || error("common LDPC geometry changed")
    accept_word=word -> Bool(core._frame_crc_valid_from_metrics(plan.modem,plan.code,
                                             ifelse.(word,1.0,-1.0),plan.payload_length))
    extract=word -> payload_from_word(core,plan,word)
    diagnostics=fixture.case.diagnostics; geometry=fixture.context.geometry
    diagnostics.acquired || error("front-end acquisition failed")
    diagnostics.payload_samples==geometry.payload_samples || error("front-end payload geometry changed")
    frontend=(; input_samples=Int(diagnostics.input_samples),
        payload_start=Int(geometry.payload_start),payload_samples=Int(geometry.payload_samples),
        fs=Float64(geometry.fs),timing_samples=Float64(diagnostics.timing_samples),
        time_scale=Float64(diagnostics.time_scale),frequency_offset_hz=Float64(diagnostics.frequency_offset_hz))
    (; cajode=rt.cajode,core,modules=rt.modules,plan,receiver=plan.modem,code=plan.code,
       original_receiver=fixture.context.receivers.jade,
       waveform,noise_power=fixture.case.noise_power,problem,initial_b,channel_llr=llr,llr,
       raw_channel_llr=raw_llr,terminal_llr_clip=20.0,
       check_vars=problem.code.check_vars,fixed=problem.fixed,fixedmask=problem.fixed,
       fixed_bits=problem.fixed_bits,fixedbits=problem.fixed_bits,accept_word,
       payload_from_word=extract,payload_length=plan.payload_length,fc=plan.fc,fs=plan.fs,
       iterations,frontend,repo_root,cache,
       case_id=fixture.case.case_id,configuration_id=fixture.context.configuration,
       snr_db=Float64(fixture.identity["snr_db"]))
end


end
