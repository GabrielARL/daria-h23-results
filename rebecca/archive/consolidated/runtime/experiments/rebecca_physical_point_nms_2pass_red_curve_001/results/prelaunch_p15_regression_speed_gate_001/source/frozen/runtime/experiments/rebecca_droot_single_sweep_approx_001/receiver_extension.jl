module DRootSingleSweepApproxReceiver

using LinearAlgebra
using SHA
using JadeJcade

include("droot_single_sweep_approx.jl")
const DA = DRootSingleSweepApprox
const Conditioning = DA.Conditioning
const RC = JadeJcade.ReceiverCore

export decode_droot_single_sweep_approx

const ATTEMPT_ID = DA.ATTEMPT_ID
const OUTER_LIMIT = 80

function compact_update(result)
    channel = result.channel===nothing ? nothing :
        (;accepted=result.channel.accepted,status=result.channel.status,
          before=result.channel.before,after=result.channel.after,
          step=result.channel.step,backtracks=result.channel.backtracks,
          slope=result.channel.slope)
    (;completed=result.completed,status=result.status,sweep=result.sweep,channel,
      outer_update=result.outer_update)
end

function hard_record!(bits,metrics,problem,conditioned,state,payload_length)
    copyto!(bits,conditioned.fixed_bits)
    @inbounds for free in eachindex(conditioned.free_indices)
        bits[conditioned.free_indices[free]]=state.means[free]<0
    end
    @inbounds for bit in eachindex(bits)
        metrics[bit]=bits[bit] ? 1.0 : -1.0
    end
    syndrome = RC._syndrome_weight(problem.code,bits)
    known_bits_valid = all(bits[problem.fixed] .== problem.fixed_bits[problem.fixed])
    crc_valid = RC._frame_crc_valid_from_metrics(problem.m,problem.code,
        metrics,payload_length)
    (;bits,metrics,syndrome,known_bits_valid,crc_valid)
end

function solve_problem(problem,payload_length;deadline=Inf,observer=nothing)
    conditioned = Conditioning.condition_checks(problem.code.check_vars,
        problem.nbits,problem.fixed,problem.fixed_bits)
    isempty(conditioned.free_indices) &&
        throw(ArgumentError("receiver experiment requires unknown payload bits"))
    workspace = DA.initialize_droot_joint_workspace(problem,conditioned)
    hard_bits=copy(conditioned.fixed_bits)
    hard_metrics=zeros(Float64,problem.nbits)
    records = NamedTuple[]
    status = :outer_limit
    numerical_valid = true
    has_nonuniform_state = false
    last_hard = nothing
    started = time()
    observer === nothing || observer(:initial,(;problem,conditioned,workspace))
    for iteration in 1:OUTER_LIMIT
        if time() >= deadline
            status=:time_limit
            numerical_valid=false
            break
        end
        observer === nothing || observer(:before_update,(;iteration,workspace))
        result = DA.droot_joint_outer_update!(workspace,problem;deadline)
        observer === nothing || observer(:after_update,(;iteration,workspace,result))
        recorded = compact_update(result)
        if !result.completed
            push!(records,(;iteration,accepted=false,update=recorded,
                syndrome=nothing,known_bits_valid=nothing,crc_valid=nothing,
                elapsed_s=time()-started))
            status=result.status
            numerical_valid=false
            break
        end
        if time() >= deadline
            push!(records,(;iteration,accepted=false,update=recorded,
                syndrome=nothing,known_bits_valid=nothing,crc_valid=nothing,
                elapsed_s=time()-started))
            status=:time_limit
            numerical_valid=false
            break
        end
        has_nonuniform_state = maximum(abs,workspace.sweep.means)>1e-12
        last_hard = hard_record!(hard_bits,hard_metrics,problem,conditioned,
            workspace.sweep,payload_length)
        push!(records,(;iteration,accepted=true,update=recorded,
            syndrome=last_hard.syndrome,
            known_bits_valid=last_hard.known_bits_valid,
            crc_valid=last_hard.crc_valid,elapsed_s=time()-started))
        observer === nothing || observer(:accepted,
            (;iteration,workspace,hard=last_hard,result))
        if has_nonuniform_state && last_hard.syndrome==0 &&
           last_hard.known_bits_valid && last_hard.crc_valid
            status=:certified_exit
            break
        end
    end
    numerical_valid && !has_nonuniform_state && (status=:uniform_initialization)
    usable_output = numerical_valid && has_nonuniform_state &&
        workspace.outer_updates>0 && last_hard!==nothing
    metrics = usable_output ? last_hard.metrics : nothing
    multiplier_bytes = reinterpret(UInt8,workspace.sweep.multipliers)
    trace = (;attempt_id=ATTEMPT_ID,status,usable_output,numerical_valid,
        has_nonuniform_state,accepted_outer=workspace.outer_updates,
        converged=false,
        stopping_rule="nonuniform syndrome/known-bit/CRC certificate or frozen 80-update cap",
        free_bits=length(conditioned.free_indices),
        fixed_bits=count(conditioned.fixed_mask),
        checks=length(workspace.sweep.graph.checks),
        edges=length(workspace.sweep.graph.edge_bits),
        outer_limit=OUTER_LIMIT,sweeps_per_outer=1,channel_steps_per_outer=1,
        update_operator=:droot_single_sweep_approx,
        exact_inner_consistency_required=false,
        monotone_bethe_bound_required=false,
        post_sweep_residual_passes=0,
        physical_likelihood=
            "independent-symbol expected squared error; fixed noise variance",
        covariance_model="independent QPSK symbol beliefs",
        bp_calls=0,minsum_calls=0,decoder_derivative_calls=0,
        fallback_outputs=0,
        multiplier_initializations=workspace.sweep.multiplier_initializations,
        multiplier_resets=workspace.sweep.multiplier_resets,
        records,cfo_subcarriers=problem.cfo,
        response_rms_change=sqrt(sum(abs2,workspace.C-problem.C0)/length(workspace.C)),
        final_multiplier_sha256=bytes2hex(SHA.sha256(multiplier_bytes)),
        final_multiplier_norm=norm(workspace.sweep.multipliers))
    syndrome=last_hard===nothing ? -1 : last_hard.syndrome
    known_bits_valid=last_hard!==nothing && last_hard.known_bits_valid
    crc_valid=last_hard!==nothing && last_hard.crc_valid
    observer === nothing || observer(:finished,(;workspace,conditioned,trace))
    (;metrics,usable_output,numerical_valid,status,syndrome,known_bits_valid,
      crc_valid,trace,C=workspace.C,state=workspace.sweep,conditioned)
