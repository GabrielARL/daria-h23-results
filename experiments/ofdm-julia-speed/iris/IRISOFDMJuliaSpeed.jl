module IRISOFDMJuliaSpeed
using LinearAlgebra, SHA
export Kernel, fit!, crossfit!, channel_metrics!, verify_source, Native

const SOURCE_PATH=normpath(joinpath(@__DIR__,"..","..","single-carrier","vendor",
    "iris","reference","ofdm_bp_feedback_ici.jl"))
const SOURCE_SHA256="99cb502231d0203406f09c1b7abb10d28a9ee87cb2168afe93080e6c5dd5d51b"
function verify_source()
    isfile(SOURCE_PATH) || error("Materialize the shared single-carrier source package before loading IRIS OFDM kernels: $SOURCE_PATH")
    bytes2hex(sha256(read(SOURCE_PATH)))==SOURCE_SHA256 || error("IRIS native source hash differs")
    true
end
verify_source()

# Execute the unchanged archived kernel. NamedTuple adapters are used only by
# this standalone reference harness; the optimized functions accept the real
# runtime's existing problem/soft named tuples without requiring its types.
module Native
using LinearAlgebra, Statistics
const Modulation=NamedTuple
const _Code=NamedTuple
const _Layout=NamedTuple
const _LLR_CLIP=20.0
include(parentmodule(@__MODULE__).SOURCE_PATH)
end

struct Incidence{I<:Signed}
    offsets::Vector{Int32}
    received::Vector{I}
    slots::Vector{Int8}
end
function Incidence(problem)
    n=length(problem.received)
    width=size(problem.neighbor_idx,1)
    width<=typemax(Int8) || throw(ArgumentError("ICI response width exceeds the supported slot index"))
    I=n<=typemax(Int16) ? Int16 : n<=typemax(Int32) ? Int32 : Int64
    counts=zeros(Int32,n)
    count=0
    for k in problem.active,d in axes(problem.neighbor_idx,1)
        q=problem.neighbor_idx[d,k]
        q==0 && continue
        1<=q<=n || throw(ArgumentError("ICI neighbor lies outside the FFT grid"))
        count+=1
        count<typemax(Int32) || throw(ArgumentError("ICI incidence offsets exceed Int32"))
        counts[q]+=1
    end
    offsets=Vector{Int32}(undef,n+1);offsets[1]=1
    for q in 1:n
        offsets[q+1]=offsets[q]+counts[q]
    end
    cursor=copy(offsets[1:end-1])
    received=Vector{I}(undef,count);slots=Vector{Int8}(undef,count)
    # Append in the exact native active-carrier/response-slot order. This also
    # preserves unsorted active lists and gaps at inactive/DC/edge bins.
    for k in problem.active,d in axes(problem.neighbor_idx,1)
        q=problem.neighbor_idx[d,k]
        q==0 && continue
        position=cursor[q];received[position]=k;slots[position]=d;cursor[q]+=1
    end
    Incidence(offsets,received,slots)
end

mutable struct FitWorkspace
    current::Matrix{ComplexF64}
    trial::Matrix{ComplexF64}
    gradient::Matrix{ComplexF64}
    trial_gradient::Matrix{ComplexF64}
    curvature::Matrix{Float64}
    direction::Matrix{ComplexF64}
    mean::Vector{ComplexF64}
    uncertainty::Vector{Float64}
    source::BitVector
    pilot::BitVector
end
struct Kernel{P,I<:Signed}
    problem::P
    incidence::Incidence{I}
    fit::Base.RefValue{Union{Nothing,FitWorkspace}}
end
Kernel(problem)=Kernel(problem,Incidence(problem),Ref{Union{Nothing,FitWorkspace}}(nothing))
function fit_workspace!(kernel::Kernel)
    work=kernel.fit[]
    work===nothing || return work
    shape=size(kernel.problem.C0);n=length(kernel.problem.received)
    work=FitWorkspace(zeros(ComplexF64,shape),zeros(ComplexF64,shape),
        zeros(ComplexF64,shape),zeros(ComplexF64,shape),zeros(shape),
        zeros(ComplexF64,shape),zeros(ComplexF64,n),ones(n),falses(n),falses(n))
    kernel.fit[]=work
    work
end

