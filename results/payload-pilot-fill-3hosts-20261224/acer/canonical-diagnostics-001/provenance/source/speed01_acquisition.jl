module Speed01Acquisition

using LinearAlgebra
using SHA

"""
Source-derived acquisition adapter for SPEED-01.

The reference is the registered `two_lfm/frontend.jl` identified by
`ORIGINAL_FRONTEND_SHA256`. The native chirp, scores, refine, and correct
functions remain in use. This file changes only the following repeated work:

* Cache the front-chirp template spectra and energies for fixed geometry.
* Omit the coarse tail correlation: the reference computes `peaks[2]` but
  constructs every coarse candidate from `peaks[1]` alone.
* Extract the fixed shared-arrival observation vectors and energies once.
* Omit unused gains/powers construction during cost-only fit evaluations.

The search grid, initial vertices, refinement budgets/tolerances, sorting,
tie handling, pivoted QR, residual arithmetic, pilot guard, final correction,
and acquisition diagnostics follow the pinned reference. No objective
memoization, correction reuse, or relaxed floating-point arithmetic is used.
Numerical equivalence must still be established by an external bitwise gate;
this source adapter does not itself constitute such a gate.
"""
const ORIGINAL_FRONTEND_SHA256 = "8759b78cfdd6f8c60b0afb5d3c36eaaf6902fadf661f01dc82988787f0070a49"

const SOURCE_DELTA = (
    cached_front_templates=true,
    unused_coarse_tail_correlation=false,
    fixed_shared_observations=true,
    cost_only_metadata=true,
    objective_memoization=false,
    selected_correction_reuse=false,
    changed_search=false,
    changed_pivoted_qr=false,
)

const _API_CACHE = IdDict{Module,Any}()
const _API_LOCK = ReentrantLock()
const _FrontTemplate = NamedTuple{(:frequency,:spectrum,:energy),
    Tuple{Float64,Vector{ComplexF64},Float64}}
const _GeometryCacheKey = Tuple{Float64,Int,Int,Int,Int,Int,Int,Float64,Int}
const TEMPLATE_CACHE_MAX_ENTRIES = 2
const _TEMPLATE_CACHE = Dict{_GeometryCacheKey,Vector{_FrontTemplate}}()
const _TEMPLATE_ORDER = _GeometryCacheKey[]
const _TEMPLATE_LOCK = ReentrantLock()

"Verify the on-disk source supplying the native acquisition methods."
function verify_native(lfm::Module)
    isdefined(lfm, :acquire) || error("native LFM acquisition is missing")
    paths = unique(String(method.file) for method in methods(getfield(lfm, :acquire)))
    length(paths) == 1 || error("native acquisition methods do not share one source file")
    path = only(paths)
    isfile(path) && !islink(path) || error("native frontend must be a regular source file")
    digest = open(path) do io
        bytes2hex(sha256(io))
    end
    digest == ORIGINAL_FRONTEND_SHA256 || error("native frontend differs from the SPEED-01 reference")
    (; path, sha256=digest)
end

function _native_api(lfm::Module)
    lock(_API_LOCK) do
        get!(_API_CACHE, lfm) do
            # One source-pin check per native module. The campaign's global
            # source-file verification enforces continuing file immutability.
            verify_native(lfm)
            # The following named tuple is a function barrier: its concrete
            # singleton function types specialize the hot acquisition helpers.
            (; chirp=getfield(lfm, :chirp), scores=getfield(lfm, :scores),
                refine=getfield(lfm, :refine), correct=getfield(lfm, :correct),
                fft=getfield(lfm, :fft), ifft=getfield(lfm, :ifft))
        end
    end
end

_geometry_cache_key(g, nfft) = (Float64(g.fs), Int(g.chirp_samples),
    Int(g.guard_samples), Int(g.payload_samples), Int(g.packet_samples),
    Int(g.payload_start), Int(g.tail_start), Float64(g.bandwidth), Int(nfft))

