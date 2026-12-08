module PartialFFTRLSTests
using Test, Random, LinearAlgebra, JunaCore

const J = JunaCore.Juna
const M = JunaCore.Modulations
const FC = 24_000.0
const FS = 1280.0

function modem(; scope=:frame, combiner=:rls, dd=false, parts=4,
                 placement=:before_encoding, likelihood=:legacy, kwargs...)
    frame = scope === :frame
    before = placement === :before_encoding
    J.PartialFFTModulation(; nc=128, np=32, bw=FS/FC, bpc=2,
        ldpc_n=before ? (frame ? 480 : 240) : (frame ? 256 : 127),
        ldpc_k=before ? (frame ? 120 : 60) : (frame ? 64 : 32),
        ldpc_npc=3, ldpc_method=:frame_sparse, ldpc_seed=12345,
        ldpc_scope=scope, frame_ofdm_symbols=frame ? 2 : 0,
        frame_duration_s=.25, frame_crc_bits=0,
        pilot_placement=placement, pilot_ratio=before ? 0.0 : .25,
        inner_pilot_ratio=.5, partial_fft_parts=parts, partial_fft_nbands=1,
        partial_fft_combiner=combiner, partial_fft_decision_directed=dd,
        baseline_likelihood=likelihood, bp_iterations=8, kwargs...)
end

payload(m) = rand(Xoshiro(260916), Bool, M.bitspersymbol(m))

function distorted_waveform(m, bits)
    transmitted = collect(M.modulate(m, bits, FC, FS))
    samples = 0:length(transmitted)-1
    received = transmitted .* cis.(2pi .* (.18 .* samples .+
        .08 .* samples.^2 ./ length(transmitted)) ./ Int(m.nc))
    delay, gain = 3, .2cis(.6)
    @views received[delay+1:end] .+= gain .* transmitted[1:end-delay]
    received .+= .02 .* randn(Xoshiro(260917), ComplexF64, length(received))
    transmitted, received
end

