function _initial_state(problem)
    b=fill(0.5,problem.nbits)
    @inbounds for bit in eachindex(b)
        problem.fixed[bit] && (b[bit]=problem.fixed_bits[bit])
    end
    x=1 .- 2 .* b
    # Same inert parity state as FIX-FAST-FULLC-01: Rebecca never runs DARIA's
    # bit workspace or parity projections, including during initialization.
    parity=Parity.ParityState(Float64[],Float64[],Float64[],Float64[],Float64[],
        Int8[],Float64[],falses(0),0,0,0,0)
    JC.State(copy(problem.C0),b,x,parity,0)
end

struct LikelihoodWorkspace
    raw::Vector{Float64}
    applied::Vector{Float64}
    assigned::BitVector
    symbols::Vector{ComplexF64}
    sufficient::Vector{ComplexF64}
end

function LikelihoodWorkspace(problem)
    n=problem.nbits
    count=maximum(localmap->length(localmap.fixed_symbols),problem.locals;init=0)
    LikelihoodWorkspace(Vector{Float64}(undef,n),Vector{Float64}(undef,n),
        falses(n),Vector{ComplexF64}(undef,count),Vector{ComplexF64}(undef,count))
end

function _channel_llrs!(workspace::LikelihoodWorkspace,problem,state)
    PE._channel_llrs!(workspace.raw,workspace.assigned,workspace.symbols,
        workspace.sufficient,problem,state;variance_weight=1.0)
    PE._applied_likelihoods!(workspace.applied,problem,workspace.raw;
        temperature=1.0,channel_llr_scale=1.0)
end

function _channel_llrs(problem,state)
    raw=PE._channel_llrs(problem,state;variance_weight=1.0)
    PE._applied_likelihoods(problem,raw;temperature=1.0,channel_llr_scale=1.0)
end

function _payload_crc_valid(plan::FramePlan,word)
    n=payload_length(plan)
    crc=UInt16(0xffff)
    @inbounds for position in 1:n
        bit=word[plan.payload_indices[position]]
        feedback=xor(((crc>>15)&0x0001)==0x0001,bit)
        crc<<=1
        feedback && (crc ⊻= UInt16(0x1021))
    end
    @inbounds for offset in 0:15
        expected=((crc>>(15-offset))&0x0001)==0x0001
        word[plan.payload_indices[n+offset+1]]==expected || return false
    end
    true
end

function _certificate(plan::FramePlan,word,
                      syndrome::Integer=RC._syndrome_weight(plan.code,word))
    known_bits_valid=true
    @inbounds for bit in eachindex(plan.fixed)
        if plan.fixed[bit] && word[bit]!=plan.fixed_bits[bit]
            known_bits_valid=false
            break
        end
    end
    crc_valid=_payload_crc_valid(plan,word)
    (;syndrome,known_bits_valid,crc_valid,certificate_valid=syndrome==0&&known_bits_valid&&crc_valid)
end

function _result(observation,algorithm,word,posterior,state,numerical_valid,audit,trace)
    plan=observation.plan;cert=_certificate(plan,word)
    n=payload_length(plan)
    (;algorithm,bits=BitVector(word),payload=BitVector(word[plan.payload_indices[1:n]]),
      decision_values=copy(posterior),
      decision_value_kind=algorithm===:daria ? :bipolar_soft_bit : :a_posteriori_llr,
      posterior_llrs=algorithm===:daria ? nothing : copy(posterior),
      soft_bits=copy(state.b),
      channel_normalized=copy(state.C),
      channel=state.C.*reshape(observation.problem.scales,1,1,:),
      initial_taps=copy(observation.initial_taps),numerical_valid,
      accepted=numerical_valid&&cert.certificate_valid,cert...,audit,trace,state)
end

"""Current robust DARIA SPEED-S2 kernel on the direct single-carrier observation map.

Initialization is a hard decision from the pilot-channel LLRs. Every outer
iteration uses the unchanged majorized bit update, robust channel solve, exact
local parity-polytope projections and scaled-dual update.
"""
function decode_daria(observation::Observation;iterations::Integer=DARIA_ITERATIONS,
                      early_stop::Bool=true,audit_systems::Bool=false)
    p=optimized_problem(observation.problem;parity_graph=observation.plan.iris_graph)
    x=zeros(p.nbits)
    @inbounds for bit in eachindex(x)
        p.fixed[bit] && (x[bit]=PE._fixed_bipolar(p,bit))
    end
    initial_llr=_channel_llrs(p,(;C=p.C0,x))
    b=Vector{Float64}(undef,p.nbits)
    @inbounds for bit in eachindex(b)
        b[bit]=p.fixed[bit] ? p.fixed_bits[bit] : initial_llr[bit]<0
    end
    cache=S2.SolveCache()
    solved=S2.solve(p,p.C0,b;plan=observation.plan.parity_plan,
        config=observation.temporal_config,iterations,
        channel_kkt_tolerance=KKT_TOLERANCE,accept_word=word->_payload_crc_valid(observation.plan,word),
        early_stop_on_accepted=early_stop,cache,audit_systems)
    state=solved.state
    posterior=2 .* (0.5 .- state.b)
    audit=(;outer_iterations=state.steps,channel=S2.cache_record(cache),
        workspace=S2.workspace_record(cache),parity_updates=state.parity.total_updates,
        parity_projections=state.parity.projection_calls,parity_initializations=1,
        message_initializations=0,message_replacements=0,normalized_minsum_iterations=0,
        external_decoder_calls=0,fallback_calls=0,initial_channel_llrs=initial_llr)
    numerical=solved.trace.numerical_status==:passed
    _result(observation,:daria,solved.word,posterior,state,numerical,audit,solved)
