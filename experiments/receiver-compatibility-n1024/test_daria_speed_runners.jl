# Focused numerical and complete existing-runner regression. No captures/campaigns run.
using Test, Random, LinearAlgebra, SparseArrays, SHA, TOML, Statistics
import JadeJcade
include("daria_adapter.jl")
const RUNTIME_SOURCE=get(ENV,"DARIA_SPEED_RUNTIME",joinpath(@__DIR__,"sources","runtime","cache",
    "daria","runtime","src","CAJODE.jl"))
const TEST_HOLDER=Module(gensym(:ExistingDariaRunnerTest))
Base.include(TEST_HOLDER,RUNTIME_SOURCE)
const NATIVE_CAJODE=Base.invokelatest(getfield,TEST_HOLDER,:CAJODE)
const TEST_RUNTIME=(;cajode=NATIVE_CAJODE,core=NATIVE_CAJODE.TemporalObjective.Core)
const Solver=CompatibleDARIA.load_variant!(:speed_s2,TEST_RUNTIME)
const Overlay=CompatibleDARIA.prepare_speed_backend!(Solver)
const JC=Solver.JC
const JR=Solver.JR
const JT=Solver.JT
const S1=Solver.S1
BLAS.set_num_threads(1)

function exact(a,b)
    if a isa SparseMatrixCSC
        isequal(a.colptr,b.colptr)&&isequal(a.rowval,b.rowval)&&isequal(a.nzval,b.nzval)
    elseif a isa AbstractArray && !(eltype(a)<:Union{Number,Bool})
        size(a)==size(b)&&all(exact(a[i],b[i]) for i in eachindex(a,b))
    elseif a isa NamedTuple
        keys(a)==keys(b)&&all(exact(a[k],b[k]) for k in keys(a))
    elseif a isa Tuple
        length(a)==length(b)&&all(exact(a[i],b[i]) for i in eachindex(a,b))
    elseif a isa Union{Number,Symbol,String,Nothing,AbstractArray}
        isequal(a,b)
    else
        fieldnames(typeof(a))==fieldnames(typeof(b))&&all(exact(getfield(a,n),getfield(b,n)) for n in fieldnames(typeof(a)))
    end
end

function fixture(;nc=16,symbols=3,parts=2,width=1,seed=51,outer_pilots=false,
                   code_n=nothing,code_k=nothing,inner_ratio=6/7,
                   degree=3,code_seed=51_001,crc_bits=0)
    core=Solver.Core
    fs=640.0;fc=24000.0
    n=outer_pilots ? (nc==16 ? 48 : 192) : (nc==16 ? 84 : 252)
    code_n===nothing || (n=Int(code_n))
    k=code_k===nothing ? n÷4 : Int(code_k)
    modem=JadeJcade.Jade.Modulation(nc=nc,np=4,bw=fs/fc,bpc=2,
        pilot_placement=outer_pilots ? :outer_comb : :before_encoding,
        pilot_ratio=outer_pilots ? 2/7 : 0.0,inner_pilot_ratio=outer_pilots ? 0.0 : inner_ratio,
        ldpc_scope=:frame,frame_duration_s=symbols*(nc+4)/fs,frame_ofdm_symbols=symbols,
        frame_crc_bits=crc_bits,ldpc_k=k,ldpc_n=n,ldpc_npc=degree,ldpc_method=:frame_sparse,
        ldpc_seed=code_seed,
        bp_iterations=4,partial_fft_parts=parts,partial_fft_nbands=1,mode=:joint_cz,
        partial_fft_combiner=:anchored,joint_cz_ici_half_width=width,
        residual_cfo_candidates=(0.0,),residual_cfo_keep_count=1,
        relaxed_bit_initialization_temperatures=(1.0,),sync=false)
    code=core._code(modem);layouts=core._frame_layouts(modem,fs)
    truth=rand(Xoshiro(seed),Bool,JadeJcade.framepayloadbits(modem,fs))
    waveform=JadeJcade.modulate(modem,truth,fc,fs)
    block=core._blocklen(modem)
    for symbol in 1:symbols
        waveform[1+(symbol-1)*block:symbol*block] .*= .9cis(.08symbol)
    end
    waveform .+= .001randn(Xoshiro(seed+1),ComplexF64,length(waveform))
    observations=core._frame_observations(modem,waveform,symbols)
    problem=core._joint_cz_problem(modem,code,layouts,observations;cfo=0.0)
    initial=core._joint_cz_initial_state(problem,zeros(problem.nbits))
    channel_llr=core._joint_cz_channel_llrs(problem,initial)
    b=Float64.(channel_llr.<0)
    b[problem.fixed].=Float64.(problem.fixed_bits[problem.fixed])
    prior=JT.derive_prior(problem;anchor_weight=4.0,
        pilot_noise=JT.pilot_noise_variance(problem,1e-6)).prior
    config=JT.TemporalConfig(JR.RobustConfig(JC.Config(expected_variance_weight=1.0,
        channel_anchor_weight=4.0,channel_smoothness_weight=.2,beta=.8,rho=3.0),.926),prior)
    (;problem,b,config,waveform,truth,modem)
