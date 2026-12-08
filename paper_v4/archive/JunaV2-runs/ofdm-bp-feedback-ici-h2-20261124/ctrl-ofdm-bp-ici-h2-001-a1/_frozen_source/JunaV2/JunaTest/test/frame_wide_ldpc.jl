#!/usr/bin/env julia
# One LDPC graph spans every OFDM symbol in the time-budgeted frame. These
# deterministic generated fixtures establish behavior, not Red replay BER.
using Test
using Random
using LinearAlgebra
using FFTW
using JunaCore

const FrameJuna = JunaCore.Juna
const FrameModulations = JunaCore.Modulations
const FRAME_FC = 24_000.0
const FRAME_FS = 500.0
const FRAME_MODES = (:standard, :pfft, :receiver6, :receiver7, :joint_cwz)

function frame_fixture(; mode=:standard, n=480, k=n÷4, sync=true, duration=sync ? 1.0 : 0.64)
    m = FrameJuna.Modulation(; mode, nc=64, np=16, bw=FRAME_FS/FRAME_FC,
        bpc=2, ldpc_n=n, ldpc_k=k, ldpc_npc=3, ldpc_method=:evencol,
        ldpc_seed=51001, ldpc_scope=:frame, pilot_placement=:before_encoding,
        pilot_ratio=0.0, inner_pilot_ratio=0.8, partial_fft_parts=2,
        partial_fft_nbands=2, sync, sync_profile=:rpchan,
        frame_duration_s=duration, rpchan_doppler_ppm=0.0,
        rpchan_doppler_steps=1, rpchan_sync_max_lag=0)
    code = FrameJuna._code(m)
    layouts = FrameJuna._frame_layouts(m, FRAME_FS)
    payload = Bool[isodd(count_ones(23i+11)) for i in 1:FrameModulations.bitspersymbol(m)]
    message = FrameJuna._build_message(m, code, payload)
    codeword = FrameJuna._encode(code, message)
    blocks = [FrameJuna._modulate_block(m, layout, codeword) for layout in layouts]
    (; m, code, layouts, payload, message, codeword, blocks)
end

@testset "frame-wide coding is an explicit public option" begin
    @test hasfield(FrameJuna.Modulation, :ldpc_scope)
    @test FrameJuna.Modulation().ldpc_scope === :block
    @test FrameJuna._PUBLIC_RECEIVER_MODES == FRAME_MODES
end

