using Test
include(joinpath(@__DIR__, "run.jl"))
using .Red12Campaign

@testset "reference pilot/coding configuration records its distinct frame" begin
    settings = Red12Campaign.read_configuration(joinpath(@__DIR__, "n1024_reference_pilots.toml"))
    @test settings.snrs == Float64.(0:5:30) && settings.frames == 47
    @test settings.nbits == 1926 && length(settings.captures)*length(settings.hydrophones) == 12
    methods = Red12Campaign.receivers(settings)
    @test all(Red12Campaign.frame_schema_version(m) == 4 for m in methods)
    @test_throws r"extended frame campaign evidence requires" Red12Campaign.frame_schema_version(
        Red12Campaign.JunaCore.Juna.Modulation(ldpc_scope=:frame,
            pilot_placement=:before_encoding, frame_ofdm_symbols=5))
    @test_throws r"extended frame campaign evidence requires" Red12Campaign.frame_schema_version(
        Red12Campaign.JunaCore.Juna.Modulation(ldpc_scope=:frame,
            pilot_placement=:outer_comb, compatibility_profile=:rpchan, ldpc_method=:frame_sparse))
    @test_throws r"extended frame campaign evidence requires" Red12Campaign.frame_schema_version(
        Red12Campaign.JunaCore.Juna.Modulation(ldpc_scope=:frame,
            pilot_placement=:outer_comb, ldpc_method=:auto))
    @test all(m.code === first(methods).code for m in methods)
    pilot = Red12Campaign.pilot_evidence(first(methods))
    code = Red12Campaign.code_evidence(first(methods))
    @test pilot.placement == :outer_comb && pilot.ofdm_symbols_per_frame == 5
    @test pilot.known_message_positions == collect(1:8:2220)
    @test pilot.known_input_bits == 278 && pilot.nonpilot_input_bits == 1942
    @test pilot.frame_crc_bits == 16 && pilot.payload_bits_per_codeword == 1926
    @test pilot.outer_comb_symbols == 640 && pilot.filler_symbols == 35
    @test pilot.known_coded_symbols == 0 && pilot.partial_known_coded_symbols == 278
    @test pilot.null_carriers == 1 && pilot.bit_indices == collect(1:8880)
    @test all(length(s.active_carriers) == 1023 && length(s.coded_carriers) == 888 &&
        length(s.outer_pilot_carriers) == 128 && length(s.filler_carriers) == 7 &&
        s.outer_pilot_carriers == s.pilot_carriers && s.outer_comb_symbols == 128 &&
        s.filler_symbols == 7 for s in pilot.symbol_layouts)
    @test code.method == "frame_sparse" && code.seed == 169616412
    @test code.degree_scope == "message_columns" && code.no4cycle_enforced === false
    @test code.variable_degree_histogram == Dict("14"=>2220, "1"=>6660)
    @test code.graph_edges == 37740 && code.cross_symbol_checks > 0
    @test all(Red12Campaign.M.bitspersymbol(m) == 1926 &&
        Red12Campaign.M.frameblockcount(m, settings.fs) == 5 for m in methods)
    payload = Bool[isodd(i) for i in 1:settings.nbits]
    waveform = Red12Campaign.M.modulate(first(methods), payload, settings.fc, settings.fs)
    @test length(waveform) == 9600 && all(iszero, waveform[7681:9600])
    for receiver in methods
        decoded = Red12Campaign.decode(receiver, payload, waveform, settings)
        @test decoded.status == "decoded" && decoded.bit_errors == 0 && decoded.frame_success
        trace = only(Red12Campaign.JunaCore.Juna.receiver_trace(receiver))
        @test trace.frame_crc_bits == 16 && trace.crc_valid === true
        @test trace.bp_iterations == 8 && 0 <= trace.decoder_iterations <= 8
    end
end