end

function cache_exact(a,b)
    all(exact(getfield(a,name),getfield(b,name)) for name in fieldnames(typeof(a))
        if name ∉ (:problem,:factor)) && isequal(a.factor.p,b.factor.p) &&
        exact(sparse(a.factor.L),sparse(b.factor.L))
end

function varied_config(f;delta=.926,variance=1.0,smoothness=.2)
    JT.TemporalConfig(JR.RobustConfig(JC.Config(expected_variance_weight=variance,
        channel_anchor_weight=4.0,channel_smoothness_weight=smoothness,beta=.8,rho=3.0),
        delta),f.config.prior)
end

function check_fixture(f)
    p=Overlay.wrap_problem(f.problem)
    plan=JC.prepare(f.problem)
    @test any(length(local_problem.active)<size(f.problem.y,1) for local_problem in f.problem.locals)
    @test any(any(iszero,local_problem.neighbor_idx) for local_problem in f.problem.locals)
    @test any(!isempty(local_problem.pilot_idx) for local_problem in f.problem.locals)
    @test p.raw===f.problem
    @test Overlay.wrap_problem(f.problem).channel_numeric!==p.channel_numeric
    state=JC.initialize(f.problem,f.problem.C0,f.b;plan)
    rng=MersenneTwister(83)
    for delta in (.926,Inf),variance in (0.0,1.0),augmented in (false,true)
        config=varied_config(f;delta,variance)
        state.C .= f.problem.C0 .+ .01 .* (randn(rng,size(state.C)).+im.*randn(rng,size(state.C)))
        state.x .= 2rand(rng,length(state.x)).-1
        state.b .= (1 .-state.x)./2
        @test exact(JC.objective(f.problem,state,plan;config=config.robust.jc,augmented),
            JC.objective(p,state,plan;config=config.robust.jc,augmented))
        @test exact(JR.objective(f.problem,state,plan;config=config.robust,augmented),
            JR.objective(p,state,plan;config=config.robust,augmented))
        @test exact(JT.objective(f.problem,state,plan;config,augmented),
            JT.objective(p,state,plan;config,augmented))
        weights=JR.weights(f.problem,state,config.robust)
        @test exact(weights,JR.weights(p,state,config.robust))
        @test isequal(JR.surrogate(f.problem,state,plan,weights.w;config=config.robust,augmented),
            JR.surrogate(p,state,plan,weights.w;config=config.robust,augmented))
    end
    for smoothness in (0.0,.2)
        config=varied_config(f;smoothness)
        native_state=JC.initialize(f.problem,f.problem.C0,f.b;plan)
        optimized_state=deepcopy(native_state)
        native_cache=S1.SolveCache();optimized_cache=S1.SolveCache()
        weights=ones(JR.rows_count(f.problem))
        retained=nothing
        handles=nothing
        for trial in 1:4
            native_state.x .= 2rand(rng,length(native_state.x)).-1
            trial==3 && fill!(native_state.x,0.0)
            optimized_state.x .= native_state.x
            weights .= rand(rng,length(weights))
            trial==4 && fill!(weights,0.0)
            trial==3 && GC.gc()
            a=S1.channel_update!(f.problem,native_state,weights,native_cache;config)
            b=S1.channel_update!(p,optimized_state,weights,optimized_cache;config)
            @test exact(a,b)
            @test isequal(native_state.C,optimized_state.C)
            @test cache_exact(native_cache.channel,optimized_cache.channel)
            @test exact(native_cache.counters,optimized_cache.counters)
            if trial==1
                retained=p.channel_numeric[]
                handles=(retained.solve.y[],retained.solve.e[])
            else
                @test p.channel_numeric[]===retained
                @test (retained.solve.y[],retained.solve.e[])==handles
            end
        end
    end
    original_bit=Solver.BitWorkspaceCache(f.problem)
    optimized_bit=Solver.BitWorkspaceCache(p)
    for trial in 1:8
        state.C .= f.problem.C0 .+ .03 .* (randn(rng,size(state.C)).+im.*randn(rng,size(state.C)))
        trial==4 && fill!(state.C,0.0)
        state.x .= 2rand(rng,length(state.x)).-1
        weights=rand(rng,JR.rows_count(f.problem))
        trial%3==0 && fill!(weights,0.0)
        a=Solver.bit_workspace!(original_bit,f.problem,state,weights;config=f.config.robust)
        b=Solver.bit_workspace!(optimized_bit,p,state,weights;config=f.config.robust)
        @test exact(a,b)
        @test (trial==1)==(p.bit_pattern[]===nothing)
        @test original_bit.refills==optimized_bit.refills
    end
    for early_stop in (false,true)
        native_cache=Solver.SolveCache();optimized_cache=Solver.SolveCache()
        original=Solver.solve(f.problem,f.problem.C0,f.b;plan,config=f.config,
            iterations=4,early_stop_on_accepted=early_stop,accept_word=word->true,
            cache=native_cache,audit_systems=true)
        optimized=Overlay.solve(f.problem,f.problem.C0,f.b;plan,config=f.config,
            iterations=4,early_stop_on_accepted=early_stop,accept_word=word->true,
            cache=optimized_cache,audit_systems=true)
        @test original.state.steps==optimized.state.steps
        @test original.numerical_status==:passed
        @test exact(original,optimized)
        @test exact(Solver.cache_record(native_cache),Solver.cache_record(optimized_cache))
    end
