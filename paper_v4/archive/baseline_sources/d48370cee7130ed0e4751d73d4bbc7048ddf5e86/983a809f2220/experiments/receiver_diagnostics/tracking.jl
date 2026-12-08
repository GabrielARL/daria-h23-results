module TrackingDiagnostics

export waveforms

const SCALE_LIMIT_PPM = 5000
const SCALE_STEP_PPM = 250
const SCALE_FINE_STEP_PPM = 50
const MIN_CP_SCORE = 0.10
const MIN_SCALE_GAIN = 0.002
const INTERPOLATED_TIMING_TOLERANCE = 0.01

function _geometry(m, received, fs)
    received isa AbstractVector || throw(ArgumentError("received waveform must be a vector"))
    fs isa Real && isfinite(fs) && fs > 0 || throw(ArgumentError("sample rate must be finite and positive"))
    m.sync === false || throw(ArgumentError("CP tracking requires a preamble-free frame"))
    m.ldpc_scope === :frame || throw(ArgumentError("CP tracking requires frame-wide geometry"))
    n, cp, symbols = Int(m.nc), Int(m.np), Int(m.frame_ofdm_symbols)
    n >= 16 && 8 <= cp <= n || throw(ArgumentError("unsupported FFT/CP geometry"))
    symbols >= 3 || throw(ArgumentError("CP tracking requires at least three explicitly configured OFDM symbols"))
    samples = Float64(fs) * m.frame_duration_s
    isfinite(samples) && samples > 0 && samples == round(samples) ||
        throw(ArgumentError("frame budget must be an integral positive sample count"))
    budget = round(Int, samples)
    symbols*(n+cp) <= budget <= length(received) || throw(ArgumentError("receive window cannot hold the configured frame"))
    rx = Vector{ComplexF64}(received)
    all(isfinite, rx) || throw(ArgumentError("received waveform must contain finite samples"))
    amplitude = maximum(abs, rx)
    isfinite(amplitude) || throw(ArgumentError("received sample magnitude is not representable"))
    normalized = amplitude == 0 ? copy(rx) : rx ./ amplitude
    bound, stride = min(64, cp ÷ 8), max(1, cld(cp,128))
    scales = (1-SCALE_LIMIT_PPM*1e-6, 1+SCALE_LIMIT_PPM*1e-6)
    # Use identical sample pairs for every candidate. Omitting the first
    # symbol avoids pretending that samples before the nominal origin exist.
    positions = Float64[]
    per_symbol = Int[]
    for symbol in 2:symbols
        before = length(positions)
        for q in 0:stride:cp-1
            a = (symbol-1)*(n+cp)+q
            -bound + scales[1]*a >= 8 || continue
            bound + scales[2]*(a+n) <= length(rx)-9 || continue
            push!(positions, a)
        end
        push!(per_symbol, length(positions)-before)
    end
    length(positions) >= 16 && all(>(0),per_symbol) ||
        throw(ArgumentError("insufficient common CP support for the bounded search"))
    (; rx, normalized, n, cp, symbols, budget, bound, stride, scales, positions, per_symbol, fs=Float64(fs))
end

# Scoring uses a 16-tap Lanczos kernel. The coefficients for a scale and CP
# position do not depend on the integer timing candidate, so reuse them across
# that search. Linear interpolation measurably biases the scale optimum for
# independent wideband synthetic OFDM, despite apparently high CP correlation.
function _score_kernel(t)
    k = round(Int,t)
    abs(t-k) <= 8eps(max(abs(t),1.0)) && return k,[1.0]
    first = floor(Int,t)-7
    weights = [sinc(t-j)*sinc((t-j)/8) for j in first:first+15]
    weights ./= sum(weights)
    first,weights
end

@inline function _weighted(x,first,weights)
    value = 0.0 + 0.0im
    @inbounds for j in eachindex(weights)
        value += weights[j]*x[first+j]
    end
    value
end

function _cp(g, timing, scale)
    correlation = 0.0 + 0.0im
    ea, eb = 0.0, 0.0
    for p in g.positions
        if scale == 1
            a = g.normalized[Int(p)+timing+1]
            b = g.normalized[Int(p)+timing+g.n+1]
        else
            ia,wa = _score_kernel(scale*p)
            ib,wb = _score_kernel(scale*(p+g.n))
            a = _weighted(g.normalized,ia+timing,wa)
            b = _weighted(g.normalized,ib+timing,wb)
        end
        correlation += conj(a)*b
        ea += abs2(a)
        eb += abs2(b)
    end
    score = ea > 0 && eb > 0 ? clamp(abs2(correlation)/(ea*eb),0.0,1.0) : 0.0
    (; timing=Int(timing), scale=Float64(scale), score, phase=angle(correlation))
end

