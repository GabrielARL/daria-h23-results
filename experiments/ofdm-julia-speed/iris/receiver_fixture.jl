using Random, SHA
function receiver_fixture(;full=false,noise=.08,seed=1211,likelihood=:legacy)
    R=IRISOFDMReceiverOverlay.Runtime
    m=R.Modulation(nc=full ? 1024 : 256,np=full ? 256 : 64,
        ldpc_scope=:frame,frame_ofdm_symbols=full ? 5 : 2,frame_duration_s=1.,frame_crc_bits=16,
        ldpc_n=full ? 10200 : 512,ldpc_k=full ? 2550 : 128,ldpc_npc=full ? 14 : 4,
        ldpc_method=:frame_sparse,ldpc_seed=full ? 169616412 : 1211,ldpc_no4cycle=false,
        pilot_placement=:before_encoding,pilot_ratio=0.,inner_pilot_ratio=full ? .2 : .25,
        baseline_likelihood=likelihood,bp_iterations=8,mode=:standard)
    code=R._code(m);layouts=R._frame_layouts(m,24000.)
    rng=MersenneTwister(seed)
    payload=bitrand(rng,R.Modulations.bitspersymbol(m))
    framed=R._frame_crc_append(payload,16)
    word=R._encode(code,R._build_message(m,code,framed))
    observations=Matrix{ComplexF64}[]
    for layout in layouts
        n=Int(m.nc);symbols=zeros(ComplexF64,n)
        for (tone,q) in enumerate(layout.coded_idx)
            symbols[q]=complex(R._pm(word[layout.bit_indices[1,tone]]),
                R._pm(word[layout.bit_indices[2,tone]]))/sqrt(2)
        end
        received=zeros(ComplexF64,n)
        geometry=R._ofdm_bp_feedback_ici_geometry(layout,n)
        for k in layout.active,(d,offset) in enumerate(geometry.offsets)
            q=geometry.neighbor_idx[d,k];q==0 && continue
            coefficient=offset==0 ? (1+.0001k)*cis(.0007k) : .035cis(.02k+offset)
            received[k]+=coefficient*symbols[q]
        end
        received .+= noise .* randn(rng,ComplexF64,n)
        push!(observations,reshape(received,1,:))
    end
    input_hash=bytes2hex(sha256(reinterpret(UInt8,vcat(vec.(observations)...))))
    (;m,code,layouts,observations,payload,word,input_hash)
end
