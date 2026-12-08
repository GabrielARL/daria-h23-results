module RebeccaFastMomentReceiver

using LinearAlgebra
using SHA
using JadeJcade

include(joinpath(@__DIR__,"..","jade_red12","bethe_cccp_receiver.jl"))
const BR = BetheCCCPReceiver
const CB = BR.CB
const BC = CB.BC
const RC = BR.RC

Base.include(BC,joinpath(@__DIR__,"..","jade_awgn",
                         "bethe_cccp_analytic_flat_kernels.jl"))
Base.include(BC,joinpath(@__DIR__,"..","jade_awgn",
                         "bethe_cccp_flat_schwarz_preconditioner.jl"))
Base.include(BC,joinpath(@__DIR__,"..","jade_awgn",
                         "bethe_cccp_fast_moment_newton.jl"))
Base.include(BC,joinpath(@__DIR__,"..","jade_awgn",
                         "bethe_cccp_fast_moment_newton_bound.jl"))

export decode_rebecca_fast_moment

const ATTEMPT_ID = "R3-REBECCA-FAST-MOMENT-RECEIVER-001"

function fast_step!(state::CB.CoupledState,q,K;constant::Real=0.0,
                    deadline::Real=Inf,max_inner::Int=80,
                    gradient_tol::Float64=1e-8,
                    feasibility_tol::Float64=1e-7,physical_value=nothing,
                    observer=nothing,centered_dual::Bool=true,
                    fast_moment_cache)
    CB.validate_energy(q,K,state.graph.n,constant)
    0 <= max_inner <= 80 || throw(ArgumentError("inner budget must be in 0:80"))
    isfinite(gradient_tol) && gradient_tol > 0 &&
        isfinite(feasibility_tol) && feasibility_tol > 0 && !isnan(deadline) ||
        throw(ArgumentError("invalid coupled solver tolerances"))
    graph,beta = state.graph,state.beta
    diagonal = Float64.(vec(sum(abs,K;dims=2)))
    all(isfinite,diagonal) || throw(ArgumentError("coupled curvature overflow"))
    base_field = -Float64.(q) .+
        graph.degrees .* (state.log_probabilities[:,1]-
                          state.log_probabilities[:,2]) ./ 2
    beta == 0 || (base_field .+=
        beta .* (1 .- 2 .* exp.(state.log_probabilities[:,2])) ./ 2)
    base_field .+= diagonal .* state.means .- K*state.means
    all(isfinite,base_field) || throw(ArgumentError("nonfinite coupled tangent"))

    prior_value = CB.objective(state,q,K;constant,physical_value)
    old_bound = CB.state_bound(state.bit_probabilities,
        state.check_probabilities,state.means,state,q,K,diagonal,constant;
        physical_value)
    lambda = copy(state.multipliers)
    workspace = BC.DualWorkspace(graph;bit_diagonal=diagonal)
    dual_reference = centered_dual ? ifelse.(state.means .< 0,-1.0,1.0) : nothing
    dual_evaluator = centered_dual ?
        BC.centered_dual_evaluator(graph,dual_reference) :
        BC.dual_value_gradient!

    function evaluate(w)
        bits = hcat(exp.(w.log_plus),exp.(w.log_minus))
        checks = BC.pattern_beliefs(w.probabilities,graph)
        diag = BC.belief_diagnostics(bits,checks,graph)
        value = CB.state_objective(bits,checks,w.means,graph,beta,q,K,
                                   constant;physical_value)
        bound = CB.state_bound(bits,checks,w.means,state,q,K,diagonal,
                               constant;physical_value)
        guard = BC.outer_acceptance(diag,value,bound,old_bound,prior_value,
                                    feasibility_tol)
        (;bits,checks,diag,value,bound,guard)
    end
    accept_candidate = w -> begin
        candidate = evaluate(w)
        candidate.guard.feasible && candidate.guard.decreases
    end

    inner = BC.fast_moment_newton_bound!(lambda,base_field,graph,workspace;
        max_inner,history=10,gradient_tol,deadline,accept_candidate,
        acceptance_gradient_limit=2feasibility_tol,dual_evaluator,
        analytic_reference=dual_reference,fast_moment_cache,
        warm_coordinate_sweeps=1)
    gradient = zeros(length(lambda))
    materialized = hasproperty(inner,:materialized_at_lambda) &&
        inner.materialized_at_lambda
    if materialized
        copyto!(gradient,inner.final_gradient)
    else
        dual_evaluator(gradient,lambda,base_field,graph,workspace)
    end
    trial = evaluate(workspace)
    eligible = inner.status in (:converged,:sufficient_decrease,:iteration_limit)
    within_time = time() < deadline
    accepted = eligible && trial.guard.feasible && trial.guard.decreases && within_time
    status = !within_time ? :time_limit : !eligible ? inner.status :
        !trial.guard.feasible ? :infeasible :
        !trial.guard.decreases ? :nonmonotone : :accepted
    mean_change = maximum(abs,workspace.means-state.means)
    has_nonuniform_state = maximum(abs,workspace.means) > 1e-12
    syndrome = has_nonuniform_state ?
        BC.syndrome_weight(workspace.means .< 0,graph) : -1
    observer === nothing || observer(:inner_finished,
        (;state,lambda,base_field,diagonal,workspace,inner,trial))
    if accepted
        state.bit_probabilities = trial.bits
        state.check_probabilities = trial.checks
        state.log_probabilities = hcat(workspace.log_plus,workspace.log_minus)
        state.means = copy(workspace.means)
        state.multipliers = lambda
        state.accepted_outer += 1
    end
    (;accepted,status,objective=trial.value,prior_objective=prior_value,
      upper_bound=trial.bound,prior_upper_bound=old_bound,
      residual=trial.diag.residual,
      normalization_error=trial.diag.normalization_error,
      min_probability=trial.diag.min_probability,
      max_probability=trial.diag.max_probability,mean_change,
      has_nonuniform_state,syndrome,
      gradient_norm=maximum(abs,gradient),inner_status=inner.status,
      inner_iterations=inner.iterations,dual_evaluations=inner.evaluations,
      cg_iterations=inner.cg_iterations,hessian_products=inner.hessian_products,
      inner_solver=:fast_moment_newton,coordinate_sweeps=0,
      coordinate_root_iterations=0,coordinate_check_messages=0,
      warm_coordinate_sweeps=inner.warm_coordinate_sweeps,
      warm_coordinate_root_iterations=inner.warm_coordinate_root_iterations,
      warm_coordinate_check_messages=inner.warm_coordinate_check_messages,
      analytic_evaluations=inner.analytic_evaluations,
      pattern_evaluations=inner.pattern_evaluations+(materialized ? 0 : 1),
      analytic_check_messages=inner.analytic_check_messages,
      analytic_hessian_builds=inner.analytic_hessian_builds,
      fast_moment_safe_checks=inner.fast_moment_safe_checks,
      fast_moment_fallback_checks=inner.fast_moment_fallback_checks,
      line_search_backtracks=inner.line_search_backtracks,
      accepted_outer=state.accepted_outer,bp_calls=0,minsum_calls=0,
      decoder_derivative_calls=0,fallback_outputs=0)
