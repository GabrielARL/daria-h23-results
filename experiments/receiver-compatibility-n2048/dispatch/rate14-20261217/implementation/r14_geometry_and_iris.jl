include(joinpath(@__DIR__, "..", "preparation-20261217-001", "fixtures_r14.jl"))
include("r14_decoder_context.jl")
include(joinpath(CompatibleN2048Fixtures.BASE, "iris_campaign.jl"))
const F = CompatibleN2048Fixtures
const IC = IRISCampaign
const IA = IC.IA
runtime = F.load_runtime()
for pilot in ("p025", "p05", "p15")
    context = F.configuration_context(runtime, pilot)
    context.code.n == 12240 && context.code.k == 3060 || error("R14 LDPC geometry differs")
    length(context.plan.layouts) == 3 || error("R14 frame geometry differs")
    fixture = (; runtime, context, case=(; waveform=ComplexF64[], noise_power=0.0, case_id="geometry-only"), identity=Dict("snr_db"=>0.0), rate="1/4")
    rc = F.receiver_context(fixture)
    count(rc.fixed) == F.KNOWN_BITS[pilot] || error("pilot mapping differs")
    F.PAYLOAD_BITS[pilot] + count(rc.fixed) + 16 == 3060 || error("payload partition differs")
    prepared = IA.prepare_variant!(:iris_bp, rc)
    prepared.modem.nc == 2048 && prepared.modem.bp_iterations == 8 || error("IRIS modem settings differ")
end
println("R14_GEOMETRY_IRIS_GATES_PASSED")
