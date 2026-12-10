using Test,Random,LinearAlgebra,SparseArrays,SHA,TOML,Statistics
using SingleCarrierReceivers
import JadeJcade
include("OfdmDariaJuliaSpeed.jl")
const SC=SingleCarrierReceivers
const Solver=SC.S2
const Overlay=OfdmDariaJuliaSpeed.install!(Solver)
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
    core=SC.RC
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
        "joint_cbz_temporal_speed_s1.jl")
    @test endswith(String(which(S1.channel_update!,
        Tuple{typeof(p),JC.State,Vector{Float64},S1.SolveCache}).file),"channel.jl")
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

function main()
    @testset "Opt-in OFDM DARIA wrapper keeps frozen native dispatch" begin
        @test OfdmDariaJuliaSpeed.install!(Solver)===Overlay
        @test Overlay.S2===Solver
        @test Overlay.RC===SC.RC
    end
    @testset "Owned scratch, frozen dispatch, failure and GC contracts" begin
        check_contracts()
    end
    cases=((;nc=16,parts=1,width=0),(;nc=16,parts=2,width=1),
        (;nc=16,parts=2,width=2),(;nc=64,parts=2,width=1),
        (;nc=16,parts=1,width=1,outer_pilots=true),
        (;nc=64,parts=2,width=2,outer_pilots=true))
    for case in cases
        @testset "Actual OFDM maps $case" begin
            check_fixture(fixture(;case...))
        end
    end
    mkpath(joinpath(@__DIR__,"validation"))
    open(joinpath(@__DIR__,"validation","correctness.toml"),"w") do io
        TOML.print(io,Dict("passed"=>true,"julia_version"=>string(VERSION),
            "fixture_cases"=>length(cases),"comparison"=>"bitwise state, every trace field and audit counter",
            "scope"=>"synthetic actual OFDM layouts, inactive bins, pilot modes and partial FFT; no BER result");sorted=true)
    end
end
abspath(PROGRAM_FILE)==(@__FILE__) && main()
