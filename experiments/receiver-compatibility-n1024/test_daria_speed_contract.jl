# Correctness checks only: no timing claims or recorded-waveform reconstruction.
include("test_daria_adapter.jl")

function speed_contract_checks(ctx,solvers,rt)
    ids=(:speed_s1,:speed_s2,:speed_s5,:speed_s6)
    frozen=solvers[:speed_s1].JC.Parity
    active=solvers[:speed_s6].JC.Parity
    @testset "isolated, faithful parity backends" begin
        @test solvers[:speed_s1].JC === solvers[:speed_s2].JC
        @test solvers[:speed_s5].JC === solvers[:speed_s6].JC
        @test solvers[:speed_s1].JC !== solvers[:speed_s5].JC
        @test all(solvers[id].Core === ctx.core for id in ids)
        @test frozen !== active
        @test hasfield(active.ParityState,:projection_breakpoints)
        @test !hasfield(frozen.ParityState,:projection_breakpoints)
    end
    kernel_cases=0;kernel_bitwise_matches=0
    @testset "S4 projection against frozen bisection" begin
        rng=Xoshiro(20261210)
        for degree in (3,4,5,6,12)
            vectors=[zeros(degree),ones(degree),fill(0.5,degree),
                     [isodd(i) ? -0.2 : 1.2 for i in 1:degree],
                     [0.5+(-1)^i*eps(0.5) for i in 1:degree]]
            append!(vectors,[2randn(rng,degree) for _ in 1:8])
            for values in vectors
                before=copy(values)
                a=zeros(degree);b=zeros(degree)
                frozen._project_even_segment!(a,values,zeros(Int8,degree),1,degree)
                active._project_even_segment!(b,values,zeros(Int8,degree),1,degree)
                @test maximum(abs,a-b)<=1e-12
                @test all(x->0<=x<=1,b)
                @test values==before
                kernel_cases+=1
                kernel_bitwise_matches+=isequal(a,b)
            end
        end
    end
    reference=nothing
    records=Dict{String,Any}[]
    digest=input_digest(ctx)
    @testset "fixed-work full-state equivalence" begin
        for id in ids
            println("Checking ",id);flush(stdout)
            result=decode_variant(id,ctx;optimized=true)
            @test result.numerical_valid
            @test result.budget_complete
            @test result.iterations_run==ctx.iterations
            @test result.early_stop_on_accepted===false
            @test result.parity_backend==(id in (:speed_s5,:speed_s6) ? :archived_s4_active_set : :frozen_bisection52)
            @test result.parity_source_sha256==(id in (:speed_s5,:speed_s6) ?
                "6abad6f921e08ba5fbd8507f19d7004bbfc316ab3cff336718bf31505869573b" :
                "37e98816939f4d9724c9795c04bc148cc4fc17b343645fa9aa3e70c75f299d02")
            reference===nothing && (reference=result)
            comparison=compare_results(reference,result)
            @test comparison.passed
            @test input_digest(ctx)==digest
            push!(records,Dict("id"=>String(id),"passed"=>comparison.passed,
                "bitwise_equal"=>comparison.bitwise_equal,
                "max_abs_difference"=>comparison.max_abs_difference,
                "parity_backend"=>String(result.parity_backend),
                "parity_source_sha256"=>result.parity_source_sha256,
                "implementation_revision"=>String(result.implementation_revision),
                "implementation_source_sha256"=>result.implementation_source_sha256,
                "effective_source_sha256"=>result.effective_source_sha256,
                "archive_source_sha256"=>result.archive_source_sha256,
                "iterations"=>result.iterations_run))
        end
    end
    @testset "comparison rejects hidden consensus or budget changes" begin
        changed=deepcopy(reference.raw_result)
        changed.state.parity.dual[1]+=1e-5
        @test !compare_results(reference,merge(reference,(raw_result=changed,))).passed
        truncated=merge(reference,(budget_complete=false,numerical_valid=false,iterations_run=0))
        @test !compare_results(truncated,truncated).passed
    end
    @testset "S4 state remains solve-local across frames" begin
        a=decode_variant(:speed_s6,ctx;optimized=true)
        other=merge(tiny_context(rt;seed=99,cache=ctx.cache),(iterations=ctx.iterations,))
        other_digest=input_digest(other)
        decode_variant(:speed_s6,other;optimized=true)
        b=decode_variant(:speed_s6,ctx;optimized=true)
        @test compare_results(a,b).passed
        @test input_digest(ctx)==digest
        @test input_digest(other)==other_digest
        @test a.raw_result.state.parity !== b.raw_result.state.parity
    end
    @testset "owned S6 preserves archival numerical state" begin
        archived=decode_variant(:speed_s6,ctx;optimized=false)
        owned=decode_variant(:speed_s6,ctx;optimized=true)
        @test compare_results(archived,owned).passed
        @test compare_results(archived,owned).bitwise_equal
        @test owned.implementation_revision==:s6_owned_cholmod_workspaces
        @test archived.implementation_revision==:archived
        @test owned.source_sha256==archived.source_sha256
        @test owned.effective_source_sha256!=archived.effective_source_sha256
        @test owned.implementation_source_sha256==bytes2hex(open(sha256,joinpath(@__DIR__,"speed_s6_owned.jl")))
        @test load_variant!(:speed_s6,ctx;optimized=true)!==load_variant!(:speed_s6,ctx;optimized=false)
        owned_solver=load_variant!(:speed_s6,ctx;optimized=true)
        archived_solver=load_variant!(:speed_s6,ctx;optimized=false)
        @test Base.invokelatest(getfield,owned_solver,:JC)===Base.invokelatest(getfield,archived_solver,:JC)
    end
    path=joinpath(@__DIR__,"local-results","daria_speed_contract.toml")
    mkpath(dirname(path))
    open(path,"w") do io
        TOML.print(io,Dict("correctness_only"=>true,"passed"=>true,
            "fixture_modem_nc"=>16,"fixture_ldpc_n"=>84,"fixture_ldpc_k"=>21,
            "iterations"=>ctx.iterations,"cross_frame_isolation_passed"=>true,
            "kernel_cases"=>kernel_cases,"kernel_bitwise_matches"=>kernel_bitwise_matches,
            "variants"=>records);sorted=true)
    end
    println("Receipt: ",path)
end

function prepare_speed_contract(rt)
    iterations=isempty(ARGS) ? 2 : parse(Int,first(ARGS))
    ctx=merge(tiny_context(rt),(iterations=iterations,))
    solvers=Dict(id=>Base.invokelatest(load_variant!,id,ctx;optimized=true)
                 for id in (:speed_s1,:speed_s2,:speed_s5,:speed_s6))
    Base.invokelatest(speed_contract_checks,ctx,solvers,rt)
end

package_root=get(ENV,"DARIA_PACKAGE_ROOT","/mnt/c/DARIA_H23")
holder=Module(gensym(:FrozenSpeedContract))
runtime_source=joinpath(package_root,"app","scaffolds","h2","frozen","daria","runtime","src","CAJODE.jl")
if !isfile(runtime_source)
    runtime_source=joinpath(@__DIR__,"sources","runtime","cache","daria","runtime","src","CAJODE.jl")
end
isfile(runtime_source) || error("DARIA runtime missing; run prepare_sources.py first")
Base.include(holder,runtime_source)
cajode=getfield(holder,:CAJODE)
Base.invokelatest(prepare_speed_contract,(;cajode,core=cajode.TemporalObjective.Core))
