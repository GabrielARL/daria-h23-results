# The decoder comparison loads the immediate pre-optimization module once.
module RebeccaDariaChannelJuliaSpeed
using Test,Random,LinearAlgebra,SparseArrays,SingleCarrierReceivers
const SC=SingleCarrierReceivers
const Before=getfield(parentmodule(@__MODULE__),:RD_JULIA_BEFORE)

function same_fields(a,b)
    if a isa SparseMatrixCSC
        return isequal(a.colptr,b.colptr) && isequal(a.rowval,b.rowval) &&
            isequal(a.nzval,b.nzval)
    elseif a isa AbstractArray && !(eltype(a)<:Union{Number,Bool})
        return size(a)==size(b) && all(same_fields(a[i],b[i]) for i in eachindex(a,b))
    elseif a isa Union{Number,Symbol,String,Nothing,AbstractArray,NamedTuple,Tuple}
        return isequal(a,b)
    end
    fieldnames(typeof(a))==fieldnames(typeof(b)) &&
        all(same_fields(getfield(a,name),getfield(b,name)) for name in fieldnames(typeof(a)))
end

function fixture(taps,blocks)
    config=(;code_n=256blocks,code_k=64blocks,blocks,pilot_symbols=8,taps)
    plan=SC.prepare(SC.SCConfig(;config...))
    oldplan=Before.prepare(Before.SCConfig(;config...))
    frame=SC.encode(plan,bitrand(MersenneTwister(41),SC.payload_length(plan)))
    taps_vector=ComplexF64[.9+.12im;fill(.04-.01im,taps-1)]
    sim=SC.simulate(plan,frame,taps_vector;snr_db=18,seed=59)
    (;current=SC.prepare_observation(plan,sim.samples),
        original=Before.prepare_observation(oldplan,sim.samples))
end

function channel_config(M,observation,smoothness)
    gains=copy(observation.temporal_config.prior.gain)
    precisions=copy(observation.temporal_config.prior.precision)
    if length(gains)>1
        gains[end]=0.0+0.0im
        precisions[1]=0.0
    end
    M.JT.TemporalConfig(M.JR.RobustConfig(M.JC.Config(
        expected_variance_weight=smoothness==0 ? 1.0 : 0.0,
        channel_anchor_weight=4.0,channel_smoothness_weight=smoothness,
        beta=.8,rho=3.0),.926),M.JT.TemporalPrior(gains,precisions))
end

@testset "Shared causal index metadata and retained solve buffers preserve channel updates" begin
    rng=MersenneTwister(73)
    for taps in (1,2,3,5),blocks in (2,3)
        observations=fixture(taps,blocks)
        for smoothness in (0.0,.2)
            oldproblem=Before.optimized_problem(observations.original.problem)
            problem=SC.optimized_problem(observations.current.problem)
            oldstate=Before._initial_state(oldproblem)
            state=SC._initial_state(problem)
            oldcache=Before.S2.S1.SolveCache()
            cache=SC.S2.S1.SolveCache()
            oldconfig=channel_config(Before,observations.original,smoothness)
            config=channel_config(SC,observations.current,smoothness)
            weights=ones(length(problem.y))
            retained_storage=nothing
            handles=nothing
            for trial in 1:4
                if trial>1
                    state.x .= 2rand(rng,length(state.x)).-1
                    trial==3 && fill!(state.x,0.0)
                    oldstate.x .= state.x
                    weights .= rand(rng,length(weights))
                    trial==4 && fill!(weights,0.0)
                end
                trial==3 && GC.gc()
                expected=Before.S2.S1.channel_update!(oldproblem,oldstate,weights,
                    oldcache;config=oldconfig)
                actual=SC.S2.S1.channel_update!(problem,state,weights,cache;config)
                @test isequal(actual,expected)
                @test isequal(state.C,oldstate.C)
                @test same_fields(cache.channel.normal,oldcache.channel.normal)
                @test isequal(cache.channel.factor.p,oldcache.channel.factor.p)
                @test same_fields(sparse(cache.channel.factor.L),sparse(oldcache.channel.factor.L))
                @test same_fields(cache.counters,oldcache.counters)
                if trial==1
                    retained_storage=problem.channel_numeric[]
                    handles=(retained_storage.solve.y[],retained_storage.solve.e[])
                    @test any(!=(C_NULL),handles)
                    first=cache.channel.locals[1]
                    for local_pattern in cache.channel.locals[2:end]
                        @test local_pattern.normal.nzval!==first.normal.nzval
                        @test all(getfield(local_pattern.carrier_patterns[k],name)===
                            getfield(first.carrier_patterns[k],name) for
                            k in (1,cld(length(first.carrier_patterns),2),length(first.carrier_patterns)),
                            name in (:local_ids,:neighbors,:normal_ptrs,:variance_ptrs))
                    end
                else
                    @test problem.channel_numeric[]===retained_storage
                    @test (retained_storage.solve.y[],retained_storage.solve.e[])==handles
                end
            end
        end
    end
