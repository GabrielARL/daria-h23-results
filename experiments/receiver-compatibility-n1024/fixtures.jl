module CompatibleN1024Fixtures

using LinearAlgebra, Random, SHA, Statistics, TOML

export load_runtime, authenticated_fixture, decoder_context, receiver_context, input_digest, score_word

const PILOTS = Dict("1/4" => Dict("p025" => 2284, "p05" => 2024, "p15" => 1004),
                    "1/2" => Dict("p025" => 4834, "p05" => 4574, "p15" => 3554))
const REPOSITORY_ROOT = normpath(joinpath(@__DIR__, "..", ".."))
const SOURCE_CACHE = joinpath(@__DIR__, "sources", "runtime", "cache")
default_package_root() = isdir("/mnt/c/DARIA_H23") ? "/mnt/c/DARIA_H23" : joinpath(REPOSITORY_ROOT,"code")
sha_file(path) = bytes2hex(open(SHA.sha256, path))
include("runtime_compatibility.jl")

"""Register the frozen rate-1/2 configs in the compatible replay catalog.

The archived worker predates this lane and only enumerates the rate-1/4
entries.  The rate-1/2 TOMLs and their hashes are already part of the frozen
offline source closure; extending the in-memory dictionaries keeps the worker
logic and integrity checks unchanged while making the new lane explicit.
"""
function register_rate12_catalog!(worker, replay, sonique)
    specs = (("p025", 4834, 250, 25), ("p05", 4574, 510, 51),
             ("p15", 3554, 1530, 153))
    registry = Base.invokelatest(getfield, worker, :REGISTERED)
    config_hashes = Base.invokelatest(getfield, replay, :FOUR_CONFIG_SHA256)
    payload_bits = Base.invokelatest(getfield, replay, :FOUR_PAYLOAD_BITS)
    config_root = joinpath(sonique, "research", "jade", "experiments", "two_lfm", "configs")
    for (pilot, bits, fixed, pilots) in specs
        configuration = "n1024-r05-$pilot"
        registry["r05-$pilot"] = (configuration=configuration,
            payload_bits=bits, pilots_per_symbol=pilots, fixed_bits=fixed)
        filename = configuration * ".toml"
        path = joinpath(config_root, filename)
        isfile(path) || throw(ArgumentError("missing frozen rate-1/2 config: $path"))
        config_hashes[filename] = sha_file(path)
        payload_bits[filename] = bits
    end
    nothing
end

function rate12_configuration_context(runtime, pilot)
    replay = runtime.modules.replay
    support, lfm = runtime.paper.support, runtime.paper.lfm
    sonique = runtime.record["paths"]["frozen_sonique"]
    configuration = "n1024-r05-$pilot"
    config_path = joinpath(sonique, "research", "jade", "experiments", "two_lfm",
                           "configs", configuration * ".toml")
    settings = Base.invokelatest(support.read_configuration, config_path)
    Base.invokelatest(replay.check_geometry, settings)
    receivers = Base.invokelatest(replay.build_paper_receivers, settings)
    code = receivers.code
    graph = Base.invokelatest(replay.paper_graph_evidence, code)
    layouts = Base.invokelatest(runtime.core._frame_layouts, receivers.jade, settings.fs)
    plan = (; modem=receivers.jade, code, layouts, payload_length=settings.nbits,
            fc=settings.fc, fs=settings.fs)
    lfm_config = settings.config["lfm"]
    geometry = lfm.Geometry(fs=settings.fs,
        chirp_samples=Int(lfm_config["chirp_samples"]),
        guard_samples=Int(lfm_config["guard_samples"]),
        bandwidth=Float64(lfm_config["bandwidth_fraction"]))
    pilot_guard = Base.invokelatest(replay.acquisition_guard, receivers.jade, settings, lfm)
    (; configuration, pilot, settings, receivers, code, graph, plan, geometry, pilot_guard)
end