@testset "metric campaign selects 30 dB smoke without changing shared defaults" begin
    path = joinpath(@__DIR__, "n1024_rate025_snr30.toml")
    full = Red12Campaign.read_configuration(path)
    smoke = Red12Campaign.read_configuration(path; smoke=true)
    @test full.snrs == collect(0:5:30) && full.frames == 47
    @test smoke.snrs == [30.0] && smoke.frames == 1
    @test Red12Campaign.read_configuration(joinpath(@__DIR__, "n1024_rate025_sync.toml"); smoke=true).snrs == [12.0]
    original = Red12Campaign.TOML.parsefile(path)
    mktempdir() do directory
        target = joinpath(directory, "config.toml")
        for invalid in (12, true, 2.5, Inf, "30")
            original["campaign"]["smoke_snr_db"] = invalid
            open(target, "w") do io
                Red12Campaign.TOML.print(io, original)
            end
            @test_throws ArgumentError Red12Campaign.read_configuration(target)
        end
    end
end

@testset "configured integer SNR grid controls full coverage" begin
    original = Red12Campaign.TOML.parsefile(joinpath(@__DIR__, "n1024_rate025.toml"))
    mktempdir() do directory
        path = joinpath(directory, "config.toml")
        function write_snrs(snrs)
            config = deepcopy(original)
            config["campaign"]["snr_db"] = snrs
            open(path, "w") do io
                Red12Campaign.TOML.print(io, config)
            end
        end
        for snrs in (collect(0:2:12), collect(0:5:30), [5, 15, 30])
            write_snrs(snrs)
            settings = Red12Campaign.read_configuration(path)
            @test settings.snrs == Float64.(snrs)
            @test length(settings.captures)*length(settings.hydrophones) == 12
            @test Red12Campaign.read_configuration(path; smoke=true).snrs == [12.0]
        end
        for invalid in (Int[], [0, 5, 5], [10, 5, 0], [0.0, 2.5], [0.0, Inf],
                        [0.0, NaN], [false, true], ["0", "5"], 5)
            write_snrs(invalid)
            @test_throws ArgumentError Red12Campaign.read_configuration(path)
            @test_throws ArgumentError Red12Campaign.read_configuration(path; smoke=true)
        end
    end
end

@testset "configured frame count controls full coverage and smoke stays one frame" begin
    original = Red12Campaign.TOML.parsefile(joinpath(@__DIR__, "n1024_rate025.toml"))
    mktempdir() do directory
        path = joinpath(directory, "config.toml")
        function write_configuration(frames)
            config = deepcopy(original)
            config["campaign"]["frames"] = frames
            open(path, "w") do io
                Red12Campaign.TOML.print(io, config)
            end
        end
        for frames in (32, 47)
            write_configuration(frames)
            full = Red12Campaign.read_configuration(path)
            @test full.frames == frames
            @test full.modem["frame_duration_s"] == 1.0
            @test length(full.captures) * length(full.hydrophones) *
                  length(full.snrs) * full.frames * length(Red12Campaign.RECEIVERS) == 336frames
            smoke = Red12Campaign.read_configuration(path; smoke=true)
            @test smoke.frames == 1 && smoke.captures == smoke.hydrophones == [1]
            @test smoke.campaign["frames"] == frames && smoke.snrs == [12.0]
        end
        for invalid in (0, -1, true, false, 47.0, "47")
            write_configuration(invalid)
            @test_throws ArgumentError Red12Campaign.read_configuration(path)
            @test_throws ArgumentError Red12Campaign.read_configuration(path; smoke=true)
        end
    end
    for config in ("n1024.toml", "n2048.toml")
        @test Red12Campaign.read_configuration(joinpath(@__DIR__, config)).frames == 32
    end
end

@testset "decoded errors and erased payloads have separate denominators" begin
    common = (; capture=1, hydrophone=1, snr_db=12.0, receiver="standard",
                payload_bits=8, transmit_seconds=0.5)
    records = [
        (; common..., status="decoded", decoded_bits=8, bit_errors=0,
           frame_success=true, decode_seconds=0.1),
        (; common..., status="decoded", decoded_bits=8, bit_errors=3,
           frame_success=false, decode_seconds=0.2),
        (; common..., status="decode_error", decoded_bits=0, bit_errors=nothing,
           frame_success=false, decode_seconds=0.3),
    ]
    result = only(Red12Campaign.aggregate(records))
    @test result.frames == 3 && result.decode_errors == 1
    @test result.decoded_ber == 3 / 16
    @test result.ber_lower == 3 / 24 && result.ber_upper == 11 / 24
    @test result.psr == 1 / 3
    @test result.payload_goodput_bps == 8 / 1.5
    @test result.configured_rate_bps == 16
    @test result.decode_seconds_median == 0.2
