using Test
using Random
using LinearAlgebra
using FFTW
using SHA
using JunaCore

const ReferenceJuna = JunaCore.Juna
const ReferenceModulations = JunaCore.Modulations

@testset "reference frame options are explicit public choices" begin
    m = ReferenceJuna.Modulation(; ldpc_scope=:frame, frame_ofdm_symbols=5,
        frame_crc_bits=16, bp_iterations=8, ldpc_method=:frame_sparse)
    @test m.frame_ofdm_symbols == 5
    @test m.frame_crc_bits == 16
    @test m.bp_iterations == 8
    @test ReferenceJuna.Modulation().frame_ofdm_symbols == 0
    @test ReferenceJuna.Modulation().frame_crc_bits == 0
    @test ReferenceJuna.Modulation().bp_iterations == 20
end

reference_hash(bits) = bytes2hex(sha256(UInt8.(vec(bits))))

# Independently extracted from the retained builder on each supported runtime.
# Julia's seeded integer sampling can change across versions. Pin one tuple
# for the selected runtime; never accept a hash from the other runtime.
const REFERENCE_GRAPH_HASHES = if VERSION.major == 1 && VERSION.minor == 10
    # The CI 1.10 family was independently checked with Julia 1.10.11.
    (; H="9308ed294b413d7c8187d54cabbd70c6cbf4903de32fa06e696b34a3cef5eae4",
       G="89c3636e06b2f584b62c481b088c35a105cb2297ae9bacc1dc5d505cac4c70ba",
       codeword="87ec91202ddd06f710daff149134161bc34938ca402580afc53273787c2de1e9")
elseif VERSION == v"1.12.6"
    (; H="d56da790922c1419f62c5907ed70927eaf7584ddb9afca2870530ede7a1089f6",
       G="982a3c327893184f925516095825f4bf232ced5d9e150002da45bad63169cce0",
       codeword="50c9cf55e1945ca1d62ae92d6bf64ad3e8ca563c27be9dd2d7a553a0f5ab516a")
else
    @info "No independently verified LDPC graph hash fixture for Julia $VERSION; skipping only the three runtime-dependent hash pins"
    nothing
end

function reference_modem(; mode=:standard, production=false)
    geometry = production ? (; nc=1024,np=512,bw=0.4,dc0=1,ldpc_n=8880,
        ldpc_k=2220,ldpc_npc=14,ldpc_seed=169616412,partial_fft_parts=4,partial_fft_nbands=6) :
        (; nc=64,np=16,bw=500/24000,ldpc_n=480,ldpc_k=120,ldpc_npc=4,
            ldpc_seed=12567,partial_fft_parts=2,partial_fft_nbands=2)
    ReferenceJuna.Modulation(; mode, geometry..., ldpc_scope=:frame,
        frame_ofdm_symbols=5,frame_duration_s=1.0,frame_crc_bits=16,
        bp_iterations=8,ldpc_method=:frame_sparse,pilot_placement=:outer_comb,
        pilot_ratio=1/8,inner_pilot_ratio=1/8,sync=false)
end

function reference_before_modem(; mode=:standard, production=false)
    m = reference_modem(; mode,production)
    m.pilot_placement = :before_encoding
    m.pilot_ratio = 0.0
    m.inner_pilot_ratio = 0.8
    m.ldpc_n = production ? 10200 : 600
    m.ldpc_k = m.ldpc_n ÷ 4
    m
end

