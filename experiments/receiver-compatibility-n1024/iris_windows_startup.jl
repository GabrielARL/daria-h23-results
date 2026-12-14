# Windows Julia 1.12 entry point; numerical campaign code is unchanged.
using SHA, TOML, Test
const STARTUP_MANIFEST_PATH=ENV["DARIA_IRIS_STARTUP_MANIFEST"]
const STARTUP_MANIFEST_SHA=ENV["DARIA_IRIS_STARTUP_MANIFEST_SHA256"]
@assert bytes2hex(open(sha256,STARTUP_MANIFEST_PATH))==STARTUP_MANIFEST_SHA
const STARTUP_REGISTRATION=TOML.parsefile(STARTUP_MANIFEST_PATH)
@assert VERSION==v"1.12.6"
for record in STARTUP_REGISTRATION["files"]
    @assert bytes2hex(open(sha256,record["path"]))==record["sha256"]
end
Base.include(Main,joinpath(@__DIR__,"iris_campaign.jl"))
Base.include(IRISCampaign,joinpath(@__DIR__,"iris_input_bundle.jl"))
compiled_bundle_lookup()=IRISCampaign.bundle_module()
if ARGS==["--startup-self-test"]
    @testset "Julia 1.12 registered tail startup" begin
        @test compiled_bundle_lookup()===IRISCampaign.CompatibleIRISInputBundle
        @test IRISCampaign.PARAMETER_VALUES["bp_iterations"]==8
        @test IRISCampaign.PARAMETER_VALUES["feedback_updates"]==3
        binding=compiled_bundle_lookup().binding(ENV["IRIS_INPUT_BUNDLE_TEST_ROOT"])
        @test binding["hydrophone"]==3
        @test binding["case_start"]==6001 && binding["case_end"]==8272
        @test binding["completion_sha256"]=="f2af95703d6cd471b414e0bc453ba28f8b0e184c72c44e2a22bf989e56ec6663"
    end
    IRISCampaign.main(["--self-test"])
else
    const STARTUP_OPTIONS=IRISCampaign.arguments(ARGS)
    @assert STARTUP_OPTIONS["source-commit"]==STARTUP_REGISTRATION["source_commit"]
    const STARTUP_RECEIPT=Dict("schema_version"=>1,"source_commit"=>STARTUP_REGISTRATION["source_commit"],
        "manifest_path"=>STARTUP_MANIFEST_PATH,"manifest_sha256"=>STARTUP_MANIFEST_SHA,
        "bootstrap_sha256"=>bytes2hex(open(sha256,@__FILE__)),
        "eager_bundle_admission"=>true,"receiver_algorithms_unchanged"=>true)
    const STARTUP_RECEIPT_PATH=joinpath(STARTUP_OPTIONS["output"],"startup_adapter.toml")
    if isfile(STARTUP_RECEIPT_PATH)
        @assert TOML.parsefile(STARTUP_RECEIPT_PATH)==STARTUP_RECEIPT
    else
        IRISCampaign.write_toml(STARTUP_RECEIPT_PATH,STARTUP_RECEIPT)
    end
    IRISCampaign.main(ARGS)
end
