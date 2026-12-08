#!/usr/bin/env julia
# Pilots occupy known LDPC message coordinates before encoding. A codeword-bit
# permutation puts complete known QPSK pairs on training tones without adding
# external pilot symbols or discarding parity bits.

using Test
using Random
using LinearAlgebra
using FFTW
using JunaCore

const BeforeJuna = JunaCore.Juna
const BeforeModulations = JunaCore.Modulations
const BEFORE_FC = 24_000.0
const BEFORE_FS = 24_000.0

function before_fixture(; ratio=0.2,mode=:standard)
    m = BeforeJuna.Modulation(; mode,nc=128,np=32,bpc=2,ldpc_k=40,ldpc_n=80,
        ldpc_npc=3,ldpc_method=:evencol,ldpc_seed=51001,
        pilot_placement=:before_encoding,pilot_ratio=0.0,inner_pilot_ratio=ratio,
        partial_fft_parts=2,partial_fft_nbands=2)
    code = BeforeJuna._code(m)
    layout = BeforeJuna._layout(m,BEFORE_FS)
    payload = Bool[isodd(count_ones(23i+11)) for i in 1:BeforeModulations.bitspersymbol(m)]
    message = BeforeJuna._build_message(m,code,payload)
    codeword = BeforeJuna._encode(code,message)
    (; m,code,layout,payload,message,codeword)
end

@testset "pilots before encoding preserve the full codeword" begin
    @test hasfield(BeforeJuna.Modulation,:pilot_placement)
    for ratio in (0.2,0.4)
        fixture = before_fixture(; ratio)
        (; m,code,layout,payload,message,codeword) = fixture
        count_known = Int(round(ratio*code.k))
        message_pilots = BeforeJuna._message_pilot_positions(m,code.k)
        coded_pilots = code.invperm[code.n-code.k .+ message_pilots]
        unknown_positions = setdiff(1:code.k,message_pilots)
        @test isvalid(m,BEFORE_FC,BEFORE_FS)
        @test message_pilots == collect(1:count_known)
        @test length(payload) == code.k-count_known
        @test message[unknown_positions] == payload
        @test message[message_pilots] == iseven.(message_pilots)
        @test codeword[code.invperm[code.n-code.k+1:end]] == message
        @test BeforeJuna._syndrome_weight(code,codeword) == 0
        @test size(layout.bit_indices) == (2,code.n÷2)
        @test sort(vec(layout.bit_indices)) == collect(1:code.n)
        @test vec(layout.bit_indices) != collect(1:code.n)
        @test layout.active == layout.coded_idx
        @test length(layout.active) == code.n÷2
        @test length(layout.pilot_idx) == count_known÷2
        @test sort(vcat(layout.pilot_idx,layout.data_idx)) == sort(layout.coded_idx)
        @test isempty(intersect(layout.pilot_idx,layout.data_idx))
        # Denominators are explicit: ratio belongs to the encoder input; at
        # rate1/2 the known fraction of coded bits/complete QPSK tones is ratio/2.
        @test count_known/code.k == ratio
        @test count_known/code.n == ratio/2
        @test length(layout.pilot_idx)/length(layout.coded_idx) == ratio/2
        for (pilot_number,k) in enumerate(layout.pilot_idx)
            tone = findfirst(==(k),layout.coded_idx)
            variables = layout.bit_indices[:,tone]
            @test all(in(coded_pilots),variables)
            expected = complex(1-2Int(codeword[variables[1]]),
                               1-2Int(codeword[variables[2]]))/sqrt(2)
            @test layout.pilot_syms[pilot_number] == expected
        end

        block = BeforeJuna._modulate_block(m,layout,codeword)
        observed = fft(block[Int(m.np)+1:end])
        gain = observed[first(layout.pilot_idx)]/first(layout.pilot_syms)
        observed ./= gain
        @test observed[setdiff(1:Int(m.nc),layout.active)] ≈
              zeros(ComplexF64,Int(m.nc)-length(layout.active)) atol=2e-12
        for (tone,k) in enumerate(layout.coded_idx)
            variables = layout.bit_indices[:,tone]
            expected = complex(1-2Int(codeword[variables[1]]),
                               1-2Int(codeword[variables[2]]))/sqrt(2)
            @test observed[k] ≈ expected atol=2e-12
        end

        # Decode extraction still consumes original codeword order and removes
        # the contiguous known message positions, rather than a spaced mask.
        posterior = Float64[bit ? 6 : -6 for bit in codeword]
        extracted = BeforeJuna._payload_from_metrics(m,code,posterior)
        @test extracted == payload
        output = zeros(length(payload))
        next = BeforeJuna._write_payload_metrics!(output,1,m,code,posterior,length(payload))
        @test next == length(payload)+1
        @test (output .> 0) == payload

        # Distinct soft evidence on each unknown bit detects a wrong inverse
        # permutation even when all hard signs would decode the same message.
        desired = collect(range(-4.1,4.3;length=code.n))
        equalized = zeros(ComplexF64,Int(m.nc))
        for (tone,k) in enumerate(layout.coded_idx)
            i,q = layout.bit_indices[:,tone]
            equalized[k] = complex(-0.01desired[i],-0.01desired[q])
        end
        equalized[layout.pilot_idx] .= layout.pilot_syms
        metrics,mse = BeforeJuna._channel_metrics_from_equalized(m,code.n,layout,equalized)
        @test mse == 0.0
        free = setdiff(1:code.n,coded_pilots)
        @test metrics[free] ≈ desired[free] atol=2e-14
        @test (metrics[coded_pilots] .> 0) == codeword[coded_pilots]
    end
