#!/usr/bin/env julia
#
# Baseline receivers — the paper's OFDM+FEC (:standard) and Partial FFT+FEC
# (:pfft) benchmark branches as first-class public modes.
#
# Paper claims protected (papers/main.tex):
#   sec:method            "We evaluate three receivers on the same transmitted
#                          schedule": the two baselines must be REAL public
#                          receivers, not just columns of an internal table.
#   eq:pfft-ls             :pfft is the pilot-trained per-band ridge LS combiner
#                          and nothing more (no standard fallback, no refinement).
#   eq:ofdm5-band-index    the band partition drives the combiner :pfft uses.
#
# The dispatch pins are the load-bearing tests: each public mode must equal its
# demodulate_methods column on a waveform where the columns provably differ, so
# a mode silently rerouted to another receiver path cannot pass.
#
# Run alone:  julia --project=. test/partial_fft_receiver.jl
# Via runner: julia --project=. test/runtests.jl pfft

using Random
using Test
using JunaCore
using FFTW

const PfftJuna = JunaCore.Juna
const PfftModulations = JunaCore.Modulations
const PFFT_FC = 24_000.0
const PFFT_FS = 24_000.0

pfft_payload(n::Integer) = Bool[isodd(count_ones(23i + 11)) for i in 1:Int(n)]

# The equalization suite's piecewise fixture through the PUBLIC waveform: a
# distinct complex gain per partial-FFT window, i.e. a channel that changes
# within one OFDM symbol. One-tap equalization provably fails here while the
# per-band branch combiner succeeds — the discrimination the paper claims.
function pfft_piecewise_waveform(m, bits)
    waveform = collect(PfftModulations.modulate(m, bits, PFFT_FC, PFFT_FS))
    gains = ComplexF64[1.45 - 0.35im, 0.62 + 0.75im, -0.35 + 1.2im, 1.05 + 0.18im]
    N = Int(m.nc)
    L = Int(m.np)
    for p in 1:Int(m.partial_fft_parts)
        lo, hi = PfftJuna._part_bounds(N, Int(m.partial_fft_parts), p)
        @views waveform[L+lo:L+hi] .*= gains[mod1(p, length(gains))]
    end
    waveform
end

