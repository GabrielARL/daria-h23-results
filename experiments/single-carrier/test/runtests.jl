using Test
using Random
using LinearAlgebra
using Statistics
using SparseArrays
using SHA
using TOML
using SingleCarrierReceivers

const SC=SingleCarrierReceivers
const RC=SC.RC
const PE=SC.PE
const S2=SC.S2
const JC=SC.JC
const JR=SC.JR
const JT=SC.JT
BLAS.set_num_threads(1)

function fixture(;noise=Inf)
    plan=prepare(SCConfig(code_n=512,code_k=128,blocks=2,pilot_symbols=8))
    frame=encode(plan,bitrand(MersenneTwister(3),payload_length(plan)))
    h=ComplexF64[.92+.12im,.20-.08im,.07+.04im]
    simulation=simulate(plan,frame,h;snr_db=noise,seed=61)
    plan,frame,simulation,prepare_observation(plan,simulation.samples)
end

# Storage changes are checked against the retained pre-optimization adapter.
include("allocation_regressions.jl")
include("speed_regressions.jl")
include("decode_speed_regressions.jl")
include("message_speed_regressions.jl")
include("channel_decode_speed_regressions.jl")
include("iris_native_bp.jl")
include("iris_regressions.jl")
include("iris_speed_kernels.jl")
include("iris_speed_decoder.jl")
include("iris_speed_fits.jl")
include("rebecca_daria_julia_decoder.jl")
include("rebecca_julia_speed.jl")
include("daria_julia_speed.jl")
include("rebecca_daria_channel_julia_speed.jl")

@testset "Unchanged upstream numerical sources" begin
    @test verify_upstream()
    @test SC.CHANNEL_CONFIG.expected_variance_weight==1
    @test SC.CHANNEL_CONFIG.channel_anchor_weight==4
    @test SC.CHANNEL_CONFIG.channel_smoothness_weight==.2
    @test SC.CHANNEL_CONFIG.beta==.8
    @test SC.CHANNEL_CONFIG.rho==3
    @test SC.ROBUST_CONFIG.delta==.926
    @test SC.DARIA_ITERATIONS==50
    @test (SC.FIRST_SWEEPS,SC.SECOND_SWEEPS,SC.NMS_ALPHA)==(3,3,.8)
    @test SC.EXTRINSIC_LLR_CLIP==50.0
end