end

function solve_problem(problem,payload_length;deadline=Inf,max_outer=80,
                       observer=nothing)
    conditioned = BR.condition_checks(problem.code.check_vars,problem.nbits,
        problem.fixed,problem.fixed_bits)
    isempty(conditioned.free_indices) &&
        throw(ArgumentError("receiver experiment requires unknown payload bits"))
    graph = BC.prepare_bethe_cccp(conditioned.checks,
        length(conditioned.free_indices);parity_signs=conditioned.check_signs)
    state = CB.initialize_state(graph;beta=0.0)
    fast_moment_cache = BC.FastMomentNewtonBoundWorkspace(graph)
    C = copy(problem.C0)
    fixed_x = BR.reconstruct_means(conditioned,
        zeros(length(conditioned.free_indices)))
    energy = BR.bit_quadratic(problem,C,conditioned.free_indices,fixed_x)
    physical_value = let e=energy; means->BR.bit_energy_value(e,means); end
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
        before = CB.objective(state,energy.q,energy.K;
                              constant=energy.constant,physical_value)
        observer === nothing || observer(:before_bit,(;iteration,state,C,energy))
        inner_observer = observer === nothing ? nothing :
            (event,data)->observer(:inner,(;iteration,event,data))
        result = fast_step!(state,energy.q,energy.K;
            constant=energy.constant,physical_value,deadline,max_inner=80,
            gradient_tol=1e-8,feasibility_tol=1e-7,
            observer=inner_observer,centered_dual=true,fast_moment_cache)
        observer === nothing || observer(:after_bit,
            (;iteration,state,C,energy,result))
        if !result.accepted
            push!(records,(;iteration,accepted=false,bit=result,channel=nothing,
                objective_before=before,objective_after=value,syndrome=nothing,
                crc_valid=nothing,elapsed_s=time()-started))
            status=result.status; numerical_valid=false; break
        end
        value = result.objective
        has_nonuniform_state = result.has_nonuniform_state
        x = BR.reconstruct_means(conditioned,state.means)
        channel = BR.channel_step(problem,C,x;deadline)
        if !channel.accepted
            push!(records,(;iteration,accepted=false,bit=result,
                channel=(;accepted=false,status=channel.status,
                    before=channel.before,after=channel.after,step=channel.step,
                    backtracks=channel.backtracks),objective_before=before,
                objective_after=result.objective,syndrome=nothing,
                crc_valid=nothing,elapsed_s=time()-started))
            status=channel.status; numerical_valid=false; break
        end
        C = channel.C
        energy = BR.bit_quadratic(problem,C,conditioned.free_indices,fixed_x)
        physical_value = let e=energy; means->BR.bit_energy_value(e,means); end
        value = CB.objective(state,energy.q,energy.K;
                             constant=energy.constant,physical_value)
        allowance = 1e-10*(1+max(abs(value),abs(before)))
        value <= result.objective+allowance &&
            result.objective <= before+allowance ||
            error("accepted joint step increased the fixed objective")
        physical = BR.physical_value_gradient(problem,C,x).value
        represented = physical_value(state.means)
        isapprox(physical,represented;atol=1e-7,rtol=1e-10) ||
            error("physical objective differs from coupled bit objective")
        last_hard = BR.hard_record(problem,conditioned,state,payload_length)
        observer === nothing || observer(:accepted,
            (;iteration,state,C,energy,hard=last_hard,result))
        push!(records,(;iteration,accepted=true,bit=result,
            channel=(;accepted=true,status=channel.status,before=channel.before,
                after=channel.after,step=channel.step,
                backtracks=channel.backtracks),objective_before=before,
            objective_after=value,syndrome=last_hard.syndrome,
            crc_valid=last_hard.crc_valid,elapsed_s=time()-started))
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
    multiplier_bytes = reinterpret(UInt8,state.multipliers)
    trace = (;attempt_id=ATTEMPT_ID,status,usable_output,numerical_valid,
        has_nonuniform_state,initial_objective,final_objective=value,
        accepted_outer=state.accepted_outer,converged=false,
        stopping_rule="valid hard word or registered budget; not stationary convergence",
        free_bits=length(conditioned.free_indices),
        fixed_bits=count(conditioned.fixed_mask),checks=length(graph.checks),
        edges=length(graph.edge_bits),
        check_patterns=last(graph.probability_offsets)-1,
        penalty_beta=0.0,temperature=1.0,outer_limit=max_outer,
        inner_solver=:fast_moment_newton,inner_limit=80,pcg_limit=200,
        analytic_warm_sweeps=1,probability_tolerance=1e-7,
        inner_gradient_tolerance=1e-8,
        schwarz_bit_weight=BC.FAST_MOMENT_NEWTON_BIT_WEIGHT,
        schwarz_check_weight=BC.FAST_MOMENT_NEWTON_CHECK_WEIGHT,
        physical_likelihood="independent-symbol expected squared error; fixed noise variance",
        covariance_model="independent QPSK symbol beliefs",bp_calls=0,
        minsum_calls=0,decoder_derivative_calls=0,
        multiplier_initializations=1,multiplier_resets=0,records,
        centered_dual=true,cfo_subcarriers=problem.cfo,
        response_rms_change=sqrt(sum(abs2,C-problem.C0)/length(C)),
        final_multiplier_sha256=bytes2hex(SHA.sha256(multiplier_bytes)),
        final_multiplier_norm=norm(state.multipliers))
    syndrome = last_hard===nothing ? -1 : last_hard.syndrome
    known_bits_valid = last_hard!==nothing && last_hard.known_bits_valid
    crc_valid = last_hard!==nothing && last_hard.crc_valid
    observer === nothing || observer(:finished,(;state,C,conditioned,trace))
    (;metrics,usable_output,numerical_valid,status,syndrome,known_bits_valid,
      crc_valid,trace,C,state,conditioned)
