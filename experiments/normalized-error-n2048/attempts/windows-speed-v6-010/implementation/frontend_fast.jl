module DARIAFastFrontend
using FFTW, LinearAlgebra
const FrozenLFM = getfield(parentmodule(@__MODULE__), :FrozenLFM)
const TrackingDiagnostics = FrozenLFM.TrackingDiagnostics

const Geometry = FrozenLFM.Geometry

using LinearAlgebra.BLAS: @blasfunc
const BlasInt = LinearAlgebra.BlasInt
const libblastrampoline = LinearAlgebra.BLAS.libblastrampoline

# Keep LAPACK's native QR algorithm and workspace size; reuse its large Q*B
# scratch array instead of allocating it for every objective evaluation.
function apply_q!(factor,tau,rhs,work,lwork)
    m,k=size(factor)
    info=Ref{BlasInt}(0)
    ccall((@blasfunc(zunmqr_),libblastrampoline),Cvoid,
          (Ref{UInt8},Ref{UInt8},Ref{BlasInt},Ref{BlasInt},Ref{BlasInt},
           Ptr{ComplexF64},Ref{BlasInt},Ptr{ComplexF64},Ptr{ComplexF64},
           Ref{BlasInt},Ptr{ComplexF64},Ref{BlasInt},Ref{BlasInt},Clong,Clong),
          'L','C',m,1,k,factor,max(1,stride(factor,2)),tau,rhs,
          max(1,stride(rhs,2)),work,lwork,info,1,1)
    LinearAlgebra.LAPACK.chklapackerror(info[])
    rhs
end

function qr_workspace(n,k)
    factor=zeros(ComplexF64,n,k)
    tau=zeros(ComplexF64,k)
    rhs=Matrix{ComplexF64}(undef,n,1)
    work=Vector{ComplexF64}(undef,1)
    apply_q!(factor,tau,rhs,work,BlasInt(-1))
    resize!(work,Int(real(work[1])))
    (;rhs,work,coefficients=Vector{ComplexF64}(undef,k),rank_work=ones(ComplexF64,1))
end

function solve_arrivals!(factor,observation,workspace)
    decomposition=qr!(factor,ColumnNorm())
    k=size(factor,2)
    smax=abs(factor[1])
    full_rank=smax!=0
    if full_rank && k==2
        smin,_,_=LinearAlgebra.LAPACK.laic1!(2,workspace.rank_work,smax,view(factor,1:1,2),factor[2,2])
        smax,_,_=LinearAlgebra.LAPACK.laic1!(1,workspace.rank_work,smax,view(factor,1:1,2),factor[2,2])
        full_rank=!(smax*(k*eps(Float64))>smin)
    end
    # Coincident/vanishing arrivals retain Julia's original minimum-norm path.
    full_rank || return decomposition\observation
    copyto!(workspace.rhs,observation)
    apply_q!(factor,decomposition.τ,workspace.rhs,workspace.work,BlasInt(length(workspace.work)))
    ldiv!(UpperTriangular(view(factor,1:k,1:k)),view(workspace.rhs,1:k,:))
    @inbounds for i in 1:k
        workspace.coefficients[decomposition.p[i]]=workspace.rhs[i]
    end
    workspace.coefficients
end

@inline function chirp(g,q,direction)
    0<=q<g.chirp_samples || return 0.0im
    sinpi(q/g.chirp_samples)^2 * cispi(direction*g.bandwidth*(q-g.chirp_samples/2)^2/g.chirp_samples)
end

