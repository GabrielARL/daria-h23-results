using Test, SHA, Serialization, TOML
include("baseline_worker.jl")
const W = PilotGridBaselineWorker

module DummyAcquisition
acquire(received, geometry; fc, pilot_guard) = (;received,geometry,fc,pilot_guard)
end

@testset "registered acquisition dispatch fails closed" begin
    @test W.acquire_registered(DummyAcquisition,[1.0],:geometry,Dict();fc=25.0,pilot_guard=nothing) ==
        (;received=[1.0],geometry=:geometry,fc=25.0,pilot_guard=nothing)
    @test_throws ErrorException W.acquire_registered(DummyAcquisition,[1.0],:geometry,
        Dict("acquisition_mode"=>"unknown");fc=25.0,pilot_guard=nothing)
    mktempdir() do directory
        path=joinpath(directory,"speed01_acquisition.jl")
        W.atomic_new(io -> write(io,"registered source"),path)
        registration=Dict("acquisition_mode"=>"speed01","implementation_root"=>directory,
            "acquisition_file"=>path,"acquisition_sha256"=>"0"^64)
        @test_throws ErrorException W.acquire_registered(DummyAcquisition,[1.0],:geometry,
            registration;fc=25.0,pilot_guard=nothing)
        registration["acquisition_file"]="other"
        @test_throws ErrorException W.acquire_registered(DummyAcquisition,[1.0],:geometry,
            registration;fc=25.0,pilot_guard=nothing)
    end
end

function newly_loaded_runtime_probe()
    support = Module(gensym(:DynamicRuntime))
    Core.eval(support, :(const new_runtime_value = 29))
    Core.eval(support, :(new_runtime_function() = new_runtime_value))
    # The unsupported access is only attempted in strict deprecation mode;
    # normal Julia 1.12 warns and temporarily permits this binding lookup.
    old_world_rejected = if Base.JLOptions().depwarn == 2
        try
            support.new_runtime_value
            false
        catch error
            error isa UndefVarError
        end
    else
        true
    end
    # The barrier must wrap the driver, including its module binding lookup.
    binding = W.call(module_ -> module_.new_runtime_value,support)
    method = W.call(module_ -> module_.new_runtime_function(),support)
    (; old_world_rejected,binding,method)
end

@testset "dynamic runtime latest-world driver boundary" begin
    result = newly_loaded_runtime_probe()
    @test result.old_world_rejected
    @test result.binding == 29
    @test result.method == 29
end

@testset "approved case scope" begin
    record=Dict("pilot"=>"p07","hydrophone"=>1,"red"=>1,"snr_db"=>10,"frame"=>1,
        "case_id"=>"p07-snr10-red1-h1-f01")
    @test W.safe_case(record).configuration=="n1024-p07"
    @test_throws ErrorException W.safe_case(merge(record,Dict("pilot"=>"p05")))
    @test_throws ErrorException W.safe_case(merge(record,Dict("frame"=>48)))
    @test_throws ErrorException W.safe_case(merge(record,Dict("snr_db"=>18)))
    @test_throws ErrorException W.safe_case(merge(record,Dict("N"=>2048)))
    @test_throws ErrorException W.safe_case(merge(record,Dict("case_id"=>"../other")))
end

@testset "durable new artifacts and source guard" begin
    mktempdir() do directory
        path=joinpath(directory,"record.toml")
        W.write_toml(path,Dict("number"=>3,"text"=>"exact"))
        @test TOML.parsefile(path)==Dict("number"=>3,"text"=>"exact")
        @test_throws ErrorException W.write_toml(path,Dict("number"=>4))
        entries=[Dict("path"=>path,"bytes"=>filesize(path),"sha256"=>W.sha_file(path))]
        @test W.verify_files(entries)===nothing
        @test_throws ErrorException W.verify_files(vcat(entries,entries))
        @test_throws ErrorException W.verify_files([merge(only(entries),Dict("sha256"=>"0"^64))])
        @test_throws ErrorException W.verify_files(Any[])
        state=(;word=Bool[true,false],metrics=[1.0,-1.0],trace=(;mode=:standard))
        statepath=joinpath(directory,"state.jls")
        W.atomic_new(io->serialize(io,state),statepath)
        @test isequal(open(deserialize,statepath),state)
        @test_throws ErrorException W.atomic_new(io->serialize(io,state),statepath)
    end
