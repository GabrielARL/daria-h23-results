module BaselineLikelihoodOptionTests
using Test, Random, Statistics, LinearAlgebra, JunaCore
include(joinpath(@__DIR__, "support", "baseline_likelihood.jl"))
const B = BaselineLikelihood
const J = JunaCore.Juna
const M = JunaCore.Modulations

function modem(scope; mode=:standard, parts=4)
    frame = scope === :frame
    J.Modulation(; mode, nc=64, np=16, bpc=2, bw=640/24000,
        ldpc_n=frame ? 240 : 120, ldpc_k=frame ? 60 : 30,
        ldpc_npc=3, ldpc_method=:frame_sparse, ldpc_scope=scope,
        frame_ofdm_symbols=frame ? 2 : 0, frame_duration_s=.25,
        pilot_placement=:before_encoding, pilot_ratio=0.0, inner_pilot_ratio=.8,
        partial_fft_parts=parts, partial_fft_nbands=1, bp_iterations=8,
        joint_steps=2)
end
layouts(m) = m.ldpc_scope === :frame ? J._frame_layouts(m,640.) : [J._layout(m,640.)]

@testset "Public baseline likelihood option" begin
    @test J.Modulation().baseline_likelihood === :legacy
    @testset "Public metrics reproduce the independent prototype" begin
        for scope in (:block,:frame), mode in (:standard,:pfft)
            old = modem(scope; mode)
            m = deepcopy(old); m.baseline_likelihood = :pilot_variance
            bits = rand(Xoshiro(759),Bool,M.bitspersymbol(m))
            @test isvalid(m,24000.,640.)
            clean = M.modulate(old,bits,24000.,640.)
            @test M.modulate(m,bits,24000.,640.) == clean
            distorted = .7exp(.3im).*clean + .45randn(Xoshiro(714),ComplexF64,length(clean))
            for waveform in (clean,distorted)
                code = J._code(m); ls = layouts(m)
                observations = J._frame_observations(m,waveform,length(ls))
                before = deepcopy(observations)
                front = B.front_end(m,ls,observations)
                variance = B.pilot_variance(m,ls,observations,front;
                    refit=false)
                expected = clamp.(-B.inputs(m,code,ls,front,variance.variance,last(B.VARIANTS)),-20.,20.)
                got = J._baseline_likelihood_metrics(m,code,ls,observations,mode)
                @test got.metrics ≈ expected atol=2e-12 rtol=2e-12
                @test got.pilot_variance ≈ variance.variance rtol=2e-12
                @test got.pilot_mse ≈ mean(J._pilot_mse(l,y) for (l,y) in zip(ls,front.equalized)) atol=1e-15
                @test observations == before
                bp = J._bp_decode(m,code,expected)
                reference = Vector{Float64}(undef,length(bits))
                J._write_payload_metrics!(reference,1,m,code,bp.lpost_metric,length(bits))
                public,_ = M.demodulate(m,length(bits),waveform,24000.,640.)
                @test public ≈ reference atol=2e-10 rtol=2e-12
                @test (public .> 0) == (reference .> 0)
                waveform === clean && @test (public .> 0) == bits
                if scope === :frame
                    @test last(m.receiver_trace).baseline_likelihood === :pilot_variance
                    @test last(m.receiver_trace).decoder_calls == 1
                end
                if waveform === distorted
                    legacy = scope === :frame ?
                        first(J._frame_channel_metrics_from_equalized(old,code,ls,front.equalized)) :
                        first(J._channel_metrics_from_equalized(old,code.n,only(ls),only(front.equalized)))
                    @test maximum(abs.(got.metrics-legacy)) > 1e-5
                end
            end
        end
    end

    @testset "One segment and aligned public comparison" begin
        for scope in (:block,:frame)
            m = modem(scope; parts=1); m.baseline_likelihood = :pilot_variance
            bits = rand(Xoshiro(120),Bool,M.bitspersymbol(m))
            waveform = M.modulate(m,bits,24000.,640.)
            waveform .+= .035randn(Xoshiro(121),ComplexF64,length(waveform))
            comparison = J.demodulate_methods(m,length(bits),waveform,24000.,640.)
            @test comparison.standard ≈ comparison.partial atol=1e-8 rtol=1e-10
            @test (comparison.standard .> 0) == (comparison.partial .> 0)
            for (mode,expected) in ((:standard,comparison.standard),(:pfft,comparison.partial))
                other = deepcopy(m); other.mode = mode
                got,_ = M.demodulate(other,length(bits),waveform,24000.,640.)
                @test got == expected
            end
        end
    end

    @testset "Outer pilots and padded final QPSK coordinate" begin
        for mode in (:standard,:pfft)
            m = J.Modulation(; mode,nc=64,np=16,bpc=2,ldpc_n=63,ldpc_k=16,
                ldpc_npc=3,ldpc_method=:frame_sparse,pilot_ratio=1/4,
                partial_fft_parts=2,partial_fft_nbands=1,baseline_likelihood=:pilot_variance)
            @test isvalid(m,24000.,24000.)
            code = J._code(m); layout = J._layout(m,24000.)
            @test layout.bit_indices[:,end] == [63,0]
            bits = rand(Xoshiro(458),Bool,M.bitspersymbol(m))
            clean = M.modulate(m,bits,24000.,24000.)
            for waveform in (clean, clean + .03randn(Xoshiro(459),ComplexF64,length(clean)))
                observations = [J._branch_observations(m,waveform)]
                front = B.front_end(m,[layout],observations)
                v = only(B.pilot_variance(m,[layout],observations,front;
                    refit=false).variance)
                expected = zeros(code.n)
                for (tone,k) in enumerate(layout.coded_idx), coordinate in 1:2
                    bit = layout.bit_indices[coordinate,tone]
                    bit == 0 && continue
                    llr = -2sqrt(2)*conj(only(front.response)[k])*only(front.carriers)[k]/v
                    expected[bit] = clamp(coordinate == 1 ? real(llr) : imag(llr),-20.,20.)
                end
                got = J._baseline_likelihood_metrics(m,code,[layout],observations,mode)
                @test got.metrics ≈ expected atol=2e-12
                bp = J._bp_decode(m,code,expected)
                reference = J._payload_from_metrics(m,code,bp.lpost_metric)
                public,_ = M.demodulate(m,length(bits),waveform,24000.,24000.)
                @test (public .> 0) == reference
                waveform === clean && @test (public .> 0) == bits
            end
        end
    end

    @testset "Explicit supported settings and minimum pilots" begin
        for scope in (:block,:frame)
            m = modem(scope); m.baseline_likelihood = :unknown
            @test !isvalid(m,24000.,640.)
            m.baseline_likelihood = :legacy; m.bpc = 1
            m.ldpc_n ÷= 2; m.ldpc_k ÷= 2
            @test isvalid(m,24000.,640.)
            m.baseline_likelihood = :pilot_variance
            @test !isvalid(m,24000.,640.)
            m = modem(scope;mode=:pfft); m.baseline_likelihood = :pilot_variance
            m.partial_fft_combiner = :raw
            @test !isvalid(m,24000.,640.)
            m.baseline_likelihood = :legacy
            @test isvalid(m,24000.,640.)
            for ratio in (.25,.375), mode in (:standard,:pfft)
                frame = scope === :frame
                m = J.Modulation(;mode,nc=64,np=16,bpc=2,bw=640/24000,
                    ldpc_n=frame ? 128 : 64,ldpc_k=frame ? 32 : 16,
                    ldpc_npc=3,ldpc_method=:frame_sparse,ldpc_scope=scope,
                    frame_ofdm_symbols=frame ? 2 : 0,frame_duration_s=.25,
                    pilot_placement=:before_encoding,pilot_ratio=0.,inner_pilot_ratio=ratio,
                    partial_fft_parts=1,partial_fft_nbands=1)
                @test isvalid(m,24000.,640.)
                code = J._code(m)
                @test length(first(layouts(m)).pilot_idx) == (ratio == .25 ? 2 : 3)
                m.baseline_likelihood = :pilot_variance
                @test isvalid(m,24000.,640.) == (ratio == .375)
                @test J._code(m) === code
                @test isvalid(m,24000.,640.) == (ratio == .375)
            end
        end
    end

    @testset "Outer-pilot frames and zero-response likelihoods" begin
        for mode in (:standard,:pfft)
            m = J.Modulation(;mode,nc=64,np=16,bpc=2,bw=640/24000,
                ldpc_n=128,ldpc_k=32,ldpc_npc=3,ldpc_method=:frame_sparse,
                ldpc_scope=:frame,frame_ofdm_symbols=2,frame_duration_s=.25,
                pilot_ratio=1/4,partial_fft_parts=2,partial_fft_nbands=1,
                baseline_likelihood=:pilot_variance)
            @test isvalid(m,24000.,640.)
            bits = rand(Xoshiro(689),Bool,M.bitspersymbol(m))
            waveform = M.modulate(m,bits,24000.,640.)
            decoded,_ = M.demodulate(m,length(bits),waveform,24000.,640.)
            @test (decoded .> 0) == bits
            code = J._code(m); ls = layouts(m)
            obs = [randn(Xoshiro(690+s),ComplexF64,2,64) for s in eachindex(ls)]
            for (layout,parts) in zip(ls,obs)
                parts[:,layout.pilot_idx] .= 0
            end
            got = J._baseline_likelihood_metrics(m,code,ls,obs,mode)
            @test got.metrics == zeros(code.n)
            @test all(v -> isfinite(v) && v > 0, got.pilot_variance)
        end
    end
end
end
