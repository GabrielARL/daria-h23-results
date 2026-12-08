module TwoLFM
using FFTW, LinearAlgebra
include(joinpath(@__DIR__, "..", "receiver_diagnostics", "tracking.jl"))

struct Geometry
    fs::Float64
    chirp_samples::Int
    guard_samples::Int
    payload_samples::Int
    packet_samples::Int
    payload_start::Int
    tail_start::Int
    bandwidth::Float64
end

function Geometry(;fs=9600.0,chirp_samples=480,guard_samples=480,
        payload_samples=7680,packet_samples=9600,bandwidth=0.8)
    isfinite(fs) && fs>0 && isfinite(bandwidth) && 0<bandwidth<1 ||
        throw(ArgumentError("invalid LFM sample rate or bandwidth"))
    chirp_samples>=32 && guard_samples>=0 && payload_samples>0 ||
        throw(ArgumentError("invalid LFM sample counts"))
    2*(chirp_samples+guard_samples)+payload_samples==packet_samples ||
        throw(ArgumentError("two chirps, guards and payload must fill the frame"))
    Geometry(fs,chirp_samples,guard_samples,payload_samples,packet_samples,
        chirp_samples+guard_samples,packet_samples-chirp_samples,bandwidth)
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

# Variable projection uses a common set of arrival delays at both chirps.
# The complex gain of every arrival is independent at the two endpoints.
# A switched strongest arrival cannot change the common spacing by itself.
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

function shared_arrivals(rx,g,single;fc=25000.0)
    # Windows contain the identified chirps and adjacent guards, with fixed
    # samples across all candidate models. No payload objective is evaluated.
    margin=min(64,g.guard_samples÷4,g.chirp_samples÷4)
    windows=[max(0,floor(Int,start)-margin):min(length(rx)-1,ceil(Int,start+g.chirp_samples)+margin)
             for start in (single[1],single[1]+g.tail_start+single[2])]
    objective=z->arrival_fit(rx,g,z,windows;fc).cost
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
    coarse=Vector{Float64}[]
    # Keep a start in every admissible physical-frequency region. Ranking
    # all starts around the strongest single arrival can discard the correct
    # shared support before optimization when endpoint gains switch.
    for frequency in -150.0:10.0:150.0
        fc+frequency>0 || continue
        drift=g.tail_start*(1/(1+frequency/fc)-1)
        abs(drift)<=0.005g.tail_start || continue
        center=one[1]+(frequency-one_frequency)/chirp_slope
        seeds=Vector{Float64}[]
        for offset in (-8.0,-4.0,0.0,4.0,8.0), separation in (2.0,4.0,8.0,12.0,16.0,24.0,32.0)
            push!(seeds,[center+resolution_scale*offset,
                         center+resolution_scale*(offset+separation),drift])
        end
        start=seeds[argmin(objective.(seeds))]
        push!(coarse,refine(objective,start;steps=fill(0.5resolution_scale,3),
                            iterations=90,tolerance=1e-4))
    end
    sort!(coarse;by=objective)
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
    (;parameters,fit,delays,chosen,criteria,windows)
end

function acquire(received,g::Geometry=Geometry();fc=25000.0)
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
        cp_used=false,data_pilots_used=false,carrier_frequency_hz=Float64(fc),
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
        lfm_samples=2g.chirp_samples,
        guard_samples=2g.guard_samples,transmit_samples=g.packet_samples,
        input_samples=length(rx),payload_samples=g.payload_samples,output_samples=length(output))
    (;waveform=output,diagnostics=diagnostic)
end
end