@testset "five-symbol sparse frame uses one pre-encoding pilot budget with CRC" begin
    m = reference_before_modem(;production=true)
    @test isvalid(m,25000.0,9600.0)
    @test ReferenceModulations.frameblockcount(m,9600.0) == 5
    @test ReferenceModulations.framepayloadbits(m,9600.0) == 494
    @test ReferenceModulations.bitspersymbol(m) == 494
    @test ReferenceModulations.signallength(m,494,25000.0,9600.0) == 9600
    code = ReferenceJuna._code(m)
    @test (code.n,code.k,code.method) == (10200,2550,"frame_sparse")
    payload = Bool[isodd(count_ones(23i+11)) for i in 1:494]
    framed = ReferenceJuna._frame_crc_append(payload,16)
    message = ReferenceJuna._build_message(m,code,framed)
    positions = ReferenceJuna._message_pilot_positions(m,code.k)
    known = code.invperm[code.n-code.k .+ positions]
    @test positions == collect(1:2040)
    @test message[2041:end] == framed
    @test length(known)/code.k == 0.8 && length(known)/code.n == 0.2
    codeword = ReferenceJuna._encode(code,message)
    @test codeword[code.invperm[code.n-code.k+1:end]] == message
    @test ReferenceJuna._syndrome_weight(code,codeword) == 0
    clamped = zeros(code.n)
    ReferenceJuna._apply_inner_clamps!(m,code,clamped)
    @test findall(!iszero,clamped) == sort(known)
    @test (clamped[known] .< 0) == codeword[known]

    layouts = ReferenceJuna._frame_layouts(m,9600.0)
    waveform = ReferenceModulations.modulate(m,payload,25000.0,9600.0)
    @test length(layouts) == 5 && length(waveform) == 9600
    @test all(iszero,waveform[7681:end])
    @test sort(vcat([vec(layout.bit_indices) for layout in layouts]...)) == collect(1:10200)
    ownership = zeros(Int,code.n)
    transmitted_known = Int[]
    for (s,layout) in enumerate(layouts)
        @test size(layout.bit_indices) == (2,1020)
        @test layout.active == layout.coded_idx
        @test length(layout.pilot_idx) == 204 && length(layout.data_idx) == 816
        @test length(layout.pilot_idx)/length(layout.active) == 0.2
        @test sort(vcat(layout.pilot_idx,layout.data_idx)) == sort(layout.active)
        @test isempty(intersect(layout.pilot_idx,layout.data_idx))
        ownership[vec(layout.bit_indices)] .= s
        expected = ComplexF64[complex(1-2Int(codeword[i]),1-2Int(codeword[q]))/sqrt(2)
            for (i,q) in eachcol(layout.bit_indices)]
        pilot_slots = findall(in(layout.pilot_idx),layout.coded_idx)
        @test layout.pilot_syms == expected[pilot_slots]
        append!(transmitted_known,vec(layout.bit_indices[:,pilot_slots]))
        block = waveform[(s-1)*1536+1:s*1536]
        @test block[1:512] == block[end-511:end]
        observed = fft(block[513:end])
        observed ./= observed[first(layout.pilot_idx)]/first(layout.pilot_syms)
        @test observed[layout.coded_idx] ≈ expected atol=2e-12
        @test observed[setdiff(1:1024,layout.active)] ≈ zeros(ComplexF64,4) atol=2e-12
    end
    # The same transmitted systematic bits serve training and decoder clamps;
    # there are no separately inserted pilot or filler symbols.
    @test sort(transmitted_known) == sort(known)
    cross_checks = [check for check in code.check_vars if length(unique(ownership[check])) > 1]
    @test !isempty(cross_checks)
    @test sort(unique(ownership[v] for check in cross_checks for v in check)) == collect(1:5)
    # A changed known encoder input must also change parity. This distinguishes
    # pre-encoding insertion from overwriting a systematic bit after encoding.
    altered = copy(message);altered[last(positions)] ⊻= true
    altered_word = ReferenceJuna._encode(code,altered)
    changed = findall(codeword .!= altered_word)
    @test ReferenceJuna._syndrome_weight(code,altered_word) == 0
    @test any(i > code.k for i in changed)
    @test length(unique(ownership[changed])) > 1
    for mode in (:standard,:pfft,:receiver6,:receiver7,:joint_cwz)
        receiver = reference_before_modem(;mode,production=true)
        @test ReferenceModulations.modulate(receiver,payload,25000.0,9600.0) == waveform
        recovered,cfo = ReferenceModulations.demodulate(receiver,494,waveform,25000.0,9600.0)
        @test length(recovered) == 494 && all(isfinite,recovered)
        @test (recovered .> 0) == payload && cfo == 0.0
        trace = only(ReferenceJuna.receiver_trace(receiver))
        @test trace.ofdm_symbols == 5 && trace.codewords == 1
        @test trace.decoder_calls == (mode in (:receiver6,:joint_cwz) ? 15 : 1)
        @test trace.decoder_valid && trace.decoder_syndrome == 0 && trace.crc_valid === true
        @test trace.fallback_used == (mode in (:receiver6,:joint_cwz) && trace.selected_kind === :calibrated_seed)
        @test trace.bp_iterations == 8 && 1 <= trace.decoder_iterations <= 8
    end
end

