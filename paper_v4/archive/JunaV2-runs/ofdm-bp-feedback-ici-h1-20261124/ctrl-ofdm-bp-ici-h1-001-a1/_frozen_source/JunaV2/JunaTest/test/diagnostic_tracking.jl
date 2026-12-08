using Test
using LinearAlgebra
using Random
using FFTW

include(joinpath(@__DIR__, "..", "..", "experiments", "receiver_diagnostics", "tracking.jl"))
using .TrackingDiagnostics

# The transmitted continuous OFDM signal is evaluated analytically here. The
# tracker sees only its sampled, impaired receive vector and the frame geometry.
function tracking_fixture(; delay=0.0, scale=1.0, cfo=0.0, n=128, cp=64,
        symbols=5, fs=1280.0)
    m = (; nc=n, np=cp, sync=false, ldpc_scope=:frame,
        frame_ofdm_symbols=symbols, frame_duration_s=1.0)
    tones = [-47, -31, -13, -4, 9, 23, 43]
    coefficients = [cis(0.73s*j + 0.19s^2 + 0.11j^2) for s in 1:symbols, j in 1:length(tones)]
    function signal(t)
        0 <= t < symbols*(n+cp) || return 0.0 + 0.0im
        s = floor(Int, t/(n+cp)) + 1
        q = t - (s-1)*(n+cp) - cp
        sum(coefficients[s,j]*cis(2pi*tones[j]*q/n) for j in eachindex(tones)) / sqrt(length(tones))
    end
    count = round(Int, fs)
    reference = ComplexF64[signal(t) for t in 0:count-1]
    received = ComplexF64[signal((t-delay)/scale)*cis(2pi*cfo*t/fs) for t in 0:count-1]
    (; m, fs, reference, received)
end

tracking_variant(rows, name) = only(filter(r -> r.variant == name, rows))

@testset "paired tracking can omit the constant-scale search" begin
    f = tracking_fixture(;delay=5.0,cfo=2.1)
    saved = copy(f.received)
    full = waveforms(f.m,f.received,f.fs)
    paired = waveforms(f.m,f.received,f.fs;include_scale=false)
    @test [r.variant for r in paired] == ["baseline","cp_timing_cfo"]
    @test paired == full[1:2]
    @test waveforms(f.m,f.received,f.fs;include_scale=true) == full
    @test f.received == saved
    @test all(r -> r.waveform !== f.received,paired)
    @test !paired[2].diagnostics.time_scale_search
    @test paired[2].diagnostics.time_scale_search_bounds == (1.0,1.0)
end

@testset "tracking diagnostics expose three receiver-only alternatives" begin
    f = tracking_fixture()
    saved = copy(f.received)
    rows = waveforms(f.m, f.received, f.fs)
    @test [r.variant for r in rows] == ["baseline", "cp_timing_cfo", "cp_timing_scale_cfo"]
    @test f.received == saved
    @test all(r -> r.waveform isa Vector{ComplexF64} && r.diagnostics isa NamedTuple, rows)
    @test all(r -> length(r.waveform) == length(saved) && r.waveform == saved, rows)
    @test all(r -> r.waveform !== f.received, rows)
    if length(rows) == 3
        @test rows[2].waveform !== rows[3].waveform
        for row in rows[2:3]
            @test row.diagnostics.timing_samples == 0
            @test row.diagnostics.frequency_offset_hz == 0
            @test row.diagnostics.time_scale == 1
            @test row.diagnostics.scoring_symbols == [2,3,4,5]
            @test row.diagnostics.pilot_tracking_used === false
        end
    end
end

@testset "CP tracking has the correct timing and CFO correction signs" begin
    for delay in (-5.0, 5.0), cfo in (-2.1, 2.1)
        f = tracking_fixture(;delay,cfo)
        row = tracking_variant(waveforms(f.m,f.received,f.fs), "cp_timing_cfo")
        @test row.diagnostics.timing_samples == delay
        @test row.diagnostics.frequency_offset_hz ≈ cfo atol=1e-11
        @test row.diagnostics.time_scale == 1.0
        # An advanced waveform lost its initial samples before the receive
        # window; compare the observable part and require explicit zero filling.
        observed = 65:960
        @test norm(row.waveform[observed]-f.reference[observed]) / norm(f.reference[observed]) < 1e-11
        @test row.diagnostics.zero_extended_output_samples == Int(abs(delay))
        @test length(row.waveform) == 1280
    end
end

