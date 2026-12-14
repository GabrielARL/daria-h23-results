isdefined(@__MODULE__, :CompatibleN2048Fixtures) || include("fixtures.jl")
isdefined(@__MODULE__, :S2LogCampaign) ||
    include(joinpath(CompatibleN2048Fixtures.BASE,"s2_log_campaign.jl"))

module CompatibleN2048DARIA
using ..CompatibleN2048Fixtures
using ..S2LogCampaign
const F=CompatibleN2048Fixtures
const S=S2LogCampaign

"""Prepare the existing normalized s2-log receiver with the N2048 fixture geometry."""
function prepare(fixture;cache=Dict{Symbol,Any}())
    fixture.rate=="1/2" || error("N2048 DARIA requires rate 1/2")
    ctx=F.decoder_context(fixture;cache,iterations=50)
    ctx.problem.nbits==12240 && ctx.code.k==6120 && length(ctx.plan.layouts)==3 ||
        error("N2048 DARIA geometry differs")
    count(ctx.fixed)+ctx.payload_length+16==6120 || error("N2048 information partition differs")
    base=S.CD.load_variant!(:speed_s2,ctx;optimized=false)
    prepared=Base.invokelatest(S.LG.prepare!,base)
    plan=Base.invokelatest(S.CD.prepare_plan,ctx,true)
    # prepare! loads the frozen backend into a fresh module. Julia 1.12 also
    # applies world age to global bindings, so cross this boundary explicitly.
    native=Base.invokelatest(S.CD.temporal_config,ctx)
    config=Base.invokelatest(S.LG.make_config,prepared,native)
    record=Base.invokelatest(S.LG.configuration_record,config)
    S.validate_config(record)
    (;fixture,ctx,prepared,plan,config,record)
end

function solve(c;optimized=true)
    Base.invokelatest(S.LG.solve,c.prepared,c.ctx.problem,c.ctx.problem.C0,c.ctx.initial_b;
        owned=optimized,plan=c.plan,config=c.config,iterations=50,early_stop_on_accepted=false,
        accept_word=c.ctx.accept_word,channel_kkt_tolerance=1e-10,nonincrease_tolerance=1e-10)
end
end
