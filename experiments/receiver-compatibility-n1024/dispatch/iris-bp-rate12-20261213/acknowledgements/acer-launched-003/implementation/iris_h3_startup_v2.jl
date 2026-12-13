# Top-level module admission for the immutable IRIS campaign on Julia 1.12.
using SHA, TOML, Test
const STARTUP_MANIFEST_PATH = ENV["DARIA_IRIS_STARTUP_MANIFEST"]
const STARTUP_MANIFEST_SHA = ENV["DARIA_IRIS_STARTUP_MANIFEST_SHA256"]
@assert bytes2hex(open(sha256, STARTUP_MANIFEST_PATH)) == STARTUP_MANIFEST_SHA
const STARTUP_REGISTRATION = TOML.parsefile(STARTUP_MANIFEST_PATH)
@assert STARTUP_REGISTRATION["source_commit"] == "4605e5f283b317c1ab4cb9000f0466257a290995"
@assert VERSION == v"1.12.6"
for record in STARTUP_REGISTRATION["files"]
    @assert bytes2hex(open(sha256, record["path"])) == record["sha256"]
end
const PINNED_RUNNER = STARTUP_REGISTRATION["runner"]
Base.include(Main, joinpath(PINNED_RUNNER, "iris_campaign.jl"))
# Separate top-level statements admit the bundle binding before main/campaign
# enters a function world. No receiver function or parameter is overridden.
Base.include(IRISCampaign, joinpath(PINNED_RUNNER, "iris_input_bundle.jl"))
compiled_bundle_lookup() = IRISCampaign.bundle_module()

if ARGS == ["--startup-self-test"]
    # Exercise the exact binding lookup from an ordinary compiled function,
    # not only an invokelatest call or an unrelated test module.
    @testset "Julia 1.12 eager bundle startup regression" begin
        @test compiled_bundle_lookup() === IRISCampaign.CompatibleIRISInputBundle
        @test IRISCampaign.PARAMETER_VALUES["bp_iterations"] == 8
        @test IRISCampaign.PARAMETER_VALUES["feedback_updates"] == 3
        binding = compiled_bundle_lookup().binding(ENV["IRIS_INPUT_BUNDLE_TEST_ROOT"])
        @test binding["hydrophone"] == 3
        @test binding["case_start"] == 1 && binding["case_end"] == 6000
        @test binding["completion_sha256"] == "1753352b6f5b259d356c1bb80415d423ff66108515d3d9a0aeafdc1271721878"
    end
    IRISCampaign.main(["--self-test"])
else
    const STARTUP_OPTIONS = IRISCampaign.arguments(ARGS)
    const STARTUP_RECEIPT = Dict("schema_version"=>1,
        "source_commit"=>STARTUP_REGISTRATION["source_commit"],
        "manifest_path"=>STARTUP_MANIFEST_PATH,"manifest_sha256"=>STARTUP_MANIFEST_SHA,
        "bootstrap_sha256"=>bytes2hex(open(sha256,@__FILE__)),
        "repair"=>"Eager top-level admission of the unchanged canonical input-bundle module",
        "numerical_source_unchanged"=>true)
    const STARTUP_RECEIPT_PATH = joinpath(STARTUP_OPTIONS["output"],"startup_adapter.toml")
    if isfile(STARTUP_RECEIPT_PATH)
        @assert TOML.parsefile(STARTUP_RECEIPT_PATH) == STARTUP_RECEIPT
    else
        IRISCampaign.write_toml(STARTUP_RECEIPT_PATH,STARTUP_RECEIPT)
    end
    IRISCampaign.main(ARGS)
end