function _build_front_templates(api, g, nfft)
    chirp = api.chirp
    fft = api.fft
    padded = zeros(ComplexF64, nfft)
    [(begin
        template = ComplexF64[chirp(g, q, 1)*cis(2pi*frequency*q/g.fs)
            for q in 0:g.chirp_samples-1]
        fill!(padded, 0)
        padded[1:g.chirp_samples] = conj.(reverse(template))
        (; frequency, spectrum=fft(padded), energy=sum(abs2, template))
    end) for frequency in -150.0:10.0:150.0]
end

function _store_front_templates!(key, bank)
    # Caller holds _TEMPLATE_LOCK. Hits never refresh order, so eviction is
    # deterministic FIFO rather than dependent on dictionary iteration order.
    haskey(_TEMPLATE_CACHE, key) && error("template key already cached")
    if length(_TEMPLATE_ORDER) >= TEMPLATE_CACHE_MAX_ENTRIES
        delete!(_TEMPLATE_CACHE, popfirst!(_TEMPLATE_ORDER))
    end
    _TEMPLATE_CACHE[key] = bank
    push!(_TEMPLATE_ORDER, key)
    bank
end

function _front_templates(api, g, nfft)
    key = _geometry_cache_key(g, nfft)
    lock(_TEMPLATE_LOCK) do
        haskey(_TEMPLATE_CACHE, key) && return _TEMPLATE_CACHE[key]
        # Build first: a failed construction must not discard a valid entry.
        bank = _build_front_templates(api, g, nfft)
        _store_front_templates!(key, bank)
    end
end

function _shared_observations(rx, windows)
    observations = [rx[indices .+ 1] for indices in windows]
    energies = [sum(abs2, observation) for observation in observations]
    (; observations, energies)
end

# With Full=false, every arithmetic operation contributing to cost is retained;
# only the unused gains/powers metadata is omitted. Full=true also returns the
# same candidate diagnostics as the original arrival_fit function.
function _arrival_evaluation(api, rx, g, z, windows, fixed, ::Val{Full}; fc=25000.0) where Full
    chirp = api.chirp
    delays=z[1:end-1]; drift=z[end]; scale=1+drift/g.tail_start
    frequency=fc*(1/scale-1)
    stop=min(1600,length(rx)-g.packet_samples+128)
    valid=all(isfinite,z) && all(-16 .<= delays .<= stop) &&
        abs(drift)<=0.005g.tail_start && abs(frequency)<=150
    if !valid
        return Full ? (;cost=Inf,scores=(0.0,0.0),
            gains=[zeros(ComplexF64,length(delays)) for _ in 1:2],
            powers=[zeros(length(delays)) for _ in 1:2]) : Inf
    end
    endpoint_scores=Float64[]
    gains=Full ? Vector{ComplexF64}[] : nothing
    powers=Full ? Vector{Float64}[] : nothing
    for (endpoint,(direction,indices)) in enumerate(zip((1,-1),windows))
        basis=Matrix{ComplexF64}(undef,length(indices),length(delays))
        for (j,delay) in enumerate(delays), (i,t) in enumerate(indices)
            start=delay+(direction==1 ? 0 : scale*g.tail_start)
            basis[i,j]=chirp(g,(t-start)/scale,direction)*cis(2pi*frequency*t/g.fs)
        end
        observation=fixed.observations[endpoint]
        energy=fixed.energies[endpoint]
        coefficients=qr(basis,ColumnNorm())\observation
        residual=sum(abs2,observation-basis*coefficients)
        push!(endpoint_scores,energy>0 ? clamp(1-residual/energy,0.0,1.0) : 0.0)
        if Full
            push!(gains,coefficients)
            push!(powers,[abs2(coefficients[j])*sum(abs2,@view(basis[:,j]))/max(energy,eps())
                          for j in axes(basis,2)])
        end
    end
    cost=1-sum(endpoint_scores)/2
    Full ? (;cost,scores=Tuple(endpoint_scores),gains,powers) : cost