end

function check_contracts()
    f=fixture()
    plan=JC.prepare(f.problem)
    p=Overlay.wrap_problem(f.problem)
    before=(copy(f.problem.C0),copy(f.problem.y),copy(f.b))
    original=Solver.solve(f.problem,f.problem.C0,f.b;plan,config=f.config,
        iterations=3,early_stop_on_accepted=false)
    first=Overlay.solve(f.problem,f.problem.C0,f.b;plan,config=f.config,
        iterations=3,early_stop_on_accepted=false)
    other=fixture(seed=99)
    Overlay.solve(other.problem,other.problem.C0,other.b;config=other.config,
        iterations=3,early_stop_on_accepted=false)
    second=Overlay.solve(f.problem,f.problem.C0,f.b;plan,config=f.config,
        iterations=3,early_stop_on_accepted=false)
    @test exact(original,first) && exact(first,second)
    @test first.state!==second.state
    @test first.state.C!==second.state.C
    @test first.state.parity!==second.state.parity
    @test isequal(before,(f.problem.C0,f.problem.y,f.b))
    @test endswith(String(which(S1.channel_update!,
        Tuple{typeof(f.problem),JC.State,Vector{Float64},S1.SolveCache}).file),
        "speed_s1.jl")
    @test endswith(String(which(S1.channel_update!,
        Tuple{typeof(p),JC.State,Vector{Float64},S1.SolveCache}).file),"daria_speed_channel.jl")
    state=JC.initialize(f.problem,f.problem.C0,f.b;plan)
    weights=ones(JR.rows_count(f.problem))
    cache=S1.SolveCache()
    inactive=JT.TemporalConfig(f.config.robust,JT.zero_prior(f.problem))
    @test_throws ErrorException S1.channel_update!(p,state,weights,cache;config=inactive)
    @test !cache.poisoned
    S1.channel_update!(p,state,weights,cache;config=f.config)
    cache.channel.normal.colptr[2]+=1
    @test_throws ErrorException S1.channel_update!(p,state,weights,cache;config=f.config)
    @test cache.poisoned && cache.counters.pattern_mismatches==1
    @test_throws ErrorException S1.channel_update!(p,state,weights,cache;config=f.config)
    normal=sparse(ComplexF64[4 1im;-1im 3])
    storage=Overlay.ChannelNumericStorage(normal)
    factor=cholesky(Hermitian(normal))
    rhs=ComplexF64[1,2];solution=similar(rhs)
    @test_throws ArgumentError Overlay._channel_ldiv!(rhs,factor,rhs,storage)
    @test_throws DimensionMismatch Overlay._channel_ldiv!(zeros(ComplexF64,1),factor,rhs,storage)
    failed=cholesky(Hermitian(sparse(ComplexF64[1 0;0 -1]));check=false)
    @test_throws PosDefException Overlay._channel_ldiv!(solution,failed,rhs,storage)
    Overlay._channel_ldiv!(solution,factor,rhs,storage)
    @test isequal(solution,factor\rhs)
    handles=(storage.solve.y[],storage.solve.e[])
    GC.gc()
    Overlay._channel_ldiv!(solution,factor,rhs,storage)
    @test (storage.solve.y[],storage.solve.e[])==handles
    Overlay._release_channel_solve_storage!(storage.solve)
    @test storage.solve.y[]==C_NULL && storage.solve.e[]==C_NULL
    Overlay._release_channel_solve_storage!(storage.solve)
    @test storage.solve.y[]==C_NULL && storage.solve.e[]==C_NULL
    Overlay._channel_ldiv!(solution,factor,rhs,storage)
    @test isequal(solution,factor\rhs)
    finalize(storage.solve)
    @test storage.solve.y[]==C_NULL && storage.solve.e[]==C_NULL
