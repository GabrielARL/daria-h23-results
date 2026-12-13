module H3Half
using Random, Statistics, SHA, TOML, LinearAlgebra, FFTW
const ROOT=normpath(joinpath(@__DIR__,".."))
const REPO=joinpath(ROOT,"work","daria-h23-results")
const OUT=joinpath(ROOT,"outputs","daria-s2log-h3-r05-20261212-001")
include(joinpath(REPO,"experiments","receiver-compatibility-n1024","s2_log_campaign.jl"))
const S=S2LogCampaign
const PAYLOAD=Dict("p025"=>4834,"p05"=>4574,"p15"=>3554)
const CONFIG_SHA=Dict("p025"=>"9ca314e47d95a706076dfe0bfbd2a45442e62e338d9f7414eeab3edd3eb50b42",
    "p05"=>"1c27ca27f97da080493c9c6667d28b5a1ddb8c6b18f598d1ed03f6dc93802dc3",
    "p15"=>"47a8d49aefa7978815014058500a8d39d1692c65d6e5ea85522dd11b9db98960")

function configuration(rt,pilot)
    configuration="n1024-r05-$pilot"
    path=joinpath(OUT,"configs",configuration*".toml")
    S.sha_file(path)==CONFIG_SHA[pilot] || error("Half-rate configuration changed")
    support,lfm=rt.paper.support,rt.paper.lfm
    settings=support.read_configuration(path)
    rt.modules.replay.check_geometry(settings)
    receivers=rt.modules.replay.build_paper_receivers(settings)
    code=receivers.code
    code.n==10200 && code.k==5100 || error("Expected 10200/5100 code")
    settings.nbits==PAYLOAD[pilot] || error("Wrong half-rate payload")
    modem=deepcopy(receivers.jade)
    modem.residual_cfo_candidates=(0.0,)
    modem.residual_cfo_keep_count=1
    modem.decoder_audit=nothing
    layouts=rt.core._frame_layouts(modem,settings.fs)
    length(layouts)==5 || error("OFDM symbol count changed")
    np=Dict("p025"=>25,"p05"=>51,"p15"=>153)[pilot]
    all(l->length(l.pilot_idx)==np,layouts) || error("Pilot layout changed")
    # DARIA needs only the static receiver/layout/code; no quarter-rate REBECCA plan.
    plan=(;modem,layouts,code,payload_length=settings.nbits,fc=settings.fc,fs=settings.fs)
    g=settings.config["lfm"]
    geometry=lfm.Geometry(fs=settings.fs,chirp_samples=Int(g["chirp_samples"]),
        guard_samples=Int(g["guard_samples"]),bandwidth=Float64(g["bandwidth_fraction"]))
    pilot_guard=rt.modules.replay.acquisition_guard(receivers.jade,settings,lfm)
    graph=rt.modules.replay.paper_graph_evidence(code)
    (;configuration,pilot,settings,receivers,code,plan,geometry,pilot_guard,graph)
end

function capture_context(rt,context,capture)
    record=deepcopy(rt.record)
    record["population"]["hydrophone"]=3
    record["paths"]["data_root"]=joinpath(rt.package_root,"inputs","data")
    rt.worker.capture_context(record,rt.modules,rt.paper,context,capture)
end

function clean_frame(rt,context,capture,frame)
    support,lfm=rt.paper.support,rt.paper.lfm
    settings=context.settings
    payload_seed=4+100000*capture.capture_id+frame
    noise_seed=4+10000000+100000*capture.capture_id+3000+frame
    bits=rand(MersenneTwister(payload_seed),Bool,settings.nbits)
    payload=rt.modules.replay.JadeJcade.modulate(context.receivers.jade,bits,settings.fc,settings.fs)
    transmitted=lfm.wrap(payload,context.geometry)
    channel_input=support.channel_input(transmitted,capture.capture.fs,settings.fs)
    guarded=support.apply_capture(capture.capture,channel_input;snapshot=capture.schedule.starts[frame])
    replayed=support.modem_output(guarded,capture.capture.fs,settings.fs)
    unit_noise=randn(MersenneTwister(noise_seed),ComplexF64,length(replayed))
    reference_power=mean(abs2,replayed)
    identity=Dict{String,Any}("snapshot"=>capture.schedule.starts[frame],"payload_seed"=>payload_seed,
        "noise_seed"=>noise_seed,"payload_bits"=>settings.nbits,"payload_sha256"=>support.sha_payload(bits),
        "transmitted_sha256"=>support.sha_signal(transmitted),"replayed_sha256"=>support.sha_signal(replayed))
    (;bits,replayed,unit_noise,reference_power,identity)
end