end

function decode_rebecca_fast_moment(receiver,waveform,payload_length,fc,fs;
                                    time_limit=120.0,observer=nothing)
    started = time()
    isfinite(time_limit) && time_limit>0 ||
        throw(ArgumentError("positive time limit required"))
    deadline = started+time_limit
    receiver.mode===:joint_cz && receiver.ldpc_scope===:frame ||
        throw(ArgumentError("CCCP experiment requires frame-scoped joint CZ"))
    receiver.sync && throw(ArgumentError("runner must supply acquired samples"))
    receiver.decoder_feedback_adapter===nothing ||
        throw(ArgumentError("candidate may not use a decoder feedback adapter"))
    isvalid(receiver,fc,fs) || throw(ArgumentError("invalid receiver geometry"))
    received = RC._require_finite_waveform(RC._complex_waveform(waveform))
    payload_length = RC._require_frame_payload(receiver,
                                               RC._positive_nbits(payload_length))
    length(received)>=RC._frame_sample_count(receiver,fs) ||
        throw(ArgumentError("received waveform is shorter than configured frame"))
    modem = deepcopy(receiver)
    code = RC._code(modem)
    layouts = RC._frame_layouts(modem,fs)
    observations = RC._frame_observations(modem,received,length(layouts))
    audit = RC._SolverDecoderAudit(;strategy=:bethe_cccp)
    modem.decoder_audit=audit
    acquisition = RC._joint_cz_candidate_acquisition(modem,code,layouts,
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
    payload = if result.usable_output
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

end