end

function runner_context(f;iterations=4,early_stop=false,cache=Dict{Symbol,Any}())
    (;cajode=NATIVE_CAJODE,core=Solver.Core,problem=f.problem,initial_b=f.b,
      noise_power=1e-6,iterations,snr_db=18.0,cache,
      frontend=nothing,early_stop_on_accepted=early_stop,
      waveform=f.waveform,accept_word=word->true,payload_from_word=word->copy(word))
end

function check_runner(f)
    for id in (:paper_daria,:speed_s1,:speed_s2),early_stop in (false,true)
        ctx=runner_context(f;early_stop)
        inputs=deepcopy((f.problem.C0,f.problem.y,f.problem.fixed,f.problem.fixed_bits,f.b))
        a=CompatibleDARIA.decode_variant(id,ctx;optimized=false)
        b=CompatibleDARIA.decode_variant(id,ctx;optimized=true)
        c=CompatibleDARIA.decode_variant(id,ctx;optimized=true)
        @test a.numerical_valid && b.numerical_valid && c.numerical_valid
        @test a.numerical_status==b.numerical_status==:passed
        @test exact(a.raw_result,b.raw_result)
        @test exact(b.raw_result,c.raw_result)
        @test isequal(a.word,b.word) && isequal(b.word,c.word)
        @test a.iterations_run==b.iterations_run==(early_stop ? 1 : ctx.iterations)
        @test a.effective_config==b.effective_config
        @test a.stopping_policy==b.stopping_policy
        @test a.source_sha256==b.source_sha256
        @test b.implementation_revision==:decode_owned_julia_workspaces
        @test a.optimization==:original
        @test b.optimization==:decode_owned_julia_workspaces_and_immutable_plan
        @test b.raw_result.state!==c.raw_result.state
        @test b.raw_result.state.C!==c.raw_result.state.C
        @test isequal(inputs,(f.problem.C0,f.problem.y,f.problem.fixed,f.problem.fixed_bits,f.b))
        @test all(haskey(b.source_closure,path) for path in keys(CompatibleDARIA.DariaSpeedBackend.source_inventory()))
    end
end

