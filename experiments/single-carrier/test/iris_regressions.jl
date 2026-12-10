# IRIS-BP is checked in the sample domain. These references construct causal
# operators and expected QPSK moments independently of its channel kernels.

function iris_fixture(;noise=18.0,taps=3)
    plan=prepare(SCConfig(code_n=512,code_k=128,blocks=2,
        pilot_symbols=max(8,taps+2),taps=taps))
    frame=encode(plan,bitrand(MersenneTwister(307),payload_length(plan)))
    h=ComplexF64[.92+.12im,.20-.08im,.07+.04im,.02im,.01][1:taps]
    simulation=simulate(plan,frame,h;snr_db=noise,seed=3307)
    plan,frame,simulation,prepare_observation(plan,simulation.samples)
end

function iris_reference_moments(observation,llr,block;
                                data_weight_cap=1.0,held_fold=nothing)
    plan=observation.plan
    n=plan.data_symbols_per_block
    ids=plan.bit_indices[block]
    means=ComplexF64[complex(tanh(clamp(llr[ids[1,q]],-20,20)/2),
        tanh(clamp(llr[ids[2,q]],-20,20)/2))/sqrt(2) for q in 1:n]
    pilots=1:plan.config.pilot_symbols
    means[pilots].=plan.pilot_symbols[block]
    if held_fold!==nothing
        for q in last(pilots)+1:n
            mod(q-1,3)+1==held_fold && (means[q]=0.0+0.0im)
        end
    end
    variance=observation.problem.variances[block]
    pilot_information=sum(abs2,means[pilots])/variance
    data_information=sum(abs2,@view means[last(pilots)+1:end])/variance
    scale=data_information>0 && pilot_information>0 ?
        min(1.0,data_weight_cap*pilot_information/data_information) : 0.0
    means[last(pilots)+1:end].*=sqrt(scale)
    uncertainty=clamp.(1 .- abs2.(means),0.0,1.0)
    uncertainty[pilots].=0.0
    (;mean=means,uncertainty,data_scale=scale,
      maximum_data_ratio=pilot_information>0 ? scale*data_information/pilot_information : 0.0)
end

function iris_reference_objective(observation,block,C,effective;
                                  anchor_weight=4.0,smoothness_weight=.2)
    p=observation.problem;plan=observation.plan
    n=plan.data_symbols_per_block;nr=plan.observations_per_block
    L=plan.config.taps
    A=zeros(ComplexF64,nr,n)
    anchor=0.0;smoothness=0.0
    for k in 1:nr,l in 1:L
        q=k-l+1
        1<=q<=n || continue
        A[k,q]=C[l,k]
        anchor+=anchor_weight*abs2(C[l,k]-p.C0[l,k,block])/p.variances[block]
        if k<nr && 1<=k+1-l+1<=n
            left=C[l,k]-p.C0[l,k,block]
            right=C[l,k+1]-p.C0[l,k+1,block]
            smoothness+=smoothness_weight*abs2(right-left)/p.variances[block]
        end
    end
    residual=A*effective.mean-p.y[:,block]
    expected_variance=abs2.(A)*effective.uncertainty
    physical=(sum(abs2,residual)+sum(expected_variance))/p.variances[block]
    (;loss=physical+anchor+smoothness,physical,anchor,smoothness)
end

