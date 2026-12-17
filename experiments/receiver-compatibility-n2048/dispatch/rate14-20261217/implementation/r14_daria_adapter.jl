module R14DARIA
using ..CompatibleN2048Fixtures
using ..S2LogCampaign
const F = CompatibleN2048Fixtures
const S = S2LogCampaign
function prepare(fixture; cache=Dict{Symbol,Any}())
    fixture.rate == "1/4" || error("R14 DARIA requires rate 1/4")
    ctx = F.decoder_context(fixture; cache, iterations=50)
    ctx.problem.nbits == 12240 && ctx.code.k == 3060 && length(ctx.plan.layouts) == 3 || error("R14 DARIA geometry differs")
    count(ctx.fixed) + ctx.payload_length + 16 == 3060 || error("R14 information partition differs")
    base = S.CD.load_variant!(:speed_s2, ctx; optimized=false)
    prepared = Base.invokelatest(S.LG.prepare!, base)
    plan = Base.invokelatest(S.CD.prepare_plan, ctx, true)
    native = Base.invokelatest(S.CD.temporal_config, ctx)
    config = Base.invokelatest(S.LG.make_config, prepared, native)
    record = Base.invokelatest(S.LG.configuration_record, config)
    S.validate_config(record)
    (; fixture, ctx, prepared, plan, config, record)
end
function solve(c; optimized=true)
    Base.invokelatest(S.LG.solve, c.prepared, c.ctx.problem, c.ctx.problem.C0, c.ctx.initial_b;
        owned=optimized, plan=c.plan, config=c.config, iterations=50, early_stop_on_accepted=false,
        accept_word=c.ctx.accept_word, channel_kkt_tolerance=1e-10, nonincrease_tolerance=1e-10)
end
end
