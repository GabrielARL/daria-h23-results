# IRIS retains the frozen JunaCore BP rules: only applied known-bit likelihoods
# are clamped. Check outputs, ordinary posteriors and outgoing messages are not.
# Its likelihood continuation adds a delta to the existing outgoing messages.
mutable struct IrisBPState
    lch::Vector{Float64}
    lpost::Vector{Float64}
    bits::Vector{Bool}
    q::PE._EdgeRows
    r::PE._EdgeRows
    initialized::Bool
    sweeps::Int
    rebases::Int
end

function IrisBPState(plan::FramePlan)
    offsets=copy(plan.parity_plan.parity.offsets)
    edges=plan.parity_plan.parity.edge_count
    IrisBPState(zeros(plan.code.n),zeros(plan.code.n),falses(plan.code.n),
        PE._EdgeRows(zeros(edges),offsets),PE._EdgeRows(zeros(edges),offsets),false,0,0)
end

function _iris_apply_likelihoods!(applied,plan::FramePlan,metrics)
    length(metrics)==length(applied)==plan.code.n ||
        throw(DimensionMismatch("one IRIS metric is required per coded bit"))
    all(isfinite,metrics) || throw(ArgumentError("IRIS metrics must be finite"))
    @inbounds for bit in eachindex(applied)
        applied[bit]=plan.fixed[bit] ? (plan.fixed_bits[bit] ? -20.0 : 20.0) :
            -Float64(metrics[bit])
    end
    applied
end

function _iris_bp_initialize!(messages::IrisBPState,plan::FramePlan,metrics)
    length(metrics)==plan.code.n || throw(DimensionMismatch("IRIS metric length differs"))
    all(isfinite,metrics) || throw(ArgumentError("IRIS metrics must be finite"))
    @inbounds for bit in eachindex(messages.lch)
        messages.lpost[bit]=-Float64(metrics[bit])
        messages.bits[bit]=false
    end
    _iris_apply_likelihoods!(messages.lch,plan,metrics)
    variables=plan.iris_graph.variables
    @inbounds for edge in eachindex(variables)
        messages.q.data[edge]=messages.lch[variables[edge]]
    end
    messages.initialized=true
    messages
end

function _iris_bp_rebase!(messages::IrisBPState,plan::FramePlan,metrics)
    messages.initialized || throw(ArgumentError("IRIS continuation needs initialized messages"))
    _iris_apply_likelihoods!(messages.lpost,plan,metrics)
    _iris_flat_rebase_messages!(messages.q.data,messages.lch,messages.lpost,plan.iris_graph)
    messages.rebases+=1
    messages
end

function _iris_bp_pass!(messages::IrisBPState,plan::FramePlan,metrics;
                        continuation::Bool=false)
    continuation ? _iris_bp_rebase!(messages,plan,metrics) :
        _iris_bp_initialize!(messages,plan,metrics)
    _iris_bp_run_rebased!(messages,plan)
end

function _iris_bp_run_rebased!(messages::IrisBPState,plan::FramePlan)
    _iris_bp_run_rebased!(messages,plan.iris_graph)
end

function _iris_bp_run_rebased!(messages::IrisBPState,graph::IrisBPGraph)
    messages.initialized || throw(ArgumentError("IRIS messages must be initialized before a sweep"))
    iterations=0;syndrome=typemax(Int)
    @inbounds for iteration in 1:8
        iterations=iteration
        _iris_flat_check_update!(messages.r.data,messages.q.data,graph)
        _iris_flat_variable_update!(messages,graph)
        messages.sweeps+=1
        syndrome=_iris_flat_syndrome_weight(graph,messages.bits)
        syndrome==0 && break
    end
    posterior=copy(messages.lpost)
    applied=copy(messages.lch)
    extrinsic=posterior-applied
    (;posterior,applied,extrinsic,lpost_metric=-posterior,
      bits=BitVector(messages.bits),iterations,syndrome,valid=syndrome==0)
end