function wrap(payload,g::Geometry)
    length(payload)>=g.payload_samples && all(isfinite,payload) ||
        throw(ArgumentError("invalid OFDM payload samples"))
    all(iszero,@view(payload[g.payload_samples+1:end])) ||
        throw(ArgumentError("LFM wrapping would discard nonzero payload samples"))
    power=sum(abs2,@view(payload[1:g.payload_samples]))/g.payload_samples
    power>0 || throw(ArgumentError("empty OFDM payload energy"))
    front=ComplexF64[chirp(g,q,1) for q in 0:g.chirp_samples-1]
    front .*= sqrt(power/(sum(abs2,front)/length(front)))
    output=zeros(ComplexF64,g.packet_samples)
    output[1:g.chirp_samples]=front
    output[g.payload_start+1:g.payload_start+g.payload_samples]=payload[1:g.payload_samples]
    output[g.tail_start+1:end]=conj.(front)
    output
end

# Independent complex gain at each LFM allows channel phase to change between
# endpoints. No phase difference across the packet is interpreted as CFO.
function pulse_score(rx,g,start,scale,frequency,direction)
    lo=max(0,ceil(Int,start)); hi=min(length(rx)-1,floor(Int,start+scale*g.chirp_samples))
    lo<=hi || return 0.0
    z=0.0im; ex=0.0; ey=0.0
    for t in lo:hi
        ref=chirp(g,(t-start)/scale,direction)*cis(2pi*frequency*t/g.fs)
        z+=conj(ref)*rx[t+1]; ex+=abs2(ref); ey+=abs2(rx[t+1])
    end
    ex>0 && ey>0 ? abs2(z)/(ex*ey) : 0.0
end

function scores(rx,g,x)
    timing,drift,frequency=x
    scale=1+drift/g.tail_start
    -16<=timing<=min(1600,length(rx)-g.packet_samples+128) && abs(drift)<=0.005g.tail_start && abs(frequency)<=150 || return (0.0,0.0)
    a=pulse_score(rx,g,timing,scale,frequency,1)
    b=pulse_score(rx,g,timing+scale*g.tail_start,scale,frequency,-1)
    (a,b)
end

# Deterministic Nelder-Mead with a fixed iteration budget.
function refine(objective,x;steps=ones(length(x)),iterations=180,tolerance=1e-5)
    n=length(x)
    vertices=[copy(x)]
    for j in 1:n
        y=copy(x); y[j]+=steps[j]; push!(vertices,y)
    end
    vals=objective.(vertices)
    for _ in 1:iterations
        order=sortperm(vals); vertices=vertices[order]; vals=vals[order]
        maximum(norm(p-vertices[1]) for p in vertices)<tolerance && break
        center=sum(vertices[1:n])/n
        reflected=2center-vertices[end]; fr=objective(reflected)
        if fr<vals[1]
            expanded=center+2*(reflected-center); fe=objective(expanded)
            vertices[end],vals[end]=fe<fr ? (expanded,fe) : (reflected,fr)
        elseif fr<vals[n]
            vertices[end],vals[end]=reflected,fr
        else
            contracted=fr<vals[end] ? center+0.5*(reflected-center) : center+0.5*(vertices[end]-center)
            fc=objective(contracted)
            if fc<min(fr,vals[end])
                vertices[end],vals[end]=contracted,fc
            else
                for j in 2:n+1
                    vertices[j]=(vertices[1]+vertices[j])/2
                    vals[j]=objective(vertices[j])
                end
            end
        end
    end
    vertices[argmin(vals)]
end

function correct(rx,g,x)
    timing,drift,frequency=x; scale=1+drift/g.tail_start
    output=zeros(ComplexF64,g.packet_samples)
    for i in 0:g.payload_samples-1
        t=timing+scale*(g.payload_start+i)
        output[i+1]=TrackingDiagnostics._sinc_sample(rx,t)*cis(-2pi*frequency*t/g.fs)
    end
    output
end

