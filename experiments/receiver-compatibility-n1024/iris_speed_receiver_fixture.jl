using Random, SHA

"""Synthetic corrected-waveform fixture built with the existing runner's geometry.

The code, CRC and carrier maps come from the existing ReceiverCore. The native
IRIS runtime must reproduce them before either timing arm is allowed to run.
The generated channel and noise are synthetic, not a canonical Red replay.
The default rate-1/4 fixture retains its original bitwise construction.
"""
function iris_receiver_fixture(core; full=false, code_rate=1//4,
                               inner_pilot_ratio=full ? (code_rate==1//2 ? .1 : .2) : .25,
                               noise=.03, seed=1211)
    code_rate in (1//4,1//2) || throw(ArgumentError("fixture code_rate must be 1//4 or 1//2"))
    nc = full ? 1024 : 256
    code_n = full ? 10200 : 512
    code_k = code_rate==1//2 ? code_n÷2 : code_n÷4
    receiver = core.Modulation(;nc=nc, np=nc÷4, ldpc_scope=:frame,
        frame_ofdm_symbols=full ? 5 : 2, frame_duration_s=1., frame_crc_bits=16,
        ldpc_n=code_n, ldpc_k=code_k,
        ldpc_npc=full ? 14 : 4, ldpc_method=:frame_sparse,
        ldpc_seed=full ? 169616412 : 1211, ldpc_no4cycle=false,
        pilot_placement=:before_encoding, pilot_ratio=0., inner_pilot_ratio,
        baseline_likelihood=:legacy, bp_iterations=8, mode=:standard)
    fs=24000.; fc=24000.
    code=core._code(receiver); layouts=core._frame_layouts(receiver,fs)
    payload_length=core.Modulations.bitspersymbol(receiver)
    rng=MersenneTwister(seed)
    payload=bitrand(rng,payload_length)
    word=core._encode(code,core._build_message(receiver,code,core._frame_crc_append(payload,16)))
    waveform=ComplexF64[]
    for layout in layouts
        symbols=zeros(ComplexF64,nc)
        for (tone,q) in enumerate(layout.coded_idx)
            symbols[q]=complex(core._pm(word[layout.bit_indices[1,tone]]),
                core._pm(word[layout.bit_indices[2,tone]]))/sqrt(2)
        end
        received=zeros(ComplexF64,nc)
        active=falses(nc); active[layout.active].=true
        for k in layout.active, offset in -1:1
            q=k+offset
            1<=q<=nc && active[q] || continue
            coefficient=offset==0 ? (1+.0001k)*cis(.0007k) : .035cis(.02k+offset)
            received[k]+=coefficient*symbols[q]
        end
        received .+= noise .* randn(rng,ComplexF64,nc)
        samples=core.FFTW.ifft(received)
        append!(waveform,@view samples[end-Int(receiver.np)+1:end])
        append!(waveform,samples)
    end
    # The native runner observes only the configured OFDM blocks. Padding
    # retains the exact frame sample boundary accepted by the existing worker.
    resize_to=core._frame_sample_count(receiver,fs)
    append!(waveform,zeros(ComplexF64,resize_to-length(waveform)))
    fixed=falses(code.n); fixed_bits=falses(code.n)
    for position in core._message_pilot_positions(receiver,code.k)
        bit=code.invperm[code.n-code.k+position]
        fixed[bit]=true; fixed_bits[bit]=core._known_inner_bit(receiver,position)
    end
    plan=(;code,layouts,modem=receiver)
    extract=bits -> begin
        values=Vector{Float64}(undef,payload_length)
        core._write_payload_metrics!(values,1,receiver,code,ifelse.(bits,1.,-1.),payload_length)
        BitVector(values .> 0)
    end
    context=(;core,plan,original_receiver=receiver,receiver,fs,fc,payload_length,waveform,
        cache=Dict{Symbol,Any}(),payload_from_word=extract,check_vars=code.check_vars,
        fixed,fixed_bits)
    input_hash=bytes2hex(sha256(reinterpret(UInt8,waveform)))
    (;context,payload,word,input_hash)
end