end

@testset "before-encoding pilot validation rejects ambiguous counts" begin
    reference = before_fixture().m
    code = BeforeJuna._code(reference)
    for placement in (:outer_comb,:before_encoding)
        m = deepcopy(reference)
        m.pilot_placement = placement
        m.pilot_ratio = placement == :outer_comb ? 1/3 : 0.0
        @test_throws ArgumentError BeforeJuna._apply_inner_clamps!(m,code,zeros(code.n),0)
        @test_throws ArgumentError BeforeJuna._apply_inner_clamps!(m,code,zeros(code.n),-code.k)
    end
    for update in ((; pilot_ratio=0.1),(; inner_pilot_ratio=0.225),
                   (; inner_pilot_ratio=0.23),(; inner_pilot_ratio=0.0))
        m = deepcopy(reference)
        for (name,value) in pairs(update)
            setproperty!(m,name,value)
        end
        @test !isvalid(m,BEFORE_FC,BEFORE_FS)
        @test_throws ArgumentError BeforeModulations.modulate(m,[true],BEFORE_FC,BEFORE_FS)
    end
end

@testset "requested FFT sizes share clean rate1/2 degree10 QPSK frames" begin
    factories = (BeforeJuna.StandardModulation,BeforeJuna.PartialFFTModulation,
                 BeforeJuna.Receiver6Modulation)
    for (N,n,k) in ((1024,2040,1020),(2048,4080,2040)),ratio in (0.2,0.4)
        settings = (; nc=N,np=512,bpc=2,ldpc_n=n,ldpc_k=k,ldpc_npc=10,
            ldpc_method=:evencol,ldpc_seed=51001,pilot_ratio=0.0,
            inner_pilot_ratio=ratio,pilot_placement=:before_encoding,
            partial_fft_parts=4,partial_fft_nbands=16)
        reference = first(factories)(; settings...)
        nbits = BeforeModulations.bitspersymbol(reference)
        bits = Bool[isodd(count_ones(23i+11)) for i in 1:nbits]
        expected = BeforeModulations.modulate(reference,bits,BEFORE_FC,BEFORE_FS)
        @test nbits == k-Int(round(ratio*k))
        @test length(expected) == N+512
        for factory in factories
            m = factory(; settings...)
            @test isvalid(m,BEFORE_FC,BEFORE_FS)
            @test BeforeModulations.modulate(m,bits,BEFORE_FC,BEFORE_FS) == expected
            metrics,cfo = BeforeModulations.demodulate(m,nbits,expected,BEFORE_FC,BEFORE_FS)
            @test length(metrics) == nbits
            @test (metrics .> 0) == bits
            @test cfo == 0.0
        end
    end
end