function check_paper_channel(f)
    p=Overlay.wrap_problem(f.problem)
    plan=JC.prepare(f.problem)
    original=JC.initialize(f.problem,f.problem.C0,f.b;plan)
    candidate=deepcopy(original)
    rng=Xoshiro(101)
    storage=nothing
    handles=nothing
    for trial in 1:4
        original.x.=2rand(rng,length(original.x)).-1
        candidate.x.=original.x
        w=rand(rng,JR.rows_count(f.problem))
        a=JT.coupled_system(f.problem,original,w;config=f.config)
        b=JT.coupled_system(p,candidate,w;config=f.config)
        @test exact(a,b)
        a=JT.channel_update!(f.problem,original,w;config=f.config)
        b=JT.channel_update!(p,candidate,w;config=f.config)
        @test exact(a,b)
        @test isequal(original.C,candidate.C)
        if trial==1
            storage=p.channel_numeric[]
            handles=(storage.solve.y[],storage.solve.e[])
        else
            @test p.channel_numeric[]===storage
            @test (storage.solve.y[],storage.solve.e[])==handles
        end
    end
    inactive=JT.TemporalConfig(f.config.robust,JT.zero_prior(f.problem))
    a=JT.channel_update!(f.problem,original,ones(JR.rows_count(f.problem));config=inactive)
    b=JT.channel_update!(p,candidate,ones(JR.rows_count(f.problem));config=inactive)
    @test exact(a,b)
    @test isequal(original.C,candidate.C)
end

# The default normalized runner already used a distinct optimized candidate on
# current main. Compare this storage-only revision to that exact candidate.
function check_normalized_runner(f)
    ctx=runner_context(f)
    frontend=(input_samples=length(f.waveform),payload_start=0,payload_samples=length(f.waveform),
        fs=640.0,timing_samples=0.0,time_scale=1.0,frequency_offset_hz=0.0)
    ctx=merge(ctx,(;frontend))
    solver=CompatibleDARIA.load_variant!(:normalized,ctx;optimized=true)
    Base.invokelatest(_check_normalized_loaded,f,ctx,frontend,solver)
end

function _check_normalized_loaded(f,ctx,frontend,solver)
    prepared=CompatibleDARIA.DariaSpeedBackend.prepare_normalized_backend!(solver)
    plan=JC.prepare(f.problem)
    config=solver.Config(;CompatibleDARIA.objective_keywords(:normalized)...)
    inputs=deepcopy((f.problem.C0,f.problem.y,f.b))
    for early_stop in (false,true)
        native_work=solver.prepare_workspace(f.problem)
        original=solver.solve(f.problem,f.problem.C0,f.b;plan,config,
            workspace=native_work,frontend,iterations=4,early_stop_on_accepted=early_stop,
            accept_word=ctx.accept_word,bit_kkt_tolerance=1e-8,bit_max_sweeps=50,
            channel_kkt_tolerance=1e-10)
        optimized=CompatibleDARIA.decode_variant(:normalized,merge(ctx,(;early_stop_on_accepted=early_stop)))
        @test original.numerical_status==:passed
        @test exact(original,optimized.raw_result)
        @test optimized.optimized
        @test optimized.optimization==:optimized_normalized_source_owned_channel_and_immutable_plan
        @test optimized.implementation_revision==:normalized_owned_channel_workspaces
        @test optimized.numerical_valid
        repeated=CompatibleDARIA.decode_variant(:normalized,merge(ctx,(;early_stop_on_accepted=early_stop)))
        @test exact(optimized.raw_result,repeated.raw_result)
        @test optimized.raw_result.state.C!==repeated.raw_result.state.C
        @test isequal(inputs,(f.problem.C0,f.problem.y,f.b))
        @test prepared.backend.wrap_problem(f.problem).raw===f.problem
        @test haskey(optimized.source_closure,"derived:normalized_owned_channel")
    end
end

function benchmark_normalized(f,repetitions)
    ctx=runner_context(f;iterations=5)
    frontend=(input_samples=length(f.waveform),payload_start=0,payload_samples=length(f.waveform),
        fs=640.0,timing_samples=0.0,time_scale=1.0,frequency_offset_hz=0.0)
    solver=CompatibleDARIA.load_variant!(:normalized,ctx;optimized=true)
    Base.invokelatest(_benchmark_normalized_loaded,f,repetitions,ctx,frontend,solver)
end

