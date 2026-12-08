module Receiver6GradientTests
using Test, Random, LinearAlgebra, Statistics, FFTW, JunaCore
const J = JunaCore.Juna
const M = JunaCore.Modulations

@testset "joint_CZ_Receiver selects joint gradient output" begin
    modem=JunaCore.JunaReceiver6.Modulation()
    @test hasproperty(modem,:receiver6_selection)
    @test hasproperty(modem,:receiver6_update_response)
    @test hasproperty(modem,:receiver6_update_bits)
end

@testset "joint_CZ_Receiver gradient implementation exists" begin
    @test hasproperty(JunaCore.JunaReceiver6.Modulation(), :receiver6_algorithm)
    @test isdefined(J, :_receiver6_code_gradient)
end

function fixture(; scope=:frame, placement=:before_encoding, odd=false)
    frame = scope === :frame
    before = placement === :before_encoding
    m = JunaCore.JunaReceiver6.Modulation(;nc=64,np=16,bw=640/24000,bpc=2,
        ldpc_n=before ? (frame ? 240 : 120) : (frame ? 128 : odd ? 63 : 64),
        ldpc_k=before ? (frame ? 60 : 30) : (frame ? 32 : 16),
        ldpc_npc=3,ldpc_method=:frame_sparse,ldpc_scope=scope,
        frame_ofdm_symbols=frame ? 2 : 0,frame_duration_s=.25,
        pilot_placement=placement,pilot_ratio=before ? 0.0 : .25,
        inner_pilot_ratio=before ? .4 : .25,partial_fft_parts=4,
        partial_fft_nbands=1,bp_iterations=12,receiver6_steps=12,
        receiver6_rounds=2,receiver6_cfo_candidates=(0.0,.5),
        receiver6_cfo_keep=2,receiver6_temperatures=(1.0,3.0))
    code = J._code(m)
    layouts = frame ? J._frame_layouts(m,640.0) : [J._layout(m,640.0)]
    payload = rand(Xoshiro(601),Bool,M.bitspersymbol(m))
    tx = M.modulate(m,payload,24000.0,640.0)
    observations = J._frame_observations(m,tx,length(layouts))
    (;m,code,layouts,payload,tx,observations)
end

@testset "Code polynomial derivatives and confident wrong bits" begin
    checks = [[1,2,3],[2,4],[1,4]]
    x = [.4,-.7,.2,.9]
    fixed = falses(4)
    loss(v) = J._receiver6_code_gradient(v,checks,fixed,2.0,.2).loss
    actual = J._receiver6_code_gradient(x,checks,fixed,2.0,.2)
    for i in eachindex(x)
        plus,minus = copy(x),copy(x)
        plus[i] += 1e-6; minus[i] -= 1e-6
        @test (loss(plus)-loss(minus))/2e-6 ≈ actual.gradient[i] atol=1e-8
    end
    @test J._receiver6_code_gradient(ones(4),checks,fixed,2.0,.2).loss == 0
    # Three known zero bits constrain the confidently wrong fourth bit.
    # The direct box gradient remains nonzero at x=-1, unlike tanh logits.
    x = [1.0,1.0,1.0,-1.0]
    fixed = Bool[1,1,1,0]
    first = J._receiver6_code_gradient(x,[[1,2,3,4]],fixed,2.0,.2)
    @test first.gradient[4] < -1
    @test all(iszero,first.gradient[fixed])
    for iteration in 1:20
        g = J._receiver6_code_gradient(x,[[1,2,3,4]],fixed,2.0,.2)
        x .= clamp.(x-.2g.gradient,-1,1)
    end
    @test x[4] > .9
    @test x[fixed] == ones(3)
    @test_throws ArgumentError J._receiver6_code_gradient([NaN],[[1]],falses(1),1,.2)
end