function effective_soft!(work::FitWorkspace,problem,soft;data_weight_cap,held_fold,folds)
    n=length(problem.received)
    length(soft.mean)==length(soft.uncertainty)==length(soft.source)==length(soft.pilot)==n ||
        throw(DimensionMismatch("soft-symbol arrays must cover the FFT grid"))
    isfinite(data_weight_cap) && data_weight_cap>=0 || throw(ArgumentError("data_weight_cap must be finite and nonnegative"))
    folds>=2 || throw(ArgumentError("at least two soft-information folds are required"))
    held_fold===nothing || 1<=Int(held_fold)<=folds || throw(ArgumentError("held_fold must identify one soft-information fold"))
    all(isfinite,soft.mean) && all(isfinite,soft.uncertainty) || throw(ArgumentError("soft means and uncertainties must be finite"))
    means=work.mean;uncertainty=work.uncertainty;source=work.source;pilot=work.pilot
    copyto!(means,soft.mean);copyto!(source,soft.source);copyto!(pilot,soft.pilot)
    for k in 1:n
        uncertainty[k]=clamp(Float64(soft.uncertainty[k]),0.0,1.0)
    end
    for (k,symbol) in zip(problem.layout.pilot_idx,problem.layout.pilot_syms)
        means[k]=symbol;uncertainty[k]=0.0;source[k]=true;pilot[k]=true
    end
    for k in problem.layout.coded_idx
        pilot[k] && continue
        source[k]=true
        if held_fold!==nothing && problem.data_fold[k]==Int(held_fold)
            means[k]=0.0+0.0im;uncertainty[k]=1.0
        end
    end
    pilot_information=0.0;data_information=0.0;useful_data=0
    for k in problem.active
        source[k] || continue
        information=abs2(means[k])/problem.raw_variance[k]
        if pilot[k]
            pilot_information+=information
        else
            data_information+=information
            information>0 && (useful_data+=1)
        end
    end
    data_scale=data_information>0 && pilot_information>0 ?
        min(1.0,Float64(data_weight_cap)*pilot_information/data_information) : 0.0
    amplitude_scale=sqrt(data_scale)
    for k in problem.layout.coded_idx
        pilot[k] && continue
        means[k]*=amplitude_scale
        uncertainty[k]=clamp(1.0-abs2(means[k]),0.0,1.0)
    end
    useful_data=data_scale>0 ? useful_data : 0
    maximum_data_ratio=pilot_information>0 ? data_scale*data_information/pilot_information : 0.0
    (;mean=means,uncertainty,source,pilot,data_scale,useful_data,maximum_data_ratio,
        held_fold=held_fold===nothing ? nothing : Int(held_fold))
end

function objective_gradient!(gradient,curvature,problem,C,effective,
                             anchor_weight,smoothness_weight,::Val{Curvature}) where {Curvature}
    all(isfinite,C) || throw(ArgumentError("the fitted response must be finite"))
    fill!(gradient,0)
    Curvature && fill!(curvature,0)
    physical=0.0;anchor=0.0;smoothness=0.0
    @inbounds for k in problem.active
        weight=inv(problem.raw_variance[k]);prediction=0.0+0.0im
        for d in axes(C,1)
            q=problem.neighbor_idx[d,k];q==0 && continue
            prediction+=C[d,k]*effective.mean[q]
        end
        residual=prediction-problem.received[k];expected_variance=0.0
        for d in axes(C,1)
            q=problem.neighbor_idx[d,k];q==0 && continue
            coefficient=C[d,k];uncertainty=effective.uncertainty[q]
            expected_variance+=abs2(coefficient)*uncertainty
            gradient[d,k]+=weight*(residual*conj(effective.mean[q])+coefficient*uncertainty)
            Curvature && (curvature[d,k]+=weight*(abs2(effective.mean[q])+uncertainty))
            delta=coefficient-problem.C0[d,k]
            anchor+=weight*Float64(anchor_weight)*abs2(delta)
            gradient[d,k]+=weight*Float64(anchor_weight)*delta
            Curvature && (curvature[d,k]+=weight*Float64(anchor_weight))
        end
        physical+=weight*(abs2(residual)+expected_variance)
    end
    @inbounds for (left,right) in problem.smooth_edges,d in axes(C,1)
        problem.neighbor_idx[d,left]>0 && problem.neighbor_idx[d,right]>0 || continue
        correction_left=C[d,left]-problem.C0[d,left]
        correction_right=C[d,right]-problem.C0[d,right]
        delta=correction_right-correction_left
        weight=Float64(smoothness_weight)*0.5*(inv(problem.raw_variance[left])+inv(problem.raw_variance[right]))
        smoothness+=weight*abs2(delta)
        gradient[d,right]+=weight*delta;gradient[d,left]-=weight*delta
        if Curvature
            curvature[d,right]+=weight;curvature[d,left]+=weight
        end
    end
    terms=(;physical,anchor,smoothness)
    (;loss=sum(values(terms)),terms)
end