@testset "one codeword maps once across four OFDM symbols" begin
    (; m, code, layouts, payload, message, codeword, blocks) = frame_fixture()
    @test isvalid(m, FRAME_FC, FRAME_FS)
    @test FrameModulations.frameblockcount(m, FRAME_FS) == 4
    @test length(layouts) == 4
    @test FrameModulations.bitspersymbol(m) == 24
    @test FrameModulations.framepayloadbits(m, FRAME_FS) == 24
    @test length(payload) == 24
    @test length(message) == 120
    @test length(codeword) == 480
    known_message = FrameJuna._message_pilot_positions(m, code.k)
    known_coded = code.invperm[code.n-code.k .+ known_message]
    @test known_message == collect(1:96)
    @test message[1:96] == iseven.(1:96)
    @test message[97:120] == payload
    @test codeword[code.invperm[code.n-code.k+1:end]] == message
    @test FrameJuna._syndrome_weight(code, codeword) == 0
    @test sort(vcat([vec(layout.bit_indices) for layout in layouts]...)) == collect(1:code.n)
    bit_symbol = zeros(Int, code.n)
    reconstructed = falses(code.n)
    recovered_known = Int[]
    for (symbol, (layout, block)) in enumerate(zip(layouts, blocks))
        @test size(layout.bit_indices) == (2,60)
        @test length(layout.pilot_idx) == 12
        @test length(layout.pilot_idx)/length(layout.coded_idx) == 0.2
        @test layout.active == layout.coded_idx
        @test sort(vcat(layout.pilot_idx,layout.data_idx)) == sort(layout.active)
        @test isempty(intersect(layout.pilot_idx,layout.data_idx))
        bit_symbol[vec(layout.bit_indices)] .= symbol
        @test block[1:16] == block[end-15:end]
        observed = fft(block[17:end])
        gain = observed[first(layout.pilot_idx)]/first(layout.pilot_syms)
        observed ./= gain
        @test observed[setdiff(1:64,layout.active)] ≈ zeros(ComplexF64,4) atol=2e-12
        for (tone,carrier) in enumerate(layout.coded_idx)
            i,q = layout.bit_indices[:,tone]
            expected = complex(1-2Int(codeword[i]),1-2Int(codeword[q]))/sqrt(2)
            @test observed[carrier] ≈ expected atol=2e-12
            reconstructed[i] = real(observed[carrier]) < 0
            reconstructed[q] = imag(observed[carrier]) < 0
            if carrier in layout.pilot_idx
                append!(recovered_known,(i,q))
                @test all(in(known_coded),(i,q))
                pilot = findfirst(==(carrier),layout.pilot_idx)
                @test layout.pilot_syms[pilot] == expected
            end
        end
    end
    @test reconstructed == codeword
    @test sort(recovered_known) == sort(known_coded)
    # A block-diagonal collection of independent codes cannot satisfy this:
    # each physical symbol participates in checks containing other symbols.
    cross_checks = [check for check in code.check_vars if length(unique(bit_symbol[check])) > 1]
    @test !isempty(cross_checks)
    @test sort(unique(bit_symbol[v] for check in cross_checks for v in check)) == collect(1:4)
    # Change one encoder input, then verify that parity changes on symbols
    # other than the symbol carrying that input's systematic bit.
    altered_message = copy(message); altered_message[end] ⊻= true
    altered_codeword = FrameJuna._encode(code,altered_message)
    changed = findall(codeword .!= altered_codeword)
    input_symbol = bit_symbol[code.invperm[end]]
    @test FrameJuna._syndrome_weight(code,altered_codeword) == 0
    @test any(bit_symbol[i] != input_symbol for i in changed)
    @test length(unique(bit_symbol[changed])) > 1
end

@testset "soft observations restore global codeword order" begin
    (; m,code,layouts,codeword) = frame_fixture()
    desired = collect(range(-4.1,4.3;length=code.n))
    equalized = Vector{ComplexF64}[]
    for layout in layouts
        observation = zeros(ComplexF64,Int(m.nc))
        for (tone,carrier) in enumerate(layout.coded_idx)
            i,q = layout.bit_indices[:,tone]
            observation[carrier] = complex(-0.01desired[i],-0.01desired[q])
        end
        observation[layout.pilot_idx] .= layout.pilot_syms
        push!(equalized,observation)
    end
    metrics,mse = FrameJuna._frame_channel_metrics_from_equalized(m,code,layouts,equalized)
    known = code.invperm[code.n-code.k .+ FrameJuna._message_pilot_positions(m,code.k)]
    free = setdiff(1:code.n,known)
    @test length(metrics) == code.n
    @test mse == 0.0
    @test metrics[free] ≈ desired[free] atol=2e-14
    @test (metrics[known] .> 0) == codeword[known]
    @test_throws DimensionMismatch FrameJuna._frame_channel_metrics_from_equalized(
        m,code,layouts,equalized[1:end-1])
end

@testset "one-second frames include synchronization, CP, and zero tail" begin
    (; m,code,layouts,payload,blocks) = frame_fixture()
    tx = FrameModulations.modulate(m,payload,FRAME_FC,FRAME_FS)
    @test length(tx) == 500
    @test FrameModulations.signallength(m,length(payload),FRAME_FC,FRAME_FS) == 500
    @test tx[1:100] == FrameJuna._rpchan_preamble(m,FRAME_FS)
    @test all(iszero,tx[101:110])
    @test tx[111:430] == vcat(blocks...)
    @test all(iszero,tx[431:500])
    @test 4*80 + 110 <= 500 < 5*80 + 110
    # Geometry of the requested run after removing the preamble: six
    # 1024+512 blocks, then 384 zero samples to make exactly one second.
    full = FrameJuna.StandardModulation(; nc=1024,np=512,bw=0.4,dc0=1,
        ldpc_scope=:frame,ldpc_n=12240,ldpc_k=3060,ldpc_npc=10,
        ldpc_method=:evencol,ldpc_seed=51001,
        pilot_placement=:before_encoding,pilot_ratio=0.0,inner_pilot_ratio=0.8,
        partial_fft_parts=4,partial_fft_nbands=16,sync=false)
    @test isvalid(full,25_000.0,9600.0)
    @test FrameModulations.frameblockcount(full,9600.0) == 6
    @test FrameModulations.framepayloadbits(full,9600.0) == 612
    @test FrameModulations.signallength(full,612,25_000.0,9600.0) == 9600
    full_layouts = FrameJuna._frame_layouts(full,9600.0)
    @test all(length(layout.active)==1020 for layout in full_layouts)
    @test all(length(layout.pilot_idx)==204 for layout in full_layouts)
    @test 9600 - FrameJuna._sync_overhead(full,9600.0) - 6*(1024+512) == 384
    @test sort(vcat([vec(layout.bit_indices) for layout in full_layouts]...)) == collect(1:12240)