@testset verbose = true "Partial-FFT and standard baseline receivers" begin
    @testset "one partial-FFT view is the full useful-symbol FFT" begin
        m = PfftJuna.PartialFFTModulation(
            nc=1024, np=256, bpc=1, partial_fft_parts=1)
        rng = Xoshiro(20_260_725)
        useful = randn(rng, ComplexF64, Int(m.nc))
        block = vcat(useful[end-Int(m.np)+1:end], useful)
        observation = PfftJuna._branch_observations(m, block)
        @test size(observation) == (1, Int(m.nc))
        @test vec(observation) ≈ fft(useful) rtol=2e-14 atol=2e-12
    end

    @testset "public :standard and :pfft equal their comparison columns" begin
        pfft = PfftJuna.PartialFFTModulation()
        standard = PfftJuna.StandardModulation()
        bits = pfft_payload(PfftModulations.bitspersymbol(pfft))
        distorted = pfft_piecewise_waveform(pfft, bits)

        paths = PfftJuna.demodulate_methods(
            standard, length(bits), distorted, PFFT_FC, PFFT_FS)
        standard_metrics, standard_cfo = PfftModulations.demodulate(
            standard, length(bits), distorted, PFFT_FC, PFFT_FS)
        pfft_metrics, pfft_cfo = PfftModulations.demodulate(
            pfft, length(bits), distorted, PFFT_FC, PFFT_FS)

        @test keys(paths) == (:standard, :partial, :provenance)
        @test paths.provenance === :standard

        # the fixture must genuinely separate the columns, or the pins prove nothing
        @test paths.standard != paths.partial
        @test standard_metrics == paths.standard
        @test pfft_metrics == paths.partial
        @test standard_cfo == pfft_cfo == 0.0
    end

    @testset "partial-FFT combining survives the channel one-tap cannot" begin
        pfft = PfftJuna.PartialFFTModulation()
        standard = PfftJuna.StandardModulation()
        bits = pfft_payload(PfftModulations.bitspersymbol(pfft))
        distorted = pfft_piecewise_waveform(pfft, bits)

        pfft_metrics, _ = PfftModulations.demodulate(
            pfft, length(bits), distorted, PFFT_FC, PFFT_FS)
        standard_metrics, _ = PfftModulations.demodulate(
            standard, length(bits), distorted, PFFT_FC, PFFT_FS)

        @test (pfft_metrics .> 0) == bits
        @test count((standard_metrics .> 0) .!= bits) > 0
    end

    @testset "anchored combiner tolerates a nominal-origin timing offset" begin
        # A frame-wide before-encoding geometry like the 2026-09 sweeps, with no
        # acquisition: the receiver assumes the nominal frame origin. A late
        # arrival by a few samples rotates the channel phase across each band.
        # Standard interpolates locally and survives; the archived :raw combiner
        # had to fit the transmitted pilot symbols from raw views across a whole
        # band and collapsed. The :anchored default must decode exactly.
        frame(mode, combiner) = PfftJuna.Modulation(; nc=256, np=64, bw=2000/24000, dc0=1,
            ldpc_scope=:frame, frame_ofdm_symbols=5, frame_duration_s=1.0, frame_crc_bits=16,
            ldpc_n=2400, ldpc_k=600, ldpc_npc=3, ldpc_method=:frame_sparse, ldpc_seed=12345,
            bp_iterations=8, pilot_placement=:before_encoding, pilot_ratio=0.0,
            inner_pilot_ratio=0.8, partial_fft_parts=4, partial_fft_nbands=6, sync=false,
            partial_fft_combiner=combiner, mode=mode)
        fs, fc = 2000.0, 25_000.0     # dc0=1 kHz above the 24 kHz reference centre
        reference = frame(:standard, :anchored)
        bits = pfft_payload(PfftModulations.bitspersymbol(reference))
        clean = collect(PfftModulations.modulate(reference, bits, fc, fs))
        late = vcat(zeros(ComplexF64, 7), clean[1:end-7])     # arrives seven samples late
        decode(m) = first(PfftModulations.demodulate(m, length(bits), late, fc, fs)) .> 0
        @test decode(frame(:standard, :anchored)) == bits
        @test decode(frame(:pfft, :anchored)) == bits
        @test count(decode(frame(:pfft, :raw)) .!= bits) > 0
        @test decode(frame(:pfft, :raw)) != decode(frame(:pfft, :anchored))
        # Without the offset both combiners decode the same clean frame exactly.
        clean_decode(m) = first(PfftModulations.demodulate(m, length(bits), clean, fc, fs)) .> 0
        @test clean_decode(frame(:pfft, :raw)) == bits
        @test clean_decode(frame(:pfft, :anchored)) == bits
        @test !isvalid(frame(:pfft, :bogus), fc, fs)
    end

    @testset "static frequency selectivity preserves the full-FFT sum" begin
        # A causal two-tap channel entirely inside the CP is exactly diagonal
        # after the FFT. Sparse frequency pilots need not interpolate it well,
        # but that error must not create a spurious within-symbol phase fit.
        frame(mode) = PfftJuna.Modulation(; nc=256, np=64, bw=2000/24000, dc0=1,
            ldpc_scope=:frame, frame_ofdm_symbols=5, frame_duration_s=1.0, frame_crc_bits=16,
            ldpc_n=2400, ldpc_k=600, ldpc_npc=3, ldpc_method=:frame_sparse, ldpc_seed=12345,
            bp_iterations=8, pilot_placement=:before_encoding, pilot_ratio=0.0,
            inner_pilot_ratio=0.1, partial_fft_parts=4, partial_fft_nbands=1, sync=false,
            partial_fft_combiner=:anchored, mode)
        fs, fc = 2000.0, 25_000.0
        reference, partial = frame(:standard), frame(:pfft)
        bits = rand(Xoshiro(20_260_911), Bool, PfftModulations.bitspersymbol(reference))
        transmitted = collect(PfftModulations.modulate(reference, bits, fc, fs))
        partial.code = PfftJuna._code(reference)
        @test PfftModulations.modulate(partial, bits, fc, fs) == transmitted
        delay, gain = 4, 0.9cis(0.7)
        received = copy(transmitted)
        @views received[delay+1:end] .+= gain .* transmitted[1:end-delay]
        layouts = PfftJuna._frame_layouts(reference, fs)
        txparts = PfftJuna._frame_observations(reference, transmitted, length(layouts))
        rxparts = PfftJuna._frame_observations(reference, received, length(layouts))
        response = ComplexF64[1 + gain * cis(-2pi * (k-1) * delay / Int(reference.nc))
                              for k in 1:Int(reference.nc)]
        for (tx, rx) in zip(txparts, rxparts)
            @test PfftJuna._sum_branches(rx) ≈ response .* PfftJuna._sum_branches(tx) rtol=1e-12 atol=1e-12
        end
        standard_metrics = first(PfftModulations.demodulate(reference, length(bits), received, fc, fs))
        partial_metrics = first(PfftModulations.demodulate(partial, length(bits), received, fc, fs))
        @test isapprox(partial_metrics, standard_metrics; rtol=1e-8, atol=1e-8)
        @test (partial_metrics .> 0) == (standard_metrics .> 0)
        predictions = last(PfftJuna.receiver_trace(partial)).combiner_predictions
        @test length(predictions) == length(layouts)
        @test all(p.target_prediction === :temporal && p.temporal_error < 1e-24 for p in predictions)
    end

    @testset "frame combiner retains a benefit under within-symbol motion" begin
        frame(mode) = PfftJuna.Modulation(; nc=256, np=64, bw=2000/24000, dc0=1,
            ldpc_scope=:frame, frame_ofdm_symbols=5, frame_duration_s=1.0, frame_crc_bits=16,
            ldpc_n=2400, ldpc_k=600, ldpc_npc=3, ldpc_method=:frame_sparse, ldpc_seed=12345,
            bp_iterations=8, pilot_placement=:before_encoding, pilot_ratio=0.0,
            inner_pilot_ratio=0.4, partial_fft_parts=4, partial_fft_nbands=6, sync=false,
            partial_fft_combiner=:anchored, mode)
        fs, fc = 2000.0, 25_000.0
        reference, partial = frame(:standard), frame(:pfft)
        bits = rand(Xoshiro(20_260_912), Bool, PfftModulations.bitspersymbol(reference))
        transmitted = collect(PfftModulations.modulate(reference, bits, fc, fs))
        partial.code = PfftJuna._code(reference)
        samples = collect(0:length(transmitted)-1)
        useful_frame = 5 * (Int(reference.nc) + Int(reference.np))
        phases = (2pi * 0.5 .* samples ./ Int(reference.nc),
                  2pi .* (0.25 .* samples .+ 0.25 .* samples.^2 ./ useful_frame) ./ Int(reference.nc))
        layouts = PfftJuna._frame_layouts(partial, fs)
        for phase in phases
            # The second control has a continuously varying instantaneous
            # offset: its intra-symbol phase progression differs by symbol.
            received = transmitted .* cis.(phase)
            standard_metrics = first(PfftModulations.demodulate(reference, length(bits), received, fc, fs))
            partial_metrics = first(PfftModulations.demodulate(partial, length(bits), received, fc, fs))
            @test count((standard_metrics .> 0) .!= bits) > 0
            @test count((partial_metrics .> 0) .!= bits) < count((standard_metrics .> 0) .!= bits)
            @test !isapprox(partial_metrics, standard_metrics; rtol=1e-6, atol=1e-6)
            observations = PfftJuna._frame_observations(partial, received, length(layouts))
            predictions = NamedTuple[]
            weights = PfftJuna._frame_anchored_weights(partial, layouts, observations;
                diagnostics=predictions)
            for gain in (1e-8cis(0.4), 3cis(-0.7))
                scaled = [gain .* parts for parts in observations]
                scaled_predictions = NamedTuple[]
                scaled_weights = PfftJuna._frame_anchored_weights(partial, layouts, scaled;
                    diagnostics=scaled_predictions)
                @test all(isapprox(a, b; rtol=1e-10, atol=1e-10)
                          for (a, b) in zip(weights, scaled_weights))
                @test [p.target_prediction for p in predictions] ==
                      [p.target_prediction for p in scaled_predictions]
                @test all(isapprox([a.temporal_error, a.frequency_error],
                                   [b.temporal_error, b.frequency_error]; rtol=1e-10, atol=1e-10)
                          for (a, b) in zip(predictions, scaled_predictions))
                scaled_metrics = first(PfftModulations.demodulate(partial, length(bits),
                    gain .* received, fc, fs))
                @test isapprox(scaled_metrics, partial_metrics; rtol=1e-8, atol=1e-8)
            end
        end
    end

    @testset "one segment reduces the anchored combiner to the standard receiver" begin
        # With partial_fft_parts = 1 the only view is the full FFT, the anchored
        # combiner is one unit-magnitude scalar per symbol, and the per-carrier
        # pilot equalization cancels it. Partial FFT + FEC must then decode the
        # same metrics as OFDM + FEC up to rounding, whatever the channel does.
        single(mode, combiner) = PfftJuna.Modulation(; nc=256, np=64, bw=2000/24000, dc0=1,
            ldpc_scope=:frame, frame_ofdm_symbols=5, frame_duration_s=1.0, frame_crc_bits=16,
            ldpc_n=2400, ldpc_k=600, ldpc_npc=3, ldpc_method=:frame_sparse, ldpc_seed=12345,
            bp_iterations=8, pilot_placement=:before_encoding, pilot_ratio=0.0,
            inner_pilot_ratio=0.8, partial_fft_parts=1, partial_fft_nbands=6, sync=false,
            partial_fft_combiner=combiner, mode=mode)
        fs, fc = 2000.0, 25_000.0
        reference = single(:standard, :anchored)
        bits = pfft_payload(PfftModulations.bitspersymbol(reference))
        clean = collect(PfftModulations.modulate(reference, bits, fc, fs))
        # Late arrival, three-path multipath and noise: none of it is benign.
        rng = Xoshiro(20_260_910)
        taps = ((7, 1.0 + 0.0im), (11, 0.45 - 0.3im), (19, -0.25 + 0.35im))
        received = zeros(ComplexF64, length(clean))
        for (delay, gain) in taps
            @views received[delay+1:end] .+= gain .* clean[1:end-delay]
        end
        received .+= 0.05 .* randn(rng, ComplexF64, length(received))
        metrics(m) = first(PfftModulations.demodulate(m, length(bits), received, fc, fs))
        standard = metrics(single(:standard, :anchored))
        anchored = metrics(single(:pfft, :anchored))
        @test isapprox(anchored, standard; rtol=1e-8, atol=1e-8)
        @test (anchored .> 0) == (standard .> 0)
        # The same identity on the equalized carriers themselves. The archived
        # :raw combiner fits one scalar per band, and the pilot interpolation
        # across band edges mixes those scalars, so its carriers differ from
        # Standard even with one view; it must still run and stay finite.
        layouts = PfftJuna._frame_layouts(reference, fs)
        views = PfftJuna._frame_observations(reference, received, length(layouts))
        @test all(size(v, 1) == 1 for v in views)
        carriers(m, layout, v) = m.mode === :standard ?
            PfftJuna._residual_pilot_equalize(m, layout, PfftJuna._sum_branches(v)) :
            PfftJuna._equalize_from_targets(m, v, layout, layout.pilot_idx, layout.pilot_syms)
        for (layout, v) in zip(layouts, views)
            expected = carriers(reference, layout, v)[layout.active]
            @test isapprox(carriers(single(:pfft, :anchored), layout, v)[layout.active], expected;
                           rtol=1e-10, atol=1e-10)
            raw = carriers(single(:pfft, :raw), layout, v)[layout.active]
            @test all(isfinite, raw)
            @test !isapprox(raw, expected; rtol=1e-6, atol=1e-6)
        end
        @test all(isfinite, metrics(single(:pfft, :raw)))
        # Block-scope public receivers reduce the same way on the piecewise
        # fixture, whose four gain windows come from the four-view transmitter.
        distorted = pfft_piecewise_waveform(PfftJuna.PartialFFTModulation(), pfft_payload(
            PfftModulations.bitspersymbol(PfftJuna.PartialFFTModulation())))
        block_bits = pfft_payload(PfftModulations.bitspersymbol(PfftJuna.PartialFFTModulation()))
        block_standard, _ = PfftModulations.demodulate(
            PfftJuna.StandardModulation(partial_fft_parts=1), length(block_bits), distorted, PFFT_FC, PFFT_FS)
        block_pfft, _ = PfftModulations.demodulate(
            PfftJuna.PartialFFTModulation(partial_fft_parts=1), length(block_bits), distorted, PFFT_FC, PFFT_FS)
        @test isapprox(block_pfft, block_standard; rtol=1e-8, atol=1e-8)
        @test (block_pfft .> 0) == (block_standard .> 0)
    end

    @testset "both baselines roundtrip the compact BPSK code" begin
        for factory in (PfftJuna.StandardModulation, PfftJuna.PartialFFTModulation)
            m = factory(bpc = 1, ldpc_k = 170, ldpc_n = 680)
            @test isvalid(m, PFFT_FC, PFFT_FS)
            bits = pfft_payload(PfftModulations.bitspersymbol(m))
            wf = PfftModulations.modulate(m, bits, PFFT_FC, PFFT_FS)
            metrics, cfo = PfftModulations.demodulate(
                m, length(bits), wf, PFFT_FC, PFFT_FS)
            @test (metrics .> 0) == bits
            @test cfo == 0.0
        end
    end
end

if abspath(PROGRAM_FILE) == @__FILE__
    println("Partial-FFT and standard baseline receiver checks passed")
end