@testset "IRIS-BP QPSK feedback and independent expected convolution loss" begin
    for taps in (1,3,5)
        plan,frame,simulation,observation=iris_fixture(;taps)
        rng=MersenneTwister(903+taps)
        llr=40 .* randn(rng,plan.code.n)
        soft=SC.iris_soft_symbols(observation,clamp.(llr,-20,20))
        @test length(soft)==plan.config.blocks
        for block in 1:plan.config.blocks
            n=plan.data_symbols_per_block
            ids=plan.bit_indices[block]
            expected=ComplexF64[complex(tanh(clamp(llr[ids[1,q]],-20,20)/2),
                tanh(clamp(llr[ids[2,q]],-20,20)/2))/sqrt(2) for q in 1:n]
            expected[1:plan.config.pilot_symbols].=plan.pilot_symbols[block]
            @test soft[block].mean==expected
            @test soft[block].mean[1:plan.config.pilot_symbols]==plan.pilot_symbols[block]
            @test all(iszero,soft[block].uncertainty[1:plan.config.pilot_symbols])
            @test all(soft[block].source)
            @test soft[block].pilot==BitVector(q<=plan.config.pilot_symbols for q in 1:n)
            C=copy(observation.problem.C0[:,:,block])
            C .+= .04 .* (randn(rng,size(C)).+im.*randn(rng,size(C)))
            for held_fold in (nothing,1,2,3),cap in (0.0,.25,1.0)
                expected_soft=iris_reference_moments(observation,llr,block;
                    data_weight_cap=cap,held_fold)
                evaluated=SC.iris_objective_gradient(observation,block,C,soft[block];
                    data_weight_cap=cap,held_fold)
                independent=iris_reference_objective(observation,block,C,expected_soft)
                @test evaluated.effective_soft.mean≈expected_soft.mean atol=2e-15 rtol=2e-15
                @test evaluated.effective_soft.uncertainty≈expected_soft.uncertainty atol=2e-15
                @test evaluated.effective_soft.data_scale≈expected_soft.data_scale
                @test evaluated.effective_soft.maximum_data_ratio<=cap+2e-14
                @test evaluated.terms.physical≈independent.physical rtol=3e-14
                @test evaluated.terms.anchor≈independent.anchor rtol=3e-14
                @test evaluated.terms.smoothness≈independent.smoothness rtol=3e-14
                @test evaluated.loss≈independent.loss rtol=3e-14
            end
        end
    end
end

@testset "IRIS-BP complex channel gradient includes causal boundaries" begin
    plan,frame,simulation,observation=iris_fixture()
    rng=MersenneTwister(4201)
    llr=3 .* randn(rng,plan.code.n)
    soft=SC.iris_soft_symbols(observation,llr)
    epsilon=1e-6
    n=plan.data_symbols_per_block;nr=plan.observations_per_block;L=plan.config.taps
    for block in 1:plan.config.blocks
        C=copy(observation.problem.C0[:,:,block])
        C .+= .05 .* (randn(rng,size(C)).+im.*randn(rng,size(C)))
        effective=iris_reference_moments(observation,llr,block;
            data_weight_cap=.5,held_fold=2)
        evaluated=SC.iris_objective_gradient(observation,block,C,soft[block];
            data_weight_cap=.5,held_fold=2)
        indices=[CartesianIndex(1,1),CartesianIndex(L,L),CartesianIndex(2,19),
            CartesianIndex(1,n),CartesianIndex(L,nr)]
        for index in indices,direction in (1.0,1.0im)
            plus,minus=copy(C),copy(C)
            plus[index]+=epsilon*direction;minus[index]-=epsilon*direction
            numerical=(iris_reference_objective(observation,block,plus,effective).loss-
                iris_reference_objective(observation,block,minus,effective).loss)/(2epsilon)
            derivative=2real(conj(evaluated.gradient[index])*direction)
            @test numerical≈derivative atol=4e-6 rtol=2e-6
            @test evaluated.curvature[index]>0
        end
        for k in 1:nr,l in 1:L
            1<=k-l+1<=n && continue
            @test iszero(evaluated.gradient[l,k])
            @test iszero(evaluated.curvature[l,k])
        end
    end
end

@testset "IRIS-BP held folds remove own decoder information" begin
    plan,frame,simulation,observation=iris_fixture()
    n=plan.data_symbols_per_block
    posterior=collect(range(-4.0,4.0;length=plan.code.n))
    soft=SC.iris_soft_symbols(observation,posterior)
    for fold in 1:3
        altered=deepcopy(soft)
        held_symbols=[q for q in plan.config.pilot_symbols+1:n if mod(q-1,3)+1==fold]
        @test !isempty(held_symbols)
        for block in 1:plan.config.blocks
            altered[block].mean[held_symbols].=19 .-23im
            altered[block].uncertainty[held_symbols].=.37
            C=observation.problem.C0[:,:,block]
            expected=SC.iris_objective_gradient(observation,block,C,soft[block];
                data_weight_cap=.5,held_fold=fold)
            changed=SC.iris_objective_gradient(observation,block,C,altered[block];
                data_weight_cap=.5,held_fold=fold)
            @test changed.loss==expected.loss
            @test changed.gradient==expected.gradient
            @test changed.curvature==expected.curvature
            @test changed.effective_soft.mean==expected.effective_soft.mean
            @test changed.effective_soft.uncertainty==expected.effective_soft.uncertainty
            @test all(iszero,changed.effective_soft.mean[held_symbols])
            @test all(==(1.0),changed.effective_soft.uncertainty[held_symbols])
        end
    end