@testset "Joint physical and code derivatives" begin
    f = fixture()
    problem = J._receiver6_problem(f.m,f.code,f.layouts,f.observations)
    rng = Xoshiro(606)
    state = (C=problem.C0+.07randn(rng,ComplexF64,size(problem.C0)),
             x=.4randn(rng,f.code.n))
    # Raise only this fixture's noise variance to avoid differencing huge
    # noiseless residuals. Production variances remain estimated from pilots.
    problem = merge(problem,(;variances=fill(.7,length(f.layouts))))
    result = J._receiver6_objective_gradient(problem,state)
    for bit in unique([1,2,7,29,50,findfirst(problem.fixed),findlast(.!problem.fixed)])
        plus,minus = copy(state.x),copy(state.x)
        plus[bit] += 1e-6; minus[bit] -= 1e-6
        finite = (J._receiver6_objective_gradient(problem,(C=state.C,x=plus)).loss-
                  J._receiver6_objective_gradient(problem,(C=state.C,x=minus)).loss)/2e-6
        @test finite ≈ result.gradient.x[bit] atol=2e-8 rtol=1e-5
    end
    for symbol in eachindex(f.layouts), k in (1,2,8,32,33,63,64), d in 1:3, direction in (1,im)
        plus,minus = copy(state.C),copy(state.C)
        plus[d,k,symbol] += 1e-6direction; minus[d,k,symbol] -= 1e-6direction
        finite = (J._receiver6_objective_gradient(problem,(C=plus,x=state.x)).loss-
                  J._receiver6_objective_gradient(problem,(C=minus,x=state.x)).loss)/2e-6
        expected = 2real(conj(result.gradient.C[d,k,symbol])*direction)
        @test finite ≈ expected atol=2e-8 rtol=1e-5
    end
    fitted = J._receiver6_solve(problem,state)
    @test fitted.trace.accepted_steps > 0
    @test all(diff(fitted.trace.objective_history) .< 0)
    @test fitted.state.x[problem.fixed] == J._pm.(problem.fixed_bits[problem.fixed])
    @test all(abs.(fitted.state.x) .<= 1)
    @test norm(fitted.state.C-state.C) > 0
    @test norm(fitted.state.x-state.x) > 0
end

@testset "Calibrated diagonal likelihood, scaling, and prior exclusion" begin
    for scope in (:block,:frame), placement in (:before_encoding,:outer_comb)
        f = fixture(;scope,placement,odd=scope===:block && placement===:outer_comb)
        rng = Xoshiro(609)
        noisy = [y+.9randn(rng,ComplexF64,size(y)) for y in f.observations]
        p = J._receiver6_problem(f.m,f.code,f.layouts,noisy)
        state = (C=copy(p.C0),x=.5randn(rng,f.code.n))
        direct = J._receiver6_channel_llrs(p,state)
        baseline = J._baseline_likelihood_metrics(f.m,f.code,f.layouts,noisy,:standard)
        @test clamp.(direct,-20,20) ≈ -baseline.metrics atol=1e-9 rtol=1e-9
        # Changing only a target's soft bits cannot change its frozen-channel message.
        altered = copy(state.x); altered[1:2] .= -1
        @test J._receiver6_channel_llrs(p,(C=state.C,x=altered))[1:2] == direct[1:2]
        scaled = J._receiver6_problem(f.m,f.code,f.layouts,[3.2exp(.4im).*y for y in noisy])
        @test J._receiver6_channel_llrs(scaled,(C=scaled.C0,x=state.x)) ≈ direct atol=2e-9 rtol=2e-9
        pass = J._receiver6_decoder_pass(f.m,f.code,100direct)
        @test pass.extrinsic ≈ pass.posterior-pass.applied
        @test all(abs.(pass.applied) .<= 20)
        @test pass.applied == f.m.bp_scratch.lch
    end
    # Nonzero ICI: the target must also be excluded from interference variance.
    f=fixture();p=J._receiver6_problem(f.m,f.code,f.layouts,f.observations)
    p=merge(p,(;variances=fill(.5,length(p.locals))))
    C=copy(p.C0);C[1,:,:].=.1+.2im;C[3,:,:].=.07-.1im
    x=fill(.3,f.code.n);bit=findfirst(.!p.fixed)
    a=J._receiver6_channel_llrs(p,(;C,x))
    x[bit]=-.9
    b=J._receiver6_channel_llrs(p,(;C,x))
    @test a[bit] ≈ b[bit] atol=1e-12
end