function _iris_parameters(;feedback_updates::Integer=3)
    0<=feedback_updates<=3 || throw(ArgumentError("IRIS feedback_updates must be in 0:3"))
    (;feedback_updates=Int(feedback_updates),bp_iterations=8,channel_steps=8,
      channel_step_size=.2,maximum_backtracks=16,anchor_weight=4.0,
      smoothness_weight=.2,channel_damping=.5,data_weight_caps=(.25,.5,1.0),
      posterior_clip=20.0,folds=3)
end

function _iris_selected_index(rounds)
    strict=findfirst(record->record.strict,rounds)
    strict===nothing || return strict
    selected=firstindex(rounds)
    for index in (firstindex(rounds)+1):lastindex(rounds)
        rounds[index].syndrome<rounds[selected].syndrome && (selected=index)
    end
    selected
end

function _iris_round_record(observation,round,metrics,pass,responses,fit_traces;
                            channel_change=0.0,llr_change=0.0,data_weight_cap=0.0,
                            useful_data=0,maximum_data_ratio=0.0)
    cert=_certificate(observation.plan,pass.bits,pass.syndrome)
    (;round,metrics,pass...,responses,fit_traces,channel_change,llr_change,
      data_weight_cap,useful_data,maximum_data_ratio,strict=cert.certificate_valid,
      crc_valid=cert.crc_valid,known_bits_valid=cert.known_bits_valid)
end

# A coefficient is associated with source q=k-delay+1. Its representative
# estimate uses the fit holding out q's fold. The complete fold hypotheses
# remain available because likelihood cancellation uses the target's fit.
function _iris_source_fold_channel(observation,responses,data_fold)
    C=zeros(ComplexF64,size(observation.problem.C0))
    @inbounds for block in 1:observation.plan.config.blocks,k in axes(C,2),delay in axes(C,1)
        q=observation.problem.locals[block].neighbor_idx[delay,k]
        q==0 && continue
        fold=data_fold[q];fold==0 && (fold=1)
        C[delay,k,block]=responses[block][fold][delay,k]
    end
    C
end

function _iris_initial_soft(observation::Observation)
    softs=IrisSoftSymbols(observation)
    for block in eachindex(softs),q in 1:observation.plan.config.pilot_symbols
        softs[block].mean[q]=observation.plan.pilot_symbols[block][q]
        softs[block].uncertainty[q]=0.0
        softs[block].pilot[q]=true
    end
    softs
end

function _iris_result_state(observation,responses,data_fold,posterior)
    C=_iris_source_fold_channel(observation,responses,data_fold)
    b=Vector{Float64}(undef,length(posterior))
    x=similar(b)
    @inbounds for bit in eachindex(b)
        x[bit]=tanh(clamp(posterior[bit],-20.0,20.0)/2)
        b[bit]=(1-x[bit])/2
    end
    parity=Parity.ParityState(Float64[],Float64[],Float64[],Float64[],Float64[],
        Int8[],Float64[],falses(0),0,0,0,0)
    JC.State(C,b,x,parity,0)
end