end

function iris_reference_metrics(observation,responses,softs)
    plan=observation.plan;p=observation.problem
    n=plan.data_symbols_per_block;nr=plan.observations_per_block
    metrics=zeros(plan.code.n)
    for block in 1:plan.config.blocks,q in 1:n
        fold=q<=plan.config.pilot_symbols ? 1 : mod(q-1,3)+1
        C=responses[block][fold]
        sufficient=0.0+0.0im
        for l in 1:plan.config.taps
            k=q+l-1
            k<=nr || continue
            residual=p.y[k,block]
            variance=p.variances[block]
            for d in 1:plan.config.taps
                neighbor=k-d+1
                (1<=neighbor<=n && neighbor!=q) || continue
                residual-=C[d,k]*softs[block].mean[neighbor]
                variance+=abs2(C[d,k])*clamp(softs[block].uncertainty[neighbor],0.0,1.0)
            end
            sufficient+=conj(C[l,k])*residual/max(variance,floatmin(Float64))
        end
        value=-2sqrt(2.0)*sufficient
        metrics[plan.bit_indices[block][1,q]]=clamp(real(value),-20,20)
        metrics[plan.bit_indices[block][2,q]]=clamp(imag(value),-20,20)
    end
    metrics
end

@testset "IRIS-BP causal interference likelihood and target exclusion" begin
    for taps in (1,3,5)
        plan,frame,simulation,observation=iris_fixture(;taps)
        rng=MersenneTwister(4207+taps)
        soft=SC.iris_soft_symbols(observation,3 .* randn(rng,plan.code.n))
        responses=SC.iris_initial_responses(observation)
        for block in 1:plan.config.blocks,fold in 1:3
            responses[block][fold].+= .02fold .* (
                randn(rng,size(responses[block][fold])).+
                im.*randn(rng,size(responses[block][fold])))
        end
        kernel=SC.IrisKernelWorkspace(observation)
        actual=zeros(plan.code.n)
        SC.iris_channel_metrics!(actual,kernel,responses,soft)
        @test actual≈iris_reference_metrics(observation,responses,soft) rtol=2e-14 atol=2e-14
        @test all(isfinite,actual)
        @test all(abs.(actual).<=20.0)
        # Alter one target's own soft state. Its likelihood excludes that state
        # from every causal row, including all tail observations.
        for q in (plan.config.pilot_symbols+1,plan.data_symbols_per_block)
            altered=deepcopy(soft)
            altered[1].mean[q]=-17+9im
            altered[1].uncertainty[q]=.91
            changed=zeros(plan.code.n)
            SC.iris_channel_metrics!(changed,kernel,responses,altered)
            bits=plan.bit_indices[1][:,q]
            @test changed[bits]==actual[bits]
        end
    end
end

const IRIS_TEST_FIT_PARAMETERS=(;folds=3,channel_steps=8,channel_step_size=.2,
    maximum_backtracks=16,anchor_weight=4.0,smoothness_weight=.2,channel_damping=.5)

@testset "IRIS-BP held-fold fits descend and retain independent channel state" begin
    plan,frame,simulation,observation=iris_fixture()
    n=plan.data_symbols_per_block
    soft=SC.iris_soft_symbols(observation,collect(range(-4.0,4.0;length=plan.code.n)))
    initial=SC.iris_initial_responses(observation)
    before=deepcopy(initial)
    kernel=SC.IrisKernelWorkspace(observation)
    fitted=SC.iris_crossfit!(kernel,initial,soft;
        data_weight_cap=.5,parameters=IRIS_TEST_FIT_PARAMETERS)
    fitted=deepcopy(fitted)
    @test initial==before
    @test length(fitted.responses)==plan.config.blocks
    @test fitted.maximum_data_ratio<=.5+2e-14
    for block in 1:plan.config.blocks,fold in 1:3
        record=fitted.traces[block][fold]
        @test record.held_fold==fold
        @test record.steps_requested==8
        @test 0<=record.accepted_steps<=8
        @test all(diff(record.objective_history).<0)
        @test all(record.directional_derivatives.<0)
        @test record.final_objective<=record.initial_objective+1e-10
        @test record.maximum_data_ratio<=.5+2e-14
        @test all(isfinite,fitted.responses[block][fold])
        for k in 1:plan.observations_per_block,l in 1:plan.config.taps
            1<=k-l+1<=n && continue
            @test iszero(fitted.responses[block][fold][l,k])
        end
    end
    for fold in 1:3
        altered=deepcopy(soft)
        held=[q for q in plan.config.pilot_symbols+1:n if mod(q-1,3)+1==fold]
        for block in 1:plan.config.blocks
            altered[block].mean[held].=19 .-23im
            altered[block].uncertainty[held].=.37
        end
        changed=SC.iris_crossfit!(kernel,initial,altered;
            data_weight_cap=.5,parameters=IRIS_TEST_FIT_PARAMETERS)
        for block in 1:plan.config.blocks
            @test changed.responses[block][fold]==fitted.responses[block][fold]
            @test changed.traces[block][fold]==fitted.traces[block][fold]
        end
    end
    # Fold responses must own their storage: updating one cannot mutate any
    # other fold or the pilot reference.
    fitted.responses[1][1][1,1]+=1
    @test fitted.responses[1][2][1,1]!=fitted.responses[1][1][1,1]
    @test observation.problem.C0[:,:,1]==before[1][1]
