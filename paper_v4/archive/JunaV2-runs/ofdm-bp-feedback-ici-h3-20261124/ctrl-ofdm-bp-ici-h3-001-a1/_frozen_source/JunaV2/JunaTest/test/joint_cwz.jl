module JointCWZTests
using Test, Random, LinearAlgebra, Statistics, FFTW, JunaCore
const J = JunaCore.Juna
const M = JunaCore.Modulations

@testset "joint CWZ public constructor" begin
    @test isdefined(JunaCore, :JunaJointCWZ)
end

function fixture(;scope=:frame, parts=4)
    frame = scope === :frame
    m = JunaCore.JunaJointCWZ.Modulation(; nc=64,np=16,bw=640/24000,
        ldpc_n=frame ? 240 : 120,ldpc_k=frame ? 60 : 30,ldpc_npc=3,
        ldpc_method=:frame_sparse,ldpc_scope=scope,frame_ofdm_symbols=frame ? 2 : 0,
        frame_duration_s=.25,pilot_placement=:before_encoding,pilot_ratio=0.0,
        inner_pilot_ratio=.8,partial_fft_parts=parts,partial_fft_nbands=1,
        bp_iterations=12,receiver6_steps=8,receiver6_rounds=2,
        receiver6_cfo_candidates=(0.0,.5),receiver6_cfo_keep=2,
        receiver6_temperatures=(1.0,3.0))
    code=J._code(m)
    layouts=frame ? J._frame_layouts(m,640.0) : [J._layout(m,640.0)]
    bits=rand(Xoshiro(615),Bool,M.bitspersymbol(m))
    tx=M.modulate(m,bits,24000.0,640.0)
    observations=J._frame_observations(m,tx,length(layouts))
    (;m,code,layouts,bits,tx,observations)
end

@testset "C, W and z derivatives and simultaneous descent" begin
    f=fixture(); rng=Xoshiro(616)
    p=J._cwz_problem(f.m,f.code,f.layouts,f.observations;cfo=.5)
    p=merge(p,(;variances=fill(.7,length(f.layouts))))
    state=(C=p.C0+.07randn(rng,ComplexF64,size(p.C0)),
           x=.4randn(rng,f.code.n),theta=.15randn(rng,4,length(f.layouts)))
    state.theta[1,:].=0
    evaluate(s)=J._cwz_objective_gradient(p,s)
    g=evaluate(state).gradient
    for bit in (1,7,29,findfirst(p.fixed),findlast(.!p.fixed))
        plus,minus=copy(state.x),copy(state.x)
        plus[bit]+=1e-6;minus[bit]-=1e-6
        fd=(evaluate(merge(state,(;x=plus))).loss-evaluate(merge(state,(;x=minus))).loss)/2e-6
        @test fd ≈ g.x[bit] atol=2e-8 rtol=1e-5
    end
    for symbol in 1:2,k in (1,2,8,32,33,63,64),d in 1:3,direction in (1,im)
        plus,minus=copy(state.C),copy(state.C)
        plus[d,k,symbol]+=1e-6direction;minus[d,k,symbol]-=1e-6direction
        fd=(evaluate(merge(state,(;C=plus))).loss-evaluate(merge(state,(;C=minus))).loss)/2e-6
        @test fd ≈ 2real(conj(g.C[d,k,symbol])*direction) atol=2e-8 rtol=1e-5
    end
    for symbol in 1:2,part in 1:4
        plus,minus=copy(state.theta),copy(state.theta)
        plus[part,symbol]+=1e-6;minus[part,symbol]-=1e-6
        fd=(evaluate(merge(state,(;theta=plus))).loss-evaluate(merge(state,(;theta=minus))).loss)/2e-6
        @test fd ≈ g.theta[part,symbol] atol=2e-8 rtol=1e-5
    end
    @test norm(evaluate(merge(state,(;theta=2state.theta))).gradient.C-g.C)>1e-6
    @test norm(evaluate(merge(state,(;x=.5state.x))).gradient.theta-g.theta)>1e-6
    @test norm(evaluate(merge(state,(;C=.8state.C))).gradient.x-g.x)>1e-6
    solved=J._cwz_solve(p,state)
    @test solved.trace.accepted_steps>0
    @test all(diff(solved.trace.objective_history).<0)
    @test all(solved.trace.directional_derivatives.<0)
    @test solved.trace.response_change>0
    @test solved.trace.bit_rms_change>0
    @test solved.trace.weight_phase_change>0
    @test J._cwz_channel_llrs(p,solved.state) != J._receiver6_channel_llrs(p,solved.state)
    @test all(iszero,solved.state.theta[1,:])
    @test solved.state.x[p.fixed]==J._pm.(p.fixed_bits[p.fixed])
    @test_throws DimensionMismatch evaluate(merge(state,(;theta=zeros(3,2))))
    bad=copy(state.theta);bad[2,1]=NaN
    @test_throws ArgumentError evaluate(merge(state,(;theta=bad)))

    # PFFT phase multiplication is a unitary time-sample operation, including
    # inactive FFT bins. Compare against independent time-domain construction.
    y=J._cwz_observation(p,state.theta)
    for symbol in 1:2
        full=J._sum_branches(f.observations[symbol])
        times=((symbol-1)*J._blocklen(f.m)+Int(f.m.np)).+(0:63)
        t=ifft(full).*cis.(-2pi*.5 .*times./64)
        for part in 1:4
            lo,hi=J._part_bounds(64,4,part)
            t[lo:hi].*=cis(state.theta[part,symbol])
        end
        @test y[:,symbol] ≈ fft(t)/p.scales[symbol] atol=1e-12
        @test sum(abs2,y[:,symbol]) ≈ sum(abs2,p.y[:,symbol]) atol=1e-10
    end