@testset "Public joint_CZ_Receiver, residual CFO, and historical option" begin
    @test JunaCore.JunaReceiver6.Modulation().receiver6_algorithm === :joint_gradient
    @test M.refinement_objective(JunaCore.JunaReceiver6.Modulation()) === :joint_calibrated_response_code_bits
    for scope in (:block,:frame), placement in (:before_encoding,:outer_comb)
        f=fixture(;scope,placement)
        standard=deepcopy(f.m);standard.mode=:standard;standard.baseline_likelihood=:legacy
        @test M.modulate(standard,f.payload,24000.0,640.0)==f.tx
        @test M.signallength(f.m,length(f.payload),24000.0,640.0)==length(f.tx)
        metrics,_=M.demodulate(f.m,length(f.payload),f.tx,24000.0,640.0)
        @test (metrics .> 0)==f.payload
        shifted = f.tx .* cis.(2pi*.5 .* (0:length(f.tx)-1)./64)
        metrics,_=M.demodulate(f.m,length(f.payload),shifted,24000.0,640.0)
        @test (metrics .> 0)==f.payload
        trace=only(J.receiver_trace(f.m))
        @test trace.receiver6_algorithm === :joint_gradient
        @test trace.selected_kind === :joint_gradient
        @test trace.parameter_updates === :joint_gradient_descent
        @test !trace.fallback_used
        @test trace.selected_cfo_subcarriers == .5
        @test trace.decoder_calls > 1
        @test trace.gradient_rounds == 8
        @test trace.bp_input === :conditional_channel_llrs
        selected=trace.candidates[trace.selected_candidate]
        @test selected.admissible
        @test selected.score <= trace.reference_score+1e-12
        @test selected.pilot_score <= trace.reference_pilot_score+1e-12
        @test all(t.extrinsic_identity_error == 0 for t in trace.rounds)
        @test all(t.final_objective <= t.initial_objective for t in trace.rounds)
        @test all(length(t.step_sizes)==t.accepted_steps && all(t.step_sizes .> 0) for t in trace.rounds)
        @test all(all(t.directional_derivatives .<= 1e-14) for t in trace.rounds)
        legacy=deepcopy(f.m);legacy.receiver6_algorithm=:calibrated_standard
        reference=deepcopy(legacy);reference.mode=:standard;reference.baseline_likelihood=:pilot_variance
        noise=f.tx+.45randn(Xoshiro(620),ComplexF64,length(f.tx))
        a,_=M.demodulate(legacy,length(f.payload),noise,24000.0,640.0)
        b,_=M.demodulate(reference,length(f.payload),noise,24000.0,640.0)
        @test a==b
        @test legacy.bp_scratch.lch==reference.bp_scratch.lch
        @test_throws ArgumentError M.demodulate(f.m,0,f.tx,24000.0,640.0)
        @test_throws ArgumentError M.demodulate(f.m,length(f.payload),f.tx[1:end-1],24000.0,640.0)
        bad=copy(f.tx);bad[1]=NaN
        @test_throws ArgumentError M.demodulate(f.m,length(f.payload),bad,24000.0,640.0)
    end
    f=fixture()
    for (field,value) in ((:receiver6_algorithm,:unknown),(:receiver6_steps,-1),
        (:receiver6_step_size,NaN),(:receiver6_rounds,0),(:receiver6_parity_weight,-1.),
        (:receiver6_binary_weight,Inf),(:receiver6_channel_anchor,0.),
        (:receiver6_channel_smoothness,-1.),(:receiver6_feedback_damping,1.1),
        (:receiver6_cfo_candidates,(.5,)),(:receiver6_cfo_candidates,(0.,NaN)),
        (:receiver6_cfo_keep,4),(:receiver6_temperatures,(0.,)),(:receiver6_temperatures,()))
        m=deepcopy(f.m);setproperty!(m,field,value)
        @test !isvalid(m,24000.0,640.0)
    end
end

@testset "A smaller syndrome cannot override worse received-data evidence" begin
    reference=(;score=3.45,pilot_score=.7,known_bits_valid=true,syndrome=200)
    # This reproduces the candidate-selection failure without payload labels.
    wrong_cfo=(;score=3.7,pilot_score=.85,known_bits_valid=true,syndrome=0)
    wrong_word=(;score=3.55,pilot_score=.7,known_bits_valid=true,syndrome=0)
    better=(;score=3.44,pilot_score=.69,known_bits_valid=true,syndrome=0)
    @test !J._receiver6_candidate_admissible(wrong_cfo,reference)
    @test !J._receiver6_candidate_admissible(wrong_word,reference)
    @test !J._receiver6_candidate_admissible(merge(better,(;pilot_score=.8)),reference)
    @test J._receiver6_candidate_admissible(better,reference)
    @test J._receiver6_candidate_admissible(reference,reference)
    @test !J._receiver6_candidate_admissible(merge(better,(;known_bits_valid=false)),reference)
    for value in (NaN,Inf,-Inf)
        @test !J._receiver6_candidate_admissible(merge(better,(;score=value)),reference)
        @test !J._receiver6_candidate_admissible(merge(better,(;pilot_score=value)),reference)
    end
    @test isdefined(J,:_receiver6_prefer_candidate)
    if isdefined(J,:_receiver6_prefer_candidate)
        # A failed known-bit decision in the seed must not let another
        # ineligible word bypass the frozen pilot and likelihood guard.
        failed_seed=merge(reference,(;known_bits_valid=false,admissible=false))
        for rejected in (wrong_cfo,wrong_word)
            candidate=merge(rejected,(;admissible=false))
            @test !J._receiver6_prefer_candidate(candidate,failed_seed)
        end
        accepted=merge(better,(;admissible=true))
        @test J._receiver6_prefer_candidate(accepted,failed_seed)
        @test !J._receiver6_prefer_candidate(failed_seed,accepted)
        @test !J._receiver6_prefer_candidate(accepted,accepted)
        @test J._receiver6_prefer_candidate(accepted,merge(reference,(;admissible=true)))
    end