end

@testset "before-encoding pilot evidence follows the real systematic mapping" begin
    settings = (; modem=Dict("nc" => 512, "np" => 128, "bw" => 0.4, "dc0" => 1, "bpc" => 2,
        "pilot_ratio" => 0.0, "pilot_placement" => "before_encoding", "inner_pilot_ratio" => 0.2,
        "ldpc_k" => 40, "ldpc_n" => 80, "ldpc_npc" => 2, "partial_fft_parts" => 4,
        "partial_fft_nbands" => 1, "compatibility_profile" => "juna"), config=Dict(), fc=25000.0, fs=9600.0)
    methods = Red12Campaign.receivers(settings)
    @test all(m.code === methods[1].code for m in methods)
    @test all(m.pilot_placement === :before_encoding for m in methods)
    audits = Red12Campaign.pilot_evidence.(methods)
    @test all(audit == first(audits) for audit in audits)
    audit = first(audits)
    @test audit.known_input_bits == 8 && audit.known_coded_bits == 8
    @test audit.known_coded_symbols == 4 && audit.partial_known_coded_symbols == 0
    @test audit.outer_comb_symbols == 0 && audit.filler_symbols == 0
    @test audit.payload_bits_per_block == 32
    @test audit.input_pilot_fraction == 0.2 && audit.coded_pilot_fraction == 0.1
    @test audit.known_message_positions == collect(1:8)
    @test sort(audit.bit_indices) == collect(1:80)
    @test audit.known_codeword_indices == methods[1].code.invperm[41:48]
    @test audit.null_carriers == 512 - 40
    code = Red12Campaign.code_evidence(methods[1])
    @test code.parity_shape == [40, 80] && code.generator_shape == [40, 40]
    @test code.graph_edges == sum(methods[1].code.H)
    @test sum(values(code.variable_degree_histogram)) == 80
    @test sum(values(code.check_degree_histogram)) == 40
    @test code.systematic_permutation[code.inverse_systematic_permutation] == collect(1:80)
    changed = merge(settings, (; config=Dict("receivers" => Dict("receiver4" => Dict("ldpc_seed" => 25)))))
    # Native :auto uses a geometry-derived seed, so select an explicit helper method
    # to make the changed seed a real construction identity change.
    changed.modem["ldpc_method"] = "evenboth"
    @test_throws ErrorException Red12Campaign.receivers(changed)
end

@testset "sample-rate conversion preserves duration and an interior tone" begin
    fs = 9600.0
    x = cispi.(2 .* 300 .* (0:2047) ./ fs)
    y = Red12Campaign.channel_input(x, 19200.0, fs)
    z = Red12Campaign.modem_output(y, 19200.0, fs)
    @test length(y) == 2length(x)
    @test length(z) == length(x)
    @test maximum(abs, z[200:end-200] .- x[200:end-200]) < 0.003
    @test Red12Campaign.channel_input(x, fs, fs) == x
end