function reconstruct_rate12(runtime, context, capture, snr, frame, hydrophone)
    replay = runtime.modules.replay
    support, lfm = runtime.paper.support, runtime.paper.lfm
    settings = context.settings
    payload_seed = Base.invokelatest(replay.gate_payload_seed, settings.seed,
                                     capture.capture_id, frame)
    noise_seed = Base.invokelatest(replay.gate_noise_seed, settings.seed,
                                   capture.capture_id, hydrophone, frame)
    bits = rand(MersenneTwister(payload_seed), Bool, settings.nbits)
    payload = Base.invokelatest(replay.JadeJcade.modulate, context.receivers.jade, bits,
                                settings.fc, settings.fs)
    transmitted = lfm.wrap(payload, context.geometry)
    channel_input = Base.invokelatest(support.channel_input, transmitted,
                                      capture.capture.fs, settings.fs)
    guarded = Base.invokelatest(support.apply_capture, capture.capture, channel_input;
                                snapshot=capture.schedule.starts[frame])
    replayed = Base.invokelatest(support.modem_output, guarded,
                                 capture.capture.fs, settings.fs)
    reference_power = mean(abs2, replayed)
    isfinite(reference_power) && reference_power > 0 || error("invalid replay power")
    unit_noise = randn(MersenneTwister(noise_seed), ComplexF64, length(replayed))
    noise_power = reference_power / 10.0^(Float64(snr) / 10.0)
    noise = sqrt(noise_power) .* unit_noise
    received = replayed + noise
    acquired = Base.invokelatest(lfm.acquire, received, context.geometry;
                                  fc=settings.fc, pilot_guard=context.pilot_guard)
    acquired.diagnostics.acquired || error("two-arrival acquisition failed before decoder")
    case_id = Base.invokelatest(runtime.generic.case_identifier, context.pilot,
                                capture.capture_id, snr, frame, hydrophone)
    actual = (
        snapshot=capture.schedule.starts[frame], payload_seed, noise_seed,
        payload_bits=settings.nbits,
        payload_sha256=Base.invokelatest(support.sha_payload, bits),
        transmitted_sha256=Base.invokelatest(support.sha_signal, transmitted),
        replayed_sha256=Base.invokelatest(support.sha_signal, replayed),
        noise_sha256=Base.invokelatest(support.sha_signal, noise),
        received_sha256=Base.invokelatest(support.sha_signal, received),
        corrected_sha256=Base.invokelatest(support.sha_signal, acquired.waveform))
    input_record = Dict{String,Any}(
        "case_id" => case_id, "configuration" => context.configuration,
        "pilot_id" => context.pilot, "capture" => capture.capture_id,
        "hydrophone" => hydrophone, "snr_db" => Float64(snr), "frame" => frame,
        "snapshot" => actual.snapshot, "payload_seed" => payload_seed,
        "noise_seed" => noise_seed, "payload_bits" => settings.nbits,
        "capture_sha256" => capture.capture_entry.sha256,
        "payload_sha256" => actual.payload_sha256,
        "transmitted_sha256" => actual.transmitted_sha256,
        "replayed_sha256" => actual.replayed_sha256,
        "noise_sha256" => actual.noise_sha256,
        "received_sha256" => actual.received_sha256,
        "corrected_sha256" => actual.corrected_sha256,
        "reference_power" => reference_power, "noise_power" => noise_power,
        "graph_sha256" => context.graph.parity_sha256,
        "reference_match" => false,
        "reference_source" => "rate12_deterministic_reconstruction")
    (; case_id, bits, waveform=acquired.waveform,
       diagnostics=acquired.diagnostics, input_record, noise_power)
end

