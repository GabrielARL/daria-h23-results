using Test, Random, LinearAlgebra
include("iris_speed_adapter.jl")
using .CompatibleIRISKernels
module IRISNativeKernelReference
using LinearAlgebra, Statistics
const Modulation=NamedTuple
const _Code=NamedTuple
const _Layout=NamedTuple
const _LLR_CLIP=20.0
include(joinpath(parentmodule(@__MODULE__).CompatibleIRIS.SOURCE_ROOT,"ofdm_bp_feedback_ici.jl"))
end
const Native=IRISNativeKernelReference
include("iris_speed_fixtures.jl")
BLAS.set_num_threads(1)

@testset "Hash-pinned native IRIS OFDM source" begin
    @test CompatibleIRIS.verify_sources()
end
@testset "OFDM fits preserve native objectives, histories, folds and array ownership" begin
    for n in (24,80),width in (0,1),likelihood in (:legacy,:pilot_variance),unsorted in (false,true)
        f=iris_fixture(;n,width,blocks=1,likelihood,unsorted)
        p=only(f.problems);soft=only(f.softs);kernel=only(f.kernels)
        @test kernel.fit[]===nothing
        parameters=Native._ofdm_bp_feedback_ici_parameters(ici_half_width=width)
        before_problem=deepcopy(p);before_soft=deepcopy(soft)
        retained=nothing;retained_copy=nothing;initial_workspace=nothing
        for held_fold in (nothing,1,2,3),cap in (0.,.25,1.)
            initial=f.responses[1][1]
            expected=Native._ofdm_bp_feedback_ici_fit(p,initial,soft;data_weight_cap=cap,held_fold,parameters)
            actual=fit!(kernel,initial,soft;data_weight_cap=cap,held_fold,parameters)
            @test isequal(actual.response,expected.response)
            @test isequal(actual.trace,expected.trace)
            @test isequal(actual.effective_soft,expected.effective_soft)
            if retained===nothing
                retained=actual;retained_copy=deepcopy(actual)
            end
            @test isequal(retained,retained_copy)
            @test isequal(p,before_problem)
            @test isequal(soft,before_soft)
            native_evaluation=Native._ofdm_bp_feedback_ici_objective_gradient(p,initial,soft;
                data_weight_cap=cap,held_fold)
            work=kernel.fit[]
            if initial_workspace===nothing
                initial_workspace=work.initial
            end
            @test work.initial===initial_workspace
            @test actual.response!==work.initial
            @test actual.response!==work.current
            @test actual.response!==work.trial
            effective=CompatibleIRISKernels.effective_soft!(work,p,soft;data_weight_cap=cap,held_fold,folds=3)
            result=CompatibleIRISKernels.objective_gradient!(work.gradient,work.curvature,p,initial,effective,4.,.2,Val(true))
            @test isequal(result.loss,native_evaluation.loss)
            @test isequal(result.terms,native_evaluation.terms)
            @test isequal(work.gradient,native_evaluation.gradient)
            @test isequal(work.curvature,native_evaluation.curvature)
            # The final damped fit needs its objective, but does not consume
            # either derivative buffer. Retain exact native loss arithmetic.
            native_final=Native._ofdm_bp_feedback_ici_objective_gradient(p,actual.response,soft;
                data_weight_cap=cap,held_fold)
            fill!(work.trial_gradient,-17.0+23.0im)
            fill!(work.curvature,-31.0)
            final_loss=CompatibleIRISKernels.objective_gradient!(work.trial_gradient,work.curvature,
                p,actual.response,effective,4.,.2,Val(false),Val(false))
            @test isequal(final_loss.loss,native_final.loss)
            @test isequal(final_loss.terms,native_final.terms)
            @test all(==(-17.0+23.0im),work.trial_gradient)
            @test all(==(-31.0),work.curvature)
        end
        expected=Native._ofdm_bp_feedback_ici_crossfit(p,only(f.responses),soft;data_weight_cap=.5,parameters)
        actual=crossfit!(kernel,only(f.responses),soft;data_weight_cap=.5,parameters)
        @test isequal(actual,expected)
        retained_crossfit=deepcopy(actual)
        fit!(kernel,only(f.responses)[1],soft;data_weight_cap=.5,held_fold=1,parameters)
        @test isequal(actual,retained_crossfit)
        @test kernel.fit[].initial===initial_workspace
        @test all(response->response!==initial_workspace,actual.responses)
        # Held-out data cannot influence its channel fit, including cap scale.
        altered=deepcopy(soft)
        for q in p.layout.coded_idx
            p.data_fold[q]==2 || continue
            altered.mean[q]=19-23im;altered.uncertainty[q]=.37
        end
        ordinary=fit!(kernel,only(f.responses)[2],soft;data_weight_cap=.5,held_fold=2,parameters)
        heldout=fit!(kernel,only(f.responses)[2],altered;data_weight_cap=.5,held_fold=2,parameters)
        @test isequal(ordinary,heldout)
    end
