module BetheCCCPReceiver

using LinearAlgebra
using JadeJcade
include("bethe_cccp_conditioning.jl")
include("bethe_cccp_coupled.jl")
include("bethe_cccp_physical.jl")
using .BetheCCCPConditioning, .BetheCCCPPhysical
const CB = CoupledBetheCCCP
const RC = JadeJcade.ReceiverCore

export decode_cccp, decode_rebecca, decode_rebecca_fast,
       decode_rebecca_speed_s2, decode_rebecca_kkt_aa,
       decode_rebecca_fast_lbfgs,
       solve_problem, warmup_cccp

function hard_record(problem, conditioned, state, payload_length)
    bits = reconstruct_bits(conditioned,BitVector(state.means .< 0))
    metrics = ifelse.(bits,1.0,-1.0)
    syndrome = RC._syndrome_weight(problem.code,bits)
    known_bits_valid = all(bits[problem.fixed] .== problem.fixed_bits[problem.fixed])
    crc_valid = RC._frame_crc_valid_from_metrics(problem.m,problem.code,metrics,payload_length)
    (; bits,metrics,syndrome,known_bits_valid,crc_valid)
end

function solve_problem(problem,payload_length; deadline=Inf,max_outer=80,observer=nothing,
                       centered_dual::Bool=false,penalty_beta::Real=0.8,
                       belief_solver::Symbol=:newton_cg,
                       belief_inner_limit::Int=80,
                       analytic_warm_sweeps::Int=0,
                       attempt_id::AbstractString="R3-BETHE-CCCP-RED-001")
    isempty(attempt_id) && throw(ArgumentError("nonempty attempt identity required"))
    belief_solver in (:newton_cg,:coordinate_sp,:analytic_sp_newton,
                      :anderson_kkt,:fast_lbfgs) ||
        throw(ArgumentError("invalid REBECCA belief solver"))
    conditioned = condition_checks(problem.code.check_vars,problem.nbits,
        problem.fixed,problem.fixed_bits)
    isempty(conditioned.free_indices) &&
        throw(ArgumentError("receiver experiment requires unknown payload bits"))
    graph = CB.BC.prepare_bethe_cccp(conditioned.checks,length(conditioned.free_indices);
        parity_signs=conditioned.check_signs)
    state = CB.initialize_state(graph;beta=penalty_beta)
    analytic_cache = belief_solver == :analytic_sp_newton ?
        CB.BC.AnalyticSolverCache(graph,state.multipliers) : nothing
    anderson_cache = belief_solver == :anderson_kkt ?
        CB.BC.AndersonKKTWorkspace(graph,state.multipliers) : nothing
    fast_lbfgs_cache = belief_solver == :fast_lbfgs ?
        CB.BC.FastLBFGSWorkspace(graph,state.multipliers) : nothing
    C = copy(problem.C0)
    fixed_x = reconstruct_means(conditioned,zeros(length(conditioned.free_indices)))
    energy = bit_quadratic(problem,C,conditioned.free_indices,fixed_x)
    physical_value = let e=energy; means->bit_energy_value(e,means); end
    initial_objective = CB.objective(state,energy.q,energy.K;
        constant=energy.constant,physical_value)
    value = initial_objective
    records = NamedTuple[]
    status = :outer_limit
    numerical_valid = true
    has_nonuniform_state = false
    last_hard = nothing
    started = time()
    observer === nothing || observer(:initial,(;problem,conditioned,state,C,energy))
    for iteration in 1:max_outer
        if time() >= deadline
            status=:time_limit; numerical_valid=false; break
        end
        before = CB.objective(state,energy.q,energy.K;constant=energy.constant,physical_value)
        observer === nothing || observer(:before_bit,(;iteration,state,C,energy))
        inner_observer = observer === nothing ? nothing :
            (event,data)->observer(:inner,(;iteration,event,data))
        result = CB.step!(state,energy.q,energy.K;constant=energy.constant,
            physical_value,deadline,max_inner=belief_inner_limit,
            gradient_tol=1e-8,feasibility_tol=1e-7,
            observer=inner_observer,centered_dual,inner_solver=belief_solver,
            analytic_cache,anderson_cache,fast_lbfgs_cache,analytic_warm_sweeps)
        observer === nothing || observer(:after_bit,(;iteration,state,C,energy,result))
        if !result.accepted
            push!(records,(; iteration,accepted=false,bit=result,
                channel=nothing,objective_before=before,objective_after=value,
                syndrome=nothing,crc_valid=nothing,elapsed_s=time()-started))
            status=result.status; numerical_valid=false; break
        end
        value = result.objective
        has_nonuniform_state = result.has_nonuniform_state
        x = reconstruct_means(conditioned,state.means)
        channel = channel_step(problem,C,x;deadline)
        if !channel.accepted
            push!(records,(; iteration,accepted=false,bit=result,
                channel=(;accepted=false,status=channel.status,before=channel.before,
                    after=channel.after,step=channel.step,backtracks=channel.backtracks),
                objective_before=before,objective_after=result.objective,
                syndrome=nothing,crc_valid=nothing,elapsed_s=time()-started))
            status=channel.status; numerical_valid=false; break
        end
        C = channel.C
        energy = bit_quadratic(problem,C,conditioned.free_indices,fixed_x)
        physical_value = let e=energy; means->bit_energy_value(e,means); end
        value = CB.objective(state,energy.q,energy.K;constant=energy.constant,physical_value)
        allowance = 1e-10*(1+max(abs(value),abs(before)))
        value <= result.objective+allowance && result.objective <= before+allowance ||
            error("accepted joint step increased the fixed objective")
        # The quadratic decomposition and direct physical objective must agree.
        physical = physical_value_gradient(problem,C,x).value
        represented = physical_value(state.means)
        isapprox(physical,represented;atol=1e-7,rtol=1e-10) ||
            error("physical objective differs from coupled bit objective: $physical versus $represented")
        last_hard = hard_record(problem,conditioned,state,payload_length)
        observer === nothing || observer(:accepted,(;iteration,state,C,energy,hard=last_hard,result))
        push!(records,(;iteration,accepted=true,bit=result,
            channel=(;accepted=true,status=channel.status,before=channel.before,
                after=channel.after,step=channel.step,backtracks=channel.backtracks),
            objective_before=before,objective_after=value,
            syndrome=last_hard.syndrome,crc_valid=last_hard.crc_valid,
            elapsed_s=time()-started))
        if time() >= deadline
            status=:time_limit; numerical_valid=false; break
        end
        if has_nonuniform_state && last_hard.syndrome==0 &&
                last_hard.known_bits_valid && last_hard.crc_valid
            status=:certified_exit; break
        end
    end
    numerical_valid && !has_nonuniform_state && (status=:uniform_initialization)
    usable_output = numerical_valid && has_nonuniform_state &&
        state.accepted_outer > 0 && last_hard !== nothing
    metrics = usable_output ? last_hard.metrics : nothing
    trace = (;attempt_id=String(attempt_id),status,
        usable_output,numerical_valid,has_nonuniform_state,initial_objective,final_objective=value,
        accepted_outer=state.accepted_outer,converged=false,
        stopping_rule="valid hard word or registered budget; not stationary convergence",
        free_bits=length(conditioned.free_indices),fixed_bits=count(conditioned.fixed_mask),
        checks=length(graph.checks),edges=length(graph.edge_bits),
        check_patterns=last(graph.probability_offsets)-1,
        penalty_beta=state.beta,temperature=1.0,outer_limit=max_outer,
        inner_solver=belief_solver,inner_limit=belief_inner_limit,pcg_limit=200,
        analytic_warm_sweeps,
        probability_tolerance=1e-7,
        inner_gradient_tolerance=1e-8,
        physical_likelihood="independent-symbol expected squared error; fixed noise variance",
        covariance_model="independent QPSK symbol beliefs",
        bp_calls=0,minsum_calls=0,decoder_derivative_calls=0,
        multiplier_initializations=1,multiplier_resets=0,records,
        centered_dual,
        cfo_subcarriers=problem.cfo,
        response_rms_change=sqrt(sum(abs2,C-problem.C0)/length(C)))
    syndrome = last_hard===nothing ? -1 : last_hard.syndrome
    known_bits_valid = last_hard!==nothing && last_hard.known_bits_valid
    crc_valid = last_hard!==nothing && last_hard.crc_valid
    observer === nothing || observer(:finished,(;state,C,conditioned,trace))
    (; metrics,usable_output,numerical_valid,status,syndrome,known_bits_valid,crc_valid,
       trace,C,state,conditioned)