end

@testset "Known phase distortion and inactive carrier energy" begin
    f=fixture(); m=f.m
    m.receiver6_steps=150; m.cwz_phase_anchor=1e-8
    clean=J._cwz_problem(m,f.code,f.layouts,f.observations)
    x=Float64.(ifelse.(rand(Xoshiro(920),Bool,f.code.n),1.0,-1.0))
    x[clean.fixed].=J._pm.(clean.fixed_bits[clean.fixed])
    phi=[0.0 0.0; .45 -.6; -.7 .4; .3 -.2]
    observations=Matrix{ComplexF64}[]
    for symbol in 1:2
        s=J._receiver6_symbols(clean.locals[symbol],x)
        samples=ifft(clean.C0[2,:,symbol].*s.*clean.scales[symbol])
        for part in 1:4
            lo,hi=J._part_bounds(64,4,part)
            samples[lo:hi].*=cis(phi[part,symbol])
        end
        push!(observations,J._branch_observations(m,vcat(zeros(ComplexF64,16),samples)))
    end
    p=J._cwz_problem(m,f.code,f.layouts,observations)
    truth=copy(clean.C0)
    for symbol in 1:2
        truth[:,:,symbol].*=clean.scales[symbol]/p.scales[symbol]
    end
    p=merge(p,(;C0=truth,variances=fill(.7,2)))
    state=(C=copy(truth),x,theta=zeros(4,2))
    m.receiver6_update_response=false; m.receiver6_update_bits=false
    @test isvalid(m,24000.0,640.0)
    fitted=J._cwz_solve(p,state)
    @test fitted.state.C==truth && fitted.state.x==x
    @test maximum(abs,fitted.state.theta+phi)<1e-5
    @test fitted.trace.final_objective<fitted.trace.initial_objective
    # A zero prediction has phase-invariant physical residual energy. This
    # fails if the loss omits energy that W moves into inactive FFT bins.
    zeroC=zero(truth)
    probe=merge(state,(;C=zeroC,theta=phi))
    first=J._cwz_objective_gradient(p,merge(state,(;C=zeroC)))
    changed=J._cwz_objective_gradient(p,probe)
    @test first.terms.physical+first.terms.null_carriers ≈
          changed.terms.physical+changed.terms.null_carriers atol=1e-12
    @test changed.gradient.theta ≈ (2m.cwz_phase_anchor/6).*phi atol=1e-12
end

@testset "Unity weights preserve CZ and the public waveform" begin
    for scope in (:block,:frame),parts in (1,4)
        f=fixture(;scope,parts)
        @test isvalid(f.m,24000.0,640.0)
        cz=deepcopy(f.m);cz.mode=:receiver6
        @test M.modulate(cz,f.bits,24000.0,640.0)==f.tx
        @test M.signallength(f.m,length(f.bits),24000.0,640.0)==length(f.tx)
        @test M.bitspersymbol(cz)==M.bitspersymbol(f.m)
        clean,cfo=M.demodulate(f.m,length(f.bits),f.tx,24000.0,640.0)
        @test (clean.>0)==f.bits
        @test isfinite(cfo)
        # Nontrivial distortion catches a silent mode substitution and pins
        # frozen-W equality on metrics, rather than just easy hard decisions.
        rx=f.tx.*cis.(.007 .*eachindex(f.tx))+.025randn(Xoshiro(617),ComplexF64,length(f.tx))
        expected=M.demodulate(cz,length(f.bits),rx,24000.0,640.0)
        cztrace=deepcopy(J.receiver_trace(cz))
        f.m.cwz_update_weights=false
        actual=M.demodulate(f.m,length(f.bits),rx,24000.0,640.0)
        @test actual==expected
        for (baseline,frozen) in zip(cztrace,J.receiver_trace(f.m))
            @test baseline.selected_candidate==frozen.selected_candidate
            @test baseline.selected_channel_llr_rms_change==frozen.selected_channel_llr_rms_change
            @test [c.score for c in baseline.candidates]==[c.score for c in frozen.candidates]
        end
        f.m.cwz_update_weights=true
        fitted=M.demodulate(f.m,length(f.bits),rx,24000.0,640.0)
        @test all(isfinite,first(fitted))
        trace=first(J.receiver_trace(f.m))
        @test trace.mode===:joint_cwz
        @test !trace.fallback_used
        if parts==1
            @test fitted==expected
        else
            @test any(t.weight_phase_change>0 for t in trace.rounds)
            # Public outputs are signed hard decisions, so successful
            # decodes can agree despite different channel likelihoods.
            @test trace.parameter_updates===:joint_CWZ_gradient_descent
        end
        @test_throws ArgumentError M.demodulate(f.m,length(f.bits),rx[1:end-1],24000.0,640.0)
        f.m.cwz_phase_anchor=-1
        @test !isvalid(f.m,24000.0,640.0)
    end
end
end
