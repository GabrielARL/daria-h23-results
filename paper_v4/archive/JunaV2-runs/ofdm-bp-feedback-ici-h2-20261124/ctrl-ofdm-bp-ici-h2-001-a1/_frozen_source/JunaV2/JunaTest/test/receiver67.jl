module Receiver67Tests
using Test, Random, LinearAlgebra, JunaCore
const J = JunaCore.Juna
const M = JunaCore.Modulations
const FC = 24_000.0
const FS = 640.0

function modem(mode; scope=:frame, parts=4, placement=:before_encoding)
    frame = scope === :frame
    before = placement === :before_encoding
    J.Modulation(; mode, nc=64, np=16, bw=FS/FC, bpc=2,
        ldpc_n=before ? (frame ? 240 : 120) : (frame ? 128 : 63),
        ldpc_k=before ? (frame ? 60 : 30) : (frame ? 32 : 16),
        ldpc_npc=3, ldpc_method=:frame_sparse, ldpc_scope=scope,
        frame_ofdm_symbols=frame ? 2 : 0, frame_duration_s=.25,
        pilot_placement=placement, pilot_ratio=before ? 0.0 : 1/4,
        inner_pilot_ratio=before ? .8 : .5,
        partial_fft_parts=parts, partial_fft_nbands=1, bp_iterations=8,
        receiver6_algorithm=:calibrated_standard)
end

@testset "calibrated receiver6 and Receiver 7" begin
    @test isdefined(JunaCore, :JunaReceiver6)
    @test isdefined(JunaCore, :JunaReceiver7)
    if isdefined(JunaCore, :JunaReceiver6) && isdefined(JunaCore, :JunaReceiver7)
        for (mode, facade, frontend) in ((:receiver6, JunaCore.JunaReceiver6, :standard),
                                        (:receiver7, JunaCore.JunaReceiver7, :pfft))
            @testset "$mode identity and supported inputs" begin
                m = facade.Modulation(;receiver6_algorithm=:calibrated_standard)
                @test m.mode === mode
                @test J.receiver_profile(m) === mode
                @test J._baseline_frontend(mode) === frontend
                @test J._effective_baseline_likelihood(m) === :pilot_variance
                @test M.refinement_objective(m) === (frontend === :standard ? :none : :pilot_band_ls)
                M.init(m, 25_000.0, 9_600.0)
                @test m.mode === mode
                @test J._effective_baseline_likelihood(m) === :pilot_variance
                @test isvalid(m, 25_000.0, 9_600.0)
                generic = modem(mode)
                @test generic.baseline_likelihood === :legacy
                @test J._effective_baseline_likelihood(generic) === :pilot_variance
                @test isvalid(generic, FC, FS)
                generic.bpc=1; generic.ldpc_n ÷= 2; generic.ldpc_k ÷= 2
                @test !isvalid(generic, FC, FS)
                @test_throws ArgumentError M.modulate(generic, [true], FC, FS)
                generic = modem(mode); generic.baseline_likelihood=:unknown
                @test !isvalid(generic, FC, FS)
                if mode === :receiver7
                    generic=modem(mode); generic.partial_fft_combiner=:raw
                    @test !isvalid(generic, FC, FS)
                    @test_throws ArgumentError M.demodulate(generic,1,zeros(ComplexF64,160),FC,FS)
                end
                for scope in (:block,:frame), ratio in (.25,.375)
                    frame=scope===:frame
                    sparse=J.Modulation(;mode,nc=64,np=16,bw=FS/FC,bpc=2,
                        ldpc_n=frame ? 128 : 64,ldpc_k=frame ? 32 : 16,
                        ldpc_npc=3,ldpc_method=:frame_sparse,ldpc_scope=scope,
                        frame_ofdm_symbols=frame ? 2 : 0,frame_duration_s=.25,
                        pilot_placement=:before_encoding,pilot_ratio=0.0,
                        inner_pilot_ratio=ratio,partial_fft_parts=1,partial_fft_nbands=1,
                        receiver6_algorithm=:calibrated_standard)
                    @test isvalid(sparse,FC,FS) == (ratio==.375)
                end
            end
            @testset "$mode equals the calibrated baseline" begin
                for scope in (:block,:frame), placement in (:before_encoding,:outer_comb)
                    named=modem(mode;scope,placement)
                    reference=modem(frontend;scope,placement)
                    reference.baseline_likelihood=:pilot_variance
                    code=J._code(reference); named.code=code
                    @test J._code(named) === code
                    bits=rand(Xoshiro(581),Bool,M.bitspersymbol(named))
                    waveform=M.modulate(reference,bits,FC,FS)
                    @test M.modulate(named,bits,FC,FS)==waveform
                    @test M.signallength(named,length(bits),FC,FS)==length(waveform)
                    @test M.bitspersymbol(named)==M.bitspersymbol(reference)
                    distorted=.7exp(.3im).*waveform+.55randn(Xoshiro(582),ComplexF64,length(waveform))
                    for received in (waveform,distorted)
                        expected,_=M.demodulate(reference,length(bits),received,FC,FS)
                        expected_input=copy(reference.bp_scratch.lch)
                        actual,_=M.demodulate(named,length(bits),received,FC,FS)
                        @test actual==expected
                        @test named.bp_scratch.lch==expected_input
                        received===waveform && @test (actual .> 0)==bits
                        trace=only(J.receiver_trace(named))
                        @test trace.mode===mode
                        @test trace.frontend===frontend
                        @test trace.baseline_likelihood===:pilot_variance
                        @test trace.decoder_calls==1
                        @test trace.fallback_used===false
                        if scope===:frame
                            @test trace.codewords==1 && trace.ofdm_symbols==2
                        end
                        if received===distorted
                            legacy=modem(frontend;scope,placement);legacy.code=code
                            M.demodulate(legacy,length(bits),received,FC,FS)
                            @test maximum(abs.(named.bp_scratch.lch-legacy.bp_scratch.lch))>1e-6
                        end
                    end
                    compared=J.demodulate_methods(named,length(bits),distorted,FC,FS)
                    @test compared.provenance===mode
                    controls=J.demodulate_methods(reference,length(bits),distorted,FC,FS)
                    @test compared.standard==controls.standard
                    @test compared.partial==controls.partial
                    @test_throws ArgumentError M.demodulate(named,0,waveform,FC,FS)
                    @test_throws ArgumentError M.demodulate(named,length(bits),waveform[1:end-1],FC,FS)
                    nonfinite=copy(waveform);nonfinite[1]=NaN
                    @test_throws ArgumentError M.demodulate(named,length(bits),nonfinite,FC,FS)
                end
            end
        end
        @testset "One segment joins calibrated receiver6 and Receiver 7" begin
            for scope in (:block,:frame)
                a=modem(:receiver6;scope,parts=1)
                b=modem(:receiver7;scope,parts=1)
                bits=rand(Xoshiro(589),Bool,M.bitspersymbol(a))
                waveform=M.modulate(a,bits,FC,FS)+.55randn(Xoshiro(590),ComplexF64,M.signallength(a,length(bits),FC,FS))
                ma,_=M.demodulate(a,length(bits),waveform,FC,FS)
                mb,_=M.demodulate(b,length(bits),waveform,FC,FS)
                @test a.bp_scratch.lch ≈ b.bp_scratch.lch atol=1e-10 rtol=1e-10
                @test ma==mb
            end
        end
        @test J.Modulation().mode===:standard
        @test J.Modulation().baseline_likelihood===:legacy
    end
end
end
