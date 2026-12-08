#!/usr/bin/env julia

using Test
using TOML

include("run_p15_xfer.jl")
const XFER = RunPhysicalBasisGaussianSPP15Xfer

@testset "p15 transfer frozen protocol" begin
    @test XFER.ATTEMPT_ID == "R2-PHYSICAL-GAUSSIAN-SP-P15-XFER-001"
    @test XFER.PAYLOAD_BITS == 1004
    @test XFER.REQUESTED_SWEEPS == 80
    @test XFER.sha_file(XFER.FROZEN_LOCK) == XFER.FROZEN_LOCK_SHA256
    @test XFER.sha_file(XFER.REFERENCE_INDEX) == XFER.REFERENCE_INDEX_SHA256
    reference = XFER.target_reference()
    @test reference["case_id"] == XFER.CASE_ID
    @test reference["configuration"] == "n1024-p15"
    @test reference["snapshot"] == string(XFER.EXPECTED_SNAPSHOT)
    @test reference["payload_seed"] == string(XFER.EXPECTED_PAYLOAD_SEED)
    @test reference["noise_seed"] == string(XFER.EXPECTED_NOISE_SEED)
    @test reference["payload_bits"] == string(XFER.PAYLOAD_BITS)
    @test reference["capture_sha256"] == XFER.CAPTURE_SHA256
    @test reference["payload_sha256"] == XFER.PAYLOAD_SHA256
    @test reference["transmitted_sha256"] == XFER.TRANSMITTED_SHA256
    @test reference["replayed_sha256"] == XFER.REPLAYED_SHA256
    @test reference["noise_sha256"] == XFER.NOISE_SHA256
    @test reference["received_sha256"] == XFER.RECEIVED_SHA256
    @test reference["corrected_sha256"] == XFER.CORRECTED_SHA256
end

function synthetic_outcome(; sweeps=2, truth_dependent_selection=false,
                           point_channel_updates=0)
    audit = (;
        requested_sweeps=XFER.REQUESTED_SWEEPS,
        sum_product_sweeps=sweeps,
        gaussian_channel_updates=sweeps,
        message_state_initializations=1,
        message_state_resets=0,
        normalized_minsum_calls=0,
        decoder_fallback_calls=0,
        decoder_entrypoint_calls=0,
        point_channel_updates,
        channel_gradient_steps=0,
        cccp_updates=0,
        droot_updates=0,
        parity_check_to_variable_message_updates=43350 * sweeps,
        parity_variable_to_check_message_updates=43350 * sweeps,
        observation_factor_updates=5100 * sweeps,
        covariance_aware_llr_evaluations=61120 * sweeps,
    )
    syndrome_history = fill(3, sweeps)
    known_bits_history = fill(true, sweeps)
    crc_history = fill(false, sweeps)
    numeric_history = collect(1.0:sweeps)
    trace = (;
        attempt_id=XFER.RECEIVER_ATTEMPT_ID,
        source_attempt_id=XFER.SOURCE_ATTEMPT_ID,
        update_operator=:physical_basis_gaussian_sum_product_heap_optimized,
        core_update_operator=:gaussian_moment_update_then_exact_sum_product,
        formulation=:binary_sum_product_full_covariance_gaussian_physical_channel,
        implementation=:preallocated_heap_workspace,
        check_rule=:sum_product,
        channel_representation=:shared_proper_complex_gaussian_natural_parameters,
        channel_parameter_count=12,
        delay_count=4,
        doppler_count=3,
        channel_precision_shape=(12, 12),
        delays_samples=repeat([0.0, 2.5, 7.0, 10.0]; inner=3),
        dopplers_bins=repeat([-0.5, 0.0, 0.5]; outer=4),
        no_external_decoder=true,
        no_decoder_derivative=true,
        no_fallback_output=true,
        truth_dependent_selection,
        cfo_selection="pilot score before optimization; no decoder-based selection",
        acquisition_candidates=[(;
            cfo_subcarriers=0.0, pilot_score=1.0, selected=true)],
        no_point_channel_gradient=true,
        no_cccp_or_droot=true,
        no_decoder_fallback=true,
        iterations=sweeps,
        status=:iteration_limit,
        valid=false,
        audit,
        decoder_audit=(; bp_calls=0, work=(; check_updates=0, variable_updates=0)),
        syndrome_history,
        known_bits_history,
        crc_history,
        posterior_rms_history=copy(numeric_history),
        message_change_history=copy(numeric_history),
        precision_change_history=copy(numeric_history),
        information_change_history=copy(numeric_history),
        covariance_trace_history=copy(numeric_history),
        covariance_offdiagonal_history=copy(numeric_history),
        solve_seconds=0.25,
    )
    (; usable_output=true, numerical_valid=true,
       payload=falses(XFER.PAYLOAD_BITS), trace, status=:iteration_limit,
       certificate_valid=false, syndrome=3, known_bits_valid=true,
       crc_valid=false)