"""IRIS-BP on causal single-carrier samples with persistent 8 + 3×8 BP budget.

Posterior information fits three held-out channel estimates per block;
extrinsic information cancels interference. Known bits clamp applied channel
likelihoods only. The first strict round is selected, otherwise the earliest
round with minimum syndrome. `early_stop=false` runs all requested refits;
each BP call retains the original syndrome-based stopping rule.
"""
function decode_iris_bp(observation::Observation;early_stop::Bool=true,
                        feedback_updates::Integer=3)
    parameters=_iris_parameters(;feedback_updates)
    plan=observation.plan
    kernel=IrisKernelWorkspace(observation;prepare_fits=false)
    messages=IrisBPState(plan)
    interference_soft=_iris_initial_soft(observation)
    responses=iris_initial_responses(observation)
    metrics=iris_channel_metrics!(zeros(plan.code.n),kernel,responses,interference_soft)
    pass=_iris_bp_pass!(messages,plan,metrics)
    rounds=NamedTuple[_iris_round_record(observation,0,metrics,pass,responses,Any[])]
    replacements=NamedTuple[]
    if parameters.feedback_updates>0 && (!early_stop || !rounds[1].strict)
        _iris_prepare_fits!(kernel)
        fit_soft=IrisSoftSymbols(observation)
        information=Vector{Float64}(undef,plan.code.n)
        for update in 1:parameters.feedback_updates
            @inbounds for bit in eachindex(information)
                information[bit]=clamp(pass.posterior[bit],-20.0,20.0)
            end
            iris_soft_symbols!(fit_soft,observation,information)
            @inbounds for bit in eachindex(information)
                information[bit]=clamp(pass.extrinsic[bit],-20.0,20.0)
            end
            iris_soft_symbols!(interference_soft,observation,information)
            fitted=iris_crossfit!(kernel,responses,fit_soft;
                data_weight_cap=parameters.data_weight_caps[update],parameters)
            previous_metrics=metrics
            metrics=iris_channel_metrics!(zeros(plan.code.n),kernel,fitted.responses,interference_soft)
            before_q=copy(messages.q.data);before_r=copy(messages.r.data)
            old_lch=copy(messages.lch)
            _iris_bp_rebase!(messages,plan,metrics)
            push!(replacements,(;round=update,q_before=before_q,q_after=copy(messages.q.data),
                check_before=before_r,check_after=copy(messages.r.data),old_lch,
                new_lch=copy(messages.lch)))
            # Rebase was recorded above; run the same sweeps without doing it twice.
            pass=_iris_bp_run_rebased!(messages,plan)
            push!(rounds,_iris_round_record(observation,update,metrics,pass,fitted.responses,fitted.traces;
                channel_change=fitted.change,llr_change=sqrt(mean(abs2,metrics-previous_metrics)),
                data_weight_cap=parameters.data_weight_caps[update],useful_data=fitted.useful_data,
                maximum_data_ratio=fitted.maximum_data_ratio))
            responses=fitted.responses
            early_stop && rounds[end].strict && break
        end
    end
    selected_index=_iris_selected_index(rounds)
    selected=rounds[selected_index]
    reason=selected.strict ? (selected.round==0 ? :round0_strict : :strict_acceptance) :
        (selected.round==0 ? :round0_minimum_syndrome : :minimum_syndrome_weight)
    state=_iris_result_state(observation,selected.responses,kernel.data_fold,selected.posterior)
    calls=length(rounds);updates=calls-1
    audit=(;feedback_updates=updates,channel_fits=updates*plan.config.blocks*3,
        channel_gradient_steps=sum(t.accepted_steps for r in rounds for block in r.fit_traces for t in block;init=0),
        decoder_calls=calls,decoder_iterations=messages.sweeps,decoder_iteration_budget=calls*8,
        max_decoder_iterations=32,message_initializations=1,message_replacements=messages.rebases,
        normalized_minsum_alpha=.8,check_message_retention=1.0,selected_round=selected.round,
        selected_reason=reason,raw_round=rounds[end].round,external_decoder_calls=0,fallback_calls=0,
        channel_linear_solves=0,parity_updates=0,parity_projections=0)
    calls<=4 && messages.sweeps<=32 && messages.rebases==updates || error("IRIS schedule changed")
    numerical=all(r->all(isfinite,r.posterior) && all(isfinite,r.metrics) &&
        all(C->all(isfinite,C),Iterators.flatten(r.responses)) &&
        all(t->isfinite(t.initial_objective) && isfinite(t.fitted_objective) &&
            isfinite(t.final_objective) && isfinite(t.response_change),
            Iterators.flatten(r.fit_traces)),rounds)
    trace=(;rounds,message_replacements=replacements,messages,parameters,
        selected_index,selected_round=selected.round,selected_reason=reason,raw_round=rounds[end].round)
    result=_result(observation,:iris_bp,selected.bits,selected.posterior,state,numerical,audit,trace)
    normalized=[[copy(C) for C in block] for block in selected.responses]
    physical=[[C.*observation.problem.scales[s] for C in block] for (s,block) in enumerate(selected.responses)]
    (;result...,channel_folds_normalized=normalized,channel_folds=physical,
      channel_representation=:source_fold_coefficients)
end