@testset "pre-encoding sparse CRC frame survives varying multipath responses" begin
    m = reference_before_modem()
    payload = Bool[isodd(count_ones(23i+11)) for i in 1:14]
    waveform = ReferenceModulations.modulate(m,payload,24000.0,500.0)
    distorted = copy(waveform)
    gains = (1.1+0.2im,0.8-0.3im,1.2+0.1im,0.9+0.4im,0.75-0.2im)
    # A nonzero delayed path produces a frequency-selective response inside
    # each CP; a different complex gain is needed for every physical symbol.
    for (s,gain) in enumerate(gains)
        lo = (s-1)*80
        useful = waveform[lo+17:lo+80]
        filtered = gain .* (useful .+ (0.22-0.13im).*circshift(useful,3))
        distorted[lo+1:lo+80] .= vcat(filtered[end-15:end],filtered)
    end
    @test norm(distorted-waveform) > 0.1norm(waveform)
    for mode in (:standard,:pfft,:receiver6,:receiver7,:joint_cwz)
        receiver = reference_before_modem(;mode)
        recovered,cfo = ReferenceModulations.demodulate(receiver,14,distorted,24000.0,500.0)
        @test (recovered .> 0) == payload && cfo == 0.0
        trace = only(ReferenceJuna.receiver_trace(receiver))
        @test trace.ofdm_symbols == 5 && trace.codewords == 1
        @test trace.decoder_calls == (mode in (:receiver6,:joint_cwz) ? 15 : 1)
        @test trace.crc_valid === true
        @test trace.fallback_used == (mode in (:receiver6,:joint_cwz) && trace.selected_kind === :calibrated_seed)
        @test trace.bp_iterations == 8 && 1 <= trace.decoder_iterations <= 8
    end
    for update in ((;pilot_ratio=1/8),(;inner_pilot_ratio=0.79),
                   (;ldpc_n=602),(;frame_ofdm_symbols=4))
        invalid = deepcopy(m)
        for (key,value) in pairs(update);setproperty!(invalid,key,value);end
        @test !isvalid(invalid,24000.0,500.0)
        @test_throws ArgumentError ReferenceModulations.modulate(invalid,payload,24000.0,500.0)
    end
    @test_throws ArgumentError ReferenceModulations.modulate(m,falses(15),24000.0,500.0)
end

@testset "CRC-16 matches the published check vector and bit ordering" begin
    bits = Bool[((byte >> shift) & 1) == 1 for byte in codeunits("123456789") for shift in 7:-1:0]
    @test ReferenceJuna._frame_crc16_ccitt(bits) == 0x29b1
    framed = ReferenceJuna._frame_crc_append(bits,16)
    @test framed[end-15:end] == Bool[((0x29b1 >> shift) & 1) == 1 for shift in 15:-1:0]
    @test ReferenceJuna._frame_crc_valid(framed,16)
    for i in eachindex(framed)
        corrupted = copy(framed);corrupted[i] ⊻= true
        @test !ReferenceJuna._frame_crc_valid(corrupted,16)
    end
    @test !ReferenceJuna._frame_crc_valid(falses(15),16)
    @test ReferenceJuna._frame_crc_valid(Bool[],0)
    @test ReferenceJuna._frame_crc_append(bits,0) == bits
    @test_throws ArgumentError ReferenceJuna._frame_crc_append(bits,8)
    @test_throws ArgumentError ReferenceJuna._frame_crc_valid(bits,8)
end