end

@testset "IRIS-BP persistent schedule, strict certificates and round selection" begin
    for noise in (Inf,25.0)
        plan,frame,simulation,observation=iris_fixture(;noise)
        before_samples=copy(simulation.samples)
        before_y=copy(observation.problem.y)
        before_reference=copy(observation.problem.C0)
        result=decode_iris_bp(observation)
        @test result.algorithm==:iris_bp
        @test result.bits==frame.codeword
        @test result.payload==frame.payload
        @test result.accepted&&result.numerical_valid
        @test result.crc_valid&&result.known_bits_valid&&result.syndrome==0
        @test 1<=result.audit.decoder_calls<=4
        @test result.audit.decoder_iterations<=32
        @test result.audit.message_initializations==1
        @test result.audit.message_replacements==result.audit.feedback_updates
        @test result.audit.channel_fits==3*plan.config.blocks*result.audit.feedback_updates
        @test result.audit.external_decoder_calls==0
        @test result.audit.fallback_calls==0
        @test simulation.samples==before_samples
        @test observation.problem.y==before_y
        @test observation.problem.C0==before_reference
        rounds=result.trace.rounds
        @test length(rounds)==result.audit.decoder_calls
        @test [record.round for record in rounds]==collect(0:length(rounds)-1)
        @test result.audit.decoder_iterations==sum(record.iterations for record in rounds)
        @test all(record->1<=record.iterations<=8,rounds)
        @test all(record->record.extrinsic==record.posterior-record.applied,rounds)
        selected=rounds[result.audit.selected_round+1]
        @test result.bits==selected.bits
        @test result.posterior_llrs==selected.posterior
        @test selected.strict
        for (index,record) in enumerate(rounds)
            @test record.syndrome==RC._syndrome_weight(plan.code,record.bits)
            @test record.strict==(record.syndrome==0&&record.crc_valid&&record.known_bits_valid)
            @test all(isfinite,record.metrics)
            @test all(abs.(record.metrics).<=20)
            index>1 && @test record.posterior!==rounds[index-1].posterior
        end
        if noise==Inf
            @test result.audit.decoder_calls==1
            @test result.audit.feedback_updates==0
            @test result.audit.channel_fits==0
        end
    end
    plan,frame,simulation,observation=iris_fixture(;noise=8.0)
    forced=decode_iris_bp(observation;early_stop=false)
    rounds=forced.trace.rounds
    @test length(rounds)==4
    @test forced.audit.decoder_calls==4
    @test forced.audit.decoder_iteration_budget==32
    @test forced.audit.max_decoder_iterations==32
    @test forced.audit.feedback_updates==3
    @test forced.audit.channel_fits==18
    @test forced.audit.message_initializations==1
    @test forced.audit.message_replacements==3
    @test length(forced.trace.message_replacements)==3
    @test [record.data_weight_cap for record in rounds[2:end]]==[.25,.5,1.0]
    for record in rounds[2:end]
        @test record.maximum_data_ratio<=record.data_weight_cap+2e-14
        @test length(record.fit_traces)==plan.config.blocks
        @test all(length(group)==3 for group in record.fit_traces)
    end
    for replacement in forced.trace.message_replacements
        @test replacement.check_before==replacement.check_after
    end
    selected_index=findfirst(record->record.strict,rounds)
    selected_index===nothing && (selected_index=argmin([record.syndrome for record in rounds]))
    @test forced.audit.selected_round==rounds[selected_index].round
    @test forced.bits==rounds[selected_index].bits
    @test forced.posterior_llrs==rounds[selected_index].posterior
    @test forced.audit.decoder_iterations==sum(record.iterations for record in rounds)
    @test forced.audit.decoder_iterations<=32
    # Returned time-varying coefficients follow the source symbol's held fold.
    selected=rounds[selected_index]
    n=plan.data_symbols_per_block
    for block in 1:plan.config.blocks,k in 1:plan.observations_per_block,l in 1:plan.config.taps
        q=k-l+1
        if 1<=q<=n
            fold=q<=plan.config.pilot_symbols ? 1 : mod(q-1,3)+1
            @test forced.channel_normalized[l,k,block]==selected.responses[block][fold][l,k]
        else
            @test iszero(forced.channel_normalized[l,k,block])
        end
    end
    for updates in 0:2
        reduced=decode_iris_bp(observation;early_stop=false,feedback_updates=updates)
        @test reduced.audit.decoder_calls==updates+1
        @test reduced.audit.feedback_updates==updates
        @test reduced.audit.decoder_iteration_budget==8*(updates+1)
    end
    @test_throws ArgumentError decode_iris_bp(observation;feedback_updates=-1)
    @test_throws ArgumentError decode_iris_bp(observation;feedback_updates=4)
    # A valid LDPC word with an incorrect CRC is a failed receive result. It
    # must trigger the permitted refits even when every BP call has syndrome0.
    framed=RC._frame_crc_append(frame.payload,16);framed[end]=!framed[end]
    wrong=BitVector(RC._encode(plan.code,RC._build_message(plan.modem,plan.code,framed)))
    wrong_symbols=Matrix{ComplexF64}(undef,n,plan.config.blocks)
    wrong_samples=zeros(ComplexF64,plan.observations_per_block,plan.config.blocks)
    for block in 1:plan.config.blocks,q in 1:n
        ids=plan.bit_indices[block]
        wrong_symbols[q,block]=complex(RC._pm(wrong[ids[1,q]]),RC._pm(wrong[ids[2,q]]))/sqrt(2)
        wrong_samples[q,block]=wrong_symbols[q,block]
    end
    invalid_frame=TransmittedFrame(vec(wrong_samples),wrong_symbols,wrong,frame.payload)
    invalid_simulation=simulate(plan,invalid_frame,ComplexF64[.92+.12im,.20-.08im,.07+.04im])
    invalid_observation=prepare_observation(plan,invalid_simulation.samples)
    rejected=decode_iris_bp(invalid_observation)
    @test rejected.bits==wrong
    @test rejected.syndrome==0
    @test rejected.known_bits_valid
    @test !rejected.crc_valid&&!rejected.accepted
    @test rejected.audit.decoder_calls==4
    @test all(record->record.syndrome==0&&!record.strict,rejected.trace.rounds)
    @test rejected.audit.selected_round==0