end
@testset "Ordered reverse incidence preserves OFDM likelihoods and exclusions" begin
    for n in (24,80,1024),width in (0,1),likelihood in (:legacy,:pilot_variance),unsorted in (false,true)
        f=iris_fixture(;n,width,likelihood,unsorted)
        metrics=zeros(f.code.n);assigned=falses(f.code.n)
        expected=Native._ofdm_bp_feedback_ici_channel_metrics(f.m,f.code,f.problems,f.responses,f.softs)
        actual=channel_metrics!(metrics,assigned,f.m,f.code,f.kernels,f.responses,f.softs)
        @test isequal(actual,expected)
        @test all(k->k.fit[]===nothing,f.kernels)
        before=copy(actual)
        q=last(f.problems[1].layout.coded_idx)
        altered=deepcopy(f.softs)
        altered[1].mean[q]=18+37im;altered[1].uncertainty[q]=.9
        channel_metrics!(metrics,assigned,f.m,f.code,f.kernels,f.responses,altered)
        tone=findfirst(==(q),f.problems[1].layout.coded_idx)
        ids=f.problems[1].layout.bit_indices[:,tone]
        @test isequal(metrics[ids],before[ids])
        @test all(isfinite,actual)
    end
end
@testset "Workspace and mapping validation" begin
    f=iris_fixture(n=40,blocks=1);kernel=only(f.kernels);p=only(f.problems)
    parameters=Native._ofdm_bp_feedback_ici_parameters()
    @test_throws DimensionMismatch fit!(kernel,zeros(ComplexF64,1,1),only(f.softs);data_weight_cap=.5,parameters)
    @test_throws ArgumentError fit!(kernel,p.C0,only(f.softs);data_weight_cap=-1.,parameters)
    @test_throws ArgumentError fit!(kernel,p.C0,only(f.softs);data_weight_cap=.5,held_fold=4,parameters)
    @test_throws DimensionMismatch channel_metrics!(zeros(f.code.n-1),falses(f.code.n),f.m,f.code,f.kernels,f.responses,f.softs)
    ids=p.layout.bit_indices;original=ids[1,2];ids[1,2]=ids[1,1]
    @test_throws ArgumentError Native._ofdm_bp_feedback_ici_channel_metrics(f.m,f.code,f.problems,f.responses,f.softs)
    @test_throws ArgumentError channel_metrics!(zeros(f.code.n),falses(f.code.n),f.m,f.code,f.kernels,f.responses,f.softs)
    ids[1,2]=original
end

@testset "Checked index widening and native line-search branches" begin
    n=40000;active=[2,3,32768,32769,39999]
    layout=(;active,pilot_idx=[2],pilot_syms=ComplexF64[1],coded_idx=copy(active),
        bit_indices=reshape(collect(1:2length(active)),2,:))
    p=Native._ofdm_bp_feedback_ici_problem(layout,ones(ComplexF64,n),ones(ComplexF64,n);
        likelihood=:pilot_variance,noise_scale=.1)
    kernel=Kernel(p,Native._validate_ofdm_bp_feedback_ici_parameters)
    @test eltype(kernel.incidence.received)==Int32
    @test eltype(kernel.incidence.offsets)==Int32
    soft=(;mean=zeros(ComplexF64,n),uncertainty=ones(n),source=trues(n),pilot=falses(n))
    m=(;ldpc_scope=:frame);code=(;n=2length(active));responses=[[copy(p.C0) for _ in 1:3]]
    expected=Native._ofdm_bp_feedback_ici_channel_metrics(m,code,[p],responses,[soft])
    @test isequal(channel_metrics!(zeros(code.n),falses(code.n),m,code,[kernel],responses,[soft]),expected)

    f=iris_fixture(n=40,blocks=1);p=only(f.problems);soft=only(f.softs)
    parameters=Native._ofdm_bp_feedback_ici_parameters(channel_step_size=4.0)
    expected=Native._ofdm_bp_feedback_ici_fit(p,p.C0,soft;data_weight_cap=.5,held_fold=1,parameters)
    actual=fit!(only(f.kernels),p.C0,soft;data_weight_cap=.5,held_fold=1,parameters)
    @test isequal(actual,expected)
    @test any(<(4.0),actual.trace.step_sizes)
    means=ones(ComplexF64,length(p.received))
    means[p.layout.pilot_idx].=p.layout.pilot_syms
    soft=(;mean=means,uncertainty=zeros(length(means)),source=trues(length(means)),pilot=falses(length(means)))
    received=zeros(ComplexF64,length(means))
    for k in p.active,d in axes(p.C0,1)
        q=p.neighbor_idx[d,k];q==0 && continue
        received[k]+=p.C0[d,k]*means[q]
    end
    p=merge(p,(;received));kernel=Kernel(p,Native._validate_ofdm_bp_feedback_ici_parameters)
    parameters=Native._ofdm_bp_feedback_ici_parameters()
    expected=Native._ofdm_bp_feedback_ici_fit(p,p.C0,soft;data_weight_cap=1e6,parameters)
    actual=fit!(kernel,p.C0,soft;data_weight_cap=1e6,parameters)
    @test isequal(actual,expected)
    @test actual.trace.status==:stationary
    @test actual.trace.accepted_steps==0
end