end

function decode_droot_single_sweep_approx(receiver,waveform,payload_length,fc,fs;
                                          time_limit=120.0,observer=nothing)
    started=time()
    isfinite(time_limit) && time_limit>0 ||
        throw(ArgumentError("positive time limit required"))
    deadline=started+time_limit
    receiver.mode===:joint_cz && receiver.ldpc_scope===:frame ||
        throw(ArgumentError("candidate requires frame-scoped joint CZ"))
    receiver.sync && throw(ArgumentError("runner must supply acquired samples"))
    receiver.decoder_feedback_adapter===nothing ||
        throw(ArgumentError("candidate may not use a decoder feedback adapter"))
    isvalid(receiver,fc,fs) || throw(ArgumentError("invalid receiver geometry"))
    received=RC._require_finite_waveform(RC._complex_waveform(waveform))
    payload_length=RC._require_frame_payload(receiver,
        RC._positive_nbits(payload_length))
    length(received)>=RC._frame_sample_count(receiver,fs) ||
        throw(ArgumentError("received waveform is shorter than configured frame"))
    modem=deepcopy(receiver)
    code=RC._code(modem)
    layouts=RC._frame_layouts(modem,fs)
    observations=RC._frame_observations(modem,received,length(layouts))
    audit=RC._SolverDecoderAudit(;strategy=:bethe_cccp)
    modem.decoder_audit=audit
    acquisition=RC._joint_cz_candidate_acquisition(modem,code,layouts,
        observations,RC._joint_cz_problem,nothing)
    zero_index=findfirst(p->iszero(p.cfo),acquisition)
    zero_index===nothing && error("missing zero residual-frequency candidate")
    order=sortperm(acquisition;by=p->(p.pilot_score,abs(p.cfo),p.cfo))
    retained=[zero_index;filter(!=(zero_index),order)[1:min(length(order)-1,
        modem.residual_cfo_keep_count-1)]]
    reference=acquisition[zero_index].pilot_score
    eligible=filter(i->RC._joint_cz_pilot_screen_passes(
        acquisition[i].pilot_score,reference,reference),retained)
    isempty(eligible) && error("no pilot-screened residual-frequency candidate")
    selected=first(sort(eligible;by=i->(acquisition[i].pilot_score,
        abs(acquisition[i].cfo),acquisition[i].cfo)))
    RC._joint_cz_release_unretained_spectra!(acquisition,[selected])
    problem=RC._joint_cz_materialize_candidate(modem,code,layouts,observations,
        RC._joint_cz_problem,acquisition[selected])
    result=solve_problem(problem,payload_length;deadline,observer)
    work=RC._joint_cz_decoder_message_work(audit)
    audit.bp_calls==0 && all(iszero,values(work)) ||
        error("candidate invoked an audited decoder operation")
    payload=if result.usable_output
        metrics=zeros(payload_length)
        written=RC._write_payload_metrics!(metrics,1,modem,code,result.metrics,
            payload_length)
        written==payload_length+1 || error("payload reconstruction length")
        BitVector(metrics .> 0)
    else
        nothing
    end
    trace=merge(result.trace,(;decoder_audit=(;bp_calls=audit.bp_calls,work),
        cfo_selection="pilot score before optimization; no decoder-based selection",
        acquisition_candidates=[(;cfo_subcarriers=p.cfo,
            pilot_score=p.pilot_score,selected=i==selected)
            for (i,p) in enumerate(acquisition)]))
    (;payload,result.usable_output,result.numerical_valid,result.status,
      result.syndrome,result.known_bits_valid,result.crc_valid,trace,cfo=0.0,
      final_multipliers=copy(result.state.multipliers))
end

end # module

