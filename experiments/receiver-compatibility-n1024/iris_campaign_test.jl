# Also included by iris_campaign.jl --self-test, without replay or decoder jobs.
if !isdefined(@__MODULE__,:IRISCampaign) && nameof(@__MODULE__)!=:IRISCampaign
    include("iris_campaign.jl")
end
using Test, TOML, Serialization, SHA
let C = nameof(@__MODULE__)==:IRISCampaign ? (@__MODULE__) : IRISCampaign
    @testset "IRIS population registration and range boundaries" begin
        for h in 1:3
            ids=C.population(h);selected=C.selection(h)
            @test length(ids)==length(Set(ids))==9024
            @test selected.ids==ids
            @test all(id->C.case_spec(id).hydrophone==h,ids)
            @test length(Set((C.case_spec(id).pilot,C.case_spec(id).capture,C.case_spec(id).snr) for id in ids))==192
            @test C.selection_metadata(selected;complete=true)["population_complete"]
            partial=C.selection(h,1,8272)
            @test !C.selection_metadata(partial;complete=true)["population_complete"]
            @test C.case_spec(last(partial.ids)).pilot=="p15"
            @test C.case_spec(last(partial.ids)).capture==3
            @test C.case_spec(ids[8273]).capture==4
            @test C.selection(h,6001,9024).indices[ids[6001]]==6001
        end
        for (first,last) in ((0,1),(2,1),(1,9025))
            @test_throws ErrorException C.selection(1,first,last)
        end
        @test_throws ErrorException C.case_spec("p05-snr31-red1-h1-f01")
        @test_throws ErrorException C.case_spec("p05-snr30-red1-h1-f48")
        args=["--hydrophone","1","--output",abspath("/tmp/iris-test-placeholder"),
            "--source-commit",repeat("a",40),"--reference-index",abspath("/tmp/iris-reference-placeholder.toml"),
            "--reference-sha256",repeat("b",64)]
        @test C.arguments(args)["max-new-cases"]=="0"
        @test C.arguments(args)["input-bundle"]==""
        @test_throws ErrorException C.arguments(vcat(args,["--input-bundle","relative"]))
        @test_throws ErrorException C.arguments(vcat(args,["--rate","1/4"]))
        @test_throws ErrorException C.arguments(vcat(args,["--hydrophone","2"]))
        @test_throws ErrorException C.arguments(vcat(args,["--case-end","9025"]))
        @test C.arguments(["--self-test"])["self-test"]=="true"
        @test C.source_check_command("python-test").dir==C.DIRECTORY
        @test C.source_check_command("python-test").exec==["python-test",joinpath(C.DIRECTORY,"prepare_sources.py"),"--check"]
        @test TOML.parsefile(C.CARD)["native_parameters"]==C.PARAMETER_VALUES
    end
    @testset "Receiver context maps message pilots without a physical problem" begin
        code=(;n=12,k=6,invperm=collect(1:12),check_vars=[[1,2],[2,3]])
        modem=(;inner_pilot_ratio=1/3)
        core=(;_message_pilot_positions=(m,k)->[2,5],
            _known_inner_bit=(m,p)->isodd(p),
            _frame_crc_valid_from_metrics=(m,c,llr,n)->false)
        plan=(;code,modem,layouts=NamedTuple[],payload_length=2,fc=1.,fs=2.)
        fixture=(;runtime=(;core,modules=nothing,cajode=nothing),
            context=(;plan,receivers=(;jade=modem),configuration="stub"),
            case=(;waveform=zeros(ComplexF64,4),noise_power=.1,case_id="stub"))
        context=C.F.receiver_context(fixture)
        @test findall(context.fixed)==[8,11]
        @test findall(context.fixed_bits)==[11]
        @test context.code===code
        @test !hasproperty(context.plan,:physical)
        @test !context.accept_word(falses(12))
    end
    @testset "Native rejection is retained as a valid numerical outcome" begin
        params=(;(Symbol(k)=>v for (k,v) in C.PARAMETER_VALUES)...)
        z=zeros(10200)
        rounds=[(;round=i,iterations=8,metrics=z,lpost_metric=z,applied=z,
            posterior=z,extrinsic=z,syndrome=3,strict=false,valid=false,fixed=false,crc=false)
            for i in 0:3]
        raw=(;parameters=params,likelihood=:legacy,rounds,decoder_calls=4,
            decoder_iterations=32,decoder_iteration_budget=32,selected_round=0,
            guarded_round=0,selected_reason=:round0_minimum_syndrome,
            guarded_reason=:round0_minimum_syndrome,selected_metrics=z,selected_lpost_metric=z,
            guarded_metrics=z,guarded_lpost_metric=z,raw_metrics=z,raw_lpost_metric=z,
            round0_metrics=z,round0_lpost_metric=z)
        @test C.validate_raw(raw)
        @test_throws ErrorException C.validate_raw(merge(raw,(;decoder_iterations=33)))
        @test_throws ErrorException C.validate_raw(merge(raw,(;likelihood=:pilot_variance)))
        @test_throws ErrorException C.validate_raw(merge(raw,(;selected_round=1,guarded_round=1,
            selected_reason=:minimum_syndrome_weight,guarded_reason=:minimum_syndrome_weight)))
        bad=deepcopy(raw);bad.rounds[1].metrics[1]=NaN
        @test_throws ErrorException C.validate_raw(bad)
    end
    @testset "Portable compression, pinning and independent reference admission" begin
        mktempdir() do folder
            state=(;x=[0.0,-0.0,1.0],y=ComplexF64[1+2im],z=(;flag=false,crc=nothing))
            path=joinpath(folder,"saved.jls.gz")
            digest=C.write_state(path,state)
            @test digest==C.sha_file(path)
            @test isequal(C.read_state(path),state)
            @test_throws ErrorException C.write_state(path,state)
            partial=joinpath(folder,"partial.jls.gz")
            open(partial*".tmp","w") do io;write(io,"interrupted");end
            @test_throws ErrorException C.write_state(partial,state)
            @test C.finite_tree(state)
            @test !C.finite_tree((;x=[NaN]))
            @test !C.finite_tree((;x=[Inf+0im]))
            @test_throws ErrorException C.portable(IOBuffer())
            id=first(C.population(1));selected=C.selection(1,1,1)
            identity=Dict{String,Any}(k=>repeat("a",64) for k in (C.IDENTITIES...,"corrected_sha256"))
            merge!(identity,Dict("payload_bits"=>4834,"snapshot"=>1,"payload_seed"=>100005,"noise_seed"=>10101005))
            index=Dict("metadata"=>Dict("hydrophone"=>1,"rate"=>"1/2","N"=>1024),"cases"=>Dict(id=>identity))
            reference_path=joinpath(folder,"reference.toml")
            reference_sha=C.write_toml(reference_path,index)
            reference=C.load_reference(reference_path,reference_sha,1,selected)
            @test C.validate_identity(identity,reference.cases[id])
            @test_throws ErrorException C.load_reference(reference_path,repeat("b",64),1,selected)
            @test_throws ErrorException C.load_reference(reference_path,reference_sha,1,C.selection(1,1,2))
            changed=copy(identity);changed["received_sha256"]=repeat("c",64)
            @test_throws ErrorException C.validate_identity(changed,reference.cases[id])
            # Corrected hashes are recorded, not a member of the five upstream equality conditions.
            corrected=copy(identity);corrected["corrected_sha256"]=repeat("d",64)
            @test C.validate_identity(corrected,reference.cases[id])
            C.progress(folder,1,repeat("a",40),selected,0,id,"paused")
            @test TOML.parsefile(joinpath(folder,"progress.toml"))["status"]=="paused"
            @test_throws ErrorException C.progress(folder,1,repeat("a",40),selected,0,id,"complete")
            @test_throws ErrorException C.safe_path(folder,"../outside.jls.gz")
            @test C.safe_path(folder,"states/inside.jls.gz")==joinpath(folder,"states","inside.jls.gz")
            @test C.totals(Dict{String,Any}())["cases"]==0
            mkpath(joinpath(folder,"states"))
            open(joinpath(folder,"states","orphan.jls.gz"),"w") do io;write(io,"interrupted");end
            @test_throws ErrorException C.resume_records(folder,selected,repeat("a",40),repeat("b",64),reference)
        end
    end
end