end

@testset "saved numerical evidence validation" begin
    code=(;n=4,check_vars=[[1,2],[2,3]])
    context=(;code)
    score_context=(;payload_from_word=word->BitVector(word[1:2]),
        accept_word=word->true,fixed=Bool[true,false,false,false],fixed_bits=falses(4))
    raw=(;word=Bool[false,true,true,false],channel_llr=[1.,-2.,-3.,4.],
        posterior_llr=[1.,-2.,-3.,4.],metrics=[-1.,2.],cfo=0.,
        trace=(;decoder_syndrome=1,decoder_valid=false,crc_valid=true))
    checked=W.validate_raw(raw,context,score_context)
    @test checked.payload==Bool[false,true]
    @test checked.syndrome==1
    @test checked.known
    @test_throws ErrorException W.validate_raw(merge(raw,(;word=trues(4))),context,score_context)
    @test_throws ErrorException W.validate_raw(merge(raw,(;metrics=[1.,2.])),context,score_context)
    @test_throws ErrorException W.validate_raw(merge(raw,(;posterior_llr=[NaN,-2.,-3.,4.])),context,score_context)
    @test_throws ErrorException W.validate_raw(merge(raw,(;trace=(;decoder_syndrome=0,decoder_valid=true,crc_valid=true))),context,score_context)
    @test_throws ErrorException W.validate_raw(merge(raw,(;trace=(;decoder_syndrome=1,decoder_valid=false,crc_valid=false))),context,score_context)
end

@testset "strict completion closure" begin
    mktempdir() do directory
        id="p07-snr10-red1-h1-f01"; runsha="a"^64
        @test_throws ErrorException W.validate_complete(directory,runsha,id)
        inputpath=joinpath(directory,"input.toml")
        W.write_toml(inputpath,Dict("case_id"=>id,"run_sha256"=>runsha))
        statepath=joinpath(directory,"state.jls")
        W.atomic_new(io->serialize(io,(;x=1)),statepath)
        for receiver in W.RECEIVERS
            W.write_toml(joinpath(directory,receiver*".toml"),Dict("receiver"=>receiver,
                "case_id"=>id,"run_sha256"=>runsha,"state_sha256"=>W.sha_file(statepath),
                "input_sha256"=>W.sha_file(inputpath)))
        end
        artifacts=Dict(name=>W.sha_file(joinpath(directory,name)) for name in W.ARTIFACTS)
        W.write_toml(joinpath(directory,"complete.toml"),Dict("schema_version"=>1,
            "status"=>"complete","case_id"=>id,"run_sha256"=>runsha,"artifacts"=>artifacts))
        @test W.validate_complete(directory,runsha,id)["status"]=="complete"
        @test_throws ErrorException W.validate_complete(directory,"b"^64,id)
        @test_throws ErrorException W.validate_complete(directory,runsha,"other")
        open(joinpath(directory,"standard_ofdm.toml"),"a") do io
            write(io,"\nchanged = true\n")
        end
        @test_throws ErrorException W.validate_complete(directory,runsha,id)
    end
end

@testset "inherited lock is required" begin
    mktemp() do path,io
        registration=Dict("lock_path"=>path)
        withenv("PILOT_BASELINE_LOCK_FD"=>string(reinterpret(Int32,fd(io)))) do
            @test_throws ErrorException W.verify_lock(registration)
            @test ccall(:flock,Cint,(Cint,Cint),fd(io),2|4)==0
            @test W.verify_lock(registration)===nothing
            @test ccall(:flock,Cint,(Cint,Cint),fd(io),8)==0
            @test_throws ErrorException W.verify_lock(registration)
        end
        withenv("PILOT_BASELINE_LOCK_FD"=>nothing) do
            @test_throws ErrorException W.verify_lock(registration)
        end
    end
end