# The input is a corrected OFDM vector. Only fixed known pilot carriers enter
# prediction or normalization; payload decisions and decoder outputs are absent.
function pilot_prediction_score(waveform;nc,np,pilot_carriers,pilot_symbols)
    nc isa Integer && np isa Integer && nc>0 && 0<=np<=nc ||
        throw(ArgumentError("invalid FFT or cyclic-prefix length"))
    waveform isa AbstractVector && all(isfinite,waveform) ||
        throw(ArgumentError("pilot scoring requires finite waveform samples"))
    length(pilot_carriers)==length(pilot_symbols)>0 ||
        throw(ArgumentError("one pilot layout is required per OFDM symbol"))
    nsymbols=length(pilot_carriers)
    nsymbols*(nc+np)<=length(waveform) ||
        throw(ArgumentError("waveform is shorter than the pilot layout"))
    per_symbol=Float64[]; predicted_pilots=Vector{ComplexF64}[]; pilot_counts=Int[]
    for symbol in 1:nsymbols
        indices=pilot_carriers[symbol]; known=pilot_symbols[symbol]
        length(indices)==length(known)>=3 ||
            throw(ArgumentError("each symbol requires at least three known pilots"))
        all(k->k isa Integer && 1<=k<=nc,indices) &&
            issorted(indices) && allunique(indices) ||
            throw(ArgumentError("pilot carrier indices must be distinct, increasing FFT bins"))
        all(x->isfinite(x) && !iszero(x),known) ||
            throw(ArgumentError("known pilot values must be finite and nonzero"))
        start=(symbol-1)*(nc+np)+np+1
        carriers=fft(ComplexF64.(view(waveform,start:start+nc-1)))
        observed=carriers[indices]
        all(isfinite,observed) || throw(ArgumentError("pilot FFT values must be finite"))
        amplitude=maximum(abs,observed)
        if amplitude==0
            push!(per_symbol,Inf); push!(predicted_pilots,zeros(ComplexF64,length(indices)))
            push!(pilot_counts,length(indices)); continue
        end
        y=observed/amplitude; h=y./known; predictions=zero(y); residual=0.0
        for held in eachindex(indices)
            left=held-1; right=held+1
            estimate,factor = if left<1
                (h[right],2.0)
            elseif right>length(indices)
                (h[left],2.0)
            else
                fraction=(indices[held]-indices[left])/(indices[right]-indices[left])
                ((1-fraction)*h[left]+fraction*h[right],1+(1-fraction)^2+fraction^2)
            end
            predictions[held]=estimate*known[held]
            residual+=abs2(y[held]-predictions[held])/factor
        end
        # Common complex gain cancels. The endpoint factors include noise in
        # the excluded pilot and in the pilots used to predict it.
        push!(per_symbol,residual/sum(abs2,y))
        push!(predicted_pilots,predictions*amplitude)
        push!(pilot_counts,length(indices))
    end
    (;score=sum(per_symbol)/nsymbols,per_symbol,predicted_pilots,pilot_counts,
      method=:excluded_frequency_pilots)
end

function select_pilot_candidate(candidates;bic_selected_id,relative_margin=0.0)
    isfinite(relative_margin) && 0<=relative_margin<=1 ||
        throw(ArgumentError("relative pilot-score margin must lie between zero and one"))
    !isempty(candidates) && allunique(getproperty.(candidates,:id)) ||
        throw(ArgumentError("candidate IDs must be nonempty and distinct"))
    baseline=findfirst(c->c.id==bic_selected_id,candidates)
    baseline!==nothing || throw(ArgumentError("the BIC-selected candidate is missing"))
    all(c->c.score isa Real && !isnan(c.score) && c.score>=0,candidates) ||
        throw(ArgumentError("pilot scores must be nonnegative or positive infinity"))
    eligible=[(!hasproperty(c,:eligible) || c.eligible) && isfinite(c.score) for c in candidates]
    selected=baseline; status=:no_eligible_candidate
    if any(eligible)
        # Evaluate the BIC choice first, so an exact tie cannot replace it.
        order=[baseline;filter(!=(baseline),collect(eachindex(candidates)))]
        best=first(filter(i->eligible[i],order))
        for i in order
            eligible[i] && candidates[i].score<candidates[best].score && (best=i)
        end
        threshold=candidates[baseline].score*(1-relative_margin)
        if !eligible[baseline] || candidates[best].score<threshold
            selected=best
        end
        status=selected==baseline ? :bic_retained : :pilot_selected
    end
    (;selected_id=candidates[selected].id,bic_selected_id,status,relative_margin,
      scores=[(;id=c.id,score=c.score,eligible=eligible[i]) for (i,c) in enumerate(candidates)])