function _benchmark_normalized_loaded(f,repetitions,ctx,frontend,solver)
    prepared=CompatibleDARIA.DariaSpeedBackend.prepare_normalized_backend!(solver)
    function run(optimized)
        plan=CompatibleDARIA.prepare_plan(ctx,true)
        problem=optimized ? Base.invokelatest(prepared.backend.wrap_problem,f.problem) : f.problem
        config=Base.invokelatest(solver.Config;CompatibleDARIA.objective_keywords(:normalized)...)
        workspace=Base.invokelatest(solver.prepare_workspace,problem)
        Base.invokelatest(solver.solve,problem,f.problem.C0,f.b;plan,config,workspace,frontend,
            iterations=5,early_stop_on_accepted=false,accept_word=ctx.accept_word,
            bit_kkt_tolerance=1e-8,bit_max_sweeps=50,channel_kkt_tolerance=1e-10)
    end
    a=run(false); b=run(true)
    exact(a,b) || error("normalized warm complete result differs")
    rows=Dict{String,Any}[]
    for pair in 1:repetitions
        values=Dict{Bool,Any}()
        GC.gc()
        for optimized in (isodd(pair) ? (false,true) : (true,false))
            timed=@timed run(optimized)
            timed.value.numerical_status==:passed && timed.value.state.steps==5 ||
                error("incomplete normalized benchmark solve")
            values[optimized]=timed.value
            push!(rows,Dict("pair"=>pair,"optimized"=>optimized,"seconds"=>timed.time,
                "allocated_bytes"=>timed.bytes,"allocations"=>Base.gc_alloc_count(timed.gcstats)))
        end
        exact(values[false],values[true]) || error("normalized whole runner result differs")
    end
    native=filter(row->!row["optimized"],rows); candidate=filter(row->row["optimized"],rows)
    record=Dict("variant"=>"normalized","fft_size"=>size(f.problem.y,1),"code_n"=>f.problem.nbits,
        "symbols"=>length(f.problem.locals),"iterations"=>5,"bitwise_whole_result"=>true,
        "baseline"=>"existing main optimized normalized candidate before owned channel revision",
        "boundary"=>"existing decode numerical setup plus solve, fresh workspace on both paths; provenance metadata excluded",
        "native_median_seconds"=>median(getindex.(native,"seconds")),
        "optimized_median_seconds"=>median(getindex.(candidate,"seconds")),
        "native_median_bytes"=>median(getindex.(native,"allocated_bytes")),
        "optimized_median_bytes"=>median(getindex.(candidate,"allocated_bytes")),
        "native_median_allocations"=>median(getindex.(native,"allocations")),
        "optimized_median_allocations"=>median(getindex.(candidate,"allocations")),"rows"=>rows,
        "objective"=>Dict("delta"=>Inf,"lambda"=>4.0,"beta"=>.8,"expected_variance_weight"=>1.0,
            "temporal_weight"=>1.0,"rho"=>3.0,"frequency_weight"=>.2,"noise_subtraction"=>1.0))
    println("BENCHMARK normalized N=",size(f.problem.y,1)," ",record["native_median_seconds"]," -> ",record["optimized_median_seconds"]," seconds; bytes ",record["native_median_bytes"]," -> ",record["optimized_median_bytes"]);flush(stdout)
    record
end

