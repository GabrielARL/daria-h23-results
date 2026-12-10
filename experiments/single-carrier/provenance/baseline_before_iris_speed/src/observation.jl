"""A received frame and pilot-derived information; contains no payload or true channel."""
struct Observation{P}
    plan::FramePlan
    problem::P
    temporal_config::JT.TemporalConfig
    initial_taps::Matrix{ComplexF64}
    pilot_covariances::Vector{Matrix{ComplexF64}}
    pilot_records::Vector{NamedTuple}
    prior_records::Vector{NamedTuple}
end

function _local_map(plan::FramePlan,s::Int)
    n=plan.data_symbols_per_block;nr=plan.observations_per_block;L=plan.config.taps
    neighbor=zeros(Int,L,nr)
    for k in 1:nr,l in 1:L
        q=k-l+1
        1<=q<=n && (neighbor[l,k]=q)
    end
    # Legacy field names are the unchanged kernel's generic sparse-map API.
    # Their indices here are time samples and delays, never frequency bins.
    (;active=collect(1:nr),data_idx=collect(1:n),fixed_symbols=zeros(ComplexF64,nr),
      bit_indices=plan.bit_indices[s],inner_mask=plan.fixed,inner_bits=plan.fixed_bits,
      symbol_slots=vcat(collect(1:n),zeros(Int,nr-n)),neighbor_idx=neighbor,
      smooth_edges=[(k,k+1) for k in 1:nr-1],pilot_idx=collect(1:plan.config.pilot_symbols),
      ici_half_width=0)
end

function _time_prior(problem,h0,covariances)
    S=size(h0,2);gains=ComplexF64[];precisions=Float64[];records=NamedTuple[]
    for s in 1:S-1
        left=h0[:,s]/problem.scales[s]
        right=h0[:,s+1]/problem.scales[s+1]
        energy=sum(abs2,left)
        energy>0 || throw(ArgumentError("zero training-channel energy"))
        gain=dot(left,right)/energy
        raw=mean(abs2,right-gain*left)
        # Each LS tap vector is counted once. Replicating it across received
        # positions does not create independent pilot estimates.
        noise=(real(tr(covariances[s+1]))/problem.scales[s+1]^2+
               abs2(gain)*real(tr(covariances[s]))/problem.scales[s]^2)/length(left)
        floor=max(problem.variances[s],problem.variances[s+1])/4
        innovation=max(raw-noise,floor)
        push!(gains,gain);push!(precisions,1/innovation)
        push!(records,(;pair=s,gain,raw,noise,floor,innovation,precision=1/innovation,
                        floor_active=raw-noise<=floor))
    end
    JT.TemporalPrior(gains,precisions),records
end

"""Estimate initial FIR taps from the known prefix, then form the solver problem.

Samples must already have symbol timing and carrier offset corrected. No true
channel, transmitted data symbols or payload is accepted by this function.
`noise_variance` optionally supplies a known complex-sample variance, scalar or
one value per block; by default it is estimated from training residuals.
"""
function prepare_observation(plan::FramePlan,received::AbstractVector;
                             noise_variance=nothing)
    nr=plan.observations_per_block;n=plan.data_symbols_per_block
    c=plan.config;S=c.blocks;L=c.taps
    length(received)==nr*S || throw(DimensionMismatch("received frame must contain $(nr*S) samples, including zero-guard channel tails"))
    yraw=reshape(ComplexF64.(received),nr,S)
    all(isfinite,yraw) || throw(ArgumentError("received samples must be finite"))
    supplied=noise_variance===nothing ? nothing :
        noise_variance isa Real ? fill(Float64(noise_variance),S) : Float64.(noise_variance)
    if supplied!==nothing
        length(supplied)==S || throw(DimensionMismatch("one noise variance per block required"))
        all(v->isfinite(v)&&v>=0,supplied) || throw(ArgumentError("noise variances must be finite and nonnegative"))
    end
    h0=zeros(ComplexF64,L,S);scales=zeros(S);variances=zeros(S)
    covariances=Matrix{ComplexF64}[];records=NamedTuple[]
    for s in 1:S
        X=plan.pilot_designs[s]
        pilot_y=@view yraw[1:c.pilot_symbols,s]
        h0[:,s]=X\pilot_y
        residual=pilot_y-X*h0[:,s]
        estimate=sum(abs2,residual)/(c.pilot_symbols-L)
        raw_variance=supplied===nothing ? estimate : supplied[s]
        scales[s]=sqrt(sum(abs2,@view h0[:,s]))
        isfinite(scales[s]) && scales[s]>sqrt(eps(Float64)) ||
            throw(ArgumentError("pilot channel has zero or insufficient energy in block $s"))
        variances[s]=max(raw_variance/scales[s]^2,c.variance_floor)
        covariance=raw_variance*Matrix(inv(Hermitian(X'X)))
        push!(covariances,covariance)
        push!(records,(;block=s,training_rows=c.pilot_symbols,training_rank=rank(X),
            training_condition=cond(X),estimated_noise_variance=estimate,
            applied_noise_variance=raw_variance,scale=scales[s],
            normalized_variance=variances[s],known_noise_variance=supplied!==nothing))
    end
    locals=[_local_map(plan,s) for s in 1:S]
    C0=zeros(ComplexF64,L,nr,S)
    for s in 1:S,k in 1:nr,l in 1:L
        locals[s].neighbor_idx[l,k]>0 && (C0[l,k,s]=h0[l,s]/scales[s])
    end
    problem=(;m=plan.modem,code=plan.code,nbits=c.code_n,fixed=copy(plan.fixed),
        fixed_bits=copy(plan.fixed_bits),locals,C0,y=yraw./reshape(scales,1,:),
        variances,scales)
    prior,prior_records=_time_prior(problem,h0,covariances)
    config=JT.TemporalConfig(ROBUST_CONFIG,prior)
    Observation(plan,problem,config,h0,covariances,records,prior_records)
end

"""Sparse direct time-domain operator for one block, including initial/tail rows."""
function channel_matrix(observation::Observation,C=observation.problem.C0;block::Int=1)
    p=observation.problem;plan=observation.plan
    1<=block<=plan.config.blocks || throw(BoundsError())
    size(C)==size(p.C0) || throw(DimensionMismatch("channel tensor has wrong dimensions"))
    rows=Int[];columns=Int[];values=ComplexF64[]
    for k in 1:plan.observations_per_block,l in 1:plan.config.taps
        q=p.locals[block].neighbor_idx[l,k]
        q==0 && continue
        push!(rows,k);push!(columns,q);push!(values,C[l,k,block])
    end
    sparse(rows,columns,values,plan.observations_per_block,plan.data_symbols_per_block)
end