@testset "Partial-FFT recursive least squares" begin
    @testset "independent complex weighted ridge solution" begin
        rng = Xoshiro(260918)
        parts = randn(rng, ComplexF64, 4, 37)
        indices = collect(2:2:36)
        targets = randn(rng, ComplexF64, length(indices))
        row_weights = .1 .+ rand(rng, length(indices))
        row_weights[3] = 0.0
        lambda = .37
        design = Matrix(transpose(parts[:, indices]))
        weighted = sqrt.(row_weights) .* design
        augmented = vcat(weighted, sqrt(lambda) * Matrix{ComplexF64}(I, 4, 4))
        rhs = vcat(sqrt.(row_weights) .* targets, fill(sqrt(lambda), 4))
        expected = augmented \ rhs
        actual = J._pfft_rls_weights(parts, indices, targets, lambda;
            target_weights=row_weights)
        @test actual ≈ expected rtol=2e-12 atol=2e-12
        @test norm(design' * (row_weights .* (design*actual-targets)) +
            lambda .* (actual .- 1)) < 2e-11
        @test sum(row_weights .* abs2.(design*actual-targets)) +
            lambda * sum(abs2, actual .- 1) <
            sum(row_weights .* abs2.(design*ones(4)-targets))
        @test norm(actual-conj.(expected)) > .1
        @test maximum(abs.(abs.(actual) .- 1)) > .1

        permutation = randperm(rng, length(indices))
        reordered = J._pfft_rls_weights(parts, indices[permutation],
            targets[permutation], lambda; target_weights=row_weights[permutation])
        @test reordered ≈ expected rtol=2e-12 atol=2e-12
        for gain in (1e-8cis(.3), 7cis(-.8))
            scaled = J._pfft_rls_weights(gain .* parts, indices,
                gain .* targets, abs2(gain)*lambda; target_weights=row_weights)
            @test scaled ≈ expected rtol=2e-11 atol=2e-11
        end
        @test J._pfft_rls_weights(parts, indices, targets, lambda) ≈
            vcat(design, sqrt(lambda)*Matrix{ComplexF64}(I,4,4)) \
            vcat(targets, fill(sqrt(lambda),4)) rtol=2e-12 atol=2e-12
        @test J._pfft_rls_weights(zeros(ComplexF64, 4, 37), indices,
            zeros(ComplexF64, length(indices)), 0.0) == ones(ComplexF64,4)
        @test J._pfft_rls_weights(parts, indices, targets, lambda;
            target_weights=zeros(length(indices))) ≈ ones(ComplexF64,4)

        @test_throws ArgumentError J._pfft_rls_weights(parts, indices, targets, -1.0)
        @test_throws ArgumentError J._pfft_rls_weights(parts, indices, targets, NaN)
        @test_throws DimensionMismatch J._pfft_rls_weights(parts, indices, targets[1:end-1], lambda)
        @test_throws DimensionMismatch J._pfft_rls_weights(parts, indices, targets, lambda;
            target_weights=row_weights[1:end-1])
        for bad in (-.1, Inf, NaN)
            weights = copy(row_weights); weights[2] = bad
            @test_throws ArgumentError J._pfft_rls_weights(parts, indices, targets, lambda;
                target_weights=weights)
        end
        nonfinite = copy(parts); nonfinite[1,indices[1]] = NaN
        @test_throws ArgumentError J._pfft_rls_weights(nonfinite, indices, targets, lambda)
        nonfinite_targets = copy(targets); nonfinite_targets[1] = Inf
        @test_throws ArgumentError J._pfft_rls_weights(parts, indices, nonfinite_targets, lambda)
    end

    @testset "decision-directed acceptance preserves decoder evidence" begin
        seed = (; valid=true, syndrome=0, crc=nothing, score=.1,
            lpost_metric=[4.,-5.,6.])
        @test J._pfft_dd_accept(seed, merge(seed, (; score=.09))) === :accepted
        @test J._pfft_dd_accept(seed, seed) === :pilot_score
        @test J._pfft_dd_accept(seed, merge(seed, (; score=.1-1e-14))) === :pilot_score
        @test J._pfft_dd_accept(seed, merge(seed, (; score=.11))) === :pilot_score
        @test J._pfft_dd_accept(seed, merge(seed, (; score=.09,
            lpost_metric=[-4.,-5.,6.]))) === :codeword_changed
        @test J._pfft_dd_accept(seed, merge(seed, (; valid=false, syndrome=1,
            score=.01))) === :syndrome_regression
        checked = merge(seed, (; crc=true))
        @test J._pfft_dd_accept(checked, merge(checked, (; crc=false,
            score=.01))) === :crc_regression
        @test J._pfft_dd_accept(seed, merge(seed, (; score=NaN))) === :pilot_score
        failed_crc = merge(seed, (; crc=false))
        corrected_crc = merge(seed, (; crc=true, score=.09))
        @test J._pfft_dd_accept(failed_crc, corrected_crc) === :accepted
        @test J._pfft_dd_accept(failed_crc, merge(failed_crc, (; score=.09,
            lpost_metric=[-4.,-5.,6.]))) === :codeword_changed
        @test J._pfft_dd_accept(failed_crc, merge(corrected_crc, (;
            lpost_metric=[-4.,-5.,6.]))) === :codeword_changed
    end

    @testset "pilot-only RLS preserves anchored public behavior" begin
        for scope in (:block, :frame), placement in (:before_encoding, :outer_comb),
            likelihood in (:legacy, :pilot_variance)
            reference = modem(; scope, placement, likelihood, combiner=:anchored)
            recursive = modem(; scope, placement, likelihood)
            bits = payload(reference)
            clean, distorted = distorted_waveform(reference, bits)
            recursive.code = J._code(reference)
            @test isvalid(recursive, FC, FS)
            @test M.bitspersymbol(recursive) == length(bits)
            @test M.signallength(recursive, length(bits), FC, FS) == length(clean)
            @test M.modulate(recursive, bits, FC, FS) == clean
            for received in (clean, distorted)
                expected, expected_cfo = M.demodulate(reference, length(bits), received, FC, FS)
                expected_input = copy(reference.bp_scratch.lch)
                actual, actual_cfo = M.demodulate(recursive, length(bits), received, FC, FS)
                @test actual_cfo == expected_cfo == 0.0
                @test recursive.bp_scratch.lch ≈ expected_input rtol=2e-9 atol=2e-9
                @test actual ≈ expected rtol=2e-9 atol=2e-9
                @test (actual .> 0) == (expected .> 0)
                received === clean && @test (actual .> 0) == bits
            end
            @test_throws ArgumentError M.demodulate(recursive, 0, clean, FC, FS)
            @test_throws ArgumentError M.demodulate(recursive, length(bits), clean[1:end-1], FC, FS)
            nonfinite = copy(clean); nonfinite[1] = NaN
            @test_throws ArgumentError M.demodulate(recursive, length(bits), nonfinite, FC, FS)
        end
    end

    @testset "one segment preserves Standard metrics" begin
        for scope in (:block, :frame), likelihood in (:legacy, :pilot_variance)
            recursive = modem(; scope, likelihood, parts=1)
            standard = modem(; scope, likelihood, parts=1, combiner=:anchored)
            standard.mode = :standard
            bits = payload(standard)
            _, received = distorted_waveform(standard, bits)
            recursive.code = J._code(standard)
            expected, _ = M.demodulate(standard, length(bits), received, FC, FS)
            expected_input = copy(standard.bp_scratch.lch)
            actual, _ = M.demodulate(recursive, length(bits), received, FC, FS)
            @test actual ≈ expected rtol=2e-9 atol=2e-9
            @test recursive.bp_scratch.lch ≈ expected_input rtol=2e-9 atol=2e-9
        end
    end

    @testset "decision-directed RLS retains valid payloads and trains data rows" begin
        accepted_distorted_updates = 0
        for scope in (:block, :frame), likelihood in (:legacy, :pilot_variance),
            placement in (:before_encoding, :outer_comb)
            pilot = modem(; scope, likelihood, placement)
            adaptive = modem(; scope, likelihood, placement, dd=true)
            bits = payload(pilot)
            clean, distorted = distorted_waveform(pilot, bits)
            adaptive.code = J._code(pilot)
            @test M.modulate(adaptive, bits, FC, FS) == clean
            for received in (clean, distorted)
                baseline, _ = M.demodulate(pilot, length(bits), received, FC, FS)
                baseline_input = copy(pilot.bp_scratch.lch)
                decoded, _ = M.demodulate(adaptive, length(bits), received, FC, FS)
                trace = only(J.receiver_trace(adaptive))
                @test all(isfinite, decoded)
                @test length(decoded) == length(bits)
                @test trace.dd_attempts > 0
                @test trace.dd_rows > 0
                @test 0 <= trace.dd_accepted <= trace.dd_attempts <= adaptive.partial_fft_dd_passes
                @test trace.decoder_calls == 1 + trace.dd_attempts
                @test length(trace.dd_trials) == trace.dd_attempts
                @test sum(t.decision_rows for t in trace.dd_trials) == trace.dd_rows
                @test all(t.decision_weight <= adaptive.partial_fft_dd_max_weight *
                    t.pilot_rows + 1e-12 for t in trace.dd_trials)
                if received === distorted
                    @test trace.dd_weight_change > 1e-8
                    accepted_distorted_updates += trace.dd_accepted
                    if trace.dd_accepted > 0
                        @test !isapprox(adaptive.bp_scratch.lch, baseline_input;
                            rtol=1e-10, atol=1e-10)
                        @test trace.final_pilot_score < trace.initial_pilot_score
                    end
                end
                @test (decoded .> 0) == (baseline .> 0)
                if received === clean
                    @test (decoded .> 0) == bits
                    @test trace.decoder_valid
                end
            end
            excluded = modem(; scope, likelihood, placement, dd=true, partial_fft_dd_min_metric=1e9)
            excluded.code = J._code(pilot)
            expected, _ = M.demodulate(pilot, length(bits), distorted, FC, FS)
            actual, _ = M.demodulate(excluded, length(bits), distorted, FC, FS)
            trace = only(J.receiver_trace(excluded))
            @test actual == expected
            @test trace.dd_rows == trace.dd_attempts == trace.dd_accepted == 0
            @test trace.decoder_calls == 1
            @test trace.fallback_used
        end
        @test accepted_distorted_updates > 0
    end

    @testset "decision rows use re-encoded QPSK and exclude unreliable tones" begin
        for scope in (:block, :frame), placement in (:before_encoding, :outer_comb)
            m = modem(; scope, placement, dd=true)
            m.partial_fft_dd_max_weight = .01
            code = J._code(m)
            word = J._encode(code, J._build_message(m, code, payload(m)))
            posterior = ifelse.(word, 20., -20.)
            decoded = J._pfft_decision_codeword(m, code, posterior)
            @test decoded == word
            layouts = J._frame_layouts(m, FS)
            for layout in layouts
                h = .8cis(.4)
                received = zeros(ComplexF64, Int(m.nc))
                for (tone, k) in enumerate(layout.coded_idx)
                    b1, b2 = layout.bit_indices[:, tone]
                    q = b2 == 0 ? 1. : word[b2] ? -1. : 1.
                    received[k] = h * ComplexF64(word[b1] ? -1. : 1., q) / sqrt(2)
                end
                received[layout.pilot_idx] .= h .* layout.pilot_syms
                rows = J._pfft_decision_rows(m, code, layout, received, decoded, posterior)
                data = setdiff(layout.coded_idx, layout.pilot_idx)
                @test length(rows.bins) == length(unique(rows.bins))
                @test sort(rows.bins) == sort(union(layout.pilot_idx, data))
                @test rows.decision_rows == length(data)
                @test rows.pilot_count == length(layout.pilot_idx)
                @test rows.targets ≈ received[rows.bins] rtol=1e-13 atol=1e-13
                @test rows.decision_weight ≈ m.partial_fft_dd_max_weight * rows.pilot_count
                @test sum(rows.alpha) ≈ rows.pilot_count + rows.decision_weight
                @test all(rows.alpha[i] == 1 for i in eachindex(rows.bins)
                    if rows.bins[i] in layout.pilot_idx)
                tone = findfirst(==(first(data)), layout.coded_idx)
                bit = layout.bit_indices[1, tone]
                for unreliable in (0., -posterior[bit])
                    changed = copy(posterior); changed[bit] = unreliable
                    filtered = J._pfft_decision_rows(m, code, layout, received, decoded, changed)
                    @test first(data) ∉ filtered.bins
                    @test filtered.decision_rows == rows.decision_rows - 1
                end
                if scope === :block && placement === :outer_comb
                    @test layout.bit_indices[2,end] == 0
                    @test last(layout.coded_idx) in rows.bins
                end
            end
        end
    end

    @testset "failed decoding gates decision feedback" begin
        for scope in (:block, :frame)
            pilot = modem(; scope)
            pilot.bp_iterations = 1
            adaptive = deepcopy(pilot)
            adaptive.partial_fft_decision_directed = true
            bits = payload(pilot)
            noise = randn(Xoshiro(260919), ComplexF64,
                M.signallength(pilot, length(bits), FC, FS))
            expected, _ = M.demodulate(pilot, length(bits), noise, FC, FS)
            decoded, _ = M.demodulate(adaptive, length(bits), noise, FC, FS)
            trace = only(J.receiver_trace(adaptive))
            @test trace.initial_syndrome > 0
            @test decoded == expected
            @test trace.dd_attempts == trace.dd_rows == trace.dd_accepted == 0
            @test trace.dd_reason === :decoder_gate
            @test trace.decoder_calls == 1
            @test trace.fallback_used
        end
    end

    @testset "decision-directed CRC uses the transmitted payload length" begin
        m = modem(; dd=true)
        m.frame_crc_bits = 16
        bits = payload(m)[1:17]
        @test length(bits) < M.bitspersymbol(m)
        waveform = M.modulate(m, bits, FC, FS)
        decoded, _ = M.demodulate(m, length(bits), waveform, FC, FS)
        trace = only(J.receiver_trace(m))
        @test (decoded .> 0) == bits
        @test trace.crc_valid === true
        @test trace.dd_attempts > 0
        @test all(t.before_crc === true && t.after_crc === true for t in trace.dd_trials)
    end

    @testset "configuration validation and unchanged defaults" begin
        @test J.PartialFFTModulation().partial_fft_combiner === :anchored
        @test !J.PartialFFTModulation().partial_fft_decision_directed
        @test J.Modulation().mode === :standard
        for change in ((; partial_fft_combiner=:unknown),
                       (; partial_fft_combiner=:anchored, partial_fft_decision_directed=true),
                       (; mode=:standard, partial_fft_decision_directed=true),
                       (; partial_fft_dd_passes=0), (; partial_fft_dd_passes=-1),
                       (; partial_fft_dd_weight=-.1), (; partial_fft_dd_weight=NaN),
                       (; partial_fft_dd_min_metric=-1.), (; partial_fft_dd_min_metric=Inf),
                       (; partial_fft_dd_max_weight=-.1), (; partial_fft_dd_max_weight=NaN))
            invalid = modem(; dd=true)
            for (key,value) in pairs(change); setproperty!(invalid,key,value); end
            @test !isvalid(invalid, FC, FS)
            @test_throws ArgumentError M.modulate(invalid, [true], FC, FS)
        end
        bpsk = modem(; dd=true)
        bpsk.bpc = 1; bpsk.ldpc_n ÷= 2; bpsk.ldpc_k ÷= 2
        @test !isvalid(bpsk, FC, FS)
        bpsk.partial_fft_decision_directed = false
        @test isvalid(bpsk, FC, FS)
    end
end
end
