using Test
using Random
using LinearAlgebra
using JunaCore

include(joinpath(@__DIR__, "..", "..", "experiments", "receiver_diagnostics", "pfft.jl"))
const DiagnosticPfftJuna = JunaCore.Juna
const DiagnosticPfftModulations = JunaCore.Modulations
const DIAGNOSTIC_PFFT_N = 512
const DIAGNOSTIC_PFFT_CP = 128
const DIAGNOSTIC_PFFT_FS = 9600.0
const DIAGNOSTIC_PFFT_FC = 25000.0

function diagnostic_pfft_modem()
    DiagnosticPfftJuna.Modulation(; nc=DIAGNOSTIC_PFFT_N, np=DIAGNOSTIC_PFFT_CP, bw=0.4,
        dc0=1, ldpc_scope=:frame, frame_ofdm_symbols=5, frame_duration_s=1.0,
        frame_crc_bits=16, ldpc_n=2400, ldpc_k=600, ldpc_npc=3,
        ldpc_method=:frame_sparse, ldpc_seed=12345, bp_iterations=8,
        pilot_placement=:outer_comb, pilot_ratio=1/4, inner_pilot_ratio=1/8,
        partial_fft_parts=4, partial_fft_nbands=6, sync=false,
        partial_fft_combiner=:raw)
end

