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
function refine(objective,x;steps=ones(length(x)),iterations=180)
    n=length(x)
    vertices=[copy(x)]
    for j in 1:n
        y=copy(x); y[j]+=steps[j]; push!(vertices,y)
    end
    vals=objective.(vertices)
    for _ in 1:iterations
        order=sortperm(vals); vertices=vertices[order]; vals=vals[order]
        maximum(norm(p-vertices[1]) for p in vertices)<1e-5 && break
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
    x=parameters(fitted[argmin(objective.(fitted))])
    a,b=scores(normalized,g,x)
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
        model="common acoustic motion; no independent oscillator CFO estimate",
        lfm_samples=2g.chirp_samples,
        guard_samples=2g.guard_samples,transmit_samples=g.packet_samples,
        input_samples=length(rx),payload_samples=g.payload_samples,output_samples=length(output))
    (;waveform=output,diagnostics=diagnostic)
end
end
