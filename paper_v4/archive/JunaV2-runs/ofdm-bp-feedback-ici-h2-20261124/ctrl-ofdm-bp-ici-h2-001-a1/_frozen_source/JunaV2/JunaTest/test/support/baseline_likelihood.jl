module BaselineLikelihood
using JunaCore, Statistics, LinearAlgebra
const J = JunaCore.Juna

const VARIANTS = [(; name="v$(Int(v))g$(Int(g))q$(Int(q))", variance=v, gain=g, qpsk=q)
                  for v in (false,true) for g in (false,true) for q in (false,true)]

function fitted_weights(m, layouts, observations; mode=m.mode)
    length(layouts)==length(observations)>0 || throw(DimensionMismatch("one layout per observation"))
    mode in (:standard,:pfft) || throw(ArgumentError("baseline mode required"))
    mode===:standard && return [ones(ComplexF64,size(y,1)) for y in observations]
    m.partial_fft_combiner===:anchored || throw(ArgumentError("anchored combiner required"))
    J._frame_anchored_weights(m,layouts,observations)
end

function front_end(m, layouts, observations; mode=m.mode)
    m.bpc==2 || throw(ArgumentError("this experiment tests QPSK"))
    weights=fitted_weights(m,layouts,observations;mode)
    carriers=mode===:standard ? [J._sum_branches(y) for y in observations] :
        [vec(transpose(w)*y) for (w,y) in zip(weights,observations)]
    response=Vector{ComplexF64}[];equalized=Vector{ComplexF64}[]
    beta=Float64[];reference_gain=Float64[]
    for (layout,y) in zip(layouts,carriers)
        positions=layout.active_rank[layout.pilot_idx]
        pilots=y[layout.pilot_idx]./layout.pilot_syms
        h=zeros(ComplexF64,length(y))
        h[layout.active]=[J._interp_response(positions,pilots,layout.active_rank[k]) for k in layout.active]
        eq=J._residual_pilot_equalize(m,layout,copy(y))
        push!(response,h);push!(equalized,eq)
        push!(beta,max(J._pilot_mse(layout,eq),J._BETA_FLOOR))
        push!(reference_gain,max(mean(abs2,h[layout.active]),eps(Float64)))
    end
    (;weights,carriers,response,equalized,beta,reference_gain)
end

function omit_pilot(layout, held)
    keep=findall(!=(held),layout.pilot_idx)
    length(keep)==length(layout.pilot_idx)-1 || throw(ArgumentError("held carrier must be a pilot"))
    J._Layout(layout.signature,layout.active,layout.pilot_idx[keep],layout.data_idx,
        layout.pilot_syms[keep],layout.bands,layout.band_ids,layout.active_rank,
        layout.coded_idx,layout.bit_indices)
end

function excluded_weights(m, layouts, observations, held; mode=m.mode)
    reduced=[omit_pilot(layout,held) for layout in layouts]
    fitted_weights(m,reduced,observations;mode)
end

function prediction(layout,y,held)
    row=findfirst(==(held),layout.pilot_idx)
    row===nothing && throw(ArgumentError("held carrier must be a pilot"))
    keep=[i for i in eachindex(layout.pilot_idx) if i!=row]
    length(keep)>=2 || throw(ArgumentError("at least three pilots required"))
    positions=layout.active_rank[layout.pilot_idx[keep]]
    h=y[layout.pilot_idx[keep]]./layout.pilot_syms[keep]
    x=layout.active_rank[held];left=searchsortedlast(positions,x)
    factor=if left==0 || left==length(positions)
        2.0
    else
        a=(x-positions[left])/(positions[left+1]-positions[left])
        1+(1-a)^2+a^2
    end
    predicted=J._interp_response(positions,h,x)*layout.pilot_syms[row]
    (;predicted,factor,error=abs2(y[held]-predicted)/factor)
end

function pilot_variance(m, layouts, observations, front; refit=true,mode=m.mode)
    shared=all(l.pilot_idx==layouts[1].pilot_idx for l in layouts)
    shared || throw(ArgumentError("the controlled experiment requires shared pilot positions"))
    all(length(l.pilot_idx)>=max(m.partial_fft_parts+1,3) for l in layouts) ||
        throw(ArgumentError("insufficient pilots for an excluded fit"))
    errors=zeros(length(layouts[1].pilot_idx),length(layouts))
    for (row,held) in enumerate(layouts[1].pilot_idx)
        weights=refit && mode===:pfft ? excluded_weights(m,layouts,observations,held;mode) : front.weights
        for s in eachindex(layouts)
            y=refit && mode===:pfft ? vec(transpose(weights[s])*observations[s]) : front.carriers[s]
            errors[row,s]=prediction(layouts[s],y,held).error
        end
    end
    raw=vec(mean(errors;dims=1))
    floor=[max(eps(Float64),1e-8*mean(abs2,y[l.active])) for (l,y) in zip(layouts,front.carriers)]
    (;variance=max.(raw,floor),raw,floor,errors)
end

# Positive values favor bit zero. Only the existing decoder boundary negates
# these values to the core's channel-metric convention.
function inputs(m,code,layouts,front,variances,variant)
    m.bpc==2 || throw(ArgumentError("QPSK required"))
    length(variances)==length(layouts) || throw(DimensionMismatch("one variance per symbol"))
    all(v->isfinite(v)&&v>0,variances) || throw(ArgumentError("positive finite variance required"))
    output=zeros(code.n);assigned=falses(code.n)
    q=variant.qpsk ? sqrt(2.0) : 1.0
    for (s,layout) in enumerate(layouts)
        g2=front.reference_gain[s]
        for (tone,k) in enumerate(layout.coded_idx)
            value=if variant.gain
                denominator=variant.variance ? variances[s] : front.beta[s]*g2
                2q*conj(front.response[s][k])*front.carriers[s][k]/denominator
            else
                beta=variant.variance ? variances[s]/g2 : front.beta[s]
                2q*front.equalized[s][k]/beta
            end
            for coordinate in 1:2
                bit=layout.bit_indices[coordinate,tone]
                0<bit<=code.n && !assigned[bit] || throw(ArgumentError("codeword mapping must assign each bit once"))
                output[bit]=coordinate==1 ? real(value) : imag(value)
                assigned[bit]=true
            end
        end
    end
    all(assigned) || throw(ArgumentError("incomplete codeword mapping"))
    all(isfinite,output) || error("nonfinite decoder input")
    output
end
end