@testset "time dilation is estimated independently of CFO" begin
    for scale in (0.996, 1.004)
        f = tracking_fixture(;scale,cfo=1.3)
        rows = waveforms(f.m,f.received,f.fs)
        fixed = tracking_variant(rows,"cp_timing_cfo")
        tracked = tracking_variant(rows,"cp_timing_scale_cfo")
        @test abs(tracked.diagnostics.time_scale-scale) <= 0.0006
        @test sign(tracked.diagnostics.time_scale-1) == sign(scale-1)
        @test tracked.diagnostics.time_scale_applied
        @test abs(tracked.diagnostics.frequency_offset_hz-1.3) < 0.08
        @test tracked.diagnostics.cp_score >= fixed.diagnostics.cp_score
        # Exact analytic reference, not another call to the tracker resampler.
        observed = 100:900
        corrected_error = norm(tracked.waveform[observed]-f.reference[observed])
        fixed_error = norm(fixed.waveform[observed]-f.reference[observed])
        @test corrected_error < 0.45fixed_error
        @test length(tracked.waveform) == length(f.received)
    end
end

@testset "unidentifiable and invalid tracking inputs are explicit" begin
    f = tracking_fixture()
    silent = waveforms(f.m,zeros(ComplexF64,length(f.received)),f.fs)
    for row in silent[2:end]
        @test !row.diagnostics.cp_reliable
        @test row.waveform == zeros(ComplexF64,length(f.received))
        @test row.diagnostics.timing_samples == 0
        @test row.diagnostics.frequency_offset_hz == 0
        @test row.diagnostics.time_scale == 1
    end
    @test_throws ArgumentError waveforms(f.m,f.received,0)
    @test_throws ArgumentError waveforms(f.m,f.received,NaN)
    @test_throws ArgumentError waveforms(f.m,reshape(f.received,128,10),f.fs)
    @test_throws ArgumentError waveforms(f.m,f.received[1:900],f.fs)
    bad = copy(f.received); bad[17] = NaN + 0im
    @test_throws ArgumentError waveforms(f.m,bad,f.fs)
    @test_throws ArgumentError waveforms(merge(f.m,(;sync=true)),f.received,f.fs)
    @test_throws ArgumentError waveforms(merge(f.m,(;np=0)),f.received,f.fs)
    @test_throws ArgumentError waveforms(merge(f.m,(;frame_ofdm_symbols=1)),f.received,f.fs)
    @test_throws ArgumentError waveforms(merge(f.m,(;frame_duration_s=1.0001)),f.received,f.fs)
end

@testset "CP ambiguity is disclosed and does not become integer CFO tracking" begin
    f = tracking_fixture(;cfo=12.1)
    row = tracking_variant(waveforms(f.m,f.received,f.fs),"cp_timing_cfo")
    @test row.diagnostics.frequency_offset_hz ≈ 2.1 atol=1e-11
    @test row.diagnostics.fractional_cfo_alias_period_hz == 10.0
    @test row.diagnostics.integer_cfo_resolved === false
    remaining = f.reference .* cis.(2pi*10 .* (0:length(f.reference)-1) ./ f.fs)
    @test norm(row.waveform-remaining)/norm(f.reference) < 1e-11
    for signal in (ones(ComplexF64,length(f.received)),cis.(2pi*7 .* (0:length(f.received)-1) ./ 128))
        flat = waveforms(f.m,signal,f.fs)
        for row in flat[2:3]
            @test !row.diagnostics.timing_profile_nonflat
            @test row.diagnostics.cp_score ≈ 1 atol=1e-12
            @test row.diagnostics.timing_samples == 0
            @test row.diagnostics.time_scale == 1
            @test row.waveform == signal
        end
    end
end

@testset "production geometry retains five CP512 symbols and its full frame" begin
    f = tracking_fixture(;n=1024,cp=512,fs=9600.0)
    rows = waveforms(f.m,f.received,f.fs)
    @test all(r -> length(r.waveform)==9600 && r.waveform==f.received,rows)
    for row in rows[2:3]
        d = row.diagnostics
        @test (d.nfft,d.cp_samples,d.ofdm_symbols,d.frame_samples)==(1024,512,5,9600)
        @test d.timing_search_bounds_samples==(-64,64)
        @test d.cp_pair_count==512
        @test d.cp_pairs_per_symbol==[128,128,128,128]
        @test d.common_support_for_all_candidates
    end
end