end

function decode_cccp(receiver,waveform,payload_length,fc,fs;time_limit=120.0,observer=nothing,
                     centered_dual::Bool=false,penalty_beta::Real=0.8,
                     belief_solver::Symbol=:newton_cg,
                     belief_inner_limit::Int=80,
                     analytic_warm_sweeps::Int=0,
                     attempt_id::AbstractString="R3-BETHE-CCCP-RED-001")
    started = time()
    isfinite(time_limit) && time_limit>0 || throw(ArgumentError("positive time limit required"))
    deadline = started+time_limit
    receiver.mode===:joint_cz && receiver.ldpc_scope===:frame ||
        throw(ArgumentError("CCCP experiment requires frame-scoped joint CZ"))
    receiver.sync && throw(ArgumentError("runner must supply acquired samples"))
    receiver.decoder_feedback_adapter===nothing ||
        throw(ArgumentError("candidate may not use a decoder feedback adapter"))
    isvalid(receiver,fc,fs) || throw(ArgumentError("invalid receiver geometry"))
    received = RC._require_finite_waveform(RC._complex_waveform(waveform))
    payload_length = RC._require_frame_payload(receiver,RC._positive_nbits(payload_length))
    length(received)>=RC._frame_sample_count(receiver,fs) ||
        throw(ArgumentError("received waveform is shorter than configured frame"))
    # Isolate instrumentation and caches from the reference receiver.
    modem = deepcopy(receiver)
    code = RC._code(modem)
    layouts = RC._frame_layouts(modem,fs)
    observations = RC._frame_observations(modem,received,length(layouts))
    audit = RC._SolverDecoderAudit(;strategy=:bethe_cccp)
    modem.decoder_audit=audit
    acquisition = RC._joint_cz_candidate_acquisition(modem,code,layouts,observations,
        RC._joint_cz_problem,nothing)
    zero_index=findfirst(p->iszero(p.cfo),acquisition)
    zero_index===nothing && error("missing zero residual-frequency candidate")
    order=sortperm(acquisition;by=p->(p.pilot_score,abs(p.cfo),p.cfo))
    retained=[zero_index;filter(!=(zero_index),order)[1:min(length(order)-1,
        modem.residual_cfo_keep_count-1)]]
    reference=acquisition[zero_index].pilot_score
    eligible=filter(i->RC._joint_cz_pilot_screen_passes(acquisition[i].pilot_score,
        reference,reference),retained)
    isempty(eligible) && error("no pilot-screened residual-frequency candidate")
    selected=first(sort(eligible;by=i->(acquisition[i].pilot_score,
        abs(acquisition[i].cfo),acquisition[i].cfo)))
    RC._joint_cz_release_unretained_spectra!(acquisition,[selected])
    problem=RC._joint_cz_materialize_candidate(modem,code,layouts,observations,
        RC._joint_cz_problem,acquisition[selected])
    result=solve_problem(problem,payload_length;deadline,observer,centered_dual,
        penalty_beta,belief_solver,belief_inner_limit,analytic_warm_sweeps,attempt_id)
    work=RC._joint_cz_decoder_message_work(audit)
    audit.bp_calls==0 && all(iszero,values(work)) ||
        error("CCCP candidate invoked an audited decoder operation")
    payload = if result.usable_output
        metrics=zeros(payload_length)
        written=RC._write_payload_metrics!(metrics,1,modem,code,result.metrics,payload_length)
        written==payload_length+1 || error("payload reconstruction length")
        BitVector(metrics .> 0)
    else
        nothing
    end
    trace=merge(result.trace,(;decoder_audit=(;bp_calls=audit.bp_calls,work),
        cfo_selection="pilot score before optimization; no decoder-based selection",
        acquisition_candidates=[(;cfo_subcarriers=p.cfo,pilot_score=p.pilot_score,
            selected=i==selected) for (i,p) in enumerate(acquisition)]))
    (;payload,result.usable_output,result.numerical_valid,result.status,result.syndrome,
      result.known_bits_valid,result.crc_valid,trace,cfo=0.0)