end

@testset "IRIS-BP strict-first and earliest-minimum selection" begin
    records=[(;strict=false,syndrome=7),(;strict=false,syndrome=3),
        (;strict=false,syndrome=3),(;strict=false,syndrome=5)]
    @test SC._iris_selected_index(records)==2
    records[3]=(;strict=true,syndrome=0)
    @test SC._iris_selected_index(records)==3
    records[1]=(;strict=true,syndrome=0)
    @test SC._iris_selected_index(records)==1
end

# The frozen implementation is executed unchanged with the channel map adapted
# to causal time samples. It is a second reference, separate from the direct
# convolution equations above, for retaining all fit arithmetic and histories.
module IrisNativeChannels
using LinearAlgebra
const Modulation=NamedTuple
const _Code=NamedTuple
const _LLR_CLIP=20.0
_validate_ofdm_bp_feedback_ici_parameters(parameters)=parameters
const SOURCE_PATH=joinpath(@__DIR__,"..","vendor","iris","reference","ofdm_bp_feedback_ici.jl")
source=read(SOURCE_PATH,String)
first_function=findfirst("function _ofdm_bp_feedback_ici_effective_soft",source).start
last_function=findfirst("function _ofdm_bp_feedback_ici_cold_pass",source).start-1
include_string(@__MODULE__,source[first_function:last_function],SOURCE_PATH)
end