function benchmark_main()
    repetitions=parse(Int,get(ENV,"DARIA_SPEED_REPETITIONS","4"))
    report=Dict{String,Any}("julia_version"=>string(VERSION),"julia_threads"=>Threads.nthreads(),
        "blas_threads"=>BLAS.get_num_threads(),"shared_host"=>true,
        "boundary"=>"complete existing decode_variant including fresh wrapper, plan/config setup and provenance; waveform frontend excluded",
        "scope"=>"fixed synthetic actual OFDM layouts; no BER result",
        "helper_sources"=>CompatibleDARIA.DariaSpeedBackend.source_inventory(),"cases"=>Any[])
    cases=((;nc=64,symbols=3,code_n=252,code_k=63,inner_ratio=6/7,degree=3,code_seed=51_001,crc_bits=0),
        (;nc=1024,symbols=5,code_n=10_200,code_k=2550,inner_ratio=.2,degree=14,code_seed=169_616_412,crc_bits=16))
    for dimensions in cases
        f=fixture(;dimensions...,parts=2,width=1)
        for id in (:paper_daria,:speed_s1,:speed_s2)
            cache=Dict{Symbol,Any}()
            ctx=runner_context(f;iterations=5,cache)
            for optimized in (false,true)
                CompatibleDARIA.load_variant!(id,ctx;optimized)
                CompatibleDARIA.decode_variant(id,ctx;optimized)
            end
            rows=Dict{String,Any}[]
            for pair in 1:repetitions
                values=Dict{Bool,Any}()
                GC.gc()
                for optimized in (isodd(pair) ? (false,true) : (true,false))
                    timed=@timed CompatibleDARIA.decode_variant(id,ctx;optimized)
                    result=timed.value
                    result.numerical_valid || error("incomplete/failed benchmark solve")
                    values[optimized]=result
                    push!(rows,Dict("pair"=>pair,"optimized"=>optimized,"seconds"=>timed.time,
                        "allocated_bytes"=>timed.bytes,"allocations"=>Base.gc_alloc_count(timed.gcstats),
                        "solve_seconds"=>result.solve_seconds,"solve_allocated_bytes"=>result.allocated_bytes,
                        "setup_seconds"=>result.setup_seconds,"setup_allocated_bytes"=>result.setup_allocated_bytes))
                end
                exact(values[false].raw_result,values[true].raw_result) || error("whole runner result differs")
            end
            native=filter(row->!row["optimized"],rows); candidate=filter(row->row["optimized"],rows)
            record=Dict("variant"=>String(id),"fft_size"=>dimensions.nc,"code_n"=>f.problem.nbits,
                "symbols"=>dimensions.symbols,"iterations"=>5,"bitwise_whole_result"=>true,
                "native_median_seconds"=>median(getindex.(native,"seconds")),
                "optimized_median_seconds"=>median(getindex.(candidate,"seconds")),
                "native_median_bytes"=>median(getindex.(native,"allocated_bytes")),
                "optimized_median_bytes"=>median(getindex.(candidate,"allocated_bytes")),
                "native_median_allocations"=>median(getindex.(native,"allocations")),
                "optimized_median_allocations"=>median(getindex.(candidate,"allocations")),
                "rows"=>rows,"objective"=>Dict("delta"=>.926,"expected_variance_weight"=>1.0,
                    "channel_anchor_weight"=>4.0,"channel_smoothness_weight"=>.2,"beta"=>.8,"rho"=>3.0))
            push!(report["cases"],record)
            println("BENCHMARK ",String(id)," N=",dimensions.nc," ",record["native_median_seconds"]," -> ",record["optimized_median_seconds"]," seconds; bytes ",record["native_median_bytes"]," -> ",record["optimized_median_bytes"]);flush(stdout)
        end
        push!(report["cases"],benchmark_normalized(f,repetitions))
    end
    path=get(ENV,"DARIA_SPEED_BENCHMARK_OUTPUT","/tmp/daria_current_runner_benchmark.toml")
    open(path,"w") do io
        TOML.print(io,report;sorted=true)
    end
    println("Receipt: ",path)
end

function main()
    @testset "Existing-runner native dispatch and owned scratch" begin
        @test CompatibleDARIA.prepare_speed_backend!(Solver)===Overlay
        @test Overlay.S2===Solver
        @test Overlay.RC===Solver.Core
        check_contracts()
    end
    cases=((;nc=16,parts=1,width=0),(;nc=16,parts=2,width=1),
        (;nc=16,parts=2,width=2),(;nc=64,parts=2,width=1),
        (;nc=16,parts=1,width=1,outer_pilots=true),
        (;nc=64,parts=2,width=2,outer_pilots=true))
    for case in cases
        @testset "Existing OFDM geometry $case" begin
            f=fixture(;case...)
            check_fixture(f)
            check_paper_channel(f)
            check_runner(f)
            check_normalized_runner(f)
        end
    end
end
if abspath(PROGRAM_FILE)==(@__FILE__)
    if "--benchmark" in ARGS
        benchmark_main()
    else
        main()
        "--all" in ARGS && benchmark_main()
    end
end
