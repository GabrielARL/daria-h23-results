"""Single-carrier complex baseband, one sample per QPSK symbol after synchronization.

The default code and payload partition reproduce the current p05 frame: 10200
coded bits, 2550 message bits, 510 known bits and a 16-bit CRC. `taps` causal
FIR coefficients are allowed to vary with received symbol position, preserving
the full coefficient freedom of the current channel kernel.
"""
Base.@kwdef struct SCConfig
    code_n::Int = 10_200
    code_k::Int = 2_550
    code_degree::Int = 14
    code_seed::Int = 169_616_412
    blocks::Int = 5
    pilot_symbols::Int = 51
    taps::Int = 3
    pilot_permutation_seed::Int = 91_001
    variance_floor::Float64 = 1e-8
end

function _validate(c::SCConfig)
    0 < c.code_k < c.code_n || throw(ArgumentError("require 0 < code_k < code_n"))
    c.blocks >= 2 || throw(ArgumentError("at least two blocks are required by the current coupled temporal channel solver"))
    c.code_n % (2*c.blocks) == 0 ||
        throw(ArgumentError("code_n must divide into complete QPSK symbols per block"))
    c.taps > 0 || throw(ArgumentError("taps must be positive"))
    c.pilot_symbols >= c.taps + 2 ||
        throw(ArgumentError("pilot prefix must have at least taps+2 QPSK symbols"))
    2*c.blocks*c.pilot_symbols + 16 < c.code_k ||
        throw(ArgumentError("known bits and CRC must leave at least one payload bit"))
    c.pilot_symbols < c.code_n ÷ (2*c.blocks) ||
        throw(ArgumentError("pilot prefix must leave data symbols in each block"))
    0 < c.code_degree <= c.code_n-c.code_k ||
        throw(ArgumentError("invalid LDPC message-column degree"))
    isfinite(c.variance_floor) && c.variance_floor > 0 ||
        throw(ArgumentError("variance_floor must be positive and finite"))
    c
end

struct FramePlan
    config::SCConfig
    modem::RC.Modulation
    code::RC._Code
    parity_plan::JC.Plan
    iris_graph::IrisBPGraphStorage
    fixed::BitVector
    fixed_bits::BitVector
    payload_indices::Vector{Int}
    bit_indices::Vector{Matrix{Int}}
    pilot_designs::Vector{Matrix{ComplexF64}}
    pilot_symbols::Vector{Vector{ComplexF64}}
    data_symbols_per_block::Int
    observations_per_block::Int
end

payload_length(plan::FramePlan) = length(plan.payload_indices)-16

function prepare(config::SCConfig=SCConfig())
    c=_validate(config)
    known=2*c.blocks*c.pilot_symbols
    m=RC.Modulation(ldpc_n=c.code_n, ldpc_k=c.code_k, ldpc_npc=c.code_degree,
        ldpc_method=:frame_sparse, ldpc_seed=c.code_seed, ldpc_no4cycle=true,
        ldpc_scope=:frame, frame_crc_bits=16, pilot_placement=:before_encoding,
        inner_pilot_ratio=known/c.code_k, pilot_ratio=0.0, sync=false)
    code=RC._code(m)
    fixed=falses(code.n);fixed_bits=falses(code.n)
    for p in 1:known
        bit=code.invperm[code.n-code.k+p]
        fixed[bit]=true;fixed_bits[bit]=RC._known_inner_bit(m,p)
    end
    payload_indices=[code.invperm[code.n-code.k+p] for p in known+1:code.k]
    # Same known bits, new time ordering. A deterministic permutation gives
    # the training sequence varied QPSK points instead of a constant sequence.
    pilots=shuffle(MersenneTwister(c.pilot_permutation_seed),findall(fixed))
    other=findall(!,fixed)
    n=c.code_n ÷ (2*c.blocks);nr=n+c.taps-1
    maps=Matrix{Int}[];designs=Matrix{ComplexF64}[];symbols=Vector{ComplexF64}[]
    for s in 1:c.blocks
        ids=Matrix{Int}(undef,2,n)
        ids[:,1:c.pilot_symbols].=reshape(pilots[(s-1)*2*c.pilot_symbols+1:s*2*c.pilot_symbols],2,:)
        perblock=2*(n-c.pilot_symbols)
        ids[:,c.pilot_symbols+1:end].=reshape(other[(s-1)*perblock+1:s*perblock],2,:)
        p=[complex(RC._pm(fixed_bits[ids[1,q]]),RC._pm(fixed_bits[ids[2,q]]))/sqrt(2)
           for q in 1:c.pilot_symbols]
        X=zeros(ComplexF64,c.pilot_symbols,c.taps)
        for k in axes(X,1),l in axes(X,2)
            q=k-l+1;q>=1 && (X[k,l]=p[q])
        end
        rank(X)==c.taps || throw(ArgumentError("training sequence is rank deficient; change pilot_permutation_seed or increase its length"))
        push!(maps,ids);push!(designs,X);push!(symbols,p)
    end
    sort(vcat(vec.(maps)...))==collect(1:c.code_n) || error("coded-bit mapping is not a permutation")
    # Check incidence is fixed by the code. Only replicas and duals belong to
    # a decode; retain the read-only incidence plan across frames.
    parity_plan=JC.prepare(code.check_vars,code.n)
    FramePlan(c,m,code,parity_plan,IrisBPGraph(parity_plan),fixed,fixed_bits,
        payload_indices,maps,designs,symbols,n,nr)