@testset "PFFT diagnostic independent ridge solver" begin
    rng = Xoshiro(903)
    Y = randn(rng, ComplexF64, 19, 4)
    x = randn(rng, ComplexF64, 19)
    ridge = 0.03
    g = PFFTDiagnostics._qr_weights(Y, x, ridge)
    @test g ≈ (Y'Y + ridge*I) \ (Y'x) rtol=1e-12
    @test norm(Y'*(Y*g-x) + ridge*g) < 1e-12
    # Complex entries distinguish transpose from adjoint in the normal equations.
    @test norm(g - (transpose(Y)*Y + ridge*I) \ (transpose(Y)*x)) > 1e-2
    Y[:,4] .= Y[:,1] + 1e-10*Y[:,4]
    g = PFFTDiagnostics._qr_weights(Y, x, ridge)
    @test all(isfinite, g)
    @test norm(Y'*(Y*g-x) + ridge*g) < 1e-11
    @test_throws ArgumentError PFFTDiagnostics._qr_weights(Y, x, -1.0)
    @test_throws DimensionMismatch PFFTDiagnostics._qr_weights(Y, x[1:end-1], ridge)
end

@testset "PFFT diagnostic variants use the same frame and global code" begin
    m = diagnostic_pfft_modem()
    @test isvalid(m, DiagnosticPfftJuna._rf_center_hz(m), DIAGNOSTIC_PFFT_FS)
    bits = Bool[isodd(mod(37i+11,101)) for i in 1:DiagnosticPfftModulations.bitspersymbol(m)]
    waveform = collect(DiagnosticPfftModulations.modulate(m,bits,
        DIAGNOSTIC_PFFT_FC,DIAGNOSTIC_PFFT_FS))
    code = DiagnosticPfftJuna._code(m)
    word = DiagnosticPfftJuna._encode(code, DiagnosticPfftJuna._build_message(m, code,
        DiagnosticPfftJuna._frame_crc_append(bits,16)))
    variants = ["current", "current", "unity_weights_6bands",
        "qr_absolute_ridge_6bands", "qr_absolute_ridge_12bands",
        "qr_relative_ridge_6bands"]
    original_layout = m.layout
    original_code = m.code
    clone = PFFTDiagnostics._clone(m)
    @test clone.code === m.code && clone.layout === nothing
    original_waveform = copy(waveform)
    clean = PFFTDiagnostics.candidates(m,waveform,DIAGNOSTIC_PFFT_FS)
    @test getproperty.(clean,:variant) == variants
    @test getproperty.(clean,:receiver) == vcat(["standard"],fill("partial_fft",5))
    validation_carriers = [split.heldout_carriers for split in clean[1].diagnostics.holdout_splits]
    @test all(c -> [split.heldout_carriers for split in c.diagnostics.holdout_splits] ==
        validation_carriers, clean)
    @test all(c -> c.bp_iterations==8 && length(c.metrics)==code.n, clean)
    @test all(c -> all(isfinite,c.metrics) && (c.metrics .> 0)==word, clean)
    @test clean[1].metrics == clean[3].metrics
    @test m.layout === original_layout && m.code === original_code
    @test m.partial_fft_nbands == 6 && m.receiver_trace === nothing && m.bp_scratch === nothing
    @test waveform == original_waveform
    @test DiagnosticPfftModulations.modulate(m,bits,DIAGNOSTIC_PFFT_FC,
        DIAGNOSTIC_PFFT_FS) == original_waveform
    narrower = PFFTDiagnostics._clone(m)
    narrower.partial_fft_nbands = 12
    @test DiagnosticPfftModulations.modulate(narrower,bits,DIAGNOSTIC_PFFT_FC,
        DIAGNOSTIC_PFFT_FS) == original_waveform

    # A different complex gain per time segment defeats a single full FFT;
    # inverse segment gains are representable by the four-weight combiner.
    distorted = copy(waveform)
    gains = [1.45-0.35im, 0.62+0.75im, -0.35+1.2im, 1.05+0.18im]
    for symbol in 1:5, p in 1:4
        lo,hi = DiagnosticPfftJuna._part_bounds(DIAGNOSTIC_PFFT_N,4,p)
        first = (symbol-1)*(DIAGNOSTIC_PFFT_N+DIAGNOSTIC_PFFT_CP)+DIAGNOSTIC_PFFT_CP
        distorted[first+lo:first+hi] .*= gains[p]
    end
    results = PFFTDiagnostics.candidates(m,distorted,DIAGNOSTIC_PFFT_FS)
    @test results[1].metrics == results[3].metrics
    @test results[2].metrics ≈ results[4].metrics atol=1e-9 rtol=1e-10
    @test count((results[1].metrics .> 0) .!= word) > 0
    @test (results[2].metrics .> 0) == word
    @test results[1].metrics != results[2].metrics
    layouts = DiagnosticPfftJuna._frame_layouts(m,DIAGNOSTIC_PFFT_FS)
    observations = DiagnosticPfftJuna._frame_observations(m,distorted,5)
    eq = [DiagnosticPfftJuna._equalize_from_targets(m,y,l,l.pilot_idx,l.pilot_syms)
        for (l,y) in zip(layouts,observations)]
    expected,_ = DiagnosticPfftJuna._frame_channel_metrics_from_equalized(m,code,layouts,eq)
    @test results[2].metrics == expected
    anchored = PFFTDiagnostics._clone(m)
    anchored.partial_fft_combiner = :anchored
    anchored.layout = nothing
    anchored_eq = [DiagnosticPfftJuna._equalize_from_targets(anchored,y,l,l.pilot_idx,l.pilot_syms)
        for (l,y) in zip(DiagnosticPfftJuna._frame_layouts(anchored,DIAGNOSTIC_PFFT_FS),observations)]
    anchored_metrics,_ = DiagnosticPfftJuna._frame_channel_metrics_from_equalized(anchored,code,layouts,anchored_eq)
    @test anchored_metrics != results[4].metrics
    @test all(isfinite, anchored_metrics)
    # Both diagnostic entry points must use the current frame receiver,
    # including its cross-symbol combiner fit, before the shared BP decoder.
    for combiner in (:raw, :anchored), mode in (:standard, :pfft)
        current = PFFTDiagnostics._clone(m)
        current.partial_fft_combiner = combiner
        current.mode = mode
        control = PFFTDiagnostics._current_control(current,distorted,DIAGNOSTIC_PFFT_FS,
            mode === :standard ? "standard" : "partial_fft")
        variants_now = PFFTDiagnostics.candidates(current,distorted,DIAGNOSTIC_PFFT_FS)
        candidate = variants_now[mode === :standard ? 1 : 2]
        public_metrics,_ = DiagnosticPfftModulations.demodulate(current,length(bits),distorted,
            DIAGNOSTIC_PFFT_FC,DIAGNOSTIC_PFFT_FS)
        for diagnostic in (control,candidate)
            bp = DiagnosticPfftJuna._bp_decode(current,code,diagnostic.metrics)
            payload = zeros(length(bits))
            DiagnosticPfftJuna._write_payload_metrics!(payload,1,current,code,bp.lpost_metric,length(bits))
            @test payload ≈ public_metrics rtol=1e-9 atol=1e-9
        end
    end
    @test all(c -> c.diagnostics.heldout_pilot_count > 0 &&
        isfinite(c.diagnostics.heldout_pilot_mse),results)
    @test length(results[4].diagnostics.bands) == 5*6
    @test length(results[5].diagnostics.bands) == 5*12
    @test all(b -> b.ridge > 0 && b.weight_norm > 0, results[6].diagnostics.bands)
    @test results[6].diagnostics.ridge_kind == "relative_gram_energy"
    positions = [i for i in eachindex(layouts[1].pilot_idx)
        if layouts[1].band_ids[layouts[1].pilot_idx[i]]==1]
    g,stats = PFFTDiagnostics._fit(m,layouts[1],observations[1],positions,:relative)
    scaled,scaled_stats = PFFTDiagnostics._fit(m,layouts[1],3 .* observations[1],positions,:relative)
    @test scaled ≈ g/3 rtol=1e-10
    @test scaled_stats.ridge ≈ 9 * stats.ridge rtol=1e-12

    # Add frequency selectivity to the time-varying fixture. This tests that
    # six and twelve bands actually change the fitted front end, without
    # asserting either must win on this arbitrary synthetic channel.
    selective = copy(distorted)
    for symbol in 1:5
        first = (symbol-1)*(DIAGNOSTIC_PFFT_N+DIAGNOSTIC_PFFT_CP)+DIAGNOSTIC_PFFT_CP+1
        inds = first:first+DIAGNOSTIC_PFFT_N-1
        useful = distorted[inds]
        selective[inds] .= 0.85 .* useful + (0.55+0.35im)*circshift(useful,11) -
            0.24im*circshift(useful,29)
    end
    frequency_results = PFFTDiagnostics.candidates(m,selective,DIAGNOSTIC_PFFT_FS)
    @test all(c -> all(isfinite,c.metrics),frequency_results)
    @test frequency_results[4].metrics != frequency_results[5].metrics
    @test frequency_results[2].metrics ≈ frequency_results[4].metrics atol=1e-8 rtol=1e-10

    # The diagnostic split cannot leak held-out observations into fitting or
    # interpolation. Changing their received values changes validation error.
    train,holdout = PFFTDiagnostics._pilot_split(m,layouts[1])
    @test holdout == collect(5:5:length(layouts[1].pilot_idx))
    @test isempty(intersect(train,holdout)) && sort(vcat(train,holdout)) == eachindex(layouts[1].pilot_idx)
    held = PFFTDiagnostics._heldout_equalized(m,layouts[1],observations[1],:qr)
    altered = copy(observations[1])
    altered[:,layouts[1].pilot_idx[holdout]] .*= 2
    changed = PFFTDiagnostics._heldout_equalized(m,layouts[1],altered,:qr)
    @test held.weights ≈ changed.weights
    @test changed.values ≈ 2 .* held.values
    @test changed.mse != held.mse
    insufficient = PFFTDiagnostics._clone(m)
    insufficient.partial_fft_parts = 9
    insufficient.partial_fft_nbands = 12
    insufficient_layout = first(DiagnosticPfftJuna._frame_layouts(insufficient,DIAGNOSTIC_PFFT_FS))
    @test_throws ArgumentError PFFTDiagnostics._pilot_split(insufficient,insufficient_layout)

    @test_throws ArgumentError PFFTDiagnostics.candidates(m,waveform[1:end-1],DIAGNOSTIC_PFFT_FS)
    @test_throws ArgumentError PFFTDiagnostics.candidates(m,fill(NaN+0im,length(waveform)),DIAGNOSTIC_PFFT_FS)
    @test_throws ArgumentError PFFTDiagnostics.candidates(m,waveform,0.0)
    for update in ((;sync=true),(;ldpc_scope=:block),(;partial_fft_nbands=5))
        invalid=deepcopy(m)
        for (key,value) in pairs(update);setproperty!(invalid,key,value);end
        @test_throws ArgumentError PFFTDiagnostics.candidates(invalid,waveform,DIAGNOSTIC_PFFT_FS)
    end

    single = DiagnosticPfftJuna.Modulation(;nc=DIAGNOSTIC_PFFT_N,np=DIAGNOSTIC_PFFT_CP,
        bw=0.4,dc0=1,
        ldpc_scope=:frame,frame_ofdm_symbols=5,frame_duration_s=1.0,
        frame_crc_bits=16,ldpc_n=4800,ldpc_k=1200,ldpc_npc=3,
        ldpc_method=:frame_sparse,ldpc_seed=12345,bp_iterations=8,
        pilot_placement=:before_encoding,pilot_ratio=0.,inner_pilot_ratio=.8,
        partial_fft_parts=4,partial_fft_nbands=6,sync=false,
        partial_fft_combiner=:raw)
    single_bits = Bool[isodd(mod(29i+7,97)) for i in 1:DiagnosticPfftModulations.bitspersymbol(single)]
    single_waveform = collect(DiagnosticPfftModulations.modulate(single,single_bits,
        DIAGNOSTIC_PFFT_FC,DIAGNOSTIC_PFFT_FS))
    single_code = DiagnosticPfftJuna._code(single)
    single_word = DiagnosticPfftJuna._encode(single_code,DiagnosticPfftJuna._build_message(
        single,single_code,DiagnosticPfftJuna._frame_crc_append(single_bits,16)))
    single_results = PFFTDiagnostics.candidates(single,single_waveform,DIAGNOSTIC_PFFT_FS)
    @test [(r.variant,r.receiver) for r in single_results] ==
        [(v,r) for (v,r) in zip(variants,vcat(["standard"],fill("partial_fft",5)))]
    @test all(r -> all(isfinite,r.metrics) && (r.metrics .> 0)==single_word,single_results)
end