end

function _code_feedback!(state,messages,problem)
    for i in eachindex(state.b)
        # Preserve the reference helper's arithmetic and saturation exactly:
        # posterior minus applied channel LLR, clipped before tanh.
        code_llr=clamp(messages.posterior[i]-messages.lch[i],-EXTRINSIC_LLR_CLIP,EXTRINSIC_LLR_CLIP)
        bipolar=problem.fixed[i] ? PE._fixed_bipolar(problem,i) : tanh(code_llr/2)
        state.x[i]=bipolar
        state.b[i]=clamp((1-bipolar)/2,0.0,1.0)
    end
    nothing
end

_same_check_messages(before::PE._EdgeRows,after::PE._EdgeRows) =
    before.offsets==after.offsets && before.data==after.data

"""REBECCA fast-full: exactly two current full-channel solves and at most 3+3
native persistent normalized-min-sum iterations. No DARIA parity/bit updates.
"""
function decode_rebecca_fast_full(observation::Observation;early_stop::Bool=true)
    p=optimized_problem(observation.problem);state=_initial_state(p)
    likelihood_workspace=LikelihoodWorkspace(p)
    cache=S2.SolveCache();steps=NamedTuple[];channel_records=NamedTuple[]
    likelihoods=Vector{Float64}[];channel_states=Array{ComplexF64,3}[]
    message_initializations=0;message_replacements=0
    messages=nothing;feedback=nothing;first_sweeps=0;second_sweeps=0
    retained_before=nothing;retained_after=nothing
    for round in 1:2
        weights=_solve_weights!(p,state,ROBUST_CONFIG)
        channel=S2.channel_update!(p,state,weights.w,cache;
            config=observation.temporal_config,kkt_tolerance=KKT_TOLERANCE)
        channel.stationarity_passed || error("channel solve failed its 1e-10 stationarity check")
        push!(channel_records,channel);push!(channel_states,copy(state.C))
        ell=_channel_llrs!(likelihood_workspace,p,state);push!(likelihoods,copy(ell))
        if round==1
            messages=_rebecca_initialize_messages(p,ell,observation.plan.parity_plan,
                observation.plan.iris_graph)
            message_initializations+=1
        else
            retained_before=PE._EdgeRows(copy(messages.r.data),copy(messages.r.offsets))
            _rebecca_rebase_messages!(messages,p,ell,observation.plan.parity_plan,
                observation.plan.iris_graph)
            retained_after=PE._EdgeRows(copy(messages.r.data),copy(messages.r.offsets))
            message_replacements+=1
            cert=_certificate(observation.plan,messages.bits,messages.syndrome)
            push!(steps,(;round,iteration=0,stage=:after_likelihood_replacement,cert...))
            early_stop && cert.certificate_valid && break
        end
        for iteration in 1:(round==1 ? FIRST_SWEEPS : SECOND_SWEEPS)
            sweep=_rebecca_message_sweep!(messages,p,observation.plan.parity_plan,
                observation.plan.iris_graph)
            round==1 ? (first_sweeps+=1) : (second_sweeps+=1)
            cert=_certificate(observation.plan,messages.bits,messages.syndrome)
            push!(steps,(;round,iteration,stage=:message_iteration,cert...,
                max_message_change=sweep.max_message_change))
            early_stop && cert.certificate_valid && break
        end
        if round==1
            _code_feedback!(state,messages,p)
            feedback=copy(state.b)
        end
    end
    counters=S2.cache_record(cache)
    counters.linear_solves==2 && counters.numeric_factorizations==2 || error("fast-full must perform exactly two channel solves")
    counters.pattern_builds==1 && counters.symbolic_analyses==1 || error("channel cache initialization changed")
    message_initializations==1 && message_replacements==1 || error("message persistence schedule changed")
    _same_check_messages(retained_before,retained_after) || error("check messages changed during likelihood replacement")
    workspace=S2.workspace_record(cache)
    workspace.bit_workspace_builds==0 && state.parity.total_updates==0 || error("Rebecca invoked a DARIA bit/parity block")
    audit=(;full_channel_updates=2,channel_likelihood_passes=2,
        message_initializations,message_replacements,first_sweeps,second_sweeps,
        normalized_minsum_iterations=messages.sweeps,max_message_iterations=6,
        code_extrinsic_refits=1,check_message_retention=1.0,message_damping=1.0,
        normalized_minsum_alpha=NMS_ALPHA,parity_updates=state.parity.total_updates,
        parity_projections=state.parity.projection_calls,channel=counters,workspace,
        external_decoder_calls=0,fallback_calls=0)
    trace=(;steps,channel_records,channel_likelihoods=likelihoods,channel_states,
        feedback,retained_before,retained_after,messages)
    numerical=all(isfinite,state.C)&&all(isfinite,messages.posterior)
    _result(observation,:rebecca_fast_full,messages.bits,messages.posterior,state,numerical,audit,trace)
end

"""Run both receivers on one immutable set of received samples and pilot estimates."""
function compare_receivers(plan::FramePlan,received::AbstractVector;
                           noise_variance=nothing,include_iris::Bool=true)
    before=copy(received)
    observation=prepare_observation(plan,received;noise_variance)
    initial=copy(observation.problem.C0)
    daria=decode_daria(observation)
    rebecca=decode_rebecca_fast_full(observation)
    iris=include_iris ? decode_iris_bp(observation) : nothing
    received==before || error("receiver modified the received samples")
    observation.problem.C0==initial || error("receiver modified the pilot channel reference")
    (;observation,daria,rebecca,iris)
end