end

function pilot_candidate_guard(;nc,np,pilot_carriers,pilot_symbols,relative_margin=0.0)
    function guard(context)
        hasproperty(context,:candidates) && hasproperty(context,:bic_selected_id) ||
            throw(ArgumentError("pilot candidate guard requires candidates and bic_selected_id"))
        scored=[(;id=c.id,eligible=c.acquired,
            score=pilot_prediction_score(c.waveform;nc,np,pilot_carriers,pilot_symbols).score)
            for c in context.candidates]
        select_pilot_candidate(scored;bic_selected_id=context.bic_selected_id,
            relative_margin=relative_margin)
    end
end

# Variable projection uses a common set of arrival delays at both chirps.
# The complex gain of every arrival is independent at the two endpoints.
# Shared delays constrain correspondence while arrivals remain observable at
# both endpoints; a vanishing component can leave delay and drift ambiguous.
function arrival_fit(rx,g,z,windows;fc=25000.0)
    delays=z[1:end-1]; drift=z[end]; scale=1+drift/g.tail_start
    frequency=fc*(1/scale-1)
    stop=min(1600,length(rx)-g.packet_samples+128)
    valid=all(isfinite,z) && all(-16 .<= delays .<= stop) &&
        abs(drift)<=0.005g.tail_start && abs(frequency)<=150
    valid || return (;cost=Inf,scores=(0.0,0.0),
        gains=[zeros(ComplexF64,length(delays)) for _ in 1:2],
        powers=[zeros(length(delays)) for _ in 1:2])
    endpoint_scores=Float64[]; gains=Vector{ComplexF64}[]; powers=Vector{Float64}[]
    for (direction,indices) in zip((1,-1),windows)
        basis=Matrix{ComplexF64}(undef,length(indices),length(delays))
        for (j,delay) in enumerate(delays), (i,t) in enumerate(indices)
            start=delay+(direction==1 ? 0 : scale*g.tail_start)
            basis[i,j]=chirp(g,(t-start)/scale,direction)*cis(2pi*frequency*t/g.fs)
        end
        observation=rx[indices .+ 1]
        energy=sum(abs2,observation)
        # Pivoted QR supports a vanishing second arrival without unstable
        # normal-equation inversion when two candidate delays coincide.
        coefficients=qr(basis,ColumnNorm())\observation
        residual=sum(abs2,observation-basis*coefficients)
        push!(endpoint_scores,energy>0 ? clamp(1-residual/energy,0.0,1.0) : 0.0)
        push!(gains,coefficients)
        push!(powers,[abs2(coefficients[j])*sum(abs2,@view(basis[:,j]))/max(energy,eps())
                      for j in axes(basis,2)])
    end
    (;cost=1-sum(endpoint_scores)/2,scores=Tuple(endpoint_scores),gains,powers)
end

# Objective evaluations reuse endpoint data and QR buffers. The diagnostic
# arrival_fit above remains the frozen reference implementation.
function arrival_objective(rx,g,windows;fc=25000.0)
    endpoints=map(zip((1,-1),windows)) do (direction,indices)
        observation=rx[indices .+ 1]
        n=length(indices)
        (;direction,indices,observation,energy=sum(abs2,observation),
          basis=(Matrix{ComplexF64}(undef,n,1),Matrix{ComplexF64}(undef,n,2)),
          factor=(Matrix{ComplexF64}(undef,n,1),Matrix{ComplexF64}(undef,n,2)),
          qr_work=(qr_workspace(n,1),qr_workspace(n,2)),
          prediction=Vector{ComplexF64}(undef,n),residual=Vector{ComplexF64}(undef,n),
          phases=Vector{ComplexF64}(undef,n))
    end
    z->arrival_cost!(endpoints,rx,g,z,Float64(fc))