end

function _shared_arrivals(api,rx,g,single;fc=25000.0)
    refine = api.refine
    scores = api.scores
    margin=min(64,g.guard_samples÷4,g.chirp_samples÷4)
    windows=[max(0,floor(Int,start)-margin):min(length(rx)-1,ceil(Int,start+g.chirp_samples)+margin)
             for start in (single[1],single[1]+g.tail_start+single[2])]
    fixed=_shared_observations(rx,windows)
    objective=z->_arrival_evaluation(api,rx,g,z,windows,fixed,Val(false);fc)
    full_fit=z->_arrival_evaluation(api,rx,g,z,windows,fixed,Val(true);fc)
    original=single[1:2]
    seed=copy(original)
    lower=max(-0.005g.tail_start,-150g.tail_start/(fc+150))
    upper=min(0.005g.tail_start,fc>150 ? 150g.tail_start/(fc-150) : Inf)
    seed[1]=clamp(seed[1],-16,min(1600,length(rx)-g.packet_samples+128))
    seed[2]=clamp(seed[2],lower,upper)
    refined=refine(objective,seed;steps=[0.5,0.5],iterations=240,tolerance=1e-8)
    singles=[original,seed,refined]
    one=singles[argmin(objective.(singles))]
    resolution_scale=0.8/g.bandwidth
    one_frequency=fc*(1/(1+one[2]/g.tail_start)-1)
    chirp_slope=g.fs*g.bandwidth/g.chirp_samples
    coarse=Vector{Float64}[]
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
    nobs=2sum(length,windows)
    bic=z->nobs*log(max(objective(z),64eps(Float64)))+(5(length(z)-1)+1)*log(nobs)
    criteria=(bic(one),bic(two))
    selected=criteria[2]<criteria[1] ? two : one
    delays=sort(selected[1:end-1]); z=[delays;selected[end]]
    fit=full_fit(z)
    chosen=argmax(fit.powers[1]+fit.powers[2])
    scale=1+z[end]/g.tail_start
    parameters=[delays[chosen],z[end],fc*(1/scale-1)]
    function candidate(id,raw;original_parameters=nothing)
        arrival_delays=sort(raw[1:end-1]); ordered=[arrival_delays;raw[end]]
        candidate_fit=full_fit(ordered)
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

function _acquire(api,received,g;fc=25000.0,pilot_guard=nothing)
    scores = api.scores
    refine = api.refine
    correct = api.correct
    fft = api.fft
    ifft = api.ifft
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
    for template in _front_templates(api,g,nfft)
        frequency=template.frequency
        corr=abs2.(ifft(spectrum.*template.spectrum)[g.chirp_samples:g.chirp_samples+lags-1])
        corr ./= max.(window_energy.*template.energy,eps())
        low=0
        high=front_stop
        p=low+argmax(@view(corr[low+1:high+1]))-1
        drift=g.tail_start*(1/(1+frequency/fc)-1)
        push!(candidates,[Float64(p),drift])
    end
    parameters=z->[z[1],z[2],fc*(1/(1+z[2]/g.tail_start)-1)]
    objective=z->-sqrt(prod(scores(normalized,g,parameters(z))))
    sort!(candidates;by=objective)
    fitted=[refine(objective,z) for z in candidates[1:5]]
    single=parameters(fitted[argmin(objective.(fitted))])
    shared=_shared_arrivals(api,normalized,g,single;fc)
    bic_shared=shared
    guard_diagnostics=nothing
    selected_id=shared.bic_selected_id
    if pilot_guard!==nothing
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

"Run SPEED-01 against the verified native LFM module; callers may use invokelatest."
function acquire(lfm::Module,received,g;fc=25000.0,pilot_guard=nothing)
    api=_native_api(lfm)
    _acquire(api,received,g;fc,pilot_guard)
end

end # module Speed01Acquisition