function _fit_dispatch!(kernel::Kernel,initial_C,soft;data_weight_cap,held_fold=nothing,
              parameters=Native._ofdm_bp_feedback_ici_parameters())
    parameters=Native._validate_ofdm_bp_feedback_ici_parameters(parameters)
    problem=kernel.problem
    parameters.ici_half_width==problem.ici_half_width || throw(ArgumentError("the problem and fit use different ICI half-widths"))
    size(initial_C)==size(problem.C0) || throw(DimensionMismatch("the initial response has the wrong shape"))
    isfinite(parameters.anchor_weight) && parameters.anchor_weight>=0 || throw(ArgumentError("anchor_weight must be finite and nonnegative"))
    isfinite(parameters.smoothness_weight) && parameters.smoothness_weight>=0 || throw(ArgumentError("smoothness_weight must be finite and nonnegative"))
    work=fit_workspace!(kernel)
    _fit!(work,problem,initial_C,soft,data_weight_cap,held_fold,parameters)
end
function fit!(kernel::Kernel,initial_C,soft;data_weight_cap,held_fold=nothing,
              parameters=Native._ofdm_bp_feedback_ici_parameters())
    result=_fit_dispatch!(kernel,initial_C,soft;data_weight_cap,held_fold,parameters)
    effective=result.effective_soft
    # Public result arrays must outlive the workspace's next held-out-fold fit.
    owned=merge(effective,(;mean=copy(effective.mean),uncertainty=copy(effective.uncertainty),
        source=copy(effective.source),pilot=copy(effective.pilot)))
    (;response=result.response,trace=result.trace,effective_soft=owned)
end
function _fit!(work::FitWorkspace,problem,initial_C,soft,cap,held_fold,parameters)
    copyto!(work.current,initial_C)
    @inbounds for k in axes(work.current,2),d in axes(work.current,1)
        problem.neighbor_idx[d,k]==0 && (work.current[d,k]=0.0+0.0im)
    end
    initial=copy(work.current)
    effective=effective_soft!(work,problem,soft;data_weight_cap=cap,held_fold,folds=parameters.folds)
    current=objective_gradient!(work.gradient,work.curvature,problem,work.current,effective,
        parameters.anchor_weight,parameters.smoothness_weight,Val(true))
    objective_history=Float64[current.loss];step_sizes=Float64[];directional_derivatives=Float64[]
    sizehint!(objective_history,parameters.channel_steps+1)
    sizehint!(step_sizes,parameters.channel_steps);sizehint!(directional_derivatives,parameters.channel_steps)
    status=:steps_completed;fill!(work.direction,0)
    for _ in 1:parameters.channel_steps
        @inbounds for k in problem.active,d in axes(work.current,1)
            problem.neighbor_idx[d,k]==0 && continue
            work.direction[d,k]=-work.gradient[d,k]/max(work.curvature[d,k],eps(Float64))
        end
        derivative=2real(dot(work.gradient,work.direction))
        if !isfinite(derivative) || derivative>=-eps(Float64)
            status=:stationary;break
        end
        accepted=false
        for backtrack in 0:parameters.maximum_backtracks
            step=parameters.channel_step_size*0.5^backtrack
            @inbounds for i in eachindex(work.trial,work.current,work.direction)
                work.trial[i]=work.current[i]+step*work.direction[i]
            end
            trial=objective_gradient!(work.trial_gradient,work.curvature,problem,work.trial,effective,
                parameters.anchor_weight,parameters.smoothness_weight,Val(false))
            if isfinite(trial.loss) && trial.loss<current.loss
                push!(directional_derivatives,derivative);push!(step_sizes,step)
                work.current,work.trial=work.trial,work.current
                work.gradient,work.trial_gradient=work.trial_gradient,work.gradient
                current=trial;push!(objective_history,current.loss);accepted=true;break
            end
        end
        if !accepted
            status=:line_search_stalled;break
        end
    end
    response=similar(initial)
    @inbounds for i in eachindex(response,initial,work.current)
        response[i]=initial[i]+parameters.channel_damping*(work.current[i]-initial[i])
        work.direction[i]=response[i]-initial[i]
    end
    final=objective_gradient!(work.trial_gradient,work.curvature,problem,response,effective,
        parameters.anchor_weight,parameters.smoothness_weight,Val(false))
    change=isempty(problem.active) ? 0.0 : norm(work.direction)/sqrt(length(problem.active)*size(response,1))
    trace=(;held_fold=held_fold===nothing ? nothing : Int(held_fold),
        initial_objective=first(objective_history),fitted_objective=current.loss,final_objective=final.loss,
        objective_history,step_sizes,directional_derivatives,accepted_steps=length(step_sizes),
        steps_requested=parameters.channel_steps,status,response_change=change,
        data_scale=effective.data_scale,useful_data=effective.useful_data,maximum_data_ratio=effective.maximum_data_ratio)
    # Internal cross-fits consume these statistics before reusing the workspace.
    (;response,trace,effective_soft=effective)
