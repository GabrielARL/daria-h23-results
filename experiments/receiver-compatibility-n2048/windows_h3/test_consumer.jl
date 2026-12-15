using Test, TOML, SHA
include("campaign_worker.jl")
const C=N2048Campaign.C
root=ARGS[1]
pin=TOML.parsefile(ARGS[2])
bundle=C.load_bundle(Dict("inputs"=>pin))
@testset "Real canonical N2048 H3 input guards" begin
    @test length(C.population())==9024
    @test C.validate_metadata(bundle.done["metadata"])
    for (key,value) in (("N",1024),("hydrophone",2),("code_n",10200),("cases",6))
        bad=deepcopy(bundle.done["metadata"]);bad[key]=value
        @test_throws ErrorException C.validate_metadata(bad)
    end
    @test_throws ErrorException C.read_pinned(joinpath(root,"completion.toml"),"0"^64)
    @test_throws ErrorException C.spec("p025-snr00-red1-h2-f01")
    for index in (1,706,3009,3714,6017,6722)
        id=C.population()[index]
        meta=C.pinned_toml(joinpath(root,"cases",id*".toml"),bundle.done["cases"][id])
        @test meta["canonical_identity"]==bundle.reference["cases"][id]
        for stage in C.FIVE
            info=meta["arrays"][stage]
            a=C.read_array(bundle,info,stage,meta["canonical_identity"])
            @test length(a)==info["elements"]
            bad=copy(info);bad["shape"]=[info["elements"]+1]
            @test_throws ErrorException C.read_array(bundle,bad,stage,meta["canonical_identity"])
            bad=copy(info);bad["path"]="../foreign.bin"
            @test_throws ErrorException C.read_array(bundle,bad,stage,meta["canonical_identity"])
        end
    end
end
println("Canonical consumer guards passed; receiver solves=0")