@testset "Framing, bit permutation, CRC and direct convolution boundaries" begin
    p,f,s,o=fixture()
    @test length(f.payload)==80
    @test sort(vcat(vec.(p.bit_indices)...))==1:p.code.n
    @test f.codeword[p.fixed]==p.fixed_bits[p.fixed]
    @test RC._syndrome_weight(p.code,f.codeword)==0
    @test RC._frame_crc_valid(f.codeword[p.payload_indices],16)
    @test s.samples==s.clean
    @test all(iszero,reshape(f.samples,p.observations_per_block,:)[p.data_symbols_per_block+1:end,:])
    # Independent convolution on the entire transmitted sequence, including
    # guards. This detects wrap-around and erroneous block-boundary handling.
    h=s.channel[:,1,1];reference=zeros(ComplexF64,length(f.samples))
    for k in eachindex(reference),l in eachindex(h)
        k>=l && (reference[k]+=h[l]*f.samples[k-l+1])
    end
    @test reference≈s.samples atol=1e-14
    nr=p.observations_per_block;n=p.data_symbols_per_block
    @test s.samples[1]≈h[1]*f.symbols[1,1]
    @test s.samples[nr]≈h[end]*f.symbols[end,1]
    @test s.samples[nr+1]≈h[1]*f.symbols[1,2]
    @test o.initial_taps≈repeat(h,1,2) atol=1e-14
    @test all(r->r.training_rank==p.config.taps,o.pilot_records)
    @test all(isfinite,r.training_condition for r in o.pilot_records)
    @test all(o.problem.variances.==p.config.variance_floor)
    _,_,noisy,noisy_observation=fixture(noise=15)
    @test abs(mean(abs2,noisy.noise)/noisy.noise_variance-1)<.25
    @test all(v->v>0,noisy_observation.problem.variances)
    for k in 1:p.config.blocks
        X=p.pilot_designs[k]
        covariance=noisy_observation.pilot_covariances[k]
        sigma2=noisy_observation.pilot_records[k].applied_noise_variance
        @test real(tr(X*covariance*X'))≈p.config.taps*sigma2 atol=1e-12
    end
    @test_throws DimensionMismatch encode(p,f.payload[2:end])
    @test_throws DimensionMismatch prepare_observation(p,s.samples[2:end])
    @test_throws ArgumentError prepare_observation(p,fill(NaN,length(s.samples)))
    @test_throws ArgumentError prepare(SCConfig(taps=52))
    @test_throws ArgumentError prepare(SCConfig(blocks=1))
    @test_throws ArgumentError prepare_observation(p,s.samples;noise_variance=-1)
    mktempdir() do dir
        file=save_samples(joinpath(dir,"samples.csv"),s.samples)
        @test load_samples(file)==s.samples
    end
end

@testset "Time-domain sparse operator, tail rows and adjoints" begin
    p,f,s,o=fixture(noise=18)
    rng=MersenneTwister(12)
    C=copy(o.problem.C0)
    C .+= 0.1 .* (randn(rng,size(C)).+im.*randn(rng,size(C)))
    for block in 1:p.config.blocks
        A=channel_matrix(o,C;block)
        x=randn(rng,p.data_symbols_per_block).+im.*randn(rng,p.data_symbols_per_block)
        z=randn(rng,p.observations_per_block).+im.*randn(rng,p.observations_per_block)
        direct=zeros(ComplexF64,p.observations_per_block)
        for k in eachindex(direct)
            direct[k]=sum(C[l,k,block]*x[k-l+1] for l in 1:p.config.taps if 1<=k-l+1<=length(x))
        end
        @test A*x≈direct atol=1e-12
        @test dot(A*x,z)≈dot(x,A'*z) atol=1e-11
        @test nnz(A)==p.config.taps*p.data_symbols_per_block
        @test count(!iszero,A[1,:])==1
        @test count(!iszero,A[end,:])==1
    end
end

function direct_fit(p,C,x,w)
    total=0.0;nr=size(p.y,1)
    for s in eachindex(p.locals)
        localmap=p.locals[s]
        # Independent QPSK moments directly from the original bit indices.
        symbols=[complex(x[localmap.bit_indices[1,q]],x[localmap.bit_indices[2,q]])/sqrt(2)
                 for q in localmap.data_idx]
        for k in 1:nr
            prediction=0.0+0.0im;uncertainty=0.0
            for l in axes(C,1)
                q=k-l+1;1<=q<=length(symbols) || continue
                prediction+=C[l,k,s]*symbols[q]
                uncertainty+=abs2(C[l,k,s])*(1-abs2(symbols[q]))
            end
            total+=w[(s-1)*nr+k]/p.variances[s]*(abs2(prediction-p.y[k,s])+uncertainty)
        end
    end
    total
end

@testset "Expected residual and bit derivatives against independent time-domain sums" begin
    plan,f,s,o=fixture(noise=18);p=o.problem;rng=MersenneTwister(19)
    state=SC._initial_state(p)
    state.b .= 0.15 .+ 0.7 .* rand(rng,length(state.b));state.b[p.fixed].=p.fixed_bits[p.fixed]
    state.x.=1 .-2 .*state.b
    weights=0.2 .+ 0.8 .* rand(rng,length(p.y))
    energies=JR.observation_energies!(zeros(length(p.y)),p,state.C,state.x,1.0)
    @test dot(weights,energies)≈direct_fit(p,state.C,state.x,weights) rtol=1e-12
    work=JR.bit_workspace(p,state,weights;config=SC.ROBUST_CONFIG)
    analytic=work.q+work.Kx
    eps=1e-6
    for bit in findall(!,p.fixed)[1:17:end]
        left=copy(state.x);right=copy(state.x);left[bit]-=eps;right[bit]+=eps
        numerical=(direct_fit(p,state.C,right,weights)-direct_fit(p,state.C,left,weights))/(2eps)
        @test analytic[bit]≈numerical atol=3e-6 rtol=3e-6
    end
end

function dense_channel_system(o,state,w)
    p=o.problem;L,nr,S=size(state.C)
    positions=[(l,k,s) for s in 1:S for k in 1:nr for l in 1:L if 1<=k-l+1<=o.plan.data_symbols_per_block]
    ids=Dict(pos=>i for (i,pos) in enumerate(positions))
    n=length(ids);M=zeros(ComplexF64,n,n);rhs=zeros(ComplexF64,n)
    symbols=[RC._joint_cz_symbols(localmap,state.x) for localmap in p.locals]
    for s in 1:S,k in 1:nr
        row=[(l,ids[(l,k,s)],symbols[s][k-l+1]) for l in 1:L if haskey(ids,(l,k,s))]
        weight=w[(s-1)*nr+k]/p.variances[s]
        for (l,i,x) in row
            rhs[i]+=weight*conj(x)*p.y[k,s]
            for (other,j,z) in row
                M[i,j]+=weight*conj(x)*z
            end
            M[i,i]+=weight*(1-abs2(x))
        end
    end
    for ((l,k,s),i) in ids
        a=4/p.variances[s];M[i,i]+=a;rhs[i]+=a*p.C0[l,k,s]
        if haskey(ids,(l,k+1,s))
            j=ids[(l,k+1,s)];a=.2/p.variances[s]
            M[i,i]+=a;M[j,j]+=a;M[i,j]-=a;M[j,i]-=a
            d=p.C0[l,k+1,s]-p.C0[l,k,s]
            rhs[i]-=a*d;rhs[j]+=a*d
        end
        if haskey(ids,(l,k,s+1))
            j=ids[(l,k,s+1)];a=o.temporal_config.prior.gain[s];pr=o.temporal_config.prior.precision[s]
            M[i,i]+=pr*abs2(a);M[j,j]+=pr
            M[i,j]-=pr*conj(a);M[j,i]-=pr*a
        end
    end
    M,rhs,positions
end

@testset "Both complex channel derivatives and the coupled sparse solve" begin
    plan=prepare(SCConfig(code_n=128,code_k=48,blocks=2,pilot_symbols=6))
    frame=encode(plan,bitrand(MersenneTwister(3),payload_length(plan)))
    sim=simulate(plan,frame,ComplexF64[.9+.1im,.2-.05im,.05+.02im];snr_db=15)
    o=prepare_observation(plan,sim.samples);p=o.problem
    state=SC._initial_state(p);state.b[.!p.fixed] .= 0.4;state.x.=1 .-2 .*state.b
    w=JR.weights(p,state,SC.ROBUST_CONFIG).w
    M,rhs,positions=dense_channel_system(o,state,w)
    @test M≈M' atol=1e-12
    @test minimum(eigvals(Hermitian(M)))>0
    direct=M\rhs
    cache=S2.SolveCache()
    record=S2.channel_update!(p,state,w,cache;config=o.temporal_config,kkt_tolerance=1e-10)
    native=[state.C[l,k,s] for (l,k,s) in positions]
    @test norm(native-direct)/norm(direct)<1e-11
    @test record.stationarity_passed
    @test norm(M*native-rhs)/norm(rhs)<1e-10
    # Independent complex channel adjoint for the direct sample operator.
    rng=MersenneTwister(8)
    A=zeros(ComplexF64,length(p.y),length(positions))
    for (j,(l,k,s)) in enumerate(positions)
        q=k-l+1;bits=p.locals[s].bit_indices[:,q]
        A[(s-1)*size(p.y,1)+k,j]=complex(state.x[bits[1]],state.x[bits[2]])/sqrt(2)
    end
    z=randn(rng,length(p.y)).+im.*randn(rng,length(p.y))
    c=randn(rng,length(positions)).+im.*randn(rng,length(positions))
    @test dot(A*c,z)≈dot(c,A'*z) atol=1e-11
end

@testset "Channel LLRs against a dense time-domain calculation" begin
    plan,f,s,o=fixture(noise=18);p=o.problem;state=SC._initial_state(p)
    rng=MersenneTwister(3)
    state.b.=rand(rng,length(state.b));state.b[p.fixed].=p.fixed_bits[p.fixed]
    state.x.=1 .-2 .*state.b
    native=PE._channel_llrs(p,state;variance_weight=1.0)
    reference=zeros(p.nbits)
    for s in 1:plan.config.blocks
        A=Matrix(channel_matrix(o,state.C;block=s));ids=plan.bit_indices[s]
        x=[complex(state.x[ids[1,q]],state.x[ids[2,q]])/sqrt(2) for q in 1:plan.data_symbols_per_block]
        u=1 .-abs2.(x)
        for q in eachindex(x)
            other=[j for j in eachindex(x) if j!=q]
            residual=p.y[:,s]-A[:,other]*x[other]
            variance=fill(p.variances[s],length(residual))+abs2.(A[:,other])*u[other]
            zeta=sum(conj.(A[:,q]).*residual./variance)
            reference[ids[1,q]]=2sqrt(2)*real(zeta)
            reference[ids[2,q]]=2sqrt(2)*imag(zeta)
        end
    end
    @test native≈reference atol=1e-11 rtol=1e-12
end

@testset "DARIA exact local projection and directed-message exclusion" begin
    z=zeros(3)
    SC.Parity.project_even!(z,[.1,.1,.8],zeros(Int8,3))
    @test z≈[.3,.3,.6] atol=1e-14
    @test all([z[1]+z[2]-z[3],z[1]-z[2]+z[3],-z[1]+z[2]+z[3],2-sum(z)].>=-1e-14)
    incoming=[20.,.27825792,-4.19232807];out=zeros(3)
    PE._normalized_minsum_check!(out,incoming,.8)
    @test out≈[-.222606336,-3.353862456,.222606336] atol=1e-12
end

# Execute just the two small feedback helpers from the byte-verified upstream
# source. This comparison catches saturation/arithmetic changes in the adapter.
module ReferenceFeedback
const Problem=NamedTuple
const _FIXED_LLR=50.0
end
for (file,name) in [("physical_basis_gaussian_sp.jl","_coded_cavity_llrs!"),
                    ("physical_basis_gaussian_sp_speed.jl","_bipolar_means!")]
    text=read(joinpath(@__DIR__,"..","vendor","reference",file),String)
    expression=match(Regex("(?ms)^function "*name*"\\(.*?^end\\n"),text)
    expression===nothing && error("could not locate locked feedback helper")
    Core.eval(ReferenceFeedback,Meta.parse(expression.match))
end

@testset "Code-only feedback is identical to the current helper, including its 50-LLR clip" begin
    plan,f,s,o=fixture(noise=18);p=o.problem
    state=SC._initial_state(p)
    ell=SC._channel_llrs(p,state)
    messages=PE._initialize_messages_applied(p,ell)
    for i in eachindex(messages.posterior)
        messages.posterior[i]=messages.lch[i]+((i%9)-4)*30
    end
    cavity=zeros(p.nbits);expected=zeros(p.nbits)
    ReferenceFeedback._coded_cavity_llrs!(cavity,messages,p)
    ReferenceFeedback._bipolar_means!(expected,cavity)
    expected[p.fixed].=[PE._fixed_bipolar(p,i) for i in findall(p.fixed)]
    SC._code_feedback!(state,messages,p)
    @test state.x==expected
    @test state.b==clamp.((1 .-expected)./2,0,1)
    @test state.b[p.fixed]==p.fixed_bits[p.fixed]
end

@testset "Two-round schedule, retained messages, deterministic calls and numerical checks" begin
    plan,f,s,o=fixture(noise=15)
    p=o.problem
    before=copy(s.samples);reference=copy(o.problem.C0)
    r=decode_rebecca_fast_full(o;early_stop=false)
    repeated=decode_rebecca_fast_full(o;early_stop=false)
    @test r.bits==repeated.bits
    @test r.channel==repeated.channel
    @test r.audit.full_channel_updates==2
    @test r.audit.first_sweeps==r.audit.second_sweeps==3
    @test r.audit.normalized_minsum_iterations==6
    @test r.audit.message_initializations==r.audit.message_replacements==1
    @test r.audit.parity_updates==r.audit.parity_projections==0
    @test r.audit.workspace.bit_workspace_builds==0
    @test r.trace.retained_before==r.trace.retained_after
    @test r.trace.feedback[plan.fixed]==plan.fixed_bits[plan.fixed]
    @test r.bits[plan.fixed]==plan.fixed_bits[plan.fixed]
    for bit in findall(plan.fixed),(check,edge) in p.code.var_edges[bit]
        @test r.trace.messages.q[check][edge]==20*PE._fixed_bipolar(p,bit)
    end
    @test norm(r.trace.channel_states[2]-r.trace.channel_states[1])>1e-6
    @test r.trace.channel_likelihoods[1]!=r.trace.channel_likelihoods[2]
    @test r.numerical_valid
    d=decode_daria(o;iterations=3,early_stop=false,audit_systems=true)
    @test d.audit.outer_iterations==3
    @test d.audit.parity_updates==3
    @test d.audit.parity_initializations==1
    @test d.audit.normalized_minsum_iterations==0
    @test d.audit.channel.system_audits_passed
    @test d.numerical_valid
    @test d.posterior_llrs===nothing
    @test d.soft_bits[plan.fixed]==plan.fixed_bits[plan.fixed]
    @test all(word->word[plan.fixed]==plan.fixed_bits[plan.fixed],d.trace.hard_word_history)
    @test all(u->u.bit_monotonicity_passed&&u.channel_monotonicity_passed,d.trace.trace.updates)
    @test o.problem.C0==reference
    @test s.samples==before
end

@testset "Noiseless joint recovery, mandatory second solve and CRC rejection" begin
    p,f,s,o=fixture()
    r=decode_rebecca_fast_full(o);d=decode_daria(o)
    for result in [r,d]
        @test result.payload==f.payload
        @test result.bits==f.codeword
        @test result.accepted&&result.crc_valid&&result.known_bits_valid
        @test result.syndrome==0
    end
    @test r.audit.full_channel_updates==2
    @test r.audit.first_sweeps==1
    @test r.audit.second_sweeps==0
    @test d.audit.outer_iterations==1
    # Construct a valid LDPC word with deliberately invalid CRC. Parity alone
    # must never certify it, even though the native encoder accepts the data.
    framed=RC._frame_crc_append(f.payload,16);framed[end]=!framed[end]
    wrong=RC._encode(p.code,RC._build_message(p.modem,p.code,framed))
    cert=SC._certificate(p,wrong)
    @test cert.syndrome==0
    @test cert.known_bits_valid
    @test !cert.crc_valid&&!cert.certificate_valid
end

@testset "Flat and longer single-carrier channels" begin
    for h in [ComplexF64[1+.1im],ComplexF64[1+.1im,.12+.03im,.06-.02im,.02im,.01]]
        plan=prepare(SCConfig(code_n=512,code_k=128,blocks=2,pilot_symbols=12,taps=length(h)))
        frame=encode(plan,bitrand(MersenneTwister(8),payload_length(plan)))
        sim=simulate(plan,frame,h)
        result=compare_receivers(plan,sim.samples)
        @test length(frame.samples)==2*(plan.data_symbols_per_block+length(h)-1)
        for receiver in [result.daria,result.rebecca]
            @test receiver.payload==frame.payload
            @test receiver.bits==frame.codeword
            @test receiver.accepted&&receiver.numerical_valid
        end
    end
end

@testset "Current 10200-bit graph and full-size single-carrier frame" begin
    p=prepare()
    @test p.code.n==10200&&p.code.k==2550
    @test count(p.fixed)==510
    @test payload_length(p)==2024
    @test sum(length,p.code.check_vars)==43350
    ref=TOML.parsefile(joinpath(@__DIR__,"..","provenance","ofdm_p05_reference.toml"))["modem"]
    @test p.config.code_seed==ref["ldpc_seed"]
    @test p.config.code_degree==ref["ldpc_npc"]
    code=RC._create_code(ref["ldpc_k"],ref["ldpc_n"],ref["ldpc_npc"],ref["ldpc_method"],ref["ldpc_seed"],ref["ldpc_no4cycle"])
    @test p.code.H==code.H
    f=encode(p,bitrand(MersenneTwister(4),payload_length(p)))
    sim=simulate(p,f,ComplexF64[.92+.12im,.2-.08im,.07+.04im])
    result=compare_receivers(p,sim.samples)
    for r in [result.daria,result.rebecca]
        @test r.payload==f.payload
        @test r.accepted
        @test r.numerical_valid
    end
end
