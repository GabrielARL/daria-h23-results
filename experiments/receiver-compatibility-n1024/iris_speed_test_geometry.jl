using Test, Random, LinearAlgebra, SHA
include("iris_speed_adapter.jl")

module IRISGeometryReference
using LinearAlgebra, Statistics
const Modulation = NamedTuple
const _Code = NamedTuple
const _Layout = NamedTuple
const _LLR_CLIP = 20.0
include(joinpath(parentmodule(@__MODULE__).CompatibleIRIS.SOURCE_ROOT, "ofdm_bp_feedback_ici.jl"))
end
const GeometryReference = IRISGeometryReference
CompatibleIRIS.install!(GeometryReference)

function geometry_layout(n; duplicate=false, unsorted=false, pilot_stride=5)
    active = [k for k in 2:n-1 if k != n÷2]
    coded = copy(active)
    unsorted && reverse!(coded)
    duplicate && append!(coded, coded[1:3])
    pilots = active[1:pilot_stride:end]
    (; active, coded_idx=coded, pilot_idx=pilots,
       pilot_syms=fill(1.0+0.0im, length(pilots)),
       bit_indices=reshape(collect(1:2length(coded)), 2, :))
end

@testset "One-pass fold assignment preserves first occurrence and pilot exclusions" begin
    for n in (24, 80, 1024, 2048), unsorted in (false, true), duplicate in (false, true),
        stride in (2, 5, 100), folds in (2, 3, 5)
        layout = geometry_layout(n; duplicate, unsorted, pilot_stride=stride)
        expected = zeros(Int, n)
        for k in layout.coded_idx
            expected[k] = GeometryReference._ofdm_bp_feedback_ici_fold(layout, k; folds)
        end
        actual = @inferred CompatibleIRISGeometry.data_folds(layout, n; folds)
        @test isequal(actual, expected)
        @test all(iszero, actual[layout.pilot_idx])
    end
    layout = geometry_layout(24)
    @test_throws ArgumentError CompatibleIRISGeometry.data_folds(layout, 24; folds=1)
    for invalid in (0, 25)
        malformed = merge(layout, (;coded_idx=[invalid]))
        @test_throws BoundsError CompatibleIRISGeometry.data_folds(malformed, 24)
    end
end

@testset "Hash-pinned problem clone changes only the fold-construction procedure" begin
    rng = MersenneTwister(131213)
    @test CompatibleIRIS.verify_sources()
    for n in (24, 80, 1024), unsorted in (false, true), duplicate in (false, true),
        width in (0, 1), likelihood in (:legacy, :pilot_variance)
        layout = geometry_layout(n; duplicate, unsorted)
        received = randn(rng, ComplexF64, n)
        h0 = randn(rng, ComplexF64, n)
        args = (layout, received, h0)
        expected = GeometryReference._ofdm_bp_feedback_ici_problem(args...;
            likelihood, noise_scale=.1, ici_half_width=width)
        actual = Base.invokelatest(GeometryReference._iris_speed_problem, args...;
            likelihood, noise_scale=.1, ici_half_width=width)
        @test keys(actual) == keys(expected)
        for name in keys(expected)
            @test isequal(getproperty(actual, name), getproperty(expected, name))
        end
        @test actual.received !== received
        @test actual.h0 !== h0
    end
    layout = geometry_layout(24)
    received = ones(ComplexF64, 24)
    for invalid in (0, 25)
        malformed = merge(layout, (;coded_idx=[invalid]))
        @test_throws BoundsError GeometryReference._ofdm_bp_feedback_ici_problem(
            malformed, received, received; likelihood=:legacy, noise_scale=.1)
        @test_throws BoundsError Base.invokelatest(GeometryReference._iris_speed_problem,
            malformed, received, received; likelihood=:legacy, noise_scale=.1)
    end
end