@testset "reference graph, message and contiguous five-symbol mapping" begin
    m = reference_modem(;production=true)
    @test isvalid(m,25000.0,9600.0)
    @test ReferenceModulations.bitspersymbol(m) == 1926
    @test ReferenceModulations.framepayloadbits(m,9600.0) == 1926
    @test ReferenceModulations.frameblockcount(m,9600.0) == 5
    @test ReferenceModulations.signallength(m,1926,25000.0,9600.0) == 9600
    code = ReferenceJuna._code(m)
    @test code.method == "frame_sparse" && m.compatibility_profile === :juna
    # Independent retained-source extraction (Juna bed84b), not a claim of
    # identity with the unavailable historical paper executable. Hash bytes
    # are column-major 0/1 bytes; payload uses the explicit formula below.
    if REFERENCE_GRAPH_HASHES === nothing
        @test_skip reference_hash(code.H) == nothing
        @test_skip reference_hash(code.gen) == nothing
    else
        @test reference_hash(code.H) == REFERENCE_GRAPH_HASHES.H
        @test reference_hash(code.gen) == REFERENCE_GRAPH_HASHES.G
    end
    @test vec(sum(code.H;dims=1)) == vcat(fill(14,2220),ones(Int,6660))
    @test sum(length,code.check_vars) == 37740
    @test ReferenceJuna._create_code(2220,8880,14,"frame_sparse",169616412,false).H == code.H
    payload = Bool[isodd(mod(37i+11,101)) for i in 1:1926]
    @test ReferenceJuna._frame_crc16_ccitt(payload) == 0x7676
    message = ReferenceJuna._build_message(m,code,ReferenceJuna._frame_crc_append(payload,16))
    @test ReferenceJuna._message_pilot_positions(m,code.k) == collect(1:8:2220)
    @test message[1:8:2220] == falses(278)
    @test reference_hash(message) == "b7db85908fd494c10c62bcb3cf88d5b8af558bc0bab20c2d188305ff966a76be"
    codeword = ReferenceJuna._encode(code,message)
    if REFERENCE_GRAPH_HASHES === nothing
        @test_skip reference_hash(codeword) == nothing
    else
        @test reference_hash(codeword) == REFERENCE_GRAPH_HASHES.codeword
    end
    @test ReferenceJuna._syndrome_weight(code,codeword) == 0
    layouts = ReferenceJuna._frame_layouts(m,9600.0)
    waveform = ReferenceModulations.modulate(m,payload,25000.0,9600.0)
    @test length(layouts) == 5 && length(waveform) == 9600
    @test all(iszero,waveform[7681:end])
    ownership = repeat(collect(1:5);inner=1776)
    @test count(check -> length(unique(ownership[check]))>1,code.check_vars) == 6579
    for (s,layout) in enumerate(layouts)
        @test layout.active == collect(2:1024)
        @test layout.pilot_idx == collect(2:8:1024)
        @test layout.pilot_syms == fill(-1.0+0.0im,128)
        @test length(layout.coded_idx) == 888 && length(layout.data_idx) == 895
        @test [count(in(layout.pilot_idx),band) for band in layout.bands] == [22,21,22,21,21,21]
        @test vec(layout.bit_indices) == collect((s-1)*1776+1:s*1776)
        block = waveform[(s-1)*1536+1:s*1536]
        @test block[1:512] == block[end-511:end]
        observed = fft(block[513:end]);observed ./= observed[2]/(-1)
        @test abs(observed[1]) < 1e-12
        @test observed[layout.pilot_idx] ≈ fill(-1.0+0.0im,128) atol=1e-12
        @test observed[layout.data_idx[889:end]] ≈ ones(ComplexF64,7) atol=1e-12
        expected = ComplexF64[complex(1-2Int(codeword[i]),1-2Int(codeword[i+1]))/sqrt(2)
            for i in (s-1)*1776+1:2:s*1776]
        @test observed[layout.coded_idx] ≈ expected atol=1e-12
    end
    for mode in (:standard,:pfft,:receiver6,:receiver7,:joint_cwz)
        receiver=reference_modem(;mode,production=true)
        recovered,cfo=ReferenceModulations.demodulate(receiver,1926,waveform,25000.0,9600.0)
        @test (recovered .> 0)==payload && cfo==0.0
        trace=only(ReferenceJuna.receiver_trace(receiver))
        @test trace.ofdm_symbols==5 && trace.codewords==1
        @test trace.decoder_calls == (mode in (:receiver6,:joint_cwz) ? 15 : 1)
        @test trace.decoder_valid && trace.decoder_syndrome==0 && trace.crc_valid===true
        @test trace.fallback_used == (mode in (:receiver6,:joint_cwz) && trace.selected_kind === :calibrated_seed)
        @test trace.bp_iterations==8 && 1<=trace.decoder_iterations<=8
    end
end

