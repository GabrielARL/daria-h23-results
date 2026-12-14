using Random, SHA, TOML
"""N2048 synthetic corrected frames for implementation tests only; never a Red input bundle."""
function iris_n2048_fixture(core;pilot="p05",noise=.03,seed=1211)
    expected=CompatibleN2048Fixtures
    haskey(expected.PAYLOAD_BITS,pilot) || throw(ArgumentError("Unknown N2048 pilot"))
    config_path=joinpath(@__DIR__,"configs","n2048-r05-$pilot.toml")
    expected.sha_file(config_path)==expected.CONFIG_SHA[pilot] || error("Configuration hash changed")
    config=TOML.parsefile(config_path);m=config["modem"];campaign=config["campaign"]
    expected.validate_geometry(m,campaign["payload_bits"],pilot)
    nc=m["nc"]
    receiver=core.Modulation(;nc=m["nc"],np=m["np"],bw=m["bw"],dc0=m["dc0"],bpc=m["bpc"],
        ldpc_scope=Symbol(m["ldpc_scope"]),frame_ofdm_symbols=m["frame_ofdm_symbols"],
        frame_duration_s=m["frame_duration_s"],frame_crc_bits=m["frame_crc_bits"],
        ldpc_n=m["ldpc_n"],ldpc_k=m["ldpc_k"],ldpc_npc=m["ldpc_npc"],
        ldpc_method=Symbol(m["ldpc_method"]),ldpc_seed=m["ldpc_seed"],ldpc_no4cycle=m["ldpc_no4cycle"],
        pilot_placement=Symbol(m["pilot_placement"]),pilot_ratio=m["pilot_ratio"],inner_pilot_ratio=m["inner_pilot_ratio"],
        baseline_likelihood=:legacy,bp_iterations=8,mode=:standard)
    fs=Float64(campaign["modem_fs"]);fc=Float64(campaign["modem_fc"])
    code=core._code(receiver); layouts=core._frame_layouts(receiver,fs)
    payload_length=core.Modulations.bitspersymbol(receiver)
    payload_length==expected.PAYLOAD_BITS[pilot] || error("Synthetic payload geometry differs")
    length(layouts)==3 || error("Synthetic frame must have three symbols")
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