end

function arrival_cost!(endpoints,rx,g,z,fc)
    k=length(z)-1
    scale=1+z[end]/g.tail_start
    frequency=fc*(1/scale-1)
    stop=min(1600,length(rx)-g.packet_samples+128)
    valid=all(isfinite,z) && all(d->-16<=d<=stop,@view(z[1:k])) &&
        abs(z[end])<=0.005g.tail_start && abs(frequency)<=150
    valid || return Inf
    k in (1,2) || error("Only one- and two-arrival models are registered")
    scores=Vector{Float64}(undef,2)
    for (endpoint_index,endpoint) in enumerate(endpoints)
        basis=endpoint.basis[k]
        @inbounds for (i,t) in enumerate(endpoint.indices)
            endpoint.phases[i]=cis(2pi*frequency*t/g.fs)
        end
        @inbounds for j in 1:k
            start=z[j]+(endpoint.direction==1 ? 0 : scale*g.tail_start)
            for (i,t) in enumerate(endpoint.indices)
                basis[i,j]=chirp(g,(t-start)/scale,endpoint.direction)*endpoint.phases[i]
            end
        end
        copyto!(endpoint.factor[k],basis)
        coefficients=solve_arrivals!(endpoint.factor[k],endpoint.observation,endpoint.qr_work[k])
        mul!(endpoint.prediction,basis,coefficients)
        @. endpoint.residual=endpoint.observation-endpoint.prediction
        residual=sum(abs2,endpoint.residual)
        scores[endpoint_index]=endpoint.energy>0 ? clamp(1-residual/endpoint.energy,0.0,1.0) : 0.0
    end
    1-sum(scores)/2
end