"""Load the installed, offline frozen type universe once, without changing a campaign."""
function load_runtime(; package_root=get(ENV,"DARIA_PACKAGE_ROOT",default_package_root()))
    scaffold=realpath(joinpath(package_root,"app","scaffolds","h2"))
    record=TOML.parsefile(joinpath(scaffold,"campaign.toml"))
    runtime=joinpath(scaffold,record["paths"]["frozen_runtime"])
    if !isfile(joinpath(runtime,"experiments","rebecca_fast_full_red_curve_001","run_worker.jl"))
        runtime=joinpath(SOURCE_CACHE,"rebecca","runtime")
        isfile(joinpath(runtime,"experiments","rebecca_fast_full_red_curve_001","run_worker.jl")) ||
            error("prepare the pinned runtime first: python3.11 prepare_sources.py")
    end
    holder=Module(gensym(:CompatibleReplay))
    Base.include(holder,joinpath(runtime,"experiments","rebecca_fast_full_red_curve_001","run_worker.jl"))
    worker=Base.invokelatest(getfield,holder,:RunRebeccaFastFullRedCurveWorker)
    generic=Base.invokelatest(getfield,worker,:Generic)
    modules=Base.invokelatest(load_compatible_modules,generic,runtime,record["decoder"])
    sonique=joinpath(scaffold,record["paths"]["frozen_sonique"])
    isfile(joinpath(sonique,"research","jade","experiments","two_lfm","run.jl")) ||
        (sonique=joinpath(SOURCE_CACHE,"sonique"))
    record["paths"]["frozen_runtime"]=runtime
    record["paths"]["frozen_sonique"]=sonique
    paper=Base.invokelatest(Base.invokelatest(getfield,generic,:load_support_latest),sonique)
    register_rate12_catalog!(worker,modules.replay,sonique)
    cajode=Base.invokelatest(getfield,modules.candidate,:CAJODE)
    core=Base.invokelatest(getfield,modules.candidate,:RC)
    (; package_root,scaffold,record,runtime,worker,generic,modules,paper,cajode,core,
       contexts=Dict{String,Any}(),captures=Dict{Tuple{String,String,Int,Int},Any}(),references=Dict{Int,Any}())
end

function reference_scaffold(runtime,h)
    h in (1,2,3) || throw(ArgumentError("hydrophone must be 1, 2 or 3"))
    if h==1
        return get(ENV,"DARIA_N1024_H1_SCAFFOLD","/opt/r3-ls-parity-admm-red-h1-repeat-001/campaign")
    end
    joinpath(runtime.package_root,"app","scaffolds","h$h")
end

"""Reconstruct the canonical waveform and check all original sample-identity hashes."""
function authenticated_fixture(runtime; rate="1/4",pilot="p05",hydrophone=2,capture=1,snr_db=18,frame=1)
    haskey(PILOTS,rate) || throw(ArgumentError("unsupported code rate"))
    haskey(PILOTS[rate],pilot) || throw(ArgumentError("unregistered pilot ratio for code rate"))
    capture in 1:4 && frame in 1:47 && snr_db in 0:2:30 ||
        throw(ArgumentError("case lies outside the canonical comparison grid"))
    record=deepcopy(runtime.record)
    record["population"]["hydrophone"]=hydrophone
    packaged_data=joinpath(runtime.package_root,"inputs","data")
    default_data=isdir(packaged_data) ? packaged_data : record["paths"]["data_root"]
    record["paths"]["data_root"]=realpath(get(ENV,"DARIA_DATA_ROOT",default_data))
    configuration = rate == "1/4" ? "n1024-$pilot" : "n1024-r05-$pilot"
    context=get!(runtime.contexts,"$rate:$pilot") do
        rate == "1/4" ?
            Base.invokelatest(runtime.worker.configuration_context,runtime.scaffold,record,
                              runtime.modules,runtime.paper,configuration) :
            rate12_configuration_context(runtime,pilot)
    end
    capture_context=get!(runtime.captures,(rate,pilot,hydrophone,capture)) do
        Base.invokelatest(runtime.worker.capture_context,record,runtime.modules,runtime.paper,context,capture)
    end
    if rate == "1/4"
        reference=get!(runtime.references,hydrophone) do
            scaffold=reference_scaffold(runtime,hydrophone)
            original=TOML.parsefile(joinpath(scaffold,"campaign.toml"))
            path=joinpath(scaffold,original["paths"]["reference_index"])
            sha_file(path)==original["provenance"]["reference_index_sha256"] || error("reference index hash changed")
            Base.invokelatest(runtime.generic.load_reference,path)
        end
        case=Base.invokelatest(runtime.worker.reconstruct_frame,runtime.modules,runtime.paper,
                              context,capture_context,reference,snr_db,frame)
    else
        case=reconstruct_rate12(runtime,context,capture_context,snr_db,frame,hydrophone)
    end
    length(case.bits)==PILOTS[rate][pilot] || error("payload geometry changed")
    (; runtime,context,case,identity=copy(case.input_record),truth=copy(case.bits),rate)