end

@testset "Joint descent and matched frozen-parameter controls" begin
    f=fixture();p=J._receiver6_problem(f.m,f.code,f.layouts,f.observations)
    p=merge(p,(;variances=fill(.7,length(f.layouts))))
    rng=Xoshiro(625)
    state=(C=p.C0+.05randn(rng,ComplexF64,size(p.C0)),x=.4randn(rng,f.code.n))
    g=J._receiver6_objective_gradient(p,state).gradient
    altered_x=state.x+.1randn(rng,f.code.n)
    altered_C=state.C+.02randn(rng,ComplexF64,size(state.C))
    @test norm(J._receiver6_objective_gradient(p,(C=state.C,x=altered_x)).gradient.C-g.C)>1e-6
    @test norm(J._receiver6_objective_gradient(p,(C=altered_C,x=state.x)).gradient.x-g.x)>1e-6
    f.m.receiver6_steps=0
    disabled=J._receiver6_solve(p,state)
    @test disabled.trace.accepted_steps==0
    @test disabled.trace.bit_rms_change==disabled.trace.response_change==0
    @test disabled.trace.initial_constraint_rms_change>0
    f.m.receiver6_steps=1
    start=disabled.state
    gradient=J._receiver6_objective_gradient(p,start).gradient
    direction=J._receiver6_directions(p,start,gradient)
    fitted=J._receiver6_solve(p,start)
    @test fitted.trace.accepted_steps==1
    step=only(fitted.trace.step_sizes)
    expected_x=clamp.(start.x+step*direction.x,-1,1)
    expected_x[p.fixed].=J._pm.(p.fixed_bits[p.fixed])
    @test fitted.state.C ≈ start.C+step*direction.C
    @test fitted.state.x ≈ expected_x
    @test only(fitted.trace.directional_derivatives)<0
    @test fitted.trace.response_change>0 && fitted.trace.bit_rms_change>0
    f.m.receiver6_update_bits=false
    response_only=J._receiver6_solve(p,start)
    @test response_only.trace.bit_rms_change==0 && response_only.trace.response_change>0
    f.m.receiver6_update_bits=true;f.m.receiver6_update_response=false
    bits_only=J._receiver6_solve(p,start)
    @test bits_only.trace.response_change==0 && bits_only.trace.bit_rms_change>0
    f.m.receiver6_update_bits=false
    @test !isvalid(f.m,24000.0,640.0)
end

@testset "Gradient codewords can improve code consistency at higher data cost" begin
    seed=(;kind=:calibrated_seed,score=3.4,pilot_score=.7,known_bits_valid=true,syndrome=200)
    corrected=(;kind=:joint_gradient,score=3.5,pilot_score=.7,known_bits_valid=true,syndrome=0)
    @test !J._receiver6_gradient_admissible(seed,seed)
    @test J._receiver6_gradient_admissible(corrected,seed)
    @test !J._receiver6_gradient_admissible(merge(corrected,(;pilot_score=.8)),seed)
    @test !J._receiver6_gradient_admissible(merge(corrected,(;score=NaN)),seed)
    a=merge(corrected,(;admissible=true))
    b=merge(corrected,(;score=3.45,syndrome=20,admissible=true))
    @test J._receiver6_gradient_prefer_candidate(a,b)
    @test !J._receiver6_gradient_prefer_candidate(merge(a,(;admissible=false)),b)
    @test !J._receiver6_gradient_prefer_candidate(a,a)
    @test !J._receiver6_candidate_admissible(corrected,seed) # explicit old guard
end
end