function _profile(g,scale)
    scale == 1 && return [_cp(g,t,scale) for t in -g.bound:g.bound]
    count = 2g.bound+1
    z = zeros(ComplexF64,count)
    ea,eb = zeros(count),zeros(count)
    for p in g.positions
        ia,wa = _score_kernel(scale*p)
        ib,wb = _score_kernel(scale*(p+g.n))
        for (i,timing) in enumerate(-g.bound:g.bound)
            a = _weighted(g.normalized,ia+timing,wa)
            b = _weighted(g.normalized,ib+timing,wb)
            z[i] += conj(a)*b
            ea[i] += abs2(a)
            eb[i] += abs2(b)
        end
    end
    [(;timing=t,scale=Float64(scale),score=ea[i]>0 && eb[i]>0 ?
        clamp(abs2(z[i])/(ea[i]*eb[i]),0.0,1.0) : 0.0,phase=angle(z[i]))
        for (i,t) in enumerate(-g.bound:g.bound)]
end

function _search(g, scales; initial=_cp(g,0,1.0))
    best = initial
    for scale in scales, candidate in _profile(g,scale)
        timing = candidate.timing
        tie = (abs(timing),abs(scale-1),timing) < (abs(best.timing),abs(best.scale-1),best.timing)
        if candidate.score > best.score+1e-12 || (abs(candidate.score-best.score) <= 1e-12 && tie)
            best = candidate
        end
    end
    best
end

function _near_nominal_timing(g,candidate)
    profile = _profile(g,candidate.scale)
    peak = maximum(r.score for r in profile)
    eligible = filter(r -> r.score >= peak-INTERPOLATED_TIMING_TOLERANCE,profile)
    # Sinc interpolation and a CP/multipath plateau can displace the numerical
    # peak by a sample without identifying a different frame origin. Preserve
    # the already-known nominal origin when it remains within this fixed,
    # receiver-only score tolerance. Retain the raw maximum in diagnostics.
    first(sort(eligible;by=r -> (abs(r.timing),r.timing)))
end

function _frequency(g, candidate)
    # conj(CP)*tail has positive phase for a positive frequency offset.
    frequency = candidate.phase*g.fs/(2pi*g.n*candidate.scale)
    abs(frequency) < 1e-12 ? 0.0 : frequency
end

function _sinc_sample(x,t)
    k = round(Int,t)
    if abs(t-k) <= 8eps(max(abs(t),1.0))
        return 0 <= k < length(x) ? x[k+1] : 0.0 + 0.0im
    end
    # A fixed 32-tap Lanczos interpolator. Outside-window samples are zero;
    # they are never reconstructed from a transmitted or decoded waveform.
    center = floor(Int,t)
    value, weight = 0.0 + 0.0im, 0.0
    for j in center-15:center+16
        d = t-j
        w = sinc(d)*sinc(d/16)
        weight += w
        0 <= j < length(x) && (value += w*x[j+1])
    end
    value/weight
end

function _correct(g, candidate, frequency)
    if candidate.timing == 0 && candidate.scale == 1 && frequency == 0
        return copy(g.rx), 0
    end
    output = Vector{ComplexF64}(undef,length(g.rx))
    missing = 0
    for i in eachindex(output)
        coordinate = candidate.timing+candidate.scale*(i-1)
        outside = !(0 <= coordinate <= length(g.rx)-1)
        missing += outside
        # The correction is evaluated at the original receive coordinate.
        # Resampling changes a CFO's apparent frequency; it is not itself CFO.
        output[i] = (outside ? 0.0im : _sinc_sample(g.rx,coordinate))*cis(-2pi*frequency*coordinate/g.fs)
    end
    output, missing
end