end

function crossfit!(kernel::Kernel,initial_responses,soft;data_weight_cap,
                   parameters=Native._ofdm_bp_feedback_ici_parameters())
    parameters=Native._validate_ofdm_bp_feedback_ici_parameters(parameters)
    length(initial_responses)==parameters.folds || throw(DimensionMismatch("one initial response is required per soft-information fold"))
    responses=Vector{Matrix{ComplexF64}}(undef,parameters.folds)
    traces=Vector{NamedTuple}(undef,parameters.folds)
    useful_data=0;maximum_data_ratio=0.0;squared_change=0.0
    for fold in 1:parameters.folds
        fitted=_fit_dispatch!(kernel,initial_responses[fold],soft;data_weight_cap,held_fold=fold,parameters)
        responses[fold]=fitted.response;traces[fold]=fitted.trace
        useful_data+=fitted.trace.useful_data
        maximum_data_ratio=max(maximum_data_ratio,fitted.trace.maximum_data_ratio)
        squared_change+=fitted.trace.response_change^2
    end
    change=sqrt(squared_change/parameters.folds)
    (;responses,traces,change,useful_data,maximum_data_ratio)
end

function metrics_block!(metrics,assigned,m,code,kernel::Kernel,responses,soft)
    problem=kernel.problem;incidence=kernel.incidence
    for C in responses
        size(C)==size(problem.C0) || throw(DimensionMismatch("a fold response has the wrong shape"))
    end
    length(soft.mean)==length(soft.uncertainty)==length(problem.received) || throw(DimensionMismatch("the interference soft grid has the wrong length"))
    @inbounds for (tone,q) in enumerate(problem.layout.coded_idx)
        fold=problem.data_fold[q];fold==0 && (fold=1)
        1<=fold<=length(responses) || throw(BoundsError(responses,fold))
        C=responses[fold];sufficient=0.0+0.0im
        for position in Int(incidence.offsets[q]):Int(incidence.offsets[q+1])-1
            k=incidence.received[position];target=incidence.slots[position]
            coefficient=C[target,k];iszero(coefficient) && continue
            residual=problem.received[k];variance=problem.raw_variance[k]
            for d in axes(C,1)
                neighbor=problem.neighbor_idx[d,k]
                (neighbor==0 || neighbor==q) && continue
                interference=C[d,k]
                residual-=interference*soft.mean[neighbor]
                variance+=abs2(interference)*clamp(Float64(soft.uncertainty[neighbor]),0.0,1.0)
            end
            variance=max(variance,floatmin(Float64))
            sufficient+=conj(coefficient)*residual/variance
        end
        factor=problem.likelihood===:legacy ? 2.0 : 2sqrt(2.0)
        value=-factor*sufficient
        for coordinate in 1:2
            bit=problem.layout.bit_indices[coordinate,tone]
            if bit==0 && coordinate==2 && m.ldpc_scope===:block && isodd(code.n) && tone==length(problem.layout.coded_idx)
                continue
            end
            1<=bit<=code.n && !assigned[bit] || throw(ArgumentError("carrier mapping must assign each codeword bit exactly once"))
            metrics[bit]=clamp(coordinate==1 ? real(value) : imag(value),-20.0,20.0)
            assigned[bit]=true
        end
    end
    metrics
end
function channel_metrics!(metrics,assigned,m,code,kernels,responses_by_symbol,soft_by_symbol;folds=3)
    length(kernels)==length(responses_by_symbol)==length(soft_by_symbol)>0 || throw(DimensionMismatch("one problem, fitted response, and soft grid is required per symbol"))
    length(metrics)==length(assigned)==code.n || throw(DimensionMismatch("one metric is required per coded bit"))
    fill!(assigned,false)
    for symbol in eachindex(kernels)
        length(responses_by_symbol[symbol])==folds || throw(DimensionMismatch("one fitted response is required per soft-information fold"))
        metrics_block!(metrics,assigned,m,code,kernels[symbol],responses_by_symbol[symbol],soft_by_symbol[symbol])
    end
    all(assigned) || throw(ArgumentError("carrier mapping omitted codeword bits"))
    all(isfinite,metrics) || throw(ArgumentError("ICI channel metrics must be finite"))
    metrics
end
end