end

"""Digest only decoder inputs; payload truth is deliberately absent from decoder contexts."""
function input_digest(context)
    io=IOBuffer()
    write(io,reinterpret(UInt8,context.waveform))
    if hasproperty(context,:problem)
        for name in (:C0,:y,:scales,:variances)
            hasproperty(context.problem,name) || continue
            value=getproperty(context.problem,name)
            value isa AbstractArray && write(io,reinterpret(UInt8,vec(collect(value))))
        end
    end
    write(io,UInt8.(context.fixed)); write(io,UInt8.(context.fixed_bits))
    for check in context.check_vars
        write(io,Int64(length(check)));write(io,Int64.(check))
    end
    for name in (:initial_b,:channel_llr,:raw_channel_llr)
        hasproperty(context,name) && write(io,reinterpret(UInt8,getproperty(context,name)))
    end
    bytes2hex(sha256(take!(io)))
end

function payload_from_word(core,plan,word)
    length(word)==plan.code.n || throw(DimensionMismatch("decoder word length differs"))
    metrics=ifelse.(word,1.0,-1.0)
    values=Vector{Float64}(undef,plan.payload_length)
    endpoint=core._write_payload_metrics!(values,1,plan.modem,plan.code,metrics,plan.payload_length)
    endpoint==plan.payload_length+1 || error("decoder payload is incomplete")
    BitVector(values .> 0)
end

"""Per-frame materialization. Include this call in a complete receiver timing boundary."""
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
    expected_k = fixture.rate == "1/4" ? 2550 : 5100
    problem.nbits==10200 && plan.code.k==expected_k || error("common LDPC geometry changed")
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

function score_word(fixture,context,word)
    length(word)==context.plan.code.n || throw(DimensionMismatch("returned word has wrong length"))
    payload=context.payload_from_word(word)
    syndrome=count(check -> isodd(count(i -> word[i],check)),context.check_vars)
    fixed_valid=word[context.fixed]==context.fixed_bits[context.fixed]
    (; payload_errors=count(payload .!= fixture.truth),payload_bits=length(payload),
       syndrome,crc_valid=context.accept_word(word),known_bits_valid=fixed_valid)
end

"""Receiver inputs without a redundant DARIA frontend for independent receivers."""
function receiver_context(fixture;cache=Dict{Symbol,Any}())
    rt=fixture.runtime;p=fixture.context.plan;core=rt.core
    # Rate-1/2 plans do not carry DARIA's materialized physical problem. The
    # known message pilots have the same code-coordinate mapping at both rates.
    fixed=falses(p.code.n); fixed_bits=falses(p.code.n)
    for position in Base.invokelatest(core._message_pilot_positions,p.modem,p.code.k)
        bit=p.code.invperm[p.code.n-p.code.k+position]
        fixed[bit]=true
        fixed_bits[bit]=Base.invokelatest(core._known_inner_bit,p.modem,position)
    end
    if hasproperty(p,:physical)
        fixed==p.physical.fixed && fixed_bits==p.physical.fixed_bits ||
            error("Known pilot coordinate mapping differs from physical plan")
    end
    accept_word=word -> Bool(Base.invokelatest(core._frame_crc_valid_from_metrics,p.modem,p.code,
                            ifelse.(word,1.0,-1.0),p.payload_length))
    extract=word -> payload_from_word(core,p,word)
    (; core,modules=rt.modules,cajode=rt.cajode,plan=p,waveform=fixture.case.waveform,
       receiver=p.modem,original_receiver=fixture.context.receivers.jade,
       code=p.code,payload_length=p.payload_length,fc=p.fc,fs=p.fs,
       noise_power=fixture.case.noise_power,cache,
       check_vars=p.code.check_vars,fixed,fixed_bits,
       accept_word,payload_from_word=extract,
       case_id=fixture.case.case_id,configuration_id=fixture.context.configuration)
end

end