@testset "frame evidence retains global mapping and codeword coupling" begin
    settings = (; modem=Dict("nc"=>64, "np"=>16, "bw"=>500/24000, "dc0"=>1,
        "bpc"=>2, "pilot_ratio"=>0.0, "pilot_placement"=>"before_encoding", "inner_pilot_ratio"=>0.8,
        "ldpc_scope"=>"frame", "frame_duration_s"=>1.0, "ldpc_k"=>120, "ldpc_n"=>480,
        "ldpc_npc"=>2, "partial_fft_parts"=>2, "partial_fft_nbands"=>1,
        "sync"=>false, "compatibility_profile"=>"juna"), config=Dict(), fc=25000.0, fs=500.0,
        campaign=Dict("timing"=>"known_frame_start"))
    methods = Red12Campaign.receivers(settings)
    pilots = Red12Campaign.pilot_evidence.(methods)
    codes = Red12Campaign.code_evidence.(methods)
    @test all(p == first(pilots) for p in pilots)
    @test all(c == first(codes) for c in codes)
    p, c = first(pilots), first(codes)
    @test p.ofdm_symbols_per_frame == 6 && p.codewords_per_frame == 1
    @test p.payload_bits_per_codeword == 24 && p.known_input_bits == 96
    @test p.bit_indices_shape == [2,40,6] && sort(p.bit_indices) == collect(1:480)
    @test all(s.known_coded_symbols == 8 && length(s.active_carriers) == 40 for s in p.symbol_layouts)
    @test c.cross_symbol_checks > 0 && length(c.check_variables) == 360
    @test c.codeword_symbol_indices[p.symbol_layouts[6].bit_indices] == fill(6,80)
    payload = Bool[isodd(i) for i in 1:24]
    waveform = Red12Campaign.M.modulate(first(methods), payload, settings.fc, settings.fs)
    @test length(waveform) == 500 && all(iszero, waveform[481:500])
    guarded = ComplexF64.(1:12)
    support = (; pre_guard_samples=3, nominal_output_start_index=4)
    origin = Red12Campaign.receiver_replay_origin(settings, guarded, support)
    @test origin.discarded == 3 && origin.receiver_start_capture_sample == 4
    @test origin.samples == guarded[4:end]
    sync_settings = merge(settings, (;modem=merge(settings.modem,Dict("sync"=>true))))
    @test Red12Campaign.receiver_replay_origin(sync_settings, guarded, support).samples == guarded
    wrong = merge(settings, (;campaign=Dict("timing"=>"unspecified")))
    @test_throws ErrorException Red12Campaign.receiver_replay_origin(wrong, guarded, support)
end

@testset "distinct packet positions remain inside measured support" begin
    capture = Red12Campaign.ReplayLane.ReplayCapture(
        ones(ComplexF64, 2, 120), zeros(2400), 20, 100, 20, 1, "schedule")
    schedule = Red12Campaign.snapshots(capture, 10, 32)
    @test length(unique(schedule.starts)) == 32
    @test all(s.tap_snapshot_stop <= s.tap_snapshot_limit for s in schedule.support)
    @test !schedule.overlapping_windows
    @test_throws ArgumentError Red12Campaign.snapshots(capture, 2398, 32)
end

@testset "one before-encoding pilot set supports explicit frames, CRC and BP8 evidence" begin
    R = Red12Campaign
    path = joinpath(@__DIR__, "n1024_before_encoding_pilots.toml")
    settings = R.read_configuration(path)
    @test settings.snrs == Float64.(0:5:30) && settings.frames == 47
    @test R.read_configuration(path; smoke=true).snrs == [30.0]
    methods = R.receivers(settings)
    @test all(R.frame_schema_version(m) == 4 for m in methods)
    @test all(m.code === first(methods).code for m in methods)
    pilots = R.pilot_evidence.(methods)
    @test all(p == first(pilots) for p in pilots)
    pilot = first(pilots)
    @test pilot.known_input_bits == 2040 && pilot.coded_bits == 10200
    @test pilot.input_pilot_fraction == 0.8 && pilot.coded_pilot_fraction == 0.2
    @test pilot.payload_bits_per_codeword == settings.nbits == 494
    @test pilot.nonpilot_input_bits == 510 && pilot.frame_crc_bits == 16
    @test pilot.outer_comb_symbols == pilot.filler_symbols == pilot.partial_known_coded_symbols == 0
    @test all(s.known_coded_symbols == 204 && length(s.active_carriers) == 1020 &&
        isempty(s.outer_pilot_carriers) && isempty(s.filler_carriers) &&
        s.outer_comb_symbols == s.filler_symbols == 0 for s in pilot.symbol_layouts)
    geometry = R.geometry_evidence(settings, first(methods), pilot, 9600, 19200)
    @test geometry.codewords_per_frame == 1 && geometry.ofdm_symbols_per_frame == 5
    @test geometry.frame_ofdm_symbols_requested == 5 && geometry.frame_crc_bits == 16
    @test geometry.active_carriers == 1020 && geometry.null_carriers == 4
    @test geometry.known_coded_pilots == 1020 && geometry.known_input_bits == 2040
    @test geometry.outer_pilots == geometry.filler_symbols == geometry.sync_samples == 0
    @test geometry.occupied_samples == 7680 && geometry.trailing_padding_samples == 1920
    @test geometry.transmit_samples == 9600 && geometry.transmit_seconds == 1.0
    code = R.code_evidence(first(methods))
    @test code.cross_symbol_checks > 0 && length(code.check_variables) == 7650
    @test code.variable_degree_histogram == Dict("14"=>2550, "1"=>7650)
    # A fractional pilot request cannot be interpreted as a different denominator.
    mktempdir() do directory
        config = deepcopy(settings.config)
        config["campaign"]["pilot_fraction_reference"] = "input_bits"
        target = joinpath(directory, "invalid.toml")
        open(target, "w") do io
            R.TOML.print(io, config)
        end
        @test_throws r"requested pilot fraction differs" R.read_configuration(target)
    end