end

function frame_symbol_channel(fixture; strong=false)
    waveform = FrameModulations.modulate(fixture.m,fixture.payload,FRAME_FC,FRAME_FS)
    offset = FrameJuna._sync_overhead(fixture.m,FRAME_FS)
    # Different complex responses per OFDM symbol require independent channel
    # parameters, although the bit graph and decoder are shared for the frame.
    gains = ComplexF64[1.15+0.22im,0.82-0.31im,0.92+0.43im,1.21-0.16im,0.71+0.19im,1.03-0.4im]
    for symbol in eachindex(fixture.layouts)
        lo = offset+(symbol-1)*80+1
        waveform[lo:lo+79] .*= gains[symbol]
        if strong
            for part in 1:fixture.m.partial_fft_parts
                a,b = FrameJuna._part_bounds(Int(fixture.m.nc),fixture.m.partial_fft_parts,part)
                waveform[lo+15+a:lo+15+b] .*= (1.3+0.5im,0.45-0.8im)[part]
            end
        end
    end
    waveform
end

@testset "all receivers decode one frame and respect public boundaries" begin
    reference = frame_fixture()
    expected = FrameModulations.modulate(reference.m,reference.payload,FRAME_FC,FRAME_FS)
    for mode in FRAME_MODES
        fixture = frame_fixture(; mode)
        (; m,code,layouts,payload) = fixture
        @test FrameModulations.modulate(m,payload,FRAME_FC,FRAME_FS) == expected
        for waveform in (expected,frame_symbol_channel(fixture))
            metrics,cfo = FrameModulations.demodulate(m,length(payload),waveform,FRAME_FC,FRAME_FS)
            @test length(metrics) == length(payload)
            @test all(isfinite,metrics)
            @test (metrics .> 0) == payload
            @test cfo == 0.0
            trace = FrameJuna.receiver_trace(m)
            @test length(trace) == 1
            @test trace[1].ldpc_scope === :frame
            @test trace[1].ofdm_symbols == 4
            @test trace[1].codewords == 1
        end
        for count in (1,length(payload)-1)
            short = payload[1:count]
            waveform = FrameModulations.modulate(m,short,FRAME_FC,FRAME_FS)
            @test length(waveform) == 500
            message = FrameJuna._build_message(m,code,short)
            @test message[end-length(payload)+1:end] == vcat(short,falses(length(payload)-count))
            recovered,_ = FrameModulations.demodulate(m,count,waveform,FRAME_FC,FRAME_FS)
            @test length(recovered) == count
            @test (recovered .> 0) == short
        end
        @test_throws ArgumentError FrameModulations.modulate(m,vcat(payload,true),FRAME_FC,FRAME_FS)
        @test_throws ArgumentError FrameModulations.modulate(m,Bool[],FRAME_FC,FRAME_FS)
        @test_throws ArgumentError FrameModulations.signallength(m,length(payload)+1,FRAME_FC,FRAME_FS)
        @test_throws ArgumentError FrameModulations.demodulate(m,length(payload)+1,expected,FRAME_FC,FRAME_FS)
        @test_throws ArgumentError FrameModulations.demodulate(m,length(payload),expected[1:429],FRAME_FC,FRAME_FS)
        @test_throws ArgumentError FrameModulations.demodulate(m,length(payload),expected[1:end-1],FRAME_FC,FRAME_FS)
        @test_throws ArgumentError FrameModulations.demodulate(m,0,expected,FRAME_FC,FRAME_FS)
        bad = copy(expected); bad[120] = NaN
        @test_throws ArgumentError FrameModulations.demodulate(m,length(payload),bad,FRAME_FC,FRAME_FS)
    end
    for update in ((;ldpc_scope=:unknown),(;ldpc_scope=:frame,pilot_placement=:outer_comb,pilot_ratio=1/3),
                   (;ldpc_n=482),(;inner_pilot_ratio=0.75),(;frame_duration_s=0.3),
                   (;frame_duration_s=1.0001))
        invalid = deepcopy(reference.m)
        for (name,value) in pairs(update)
            setproperty!(invalid,name,value)
        end
        @test !isvalid(invalid,FRAME_FC,FRAME_FS)
        @test_throws ArgumentError FrameModulations.modulate(invalid,[true],FRAME_FC,FRAME_FS)
    end
