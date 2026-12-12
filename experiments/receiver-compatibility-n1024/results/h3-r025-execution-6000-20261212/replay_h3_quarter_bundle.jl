using TOML, Serialization
const ROOT=normpath(joinpath(@__DIR__,".."))
const REPO=joinpath(ROOT,"work","daria-h23-results")
include(joinpath(REPO,"experiments","receiver-compatibility-n1024","s2_log_campaign.jl"))
const S=S2LogCampaign
const BASE=joinpath(ROOT,"outputs","daria-s2log-h3-campaign-20261211-001")
const REPAIR=joinpath(ROOT,"outputs","daria-s2log-h3-reference-repair-20261212-001")
const ID=length(ARGS)==1 ? only(ARGS) : "p05-snr00-red4-h3-f20"
S.case_spec(ID)
const RT=S.F.load_runtime()
function replay(rt)
    folder=isfile(joinpath(BASE,"cases",ID*".toml")) ? BASE : REPAIR
    receipt=TOML.parsefile(joinpath(folder,"cases",ID*".toml"))
    state_path=joinpath(folder,receipt["state_path"])
    S.sha_file(state_path)==receipt["state_sha256"] || error("Saved state changed")
    saved=open(deserialize,state_path)
    reg=TOML.parsefile(joinpath(REPAIR,"registration.toml"))
    reference=joinpath(REPAIR,"reference_index.corrected.csv")
    S.sha_file(reference)==reg["corrected_reference_sha256"] || error("Reference changed")
    rt.references[3]=rt.generic.load_reference(reference)
    S.LG.prepare!(S.CD.load_variant!(:speed_s2,rt;optimized=false))
    Base.invokelatest(replay_loaded,rt,saved,receipt)
end
function replay_loaded(rt,saved,receipt)
    c=S.materialize(rt,ID,Dict{Symbol,Any}())
    S.F.input_digest(c.ctx)==saved.input_sha256==receipt["input_sha256"] || error("Input changed on this host")
    S.scientific_equal(saved.input_identity,c.fixture.identity) || error("Waveform identity changed")
    S.scientific_equal(saved.configuration,c.record) || error("Solver configuration changed")
    raw=S.portable(S.solve_case(c));S.validate_raw(raw)
    S.scientific_equal(raw,saved.raw) || error("Replayed full state/trace differs on this host")
    println("EXACT_OFFLINE_REPLAY_PASSED $ID (50 updates; full state and trace)")
end
Base.invokelatest(replay,RT)