function iris_native_problem(observation,block,kernel)
    p=observation.problem;plan=observation.plan
    map=p.locals[block];nr=plan.observations_per_block;n=plan.data_symbols_per_block
    (;received=p.y[:,block],C0=p.C0[:,:,block],
      raw_variance=fill(p.variances[block],nr),
      layout=(;pilot_idx=map.pilot_idx,pilot_syms=plan.pilot_symbols[block],
        coded_idx=collect(1:n),bit_indices=plan.bit_indices[block]),
      data_fold=vcat(kernel.data_fold,zeros(Int,nr-n)),active=map.active,
      neighbor_idx=map.neighbor_idx,smooth_edges=map.smooth_edges,
      ici_half_width=0,likelihood=:pilot_variance)
end

function iris_native_soft(soft,tail)
    (;mean=vcat(soft.mean,zeros(ComplexF64,tail)),
      uncertainty=vcat(soft.uncertainty,ones(tail)),
      source=vcat(soft.source,falses(tail)),pilot=vcat(soft.pilot,falses(tail)))
end

@testset "IRIS-BP channel fit matches frozen source bitwise" begin
    plan=prepare(SCConfig(code_n=512,code_k=128,code_degree=4,blocks=2,pilot_symbols=8))
    rng=MersenneTwister(10)
    frame=encode(plan,bitrand(rng,payload_length(plan)))
    sim=simulate(plan,frame,ComplexF64[.92+.12im,.2-.08im,.07+.04im];snr_db=20)
    observation=prepare_observation(plan,sim.samples;noise_variance=sim.noise_variance)
    kernel=SC.IrisKernelWorkspace(observation)
    nr=plan.observations_per_block;n=plan.data_symbols_per_block
    parameters=(;IRIS_TEST_FIT_PARAMETERS...,ici_half_width=0)
    for trial in 1:3,block in 1:plan.config.blocks,fold in 1:3,cap in (0.0,.25,.5,1.0)
        llr=clamp.(4 .* randn(rng,plan.code.n),-20.0,20.0)
        soft=SC.iris_soft_symbols(observation,llr)[block]
        native_problem=iris_native_problem(observation,block,kernel)
        native_soft=iris_native_soft(soft,nr-n)
        C=observation.problem.C0[:,:,block]+.01 .* randn(rng,ComplexF64,plan.config.taps,nr)
        native=IrisNativeChannels._ofdm_bp_feedback_ici_objective_gradient(
            native_problem,C,native_soft;data_weight_cap=cap,held_fold=fold)
        ours=SC.iris_objective_gradient(observation,block,C,soft;
            data_weight_cap=cap,held_fold=fold)
        @test isequal(native.loss,ours.loss)
        @test isequal(native.gradient,ours.gradient)
        @test isequal(native.curvature,ours.curvature)
        native_fit=IrisNativeChannels._ofdm_bp_feedback_ici_fit(native_problem,C,native_soft;
            data_weight_cap=cap,held_fold=fold,parameters)
        our_fit=SC._iris_fit!(kernel,block,C,soft,cap,fold,parameters)
        @test isequal(native_fit.response,our_fit.response)
        @test isequal(native_fit.trace,our_fit.trace)
    end
    @testset "Frozen likelihood arithmetic with causal source geometry" begin
        for trial in 1:10
            softs=SC.iris_soft_symbols(observation,clamp.(4 .* randn(rng,plan.code.n),-20.0,20.0))
            responses=SC.iris_initial_responses(observation)
            native_problems=NamedTuple[];native_softs=NamedTuple[]
            for block in 1:plan.config.blocks
                push!(native_problems,iris_native_problem(observation,block,kernel))
                push!(native_softs,iris_native_soft(softs[block],nr-n))
                for C in responses[block]
                    C .+= .05 .* randn(rng,ComplexF64,plan.config.taps,nr)
                end
            end
            native=IrisNativeChannels._ofdm_bp_feedback_ici_channel_metrics(
                (;ldpc_scope=:frame),(;n=plan.code.n),native_problems,responses,native_softs)
            ours=SC.iris_channel_metrics!(zeros(plan.code.n),kernel,responses,softs)
            @test isequal(native,ours)
        end
    end
end
