using Test
using JadeJcade
include(joinpath(@__DIR__,"rebecca_adapter.jl"))
using .CompatibleRebecca

function main()
    context=(core=JadeJcade.ReceiverCore,cache=Dict{Symbol,Any}())
    entrypoints=Dict(
        :rebecca_cccp=>:decode_rebecca,
        :rebecca_analytic_dense=>:decode_rebecca_fast,
        :rebecca_analytic_structured=>:decode_rebecca_fast,
        :rebecca_warmstart=>:decode_rebecca_speed_s2,
        :rebecca_coordinate=>:decode_rebecca_fast,
        :rebecca_anderson=>:decode_rebecca_kkt_aa,
        :rebecca_fast_lbfgs=>:decode_rebecca_fast_lbfgs,
        :rebecca_fast_moment=>:decode_rebecca_fast_moment,
        :rebecca_droot=>:decode_droot_single_sweep_approx,
        :bethe_cccp_penalized=>:decode_cccp,
    )
    @testset "Archived source closures load in one JadeJcade universe" begin
        for (id,entrypoint) in sort!(collect(entrypoints);by=first)
            loaded=Base.invokelatest(prepare_variant!,id,context)
            @test Base.invokelatest(getfield,loaded.module_value,:RC)===JadeJcade.ReceiverCore
            @test Base.invokelatest(isdefined,loaded.module_value,entrypoint)
            @test length(loaded.source_sha256)==64
        end
        loaded=CompatibleRebecca.state(context).loaded
        @test loaded[:rebecca_cccp].module_value===loaded[:rebecca_warmstart].module_value
        @test loaded[:rebecca_cccp].module_value!==loaded[:rebecca_coordinate].module_value
        @test loaded[:rebecca_analytic_structured].module_value!==loaded[:rebecca_analytic_dense].module_value
    end
end
main()