function shared_arrivals(rx,g,single;fc=25000.0)
    # Windows contain the identified chirps and adjacent guards, with fixed
    # samples across all candidate models. No payload objective is evaluated.
    margin=min(64,g.guard_samples÷4,g.chirp_samples÷4)
    windows=[max(0,floor(Int,start)-margin):min(length(rx)-1,ceil(Int,start+g.chirp_samples)+margin)
             for start in (single[1],single[1]+g.tail_start+single[2])]
    objective=arrival_objective(rx,g,windows;fc)
    original=single[1:2]
    seed=copy(original)
    # A missing chirp can leave the coarse search at an invalid boundary.
    # Keep that candidate, but give the residual fit a valid starting point.
    lower=max(-0.005g.tail_start,-150g.tail_start/(fc+150))
    upper=min(0.005g.tail_start,fc>150 ? 150g.tail_start/(fc-150) : Inf)
    seed[1]=clamp(seed[1],-16,min(1600,length(rx)-g.packet_samples+128))
    seed[2]=clamp(seed[2],lower,upper)
    refined=refine(objective,seed;steps=[0.5,0.5],iterations=240,tolerance=1e-8)
    # Retain the original single-arrival solution as an exact candidate.
    singles=[original,seed,refined]
    one=singles[argmin(objective.(singles))]
    resolution_scale=0.8/g.bandwidth
    one_frequency=fc*(1/(1+one[2]/g.tail_start)-1)
    chirp_slope=g.fs*g.bandwidth/g.chirp_samples
    frequencies=[frequency for frequency in -150.0:10.0:150.0
                 if fc+frequency>0 && abs(g.tail_start*(1/(1+frequency/fc)-1))<=0.005g.tail_start]
    coarse=Vector{Vector{Float64}}(undef,length(frequencies))
    Threads.@threads :static for index in eachindex(frequencies)
        frequency=frequencies[index]
        local_objective=arrival_objective(rx,g,windows;fc)
        drift=g.tail_start*(1/(1+frequency/fc)-1)
        center=one[1]+(frequency-one_frequency)/chirp_slope
        seeds=Vector{Float64}[]
        for offset in (-8.0,-4.0,0.0,4.0,8.0), separation in (2.0,4.0,8.0,12.0,16.0,24.0,32.0)
            push!(seeds,[center+resolution_scale*offset,center+resolution_scale*(offset+separation),drift])
        end
        start=seeds[argmin(local_objective.(seeds))]
        coarse[index]=refine(local_objective,start;steps=fill(0.5resolution_scale,3),
                             iterations=90,tolerance=1e-4)
    end
    coarse=coarse[sortperm(objective.(coarse))]
    fitted=[refine(objective,z;steps=fill(0.5resolution_scale,3),iterations=260,tolerance=1e-8)
            for z in coarse[1:min(3,length(coarse))]]
    two=fitted[argmin(objective.(fitted))]
    # Unit-energy endpoint normalization gives the two chirps equal weight.
    # BIC assumes common residual variance after that normalization, not
    # common unnormalized receiver-noise variance. Two complex gains per
    # arrival, shared delays and one drift give 5K+1 real parameters.
    nobs=2sum(length,windows)
    bic=z->nobs*log(max(objective(z),64eps(Float64)))+(5(length(z)-1)+1)*log(nobs)
    criteria=(bic(one),bic(two))
    selected=criteria[2]<criteria[1] ? two : one
    delays=sort(selected[1:end-1]); z=[delays;selected[end]]
    fit=arrival_fit(rx,g,z,windows;fc)
    chosen=argmax(fit.powers[1]+fit.powers[2])
    scale=1+z[end]/g.tail_start
    parameters=[delays[chosen],z[end],fc*(1/scale-1)]
    # Keep the actual BIC competitors as well as the original single-arrival
    # solution. Constructing these records does not resample the payload.
    function candidate(id,raw;original_parameters=nothing)
        arrival_delays=sort(raw[1:end-1]); ordered=[arrival_delays;raw[end]]
        candidate_fit=arrival_fit(rx,g,ordered,windows;fc)
        selected_arrival=argmax(candidate_fit.powers[1]+candidate_fit.powers[2])
        candidate_scale=1+raw[end]/g.tail_start
        candidate_parameters=original_parameters===nothing ?
            [arrival_delays[selected_arrival],raw[end],fc*(1/candidate_scale-1)] :
            copy(original_parameters)
        bounded=abs(raw[end])>=0.00499g.tail_start || abs(candidate_parameters[3])>=149.9
        (;id,parameters=candidate_parameters,delays=arrival_delays,chosen=selected_arrival,
          fit=candidate_fit,acquired=min(candidate_fit.scores...)>=0.08 && !bounded,
          eligibility_score=:shared_chirp_windows,
          original_pulse_scores=original_parameters===nothing ? nothing : scores(rx,g,original_parameters))
    end
    retained=[candidate(:original_single,original;original_parameters=single),
        candidate(:best_single,one),candidate(:two_arrival,two)]
    bic_selected_id=criteria[2]<criteria[1] ? :two_arrival : :best_single
    (;parameters,fit,delays,chosen,criteria,windows,candidates=retained,bic_selected_id)
end