@testset "CP estimates are invariant to unknown constant complex channel gain" begin
    for scale in (1.0,1.004)
        f = tracking_fixture(;scale,cfo=1.3)
        gain = -0.7 + 0.4im
        direct = waveforms(f.m,f.received,f.fs)
        gained = waveforms(f.m,gain*f.received,f.fs)
        for (a,b) in zip(direct[2:3],gained[2:3])
            @test a.diagnostics.timing_samples == b.diagnostics.timing_samples
            @test a.diagnostics.time_scale == b.diagnostics.time_scale
            @test a.diagnostics.frequency_offset_hz ≈ b.diagnostics.frequency_offset_hz atol=1e-11
            @test a.diagnostics.cp_score ≈ b.diagnostics.cp_score atol=1e-12
            @test norm(b.waveform-gain*a.waveform)/norm(a.waveform) < 1e-11
        end
    end
end

@testset "dense QPSK, short multipath and noise retain bounded finite diagnostics" begin
    rng = MersenneTwister(20260909)
    n,cp,symbols,fs = 128,64,5,1280.0
    m = (;nc=n,np=cp,sync=false,ldpc_scope=:frame,frame_ofdm_symbols=symbols,frame_duration_s=1.0)
    transmitted = zeros(ComplexF64,1280)
    for symbol in 1:symbols
        carriers = ComplexF64[complex(rand(rng,Bool) ? 1 : -1,rand(rng,Bool) ? 1 : -1)/sqrt(2) for _ in 1:n]
        carriers[1] = 0
        time = ifft(carriers)*sqrt(n)
        transmitted[(symbol-1)*(n+cp)+1:symbol*(n+cp)] = [time[end-cp+1:end];time]
    end
    channel = copy(transmitted)
    channel[4:end] .+= 0.32cis(0.7).*transmitted[1:end-3]
    channel[10:end] .+= 0.18cis(-0.3).*transmitted[1:end-9]
    received = channel.*cis.(2pi*1.1.*(0:length(channel)-1)./fs) + 0.06randn(rng,ComplexF64,length(channel))
    saved = copy(received)
    rows = waveforms(m,received,fs)
    @test received == saved
    for row in rows[2:3]
        d = row.diagnostics
        @test length(row.waveform)==length(received) && all(isfinite,row.waveform)
        @test -8 <= d.timing_samples <= 8
        @test 0.995 <= d.time_scale <= 1.005
        @test 0 <= d.cp_score <= 1
        @test abs(d.frequency_offset_hz-1.1) < 0.25
        @test d.cp_score > 0.8
    end
end

# Independent dense OFDM construction at the two campaign FFT sizes. Integer
# receive delays use direct indexing, avoiding the tracker's interpolation.
function production_tracking_fixture(n; delay=0, cfo=0.0, snr_db=Inf)
    cp, symbols, fs = 512, n == 1024 ? 5 : 3, 9600.0
    rng = MersenneTwister(20260910+n)
    m = (;nc=n,np=cp,sync=false,ldpc_scope=:frame,
        frame_ofdm_symbols=symbols,frame_duration_s=1.0)
    reference = zeros(ComplexF64,round(Int,fs))
    for symbol in 1:symbols
        carriers = ComplexF64[complex(rand(rng,Bool) ? 1 : -1,
            rand(rng,Bool) ? 1 : -1)/sqrt(2) for _ in 1:n]
        carriers[1] = 0
        time = ifft(carriers)*sqrt(n)
        reference[(symbol-1)*(n+cp)+1:symbol*(n+cp)] = [time[end-cp+1:end];time]
    end
    received = ComplexF64[1 <= i-delay <= length(reference) ? reference[i-delay] : 0.0im
        for i in eachindex(reference)]
    received .*= cis.(2pi*cfo.*(0:length(received)-1)./fs)
    if isfinite(snr_db)
        power = sum(abs2,reference)/(symbols*(n+cp))
        received .+= sqrt(power*10.0^(-snr_db/10))*randn(rng,ComplexF64,length(received))
    end
    (;m,fs,reference,received)
end

@testset "production FFT sizes preserve fractional CFO signs and support" begin
    for n in (1024,2048)
        bin = 9600.0/n
        for cfo in (0.0,-0.4bin,0.4bin)
            f = production_tracking_fixture(n;cfo)
            saved = copy(f.received)
            rows = waveforms(f.m,f.received,f.fs;include_scale=false)
            row = rows[2]
            d = row.diagnostics
            @test length(rows) == 2
            @test f.received == saved
            @test rows[1].waveform == saved
            @test all(r -> length(r.waveform)==9600 && r.waveform !== f.received,rows)
            @test d.timing_samples == 0
            @test d.frequency_offset_hz ≈ cfo atol=1e-11
            @test norm(row.waveform-f.reference)/norm(f.reference) < 1e-11
            @test d.cp_reliable && d.cp_score ≈ 1.0
            @test d.fractional_cfo_interval_hz == (-bin/2,bin/2)
            @test d.fractional_cfo_alias_period_hz == bin
            @test d.integer_cfo_resolved === false
            @test d.cp_pairs_per_symbol == fill(128,f.m.frame_ofdm_symbols-1)
            @test d.cp_pair_count == 128*(f.m.frame_ofdm_symbols-1)
            @test d.cp_sample_stride == 4
            @test d.scoring_symbols == collect(2:f.m.frame_ofdm_symbols)
            @test d.common_support_for_all_candidates
            @test d.time_scale == 1.0 && !d.time_scale_search
            # Compare complete samples and diagnostics, including the common
            # CP support, against the original three-output default path.
            if cfo == 0.4bin
                @test rows == waveforms(f.m,f.received,f.fs)[1:2]
            end
        end
    end