function fixture(rt,context,capture,clean,frame,snr;reference,strict=true)
    support,lfm=rt.paper.support,rt.paper.lfm
    id=S.case_id(context.pilot,capture.capture_id,3,snr,frame)
    noise_power=clean.reference_power/10.0^(Float64(snr)/10.0)
    noise=sqrt(noise_power).*clean.unit_noise
    received=clean.replayed+noise
    acquired=lfm.acquire(received,context.geometry;fc=context.settings.fc,pilot_guard=context.pilot_guard)
    acquired.diagnostics.acquired || error("Acquisition failed: $id")
    identity=merge(clean.identity,Dict("noise_sha256"=>support.sha_signal(noise),
        "received_sha256"=>support.sha_signal(received),"corrected_sha256"=>support.sha_signal(acquired.waveform)))
    expected=reference[id]
    expected["configuration_sha256"]==CONFIG_SHA[context.pilot] || error("Baseline config mismatch")
    differences=Dict(k=>Dict("actual"=>v,"expected"=>expected[k]) for (k,v) in identity if v!=expected[k])
    strict && !isempty(differences) && error("ThinkPad input mismatch at $id: $(join(sort!(collect(keys(differences))),", "))")
    merge!(identity,Dict("case_id"=>id,"configuration"=>context.configuration,"pilot_id"=>context.pilot,
        "capture"=>capture.capture_id,"hydrophone"=>3,"frame"=>frame,"snr_db"=>Float64(snr),
        "capture_sha256"=>capture.capture_entry.sha256,"graph_sha256"=>context.graph.parity_sha256,
        "reference_match"=>isempty(differences),"reference_power"=>clean.reference_power,"noise_power"=>noise_power))
    case=(;case_id=id,bits=clean.bits,waveform=acquired.waveform,diagnostics=acquired.diagnostics,noise_power,input_record=identity)
    (;runtime=rt,context,case,identity,truth=copy(clean.bits),differences)
end

function decoder_context(f;cache=Dict{Symbol,Any}())
    rt=f.runtime;core=rt.core;plan=f.context.plan
    received=core._require_finite_waveform(core._complex_waveform(f.case.waveform))
    observations=core._frame_observations(plan.modem,received,length(plan.layouts))
    candidates=core._joint_cz_acquisition_candidates(plan.modem,plan.layouts,observations)
    isempty(candidates) && error("Residual CFO acquisition returned no candidate")
    selected=argmin([(x.pilot_score,abs(x.cfo),x.cfo) for x in candidates])
    problem=core._joint_cz_materialize_candidate(plan.modem,plan.code,plan.layouts,observations,core._joint_cz_problem,candidates[selected])
    core._joint_cz_release_unretained_spectra!(candidates,[selected])
    seed=core._joint_cz_initial_state(problem,zeros(problem.nbits))
    raw_llr=core._joint_cz_channel_llrs(problem,seed)
    all(isfinite,raw_llr) || error("Nonfinite initial LLRs")
    initial_b=Float64.(raw_llr .<0)
    initial_b[problem.fixed].=Float64.(problem.fixed_bits[problem.fixed])
    problem.nbits==10200 && plan.code.k==5100 || error("Expected half-rate decoder geometry")
    count(problem.fixed)+plan.payload_length+16==5100 || error("Information partition changed")
    accept_word=word->Bool(core._frame_crc_valid_from_metrics(plan.modem,plan.code,ifelse.(word,1.0,-1.0),plan.payload_length))
    extract=word->S.F.payload_from_word(core,plan,word)
    (;cajode=rt.cajode,core,modules=rt.modules,plan,receiver=plan.modem,code=plan.code,
        waveform=f.case.waveform,noise_power=f.case.noise_power,problem,initial_b,
        channel_llr=clamp.(raw_llr,-20.,20.),raw_channel_llr=raw_llr,
        check_vars=problem.code.check_vars,fixed=problem.fixed,fixed_bits=problem.fixed_bits,
        accept_word,payload_from_word=extract,payload_length=plan.payload_length,fc=plan.fc,fs=plan.fs,
        iterations=50,repo_root=REPO,cache,case_id=f.case.case_id,configuration_id=f.context.configuration,snr_db=f.identity["snr_db"])
end

function prepare(f,cache)
    ctx=decoder_context(f;cache)
    base=S.CD.load_variant!(:speed_s2,ctx;optimized=false)
    prepared=S.LG.prepare!(base)
    plan=S.CD.prepare_plan(ctx,true)
    config=S.LG.make_config(prepared,S.CD.temporal_config(ctx))
    record=S.LG.configuration_record(config)
    S.validate_config(record)
    (;fixture=f,ctx,prepared,plan,config,record)
end

function input_probe(rt)
    reference=TOML.parsefile(joinpath(OUT,"thinkpad-inputs.toml"))["cases"]
    results=Dict{String,Any}()
    for (pilot,capture_id,frame) in (("p025",1,1),("p05",4,21),("p15",1,1))
        println("INPUT_CHECK $pilot red$capture_id frame$frame");flush(stdout)
        context=configuration(rt,pilot)
        capture=capture_context(rt,context,capture_id)
        clean=clean_frame(rt,context,capture,frame)
        for snr in (0,18,30)
            f=fixture(rt,context,capture,clean,frame,snr;reference,strict=false)
            results[f.case.case_id]=Dict("passed"=>isempty(f.differences),"differences"=>f.differences,"actual"=>f.identity)
            println("INPUT_CHECK_RESULT $(f.case.case_id) mismatches=$(join(keys(f.differences),','))");flush(stdout)
        end
        S.write_toml(joinpath(OUT,"input-probe.toml"),Dict("checked_utc"=>S.utc(),"cases"=>results);replace=true)
        context=nothing;capture=nothing;clean=nothing;GC.gc(true)
    end
    all(r->r["passed"],values(results)) || error("ThinkPad input identity gate failed; campaign not launched")
    println("THINKPAD_INPUT_PROBE_PASSED");flush(stdout)
end
end