@testset "frame option validation and default before-encoding behavior" begin
    m = reference_modem()
    for update in ((;frame_ofdm_symbols=-1),(;frame_ofdm_symbols=7),(;frame_crc_bits=8),
                   (;bp_iterations=0),(;bp_iterations=1001),(;ldpc_n=482),
                   (;ldpc_scope=:block))
        invalid=deepcopy(m)
        for (key,value) in pairs(update);setproperty!(invalid,key,value);end
        @test !isvalid(invalid,24000.0,500.0)
        @test_throws ArgumentError ReferenceModulations.modulate(invalid,[true],24000.0,500.0)
    end
    automatic=deepcopy(m);automatic.frame_ofdm_symbols=0
    @test ReferenceModulations.frameblockcount(automatic,500.0) == 6
    before=ReferenceJuna.Modulation(;nc=64,np=16,bw=500/24000,
        ldpc_n=480,ldpc_k=120,ldpc_npc=3,ldpc_scope=:frame,
        pilot_placement=:before_encoding,pilot_ratio=0.0,inner_pilot_ratio=0.8,
        partial_fft_parts=2,partial_fft_nbands=2,frame_duration_s=0.64)
    explicit=deepcopy(before);explicit.frame_ofdm_symbols=4
    bits=Bool[isodd(i) for i in 1:24]
    @test ReferenceModulations.modulate(before,bits,24000.0,500.0) ==
          ReferenceModulations.modulate(explicit,bits,24000.0,500.0)
    @test_throws ArgumentError ReferenceModulations.modulate(m,falses(90),24000.0,500.0)
end

@testset "public receivers share one frame codeword and diagnostic CRC only" begin
    m=reference_modem();payload=Bool[isodd(mod(37i+11,101)) for i in 1:89]
    expected=ReferenceModulations.modulate(m,payload,24000.0,500.0)
    @test length(expected)==500 && all(iszero,expected[401:end])
    for mode in (:standard,:pfft,:receiver6,:receiver7,:joint_cwz)
        modem=reference_modem(;mode)
        @test ReferenceModulations.modulate(modem,payload,24000.0,500.0)==expected
        distorted=copy(expected)
        for (s,gain) in enumerate((1.1+0.2im,0.8-0.3im,1.2+0.1im,0.9+0.4im,0.75-0.2im))
            distorted[(s-1)*80+1:s*80] .*= gain
        end
        for received in (expected,distorted)
            result,cfo=ReferenceModulations.demodulate(modem,length(payload),received,24000.0,500.0)
            @test (result .> 0)==payload && cfo==0.0
            trace=only(ReferenceJuna.receiver_trace(modem))
            @test trace.ofdm_symbols==5 && trace.codewords==1
            @test trace.decoder_calls == (mode in (:receiver6,:joint_cwz) ? 15 : 1)
            @test trace.frame_crc_bits==16 && trace.crc_valid===true
            @test trace.bp_iterations==8 && 1<=trace.decoder_iterations<=8
            @test trace.fallback_used == (mode in (:receiver6,:joint_cwz) && trace.selected_kind === :calibrated_seed)
        end
        # Valid LDPC word with a deliberately wrong CRC: decoded payload must
        # still be returned, with the failed CRC recorded only as a diagnostic.
        code=ReferenceJuna._code(modem);layouts=ReferenceJuna._frame_layouts(modem,500.0)
        framed=ReferenceJuna._frame_crc_append(payload,16);framed[end] ⊻= true
        word=ReferenceJuna._encode(code,ReferenceJuna._build_message(modem,code,framed))
        received=vcat((ReferenceJuna._modulate_block(modem,layout,word) for layout in layouts)...)
        append!(received,zeros(ComplexF64,100))
        result,_=ReferenceModulations.demodulate(modem,89,received,24000.0,500.0)
        @test (result .> 0)==payload
        @test only(ReferenceJuna.receiver_trace(modem)).crc_valid===false
        short=payload[1:17]
        tx=ReferenceModulations.modulate(modem,short,24000.0,500.0)
        recovered,_=ReferenceModulations.demodulate(modem,17,tx,24000.0,500.0)
        @test (recovered .> 0)==short
        @test only(ReferenceJuna.receiver_trace(modem)).crc_valid===true
    end
end

@testset "configured BP cap controls the executed iterations" begin
    m=reference_modem();code=ReferenceJuna._code(m)
    metrics=zeros(code.n);metrics[2]=1.0
    for limit in (1,8,20)
        m.bp_iterations=limit;calls=Ref(0)
        function no_check_messages!(output,input)
            calls[]+=1
            fill!(output,0.0)
        end
        result=ReferenceJuna._bp_decode_impl(m,code,metrics,no_check_messages!)
        @test result.syndrome>0
        @test result.iterations==limit
        @test calls[]==limit*length(code.check_vars)
    end
    m.bp_iterations=0
    @test_throws ArgumentError ReferenceJuna._bp_decode(m,code,metrics)
end
