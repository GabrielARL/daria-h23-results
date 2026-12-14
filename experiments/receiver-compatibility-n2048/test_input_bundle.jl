using Test,TOML
include("input_bundle.jl")
const B=N2048InputBundle
root=ENV["N2048_INPUT_ROOT"];h=parse(Int,ENV["N2048_HYDROPHONE"])
@testset "External physical input admission" begin
    b=B.bind(root,h)
    @test length(b.done["cases"])==9024
    @test_throws ErrorException B.bind(root,h==2 ? 3 : 2)
    @test_throws ErrorException B.pinned(joinpath(root,"completion.toml"),"0"^64)
    id=first(B.population(h));row=TOML.parsefile(joinpath(root,"cases",id*".toml"))
    info=row["arrays"]["payload"];identity=row["canonical_identity"]
    @test length(B.read_array(b,info,"payload",identity))==5804
    mktempdir() do temp
        mkpath(joinpath(temp,"objects"));path=joinpath(temp,info["path"])
        bytes=read(joinpath(root,info["path"]));bytes[1]⊻=0x01;write(path,bytes)
        @test_throws ErrorException B.read_array((;root=temp),info,"payload",identity)
    end
    foreign=deepcopy(info);foreign["shape"]=[4834]
    @test_throws ErrorException B.read_array(b,foreign,"payload",identity)
    unsafe=deepcopy(info);unsafe["path"]="../escape.bin"
    @test_throws ErrorException B.read_array(b,unsafe,"payload",identity)
end
println("N2048_INPUT_ADMISSION_PASSED")