end

@testset "p15 trace and materialized-problem validation" begin
    outcome = synthetic_outcome()
    @test XFER.validate_outcome(outcome)
    @test_throws ErrorException XFER.validate_outcome(
        synthetic_outcome(truth_dependent_selection=true))
    @test_throws ErrorException XFER.validate_outcome(
        synthetic_outcome(point_channel_updates=1))

    check_vars = vcat([fill(1, 6) for _ in 1:5100],
                      [fill(1, 5) for _ in 1:2550])
    problem = (;
        fixed=vcat(trues(1530), falses(10200 - 1530)),
        fixed_bits=falses(10200),
        observations=zeros(ComplexF64, 5100),
        basis=(; atoms=zeros(ComplexF64, 12, 3, 5100)),
        code=(; check_vars),
    )
    @test XFER.validate_materialized_problem(problem)
end

@testset "raw persistence precedes validation and truth" begin
    outcome = synthetic_outcome()
    measured = @timed nothing
    mktempdir() do output
        raw = XFER.persist_raw_measured(output, outcome, measured)
        @test all(isfile, (raw.state_path, raw.trace_path,
                           raw.payload_path, raw.timing_path))
        @test raw.artifacts["raw_state_sha256"] == XFER.sha_file(raw.state_path)
        @test raw.artifacts["raw_trace_sha256"] == XFER.sha_file(raw.trace_path)
        @test raw.artifacts["raw_payload_artifact_sha256"] ==
            XFER.sha_file(raw.payload_path)
        timing = TOML.parsefile(raw.timing_path)
        @test timing["timed_full_candidate_calls"] == 1
        @test timing["untimed_full_warmups"] == 1
        @test timing["gc_allocd"] == measured.gcstats.allocd
        @test timing["gc_poolalloc"] == measured.gcstats.poolalloc
    end

    source = read(joinpath(@__DIR__, "run_p15_xfer.jl"), String)
    measured_main = split(source, "measured = @timed"; limit=2)[2]
    waveform_position = first(findfirst(
        "case.waveform == before || error(\"measured call changed authenticated waveform\")",
        measured_main))
    raw_position = first(findfirst(
        "raw = persist_raw_measured(options.out, outcome, measured)", measured_main))
    validation_position = first(findfirst("validate_outcome(outcome)", measured_main))
    equality_position = first(findfirst(
        "measured_hashes == warmup_hashes", measured_main))
    truth_position = first(findfirst(
        "errors = count(outcome.payload .!= case.bits)", measured_main))
    @test waveform_position < raw_position < validation_position < equality_position <
          truth_position
end

@testset "CPU-list and topology receipt helpers" begin
    @test XFER.parse_cpu_list("0-2,4,6-7") == [0, 1, 2, 4, 6, 7]
    @test XFER.parse_cpu_list("11") == [11]
    @test_throws ErrorException XFER.cpu_topology("0-1")
    mktempdir() do root
        topology_root = joinpath(root, "cpu7", "topology")
        mkpath(topology_root)
        write(joinpath(topology_root, "core_id"), "3\n")
        write(joinpath(topology_root, "physical_package_id"), "1\n")
        write(joinpath(topology_root, "thread_siblings_list"), "7,15\n")
        topology = XFER.cpu_topology("7"; sys_cpu_root=root)
        @test topology.allowed_cpu == 7
        @test topology.core_id == 3
        @test topology.package_id == 1
        @test topology.thread_siblings_list == "7,15"
        @test topology.sibling_cpus == [7, 15]
    end
end

@testset "p15 transfer source and CLI guards" begin
    @test XFER.verify_receiver_source_hashes()
    files = XFER.local_source_files()
    @test length(files) == 9
    @test all(isfile, files)
    entries = XFER.lock_entries()
    @test length(entries) == 174
    config_entry = only(filter(entry -> entry.relative_path == XFER.CONFIG_RELATIVE,
                               entries))
    @test config_entry.sha256 == XFER.CONFIG_SHA256
    parsed = XFER.parse_arguments(["--out", "/tmp/p15-xfer-test",
                                   "--contention", "false"])
    @test parsed.out == "/tmp/p15-xfer-test"
    @test !parsed.contention
    @test_throws ErrorException XFER.parse_arguments(String[])
    @test_throws ErrorException XFER.parse_arguments(["--unknown", "x"])
end