function _variant(g, name, applied, estimated; scale_search, nominal)
    reliable = estimated.score >= MIN_CP_SCORE
    frequency = _frequency(g,applied)
    waveform, missing = _correct(g,applied,frequency)
    timing_scores = [candidate.score for candidate in _profile(g,applied.scale)]
    tolerance = scale_search ? INTERPOLATED_TIMING_TOLERANCE : 0.002
    threshold = maximum(timing_scores)-max(tolerance,0.01*(1-maximum(timing_scores)))
    near_peak = [t for (t,score) in zip(-g.bound:g.bound,timing_scores) if score >= threshold]
    diagnostic = (; method="CP redundancy only; no pilot or payload decisions", pilot_tracking_used=false,
        nfft=g.n, cp_samples=g.cp, ofdm_symbols=g.symbols, frame_samples=g.budget,
        input_samples=length(g.rx), output_samples=length(waveform),
        scoring_symbols=collect(2:g.symbols), cp_pair_count=length(g.positions),
        cp_pairs_per_symbol=g.per_symbol, cp_sample_stride=g.stride,
        common_support_for_all_candidates=true, timing_search_bounds_samples=(-g.bound,g.bound),
        timing_samples=applied.timing, estimated_timing_samples=estimated.timing,
        timing_near_peak_interval_samples=(minimum(near_peak),maximum(near_peak)),
        timing_near_peak_count=length(near_peak),
        timing_score_tolerance=tolerance,
        timing_selection=applied.scale!=1 ? "nearest nominal within fixed near-peak CP score tolerance" : "CP peak; ties nearest nominal",
        timing_profile_nonflat=maximum(timing_scores)-minimum(timing_scores)>1e-8,
        nominal_cp_score=nominal.score, cp_score=applied.score, estimated_cp_score=estimated.score,
        cp_reliable=reliable, minimum_cp_score=MIN_CP_SCORE,
        frequency_offset_hz=frequency, estimated_frequency_offset_hz=_frequency(g,estimated),
        fractional_cfo_alias_period_hz=g.fs/(g.n*applied.scale),
        fractional_cfo_interval_hz=(-g.fs/(2g.n*applied.scale),g.fs/(2g.n*applied.scale)),
        integer_cfo_resolved=false, time_scale=applied.scale, estimated_time_scale=estimated.scale,
        time_scale_ppm=(applied.scale-1)*1e6, time_scale_applied=applied.scale!=1,
        time_scale_search=scale_search, time_scale_search_bounds=scale_search ? g.scales : (1.0,1.0),
        time_scale_coarse_step_ppm=scale_search ? SCALE_STEP_PPM : 0,
        time_scale_fine_step_ppm=scale_search ? SCALE_FINE_STEP_PPM : 0,
        minimum_scale_score_gain=MIN_SCALE_GAIN,
        time_scale_bound_hit=scale_search && minimum(abs.(estimated.scale .- g.scales))<1e-8,
        zero_extended_output_samples=missing, zero_extension_count_scope="output sample centers outside recorded support",
        scoring_interpolation="16-tap Lanczos; kernels share recorded support for every candidate",
        resampling="32-tap Lanczos; zero extension outside recorded support",
        model="received[t] = signal[(t-timing)/time_scale] * exp(+2pi*im*CFO*t/fs)",
        limitations="Fractional CFO is modulo one subcarrier. CP plateaus/multipath can obscure absolute timing. High CP coherence does not establish timing or scale uniqueness. One constant time scale cannot resolve path-dependent Doppler, changing channel phase, or lost/aliased samples.")
    (; variant=name, waveform, diagnostics=diagnostic)
end

"""
    waveforms(m, received, fs; include_scale=true)

Return the unchanged noisy receive vector and two bounded CP-only corrections.
Positive timing means a late received frame; time_scale > 1 means dilation.
All variants have the original vector length and fixed OFDM/frame geometry.
No transmitter, payload, codeword, CRC, preamble, or decoded decisions are used.
With `include_scale=false`, return only the baseline and CP timing/CFO vectors
and skip the constant-scale search. Their sample support, estimates, corrections,
and diagnostics are identical to the first two default outputs.

CP timing/CFO redundancy is described by van de Beek et al. (1997):
https://lup.lub.lu.se/search/publication/1055282 . The normalized correlation
and bounded affine-scale grid here are diagnostic choices, not that paper's
maximum-likelihood estimator or a general underwater Doppler estimator.
"""
function waveforms(m, received, fs; include_scale::Bool=true)
    g = _geometry(m,received,fs)
    nominal = _cp(g,0,1.0)
    fixed = _search(g,(1.0,))
    fixed_applied = fixed.score >= MIN_CP_SCORE ? fixed : nominal
    fixed.score < MIN_CP_SCORE && (fixed_applied = merge(nominal,(;phase=0.0)))
    baseline = (; variant="baseline", waveform=copy(g.rx),
        diagnostics=(; method="unchanged received samples", input_samples=length(g.rx),
            output_samples=length(g.rx), timing_samples=0, frequency_offset_hz=0.0,
            time_scale=1.0, receiver_only=true, pilot_tracking_used=false))
    fixed_variant = _variant(g,"cp_timing_cfo",fixed_applied,fixed;scale_search=false,nominal)
    include_scale || return [baseline,fixed_variant]
    coarse_scales = [1+ppm*1e-6 for ppm in -SCALE_LIMIT_PPM:SCALE_STEP_PPM:SCALE_LIMIT_PPM]
    scaled = _search(g,coarse_scales;initial=fixed)
    center_ppm = round(Int,(scaled.scale-1)*1e6)
    fine_ppm = max(-SCALE_LIMIT_PPM,center_ppm-SCALE_STEP_PPM):SCALE_FINE_STEP_PPM:min(SCALE_LIMIT_PPM,center_ppm+SCALE_STEP_PPM)
    scaled = _search(g,[1+ppm*1e-6 for ppm in fine_ppm];initial=scaled)
    conservative_scaled = _near_nominal_timing(g,scaled)
    scale_accepted = conservative_scaled.score >= MIN_CP_SCORE && conservative_scaled.score-fixed.score >= MIN_SCALE_GAIN
    scaled_applied = scale_accepted ? conservative_scaled : fixed_applied
    [baseline,
     fixed_variant,
     _variant(g,"cp_timing_scale_cfo",scaled_applied,scaled;scale_search=true,nominal)]
end

end