end

@testset "planned timing/CFO sweep configurations match their arithmetic" begin
    R = Red12Campaign
    expected = Dict(
        "n1024_p10_outer_inner_rate025.toml" => (id="n1024-p10",nc=1024,symbols=5,pilot_ratio=0.1,
            inner=0.1,n=9200,k=2300,payload=2054,outer=103,coded=920,filler=0),
        "n1024_p20_outer_inner_rate025.toml" => (id="n1024-p20",nc=1024,symbols=5,pilot_ratio=0.2,
            inner=0.2,n=8180,k=2045,payload=1620,outer=205,coded=818,filler=0),
        "n2048_p10_outer_inner_rate025.toml" => (id="n2048-p10",nc=2048,symbols=3,pilot_ratio=0.1,
            inner=0.1,n=11040,k=2760,payload=2468,outer=205,coded=1840,filler=2),
        "n2048_p20_outer_inner_rate025.toml" => (id="n2048-p20",nc=2048,symbols=3,pilot_ratio=0.2,
            inner=0.2,n=9780,k=2445,payload=1940,outer=410,coded=1630,filler=7),
    )
    for (file, spec) in expected
        settings = R.read_configuration(joinpath(@__DIR__, file))
        @test settings.frames == 47
        @test settings.snrs == Float64.(0:2:30)
        @test settings.nbits == spec.payload
        @test settings.modem["nc"] == spec.nc
        @test settings.modem["frame_ofdm_symbols"] == spec.symbols
        @test settings.modem["pilot_placement"] == "outer_comb"
        @test settings.modem["pilot_ratio"] == spec.pilot_ratio
        @test settings.modem["inner_pilot_ratio"] == spec.inner
        @test settings.modem["ldpc_n"] == spec.n
        @test settings.modem["ldpc_k"] == spec.k
        methods = R.receivers(settings)
        pilot = R.pilot_evidence(first(methods))
        @test pilot.placement == :outer_comb
        @test pilot.payload_bits_per_codeword == spec.payload
        @test pilot.known_input_bits == round(Int, spec.inner*spec.k)
        @test all(length(s.active_carriers) == spec.nc-1 &&
            length(s.outer_pilot_carriers) == spec.outer &&
            length(s.coded_carriers) == spec.coded &&
            length(s.filler_carriers) == spec.filler for s in pilot.symbol_layouts)
        geometry = R.geometry_evidence(settings, first(methods), pilot, 9600, 19200)
        @test geometry.ofdm_symbols_per_frame == spec.symbols
        @test geometry.occupied_samples == 7680
        @test geometry.trailing_padding_samples == 1920
        @test geometry.outer_pilots == spec.outer*spec.symbols
        @test geometry.filler_symbols == spec.filler*spec.symbols
    end
end