end

@testset "CHOLMOD solve storage validates inputs and releases every owned C buffer" begin
    normal=sparse(ComplexF64[4 1im;-1im 3])
    storage=SC.ChannelNumericStorage(normal)
    factor=cholesky(Hermitian(normal))
    rhs=ComplexF64[1,2]
    solution=similar(rhs)
    @test_throws ArgumentError SC._channel_ldiv!(rhs,factor,rhs,storage)
    @test_throws DimensionMismatch SC._channel_ldiv!(zeros(ComplexF64,1),factor,rhs,storage)
    @test_throws DimensionMismatch SC._channel_ldiv!(solution,factor,zeros(ComplexF64,3),storage)
    failed=cholesky(Hermitian(sparse(ComplexF64[1 0;0 -1]));check=false)
    @test_throws PosDefException SC._channel_ldiv!(solution,failed,rhs,storage)
    @test storage.solve.y[]==C_NULL && storage.solve.e[]==C_NULL
    @test SC._channel_ldiv!(solution,factor,rhs,storage)===solution
    @test isequal(solution,factor\rhs)
    handles=(storage.solve.y[],storage.solve.e[])
    GC.gc()
    rhs .= ComplexF64[-.3+.8im,.4-.2im]
    SC._channel_ldiv!(solution,factor,rhs,storage)
    @test isequal(solution,factor\rhs)
    @test (storage.solve.y[],storage.solve.e[])==handles
    SC._release_channel_solve_storage!(storage.solve)
    @test storage.solve.y[]==C_NULL && storage.solve.e[]==C_NULL
    SC._release_channel_solve_storage!(storage.solve)
    @test storage.solve.y[]==C_NULL && storage.solve.e[]==C_NULL
    SC._channel_ldiv!(solution,factor,rhs,storage)
    @test isequal(solution,factor\rhs)
    finalize(storage.solve)
    @test storage.solve.y[]==C_NULL && storage.solve.e[]==C_NULL
end

@testset "Generic channel geometry and inactive-prior validation retain native behavior" begin
    observations=fixture(3,2)
    reverse!(observations.current.problem.locals[1].smooth_edges)
    reverse!(observations.original.problem.locals[1].smooth_edges)
    problem=SC.optimized_problem(observations.current.problem)
    oldproblem=Before.optimized_problem(observations.original.problem)
    state=SC._initial_state(problem)
    oldstate=Before._initial_state(oldproblem)
    cache=SC.S2.S1.SolveCache()
    oldcache=Before.S2.S1.SolveCache()
    config=observations.current.temporal_config
    oldconfig=observations.original.temporal_config
    weights=ones(length(problem.y))
    retained=nothing
    for trial in 1:2
        expected=Before.S2.S1.channel_update!(oldproblem,oldstate,weights,oldcache;config=oldconfig)
        actual=SC.S2.S1.channel_update!(problem,state,weights,cache;config)
        @test !problem.causal_geometry[]
        @test isequal(actual,expected)
        @test isequal(state.C,oldstate.C)
        @test same_fields(cache.channel.normal,oldcache.channel.normal)
        @test same_fields(sparse(cache.channel.factor.L),sparse(oldcache.channel.factor.L))
        @test same_fields(cache.counters,oldcache.counters)
        trial==1 ? (retained=problem.channel_numeric[]) :
            (@test problem.channel_numeric[]===retained)
    end
    inactive=SC.JT.TemporalConfig(config.robust,SC.JT.zero_prior(problem))
    oldinactive=Before.JT.TemporalConfig(oldconfig.robust,Before.JT.zero_prior(oldproblem))
    before=copy(state.C)
    @test_throws ErrorException SC.S2.S1.channel_update!(problem,state,weights,cache;config=inactive)
    @test_throws ErrorException Before.S2.S1.channel_update!(oldproblem,oldstate,weights,oldcache;config=oldinactive)
    @test isequal(state.C,before) && isequal(oldstate.C,before)
    @test !cache.poisoned && !oldcache.poisoned
    @test same_fields(cache.counters,oldcache.counters)
end
end