end

"""Pure temperature-one Bethe/CCCP receiver used by the frozen REBECCA run."""
function decode_rebecca(receiver,waveform,payload_length,fc,fs;
                         time_limit=120.0,observer=nothing)
    decode_cccp(receiver,waveform,payload_length,fc,fs;time_limit,observer,
        centered_dual=true,penalty_beta=0.0,
        attempt_id="RUN-REBECCA-RED-ANCHOR-01")
end

"""Pure REBECCA with exact analytic sum-product check moments in Newton--PCG."""
function decode_rebecca_fast(receiver,waveform,payload_length,fc,fs;
                              time_limit=120.0,observer=nothing,
                              analytic_inner_limit::Int=80)
    decode_cccp(receiver,waveform,payload_length,fc,fs;time_limit,observer,
        centered_dual=true,penalty_beta=0.0,belief_solver=:analytic_sp_newton,
        belief_inner_limit=analytic_inner_limit,
        attempt_id="R3-REBECCA-ANALYTIC-SP-NEWTON-SPEED-001")
end

"""Exact analytic REBECCA with one coordinate warm-start sweep per bound."""
function decode_rebecca_speed_s2(receiver,waveform,payload_length,fc,fs;
                                 time_limit=120.0,observer=nothing)
    decode_cccp(receiver,waveform,payload_length,fc,fs;time_limit,observer,
        centered_dual=true,penalty_beta=0.0,belief_solver=:analytic_sp_newton,
        belief_inner_limit=80,analytic_warm_sweeps=1,
        attempt_id="R3-REBECCA-ANALYTIC-WARMSTART-SPEED-002")