end

@testset "production CFO limits disclose the unresolved integer carrier" begin
    for n in (1024,2048)
        bin = 9600.0/n
        for (multiple,aliased_multiple) in ((-1.4,-0.4),(-0.6,0.4),(0.6,-0.4),(1.4,0.4))
            f = production_tracking_fixture(n;cfo=multiple*bin)
            row = waveforms(f.m,f.received,f.fs;include_scale=false)[2]
            @test row.diagnostics.frequency_offset_hz ≈ aliased_multiple*bin atol=1e-11
            @test row.diagnostics.integer_cfo_resolved === false
            residual = (multiple-aliased_multiple)*bin
            expected = f.reference.*cis.(2pi*residual.*(0:length(f.reference)-1)./f.fs)
            @test norm(row.waveform-expected)/norm(f.reference) < 1e-11
            @test norm(row.waveform-f.reference)/norm(f.reference) > 1.0
        end
        # The two endpoints +/- fs/(2N) produce the same CP phase modulo
        # 2pi; floating-point rounding can select either endpoint. The CP
        # estimator cannot decide which integer carrier shift is present.
        for sign in (-1,1)
            f = production_tracking_fixture(n;cfo=sign*bin/2)
            row = waveforms(f.m,f.received,f.fs;include_scale=false)[2]
            @test abs(row.diagnostics.frequency_offset_hz) ≈ bin/2 atol=1e-11
            @test row.diagnostics.fractional_cfo_interval_hz == (-bin/2,bin/2)
            @test row.diagnostics.integer_cfo_resolved === false
        end
    end
end

@testset "production timing bounds and unreliable-input fallback" begin
    for n in (1024,2048)
        bin = 9600.0/n
        for delay in (-80,-64,-17,17,64,80)
            f = production_tracking_fixture(n;delay,cfo=0.3bin)
            saved = copy(f.received)
            paired = waveforms(f.m,f.received,f.fs;include_scale=false)
            d = paired[2].diagnostics
            @test f.received == saved
            @test d.timing_search_bounds_samples == (-64,64)
            @test -64 <= d.timing_samples <= 64
            @test d.time_scale == 1.0
            @test all(isfinite,paired[2].waveform)
            @test length(paired[2].waveform) == length(f.received)
            if abs(delay) <= 64
                # Sampling each fourth CP coordinate leaves up to three
                # samples of exact timing ambiguity in a noiseless frame.
                @test delay <= d.timing_samples <= min(delay+3,64)
                @test d.cp_reliable && d.cp_score ≈ 1.0
                @test d.frequency_offset_hz ≈ 0.3bin atol=1e-11
            else
                @test d.timing_samples != delay
                @test d.cp_score < 1.0
            end
            if delay == -64
                @test paired == waveforms(f.m,f.received,f.fs)[1:2]
            end
        end
        f = production_tracking_fixture(n;cfo=-0.3bin,snr_db=30.0)
        noisy = waveforms(f.m,f.received,f.fs;include_scale=false)
        d = noisy[2].diagnostics
        @test d.cp_reliable && d.cp_score > 0.99
        @test abs(d.frequency_offset_hz+0.3bin) < 0.01bin
        @test -4 <= d.timing_samples <= 4
        @test noisy == waveforms(f.m,f.received,f.fs)[1:2]
        noise = randn(MersenneTwister(20260911+n),ComplexF64,length(f.received))
        for samples in (zeros(ComplexF64,length(f.received)),noise)
            saved = copy(samples)
            rows = waveforms(f.m,samples,f.fs;include_scale=false)
            d = rows[2].diagnostics
            @test samples == saved
            @test !d.cp_reliable
            @test d.estimated_cp_score < d.minimum_cp_score
            @test d.timing_samples == 0
            @test d.frequency_offset_hz == 0.0
            @test d.time_scale == 1.0
            @test all(r -> r.waveform == samples,rows)
            @test all(r -> r.waveform !== samples,rows)
        end
    end
end