end

struct TransmittedFrame
    samples::Vector{ComplexF64}
    symbols::Matrix{ComplexF64}
    codeword::BitVector
    payload::BitVector
end

function encode(plan::FramePlan,payload::AbstractVector{Bool})
    length(payload)==payload_length(plan) || throw(DimensionMismatch("payload length must be $(payload_length(plan))"))
    framed=RC._frame_crc_append(payload,16)
    message=RC._build_message(plan.modem,plan.code,framed)
    word=BitVector(RC._encode(plan.code,message))
    RC._syndrome_weight(plan.code,word)==0 || error("encoder returned a non-codeword")
    n=plan.data_symbols_per_block;nr=plan.observations_per_block
    symbols=Matrix{ComplexF64}(undef,n,plan.config.blocks)
    samples=zeros(ComplexF64,nr,plan.config.blocks)
    for s in 1:plan.config.blocks,q in 1:n
        ids=plan.bit_indices[s]
        symbols[q,s]=complex(RC._pm(word[ids[1,q]]),RC._pm(word[ids[2,q]]))/sqrt(2)
        samples[q,s]=symbols[q,s]
    end
    # The final taps-1 samples of every block are zero guards. No cyclic
    # extension, carrier grid, FFT or IFFT is used.
    TransmittedFrame(vec(samples),symbols,word,BitVector(payload))
end

function _channel_tensor(plan::FramePlan,h)
    L=plan.config.taps;nr=plan.observations_per_block;S=plan.config.blocks
    out=zeros(ComplexF64,L,nr,S)
    if h isa AbstractVector
        length(h)==L || throw(DimensionMismatch("one tap per delay required"))
        out.=reshape(h,L,1,1)
    elseif h isa AbstractMatrix
        size(h)==(L,S) || throw(DimensionMismatch("channel matrix must have taps x blocks entries"))
        out.=reshape(h,L,1,S)
    else
        size(h)==size(out) || throw(DimensionMismatch("channel tensor must have taps x received-symbols x blocks entries"))
        out.=h
    end
    all(isfinite,out) || throw(ArgumentError("channel coefficients must be finite"))
    out
end

"""Direct causal convolution, including the observed channel tail in zero guards.

`h` is a tap vector, taps-by-blocks matrix or taps-by-position-by-block tensor.
The noise variance is E|noise|², per complex symbol-rate sample.
"""
function simulate(plan::FramePlan,frame::TransmittedFrame,h;
                  snr_db::Real=Inf,seed::Integer=2026)
    H=_channel_tensor(plan,h)
    n=plan.data_symbols_per_block;nr=plan.observations_per_block;S=plan.config.blocks
    size(frame.symbols)==(n,S) || throw(DimensionMismatch("transmitted frame belongs to another geometry"))
    clean=zeros(ComplexF64,nr,S)
    for s in 1:S,k in 1:nr,l in 1:plan.config.taps
        q=k-l+1
        1<=q<=n && (clean[k,s]+=H[l,k,s]*frame.symbols[q,s])
    end
    (isfinite(snr_db)||snr_db==Inf) || throw(ArgumentError("snr_db must be finite or +Inf"))
    power=mean(abs2,clean)
    power>0 || throw(ArgumentError("zero received signal energy"))
    variance=snr_db==Inf ? 0.0 : power*10.0^(-Float64(snr_db)/10)
    isfinite(variance) || throw(ArgumentError("nonfinite noise variance"))
    rng=MersenneTwister(seed)
    noise=sqrt(variance/2).*(randn(rng,size(clean)).+im.*randn(rng,size(clean)))
    (;samples=vec(clean+noise),clean=vec(clean),noise=vec(noise),noise_variance=variance,
      channel=H,snr_db=Float64(snr_db),noise_seed=Int(seed))
end
