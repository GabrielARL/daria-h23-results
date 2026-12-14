using Test, SHA, TOML
isdefined(@__MODULE__,:CompatibleN1024Fixtures) || include("fixtures.jl")
isdefined(@__MODULE__,:CompatibleIRISInputBundle) || include("iris_input_bundle.jl")
let B=CompatibleIRISInputBundle
    @testset "Canonical input representation guards" begin
        @test B.case_spec("p025-snr00-red1-h3-f01").hydrophone==3
        @test_throws ErrorException B.case_spec("p025-snr31-red1-h3-f01")
        @test_throws ErrorException B.case_spec("p025-snr00-red1-h3-f48")
        mktempdir() do root
            mkpath(joinpath(root,"objects"))
            for (stage,bytes) in (("payload",UInt8[0,1,0]),
                ("received",collect(reinterpret(UInt8,ComplexF64[1+2im,-0.0-1im]))))
                digest=bytes2hex(sha256(bytes));path=joinpath(root,"objects",digest*".bin")
                open(path,"w") do io;write(io,bytes);end
                n=stage=="payload" ? length(bytes) : length(bytes)÷16
                info=Dict{String,Any}("path"=>"objects/"*digest*".bin","sha256"=>digest,
                    "dtype"=>(stage=="payload" ? "UInt8" : "ComplexF64"),"bytes"=>length(bytes),
                    "elements"=>n,"shape"=>[n],"storage_order"=>"column-major","endianness"=>"little")
                expected=Dict(stage*"_sha256"=>digest)
                actual=B.read_array(root,info,stage,expected)
                @test stage=="payload" ? isequal(actual,BitVector([false,true,false])) :
                    isequal(actual,ComplexF64[1+2im,-0.0-1im])
                for (key,value) in (("path","../outside.bin"),("sha256",repeat("b",64)),
                    ("endianness","big"),("storage_order","row-major"),("shape",[n,1]),
                    ("dtype","Float64"),("bytes",length(bytes)+1))
                    changed=copy(info);changed[key]=value
                    @test_throws ErrorException B.read_array(root,changed,stage,expected)
                end
                changed_bytes=copy(bytes);changed_bytes[1]=xor(changed_bytes[1],0x01)
                open(path,"w") do io;write(io,changed_bytes);end
                @test_throws ErrorException B.read_array(root,info,stage,expected)
            end
            @test_throws ErrorException B.binding(root)
        end
    end
    if haskey(ENV,"IRIS_INPUT_BUNDLE_TEST_ROOT")
        @testset "Registered canonical tail bundle metadata" begin
            root=ENV["IRIS_INPUT_BUNDLE_TEST_ROOT"]
            record=B.binding(root)
            @test record["completion_sha256"]==B.COMPLETION_SHA
            @test record["request_sha256"]==B.REQUEST_SHA
            @test record["provenance_sha256"]==B.PROVENANCE_SHA
            @test record["case_start"]==6001 && record["case_end"]==8272
            @test length(B.source_paths(root))==8
            bundle=B.load_bundle(root)
            id=first(bundle.done["case_ids"])
            expected=bundle.request["cases"][id]
            meta=B.pinned_toml(joinpath(bundle.root,"cases",id*".toml"),bundle.done["cases"][id])
            arrays=Dict(stage=>B.read_array(root,meta["arrays"][stage],stage,expected) for stage in B.FIVE)
            @test length(arrays["payload"])==expected["payload_bits"]==4574
            @test length(arrays["received"])==length(arrays["replayed"])==length(arrays["noise"])
            @test length(bundle.done["cases"])==2272
            @test first(bundle.done["case_ids"])=="p05-snr30-red4-h3-f32"
            @test last(bundle.done["case_ids"])=="p15-snr30-red3-h3-f47"
            @test !haskey(expected,"corrected_sha256")
            for case_id in ("p15-snr00-red1-h3-f01","p15-snr30-red3-h3-f47")
                canonical=bundle.request["cases"][case_id]
                metadata=B.pinned_toml(joinpath(root,"cases",case_id*".toml"),bundle.done["cases"][case_id])
                loaded=Dict(stage=>B.read_array(root,metadata["arrays"][stage],stage,canonical) for stage in B.FIVE)
                @test length(loaded["payload"])==canonical["payload_bits"]
                @test length(loaded["received"])==length(loaded["replayed"])==length(loaded["noise"])
                @test length(loaded["received"])==metadata["arrays"]["received"]["elements"]
            end
            if haskey(ENV,"IRIS_ORIGINAL_INPUT_BUNDLE_TEST_ROOT")
                @test_throws ErrorException B.binding(ENV["IRIS_ORIGINAL_INPUT_BUNDLE_TEST_ROOT"])
            end
        end
    end
end