end

@testset "one-second frames without a preamble fit six complete symbols" begin
    for mode in FRAME_MODES
        fixture = frame_fixture(; mode,n=720,sync=false,duration=1.0)
        (;m,layouts,payload,blocks) = fixture
        @test FrameModulations.frameblockcount(m,FRAME_FS) == 6
        @test length(layouts) == 6
        @test FrameModulations.framepayloadbits(m,FRAME_FS) == 36
        @test FrameJuna._sync_overhead(m,FRAME_FS) == 0
        waveform = FrameModulations.modulate(m,payload,FRAME_FC,FRAME_FS)
        @test length(waveform) == 500
        @test waveform[1:480] == vcat(blocks...)
        @test all(iszero,waveform[481:500])
        @test all(length(layout.pilot_idx)==12 for layout in layouts)
        for received in (waveform,frame_symbol_channel(fixture))
            metrics,cfo = FrameModulations.demodulate(m,length(payload),received,FRAME_FC,FRAME_FS)
            @test (metrics .> 0) == payload
            @test cfo == 0.0
        end
    end
end

@testset "legacy block-wide outputs match revision 89b76a2" begin
    # Captured in Julia 1.12.6. Hard decisions distinguish the two
    # baseline receivers on this deterministic three-block distorted waveform.
    golden = Dict(
        :standard=>"100101001000000101111101000010111100111010000110111",
        :pfft=>"000100001100110101111101001011111100111010000110101")
    selected_samples = ComplexF64[
        0.4481070582567028+0.8962141165134055im,
        -1.174632147900961-0.5409130687192213im,
        1.792428233026811-1.3443211747701083im,
        0.370985091535464-0.14484205673042944im,
        1.564530440277919-1.507526665078826im,
        0.0+0.0im,0.895266346133068-0.18562694229071036im]
    for mode in (:standard, :pfft)
        m = FrameJuna.Modulation(;mode,nc=128,np=32,ldpc_n=80,ldpc_k=40,
            ldpc_npc=3,pilot_placement=:before_encoding,pilot_ratio=0.0,
            inner_pilot_ratio=0.4,partial_fft_parts=2,partial_fft_nbands=2)
        @test m.ldpc_scope === :block
        bits = Bool[isodd(count_ones(23i+11)) for i in 1:2FrameModulations.bitspersymbol(m)+3]
        tx = FrameModulations.modulate(m,bits,24_000.0,24_000.0)
        @test length(tx) == 480
        @test tx[[1,17,33,64,160,161,480]] ≈ selected_samples atol=2e-14
        distorted = copy(tx)
        for symbol in 1:3,part in 1:2
            a,b = FrameJuna._part_bounds(128,2,part)
            distorted[(symbol-1)*160+32+a:(symbol-1)*160+32+b] .*= (1.3+0.5im,0.45-0.8im)[part]
        end
        metrics,cfo = FrameModulations.demodulate(m,length(bits),distorted,24_000.0,24_000.0)
        @test join(Int.(metrics .> 0)) == golden[mode]
        @test cfo == 0.0
    end
end
