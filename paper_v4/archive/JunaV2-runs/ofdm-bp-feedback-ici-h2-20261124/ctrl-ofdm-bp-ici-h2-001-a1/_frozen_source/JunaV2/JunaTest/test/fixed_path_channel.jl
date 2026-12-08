#!/usr/bin/env julia

using Test
using LinearAlgebra
using JunaCore

const FixedPath = JunaCore.FixedPathChannel

@testset verbose=true "fixed low-dimensional physical channel" begin
    @testset "four-path response and gain recovery" begin
        model = FixedPath.Model(
            (0.0, 2.5, 7.0, 10.0),
            (0.0, 0.0, 0.0, 0.0),
        )
        nfft = 64
        nparts = 4
        carriers = collect(8:3:56)
        symbols = ComplexF64[
            cis(0.37k) for k in 1:nfft
        ]
        design = FixedPath.design_matrix(
            model, nfft, nparts, carriers, symbols; half_bandwidth=1)
        truth = ComplexF64[1.0 + 0.2im, 0.35 - 0.1im,
                           -0.18 + 0.12im, 0.08 + 0.04im]
        observations = design * truth
        fit = FixedPath.fit_gains(design, observations; ridge=1e-10)

        @test size(design) == (nparts * length(carriers), 4)
        @test fit.gains ≈ truth atol=2e-7 rtol=2e-7
        @test fit.normalized_residual < 1e-14
        @test isfinite(fit.condition)
        @test FixedPath.predict(design, fit.gains) ≈ observations
    end

    @testset "one-path boundary and invalid inputs" begin
        model = FixedPath.Model((0.0,), (0.0,))
        @test FixedPath.partial_fft_atom(model, 16, 1, 1, 4, 4, 1) ≈ 1.0 + 0im
        @test_throws DimensionMismatch FixedPath.Model((0.0, 1.0), (0.0,))
        @test_throws ArgumentError FixedPath.Model((), ())
        @test_throws ArgumentError FixedPath.partial_fft_atom(model, 16, 2, 3, 4, 4, 1)
        @test_throws DimensionMismatch FixedPath.fit_gains(
            ones(ComplexF64, 3, 1), ones(ComplexF64, 2))
    end

    @testset "identifiability, uncertainty, and coherence" begin
        design = ComplexF64[
            1.0 0.2; 0.1im 1.0; 0.7 0.3im; 0.2-0.1im 0.8
        ]
        report = FixedPath.identifiability_report(design)
        @test report.identifiable
        @test report.rank == 2
        @test report.smallest_singular_value > 0

        truth = ComplexF64[0.9 + 0.1im, 0.25 - 0.2im]
        observations = design * truth
        certain = FixedPath.fit_uncertain_gains(
            design, observations, zeros(size(design)); ridge=1e-9)
        uncertain = FixedPath.fit_uncertain_gains(
            design, observations, fill(0.4, size(design)); ridge=1e-9)
        @test certain.gains ≈ truth atol=1e-7
        @test norm(uncertain.gains) < norm(certain.gains)

        designs = cat(design, 0.95design, 0.9design; dims=3)
        temporal_truth = ComplexF64[
            0.9+0.1im 0.86+0.08im 0.82+0.07im;
            0.25-0.2im 0.23-0.18im 0.21-0.16im
        ]
        temporal_y = hcat((designs[:, :, t] * temporal_truth[:, t]
                           for t in 1:3)...)
        temporal = FixedPath.fit_temporal_gains(
            designs, temporal_y, zeros(size(designs)), fill(0.1, 3);
            forgetting=0.98, process_precision=1e-4, ridge=1e-9)
        @test size(temporal.gains) == (2, 3)
        @test temporal.gains ≈ temporal_truth atol=2e-4
    end

    @testset "held-out profiled model selection" begin
        truth_model = FixedPath.Model((0.0,), (0.2,))
        wrong_model = FixedPath.Model((0.0,), (0.0,))
        symbols = ComplexF64[cis(0.21k) for k in 1:32]
        train_carriers = collect(4:2:20)
        validation_carriers = collect(21:2:29)
        gain = ComplexF64[0.8 - 0.3im]
        train_y = FixedPath.design_matrix(
            truth_model, 32, 4, train_carriers, symbols) * gain
        validation_y = FixedPath.design_matrix(
            truth_model, 32, 4, validation_carriers, symbols) * gain
        selected = FixedPath.select_profiled_model(
            (wrong_model, truth_model), 32, 4, train_carriers,
            validation_carriers, symbols, train_y, validation_y; ridge=1e-9)
        @test selected.index == 2
        @test selected.model === truth_model
        @test selected.validation_loss < 1e-12

        split = FixedPath.nested_evidence_split(
            [(:red1, 3), (:red1, 1), (:red1, 2), (:red2, 1), (:red3, 1)])
        @test split.development == [(:red1, 3)]
        @test Set(split.same_capture_validation) == Set(((:red1, 1), (:red1, 2)))
        @test split.channel_validation == [(:red2, 1)]
        @test split.final_test == [(:red3, 1)]
    end
end

println("##TEST_FILE_COMPLETE##fixed_path_channel.jl")