function acquire(received,g::Geometry=Geometry();fc=25000.0,pilot_guard=nothing)
    isfinite(fc) && fc>0 || throw(ArgumentError("carrier frequency must be finite and positive"))
    received isa AbstractVector && length(received)>=g.packet_samples && all(isfinite,received) ||
        throw(ArgumentError("LFM receiver requires a finite complete packet window"))
    rx=ComplexF64.(received)
    amplitude=maximum(abs,rx)
    normalized=amplitude>0 ? rx/amplitude : copy(rx)
    nfft=nextpow(2,length(rx)+g.chirp_samples-1)
    padded=zeros(ComplexF64,nfft); padded[1:length(rx)]=normalized
    spectrum=fft(padded)
    lags=length(rx)-g.chirp_samples+1
    energies=cumsum([0.0;abs2.(normalized)])
    window_energy=energies[g.chirp_samples+1:end]-energies[1:end-g.chirp_samples]
    candidates=Vector{Float64}[]
    front_stop=min(1600,length(rx)-g.packet_samples+128)
    for frequency in -150.0:10.0:150.0
        peaks=Int[]
        for direction in (1,-1)
            template=ComplexF64[chirp(g,q,direction)*cis(2pi*frequency*q/g.fs) for q in 0:g.chirp_samples-1]
            fill!(padded,0); padded[1:g.chirp_samples]=conj.(reverse(template))
            corr=abs2.(ifft(spectrum.*fft(padded))[g.chirp_samples:g.chirp_samples+lags-1])
            corr ./= max.(window_energy.*sum(abs2,template),eps())
            low=direction==1 ? 0 : max(0,g.tail_start-64)
            high=direction==1 ? front_stop : min(lags-1,g.tail_start+front_stop+64)
            p=low+argmax(@view(corr[low+1:high+1]))-1
            push!(peaks,p)
        end
        drift=g.tail_start*(1/(1+frequency/fc)-1)
        push!(candidates,[Float64(peaks[1]),drift])
    end
    # Common acoustic motion scales the passband carrier and baseband time
    # together: received[t]=signal[(t-delay)/scale]*exp(j*2pi*fc*(1/scale-1)*t/fs).
    # Imposing this physical relation resolves the chirp delay/CFO ambiguity.
    parameters=z->[z[1],z[2],fc*(1/(1+z[2]/g.tail_start)-1)]
    objective=z->-sqrt(prod(scores(normalized,g,parameters(z))))
    sort!(candidates;by=objective)
    fitted=[refine(objective,z) for z in candidates[1:5]]
    single=parameters(fitted[argmin(objective.(fitted))])
    shared=shared_arrivals(normalized,g,single;fc)
    bic_shared=shared
    guard_diagnostics=nothing
    selected_id=shared.bic_selected_id
    if pilot_guard!==nothing
        # The optional callback receives corrected candidates and fixed chirp
        # diagnostics. The normal acquisition path performs no extra correction.
        context=(;candidates=[merge(c,(;waveform=c.acquired ? correct(rx,g,c.parameters) :
            zeros(ComplexF64,g.packet_samples))) for c in shared.candidates],
            bic_selected_id=shared.bic_selected_id)
        applicable(pilot_guard,context) || throw(ArgumentError("pilot_guard must accept the candidate context"))
        decision=pilot_guard(context)
        decision isa Symbol || hasproperty(decision,:selected_id) ||
            throw(ArgumentError("pilot_guard must return a candidate ID or a selected_id field"))
        selected_id=decision isa Symbol ? decision : decision.selected_id
        selected_id isa Symbol || throw(ArgumentError("pilot_guard candidate ID must be a symbol"))
        selected=findfirst(c->c.id==selected_id,shared.candidates)
        selected!==nothing || throw(ArgumentError("pilot_guard returned an unknown candidate ID"))
        selected_candidate=shared.candidates[selected]
        selected_candidate.acquired || selected_id==shared.bic_selected_id ||
            throw(ArgumentError("pilot_guard selected a candidate that failed chirp acquisition"))
        if selected_id!=shared.bic_selected_id
            shared=merge(shared,(;parameters=selected_candidate.parameters,fit=selected_candidate.fit,
                delays=selected_candidate.delays,chosen=selected_candidate.chosen))
        end
        guard_diagnostics=(;selected_id,bic_selected_id=shared.bic_selected_id,
            changed=selected_id!=shared.bic_selected_id,
            diagnostics=decision isa Symbol ? nothing : decision)
    end
    x=shared.parameters
    a,b=shared.fit.scores
    timing,drift,frequency=x; scale=1+drift/g.tail_start
    bound_hit=abs(drift)>=0.00499g.tail_start || abs(frequency)>=149.9
    acquired=min(a,b)>=0.08 && !bound_hit
    output=acquired ? correct(rx,g,x) : zeros(ComplexF64,g.packet_samples)
    diagnostic=(;acquired,timing_samples=timing,time_scale=scale,
        time_scale_ppm=(scale-1)*1e6,frequency_offset_hz=frequency,
        front_score=a,tail_score=b,minimum_score=0.08,bound_hit,
        front_start_samples=timing,tail_start_samples=timing+scale*g.tail_start,
        nominal_lfm_spacing_samples=g.tail_start,scale_limit_ppm=5000,cfo_limit_hz=150,
        cp_used=false,data_pilots_used=pilot_guard!==nothing,carrier_frequency_hz=Float64(fc),
        carrier_correction="fc * (1 / time_scale - 1)",
        model="common acoustic motion; shared arrival delays with independent endpoint gains; no independent oscillator CFO estimate",
        model_order=length(shared.delays),maximum_model_order=2,
        model_selection="BIC on unit-energy-normalized chirp windows; common normalized residual variance; 5K+1 real parameters",
        model_selection_bic=collect(shared.criteria),
        arrival_search="one short fit per admissible 10 Hz frequency region; refine the three lowest chirp residuals",
        arrival_delays_samples=shared.delays,selected_arrival_index=shared.chosen,
        front_arrival_power_fraction=shared.fit.powers[1],tail_arrival_power_fraction=shared.fit.powers[2],
        front_arrival_gain_real=real.(shared.fit.gains[1]),front_arrival_gain_imag=imag.(shared.fit.gains[1]),
        tail_arrival_gain_real=real.(shared.fit.gains[2]),tail_arrival_gain_imag=imag.(shared.fit.gains[2]),
        gain_normalization="received packet peak amplitude",
        score_definition="fraction of chirp-window energy explained by the selected shared-arrival model",
        fit_residual_fraction=shared.fit.cost,
        front_fit_window_samples=[first(shared.windows[1]),last(shared.windows[1])],
        tail_fit_window_samples=[first(shared.windows[2]),last(shared.windows[2])],
        single_arrival_timing_samples=single[1],single_arrival_frequency_offset_hz=single[3],
        bic_selected_id=bic_shared.bic_selected_id,selected_candidate_id=selected_id,
        candidate_corrections=[(;id=c.id,parameters=copy(c.parameters),
            timing_samples=c.parameters[1],time_scale=1+c.parameters[2]/g.tail_start,
            frequency_offset_hz=c.parameters[3],model_order=length(c.delays),
            arrival_delays_samples=copy(c.delays),selected_arrival_index=c.chosen,
            front_score=c.fit.scores[1],tail_score=c.fit.scores[2],acquired=c.acquired,
            eligibility_score=c.eligibility_score,original_pulse_scores=c.original_pulse_scores,
            fit_residual_fraction=c.fit.cost,
            front_arrival_power_fraction=copy(c.fit.powers[1]),tail_arrival_power_fraction=copy(c.fit.powers[2]),
            front_arrival_gain_real=real.(c.fit.gains[1]),front_arrival_gain_imag=imag.(c.fit.gains[1]),
            tail_arrival_gain_real=real.(c.fit.gains[2]),tail_arrival_gain_imag=imag.(c.fit.gains[2]))
            for c in bic_shared.candidates],pilot_guard=guard_diagnostics,
        lfm_samples=2g.chirp_samples,
        guard_samples=2g.guard_samples,transmit_samples=g.packet_samples,
        input_samples=length(rx),payload_samples=g.payload_samples,output_samples=length(output))
    (;waveform=output,diagnostics=diagnostic)
end
end