end

"""Pure exact REBECCA with safeguarded depth-five Anderson KKT solves."""
function decode_rebecca_kkt_aa(receiver,waveform,payload_length,fc,fs;
                               time_limit=120.0,observer=nothing,
                               anderson_inner_limit::Int=80)
    decode_cccp(receiver,waveform,payload_length,fc,fs;time_limit,observer,
        centered_dual=true,penalty_beta=0.0,belief_solver=:anderson_kkt,
        belief_inner_limit=anderson_inner_limit,
        attempt_id="R3-REBECCA-KKT-AA-SPEED-001")
end

"""Pure exact REBECCA with fast-moment, allocation-stable L-BFGS bounds."""
function decode_rebecca_fast_lbfgs(receiver,waveform,payload_length,fc,fs;
                                   time_limit=120.0,observer=nothing,
                                   lbfgs_inner_limit::Int=80)
    decode_cccp(receiver,waveform,payload_length,fc,fs;time_limit,observer,
        centered_dual=true,penalty_beta=0.0,belief_solver=:fast_lbfgs,
        belief_inner_limit=lbfgs_inner_limit,analytic_warm_sweeps=1,
        attempt_id="R3-REBECCA-FAST-LBFGS-SPEED-001")
end

function warmup_cccp(;penalty_beta::Real=0.8,belief_solver::Symbol=:newton_cg,
                     belief_inner_limit::Int=80)
    graph=CB.BC.prepare_bethe_cccp([[1,2,3]],3)
    state=CB.initialize_state(graph;beta=penalty_beta)
    CB.step!(state,[-2.0,-2.0,-2.0],zeros(3,3);deadline=time()+120,
        inner_solver=belief_solver,max_inner=belief_inner_limit)
end

end
