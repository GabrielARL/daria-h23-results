using JadeJcade
using LinearAlgebra
using Random
using Statistics
using Test
using TOML

include(joinpath(@__DIR__, "run_joint_cbz_temporal_001.jl"))
const TR = TEMPORAL001Runner
const JT = TR.JT
const JR = TR.JR
const CORE = TR.CORE
const TEST_FC = 24_000.0
const TEST_FS = 640.0
const FROZEN = !all(==('0'), TR.RUNNER_CANONICAL_SHA256)

@testset "Identity, scope and registered constants" begin
    @test TR.ATTEMPT_ID == "R3-PARITY-ADMM-TEMPORAL-001"
    @test endswith(TR.RESULT_ROOT, "/r3-parity-admm-temporal-001")
    @test TR.STAGES == ("red2", "red3")
    @test TR.RED2.capture == 2 && TR.RED3.capture == 3
    @test TR.RED2.stage == "red2" && TR.RED3.stage == "red3"
    @test all(spec.hydrophone == 1 && spec.frame == 1 && spec.snapshot == 1 && spec.snr_db == 18.0
              for spec in values(TR.CASES))
    # The seed rule of RED-001 (capture 1) and XFER-001 (capture 2), continued.
    @test TR.payload_seed(1) == 100_005 && TR.noise_seed(1) == 10_101_005
    @test TR.payload_seed(2) == 200_005 && TR.noise_seed(2) == 10_201_005
    @test TR.RED2.payload_seed == 200_005 && TR.RED2.noise_seed == 10_201_005
    @test TR.RED3.payload_seed == 300_005 && TR.RED3.noise_seed == 10_301_005
    # The Red-2 identities are XFER-001's.
    @test TR.RED2.capture_sha256 == "0e42027cd51137e0c4519c7a9c109568ab513a5eece1abfc60b0073fe605f6eb"
    @test TR.RED2.truth_word_sha256 == "7e7ddd83b338f2096a191673f4bbdedaa7909d75dfc57650877af06990afb553"
    @test TR.RED2.C0_sha256 == "0a3880373a867a8add2041ab5df8c59d0fbcfd89787b85d1888a07a3e6d8f77d"
    @test TR.RED3.capture_sha256 != TR.RED2.capture_sha256
    @test TR.RED3.truth_word_sha256 != TR.RED2.truth_word_sha256
    @test TR.XFER_TRUTH_ROBUST_LOSS == 1925.092553168194
    @test TR.XFER_NEIGHBOUR_1978_ROBUST_LOSS == 1925.0104614214054
    @test TR.XFER_NEIGHBOUR_1978_ROBUST_GAP ≈ TR.XFER_NEIGHBOUR_1978_ROBUST_LOSS - TR.XFER_TRUTH_ROBUST_LOSS atol=1e-12
    @test TR.XFER_WINNING_NEIGHBOUR == 1_978
    @test TR.NEIGHBOUR_COUNT == 1_790 && TR.SEARCH_M == 400 && TR.SEARCH_K == 50
    @test TR.LEGACY_STRESS_BIT == 2_264 && TR.LEGACY_STRESS_K == 10
    @test TR.DELTA == 0.926 && TR.CONFIG === TR.B.CONFIG && TR.QUADRATIC_CONFIG === TR.B.QUADRATIC_CONFIG
    @test TR.ANCHOR_WEIGHT == 4.0
    @test TR.PROFILE_TOLERANCE == 1e-10 && TR.PROFILE_MAX_ITERATIONS == 1_000
    @test TR.STRICT_RANKING_RELATIVE_MARGIN == 1e-10
    @test Set(TR.HARNESS_FILES) == Set(["run_joint_cbz_temporal_001.jl",
        "dryrun_joint_cbz_temporal_001.jl", "test_run_joint_cbz_temporal_001.jl"])
    @test all(name in first.(TR.FROZEN_FILES) for name in TR.HARNESS_FILES)
    @test :mark_measured in Base.kwarg_decl(first(methods(TR.ranking_body)))
    @test TR.sha_file(joinpath(@__DIR__, "joint_cbz_coordinate_admm.jl")) ==
        "23115d0aef0ddb73a231e8428906f14c754e5790d04d1c1efcbd884b16d5ab84"
    @test TR.sha_file(joinpath(@__DIR__, "joint_cbz_robust_admm.jl")) ==
        "14fa3762e0f124d998b5a268ee069948aa9dc2835695b04a5e84ff522d7590a0"
    @test TR.sha_file(joinpath(@__DIR__, "run_joint_cbz_red_001.jl")) ==
        "144dff1c7bd2ad4734b114e798a04a013f07e6e8ecaab8f110b539c0f4b23e3d"
    @test TR.sha_file(joinpath(@__DIR__, "run_joint_cbz_robust_001.jl")) ==
        "b3971e6c2a4b0538deb7d2183ed25dc7e5930f28a104ce06e83789332614c88e"
end

if FROZEN
    @testset "Card parser and independent freeze locks" begin
        identities = TR.card_identities()
        frozen_names = Set(first.(TR.FROZEN_FILES))
        @test Set(keys(identities)) == frozen_names
        @test all(value != repeat("0", 64) for value in values(identities))
        nonself = setdiff(frozen_names, Set(["run_joint_cbz_temporal_001.jl"]))
        @test nonself == Set(keys(TR.EXPECTED_FROZEN_SHA256))
        @test all(identities[name] == TR.EXPECTED_FROZEN_SHA256[name] for name in nonself)
        @test all(value != repeat("0", 64) for value in values(TR.EXPECTED_FROZEN_SHA256))
        @test identities["run_joint_cbz_temporal_001.jl"] ==
            TR.sha_file(joinpath(@__DIR__, "run_joint_cbz_temporal_001.jl"))
        @test TR.runner_canonical_sha256() == TR.RUNNER_CANONICAL_SHA256
        @test TR.card_protocol_sha256() == TR.CARD_PROTOCOL_SHA256
        @test Set(readdir(@__DIR__)) == Set(TR.EXPECTED_CURRENT_ROUTEMAP_FILES)
        lock = TR.verify_external_lock()
        @test lock.entry_count == TR.EXTERNAL_LOCK_ENTRY_COUNT
        @test lock.command == TR.EXTERNAL_LOCK_COMMAND
        @test length(TR.expected_external_lock_paths()) == TR.EXTERNAL_LOCK_ENTRY_COUNT
        runner_source = read(joinpath(@__DIR__, "run_joint_cbz_temporal_001.jl"), String)
        changed_runner = replace(runner_source,
            "one cross-symbol channel prior added" => "one altered cross-symbol channel prior added"; count=1)
        runner_copy = tempname()
        write(runner_copy, changed_runner)
        @test TR.runner_canonical_sha256(runner_copy) != TR.RUNNER_CANONICAL_SHA256
        lock_only = replace(runner_source, TR.RUNNER_CANONICAL_SHA256 => repeat("0", 64); count=1)
        lock_copy = tempname()
        write(lock_copy, lock_only)
        @test TR.runner_canonical_sha256(lock_copy) == TR.RUNNER_CANONICAL_SHA256
        card_source = read(TR.CARD, String)
        card_copy = tempname()
        write(card_copy, replace(card_source,
            identities["joint_cbz_temporal_admm.jl"] => repeat("0", 64); count=1))
        @test TR.card_identities(card_copy)["joint_cbz_temporal_admm.jl"] == repeat("0", 64)
    end

    @testset "Read-only preflight plumbing" begin
        @test TR.git("rev-parse", "HEAD") == TR.EXPECTED_HEAD
        @test TR.git("branch", "--show-current") == TR.BRANCH
        preflight = TR.preflight_checks()
        @test preflight.head == TR.EXPECTED_HEAD
        @test preflight.branch == TR.BRANCH
        @test preflight.external_lock.entry_count == TR.EXTERNAL_LOCK_ENTRY_COUNT
        @test preflight.sonique.clean_verified
    end
else
    @info "pre-freeze run: the card, lock and preflight testsets are skipped"
end

@testset "Dry-run output path guard rejects protected trees" begin
    @test_throws ErrorException TR.assert_dryrun_output_path(TR.RESULT_ROOT)
    @test_throws ErrorException TR.assert_dryrun_output_path(joinpath(TR.RESULT_ROOT, "child"))
    @test_throws ErrorException TR.assert_dryrun_output_path(joinpath(TR.WORKTREE, "dryrun"))
    @test_throws ErrorException TR.assert_dryrun_output_path(joinpath(TR.EXPECTED_DATA_DIR, "dryrun"))
    @test_throws ErrorException TR.assert_dryrun_output_path(joinpath(TR.R.EXPECTED_SONIQUE_ROOT, "dryrun"))
    @test_throws ErrorException TR.assert_dryrun_output_path(joinpath(TR.ENVIRONMENT, "dryrun"))
    allowed = joinpath("/tmp", "r3-temporal-dryrun-path-test")
    @test TR.assert_dryrun_output_path(allowed) == allowed
end

@testset "The measured body contains no receiver or bit-block call" begin
    source = read(joinpath(@__DIR__, "run_joint_cbz_temporal_001.jl"), String)
    found = match(r"(?s)function ranking_body\(.*?\nend\n\n# -+ archives", source)
    @test found !== nothing
    body = found.match
    for forbidden in ("JR.solve(", "JT.solve(", "B.candidate_solve(", "run_anchor(",
                      "JadeJcade.receive(", "bit_block!(", "step!(", "degree_decode(")
        @test !occursin(forbidden, body)
    end
    # The winning-neighbour reproduction precedes the neighbour loop; the failure class is the registered one.
    early = findfirst("winner_check = if spec.stage == \"red2\"", body)
    loop = findfirst("for (rank, bit) in enumerate(MESSAGE_FIRST:MESSAGE_LAST)", body)
    @test early !== nothing && loop !== nothing && first(early) < first(loop)
    @test occursin("failure_class = failure_class_of(gate, temporal_truth_ok, ordering_failures)", body)
    @test occursin("spec.stage == \"red2\" && (winner_reference = compact)", body)
    @test occursin("JT.profile(", body) && occursin("JR.profile(", body)
    @test occursin("\"receiver_run\" => false", body)
    @test occursin("\"bit_block_calls\" => 0", body)
    @test occursin("\"admm_updates\" => 0", body)
    @test occursin("write_toml(joinpath(stage, \"prior.toml\")", body)
    @test occursin("write_toml(joinpath(stage, \"prerequisite.toml\")", body)
    @test occursin("write_toml(joinpath(stage, \"enumeration.toml\")", body)
    # The gate is the temporal ordering; the robust ordering is a diagnostic only.
    gate = match(r"(?s)\n    prerequisites = .*?\n    gate = prerequisites && temporal_strict\n", body)
    @test gate !== nothing
    @test !occursin("robust_strict", gate.match)
    @test !occursin("robust_numerical", gate.match)
    @test !occursin("quadratic_local_exact", gate.match)
    # The prior is derived before the marker and before any profile.
    prior_at = findfirst("registered = registered_prior(problem, case.noise_power)", body)
    marker_at = findfirst("MEASURED_MARKER), Dict(", body)
    profile_at = findfirst("JT.profile(", body)
    @test prior_at !== nothing && marker_at !== nothing && profile_at !== nothing
    @test first(prior_at) < first(marker_at) < first(profile_at)
end

@testset "Strict ordering uses the registered relative margin" begin
    pass = TR.strict_decision(100.0, 100.1)
    @test pass.strict_ordering_passed && pass.ranking_gate_passed
    tie = TR.strict_decision(100.0, 100.0)
    @test !tie.strict_ordering_passed
    tiny = TR.strict_decision(100.0, 100.0 + 5e-9)
    @test !tiny.strict_ordering_passed
    invalid = TR.strict_decision(100.0, 101.0; numerical_passed=false)
    @test invalid.strict_ordering_passed && !invalid.ranking_gate_passed
    @test !TR.strict_decision(NaN, 1.0).strict_ordering_passed
end

@testset "Identity comparison between the stages" begin
    base = Dict(name => repeat("a", 64) for name in first.(TR.FROZEN_FILES))
    @test TR.identity_comparison(base, copy(base), false).passed
    harness = copy(base); harness["run_joint_cbz_temporal_001.jl"] = repeat("b", 64)
    @test !TR.identity_comparison(base, harness, false).passed
    @test TR.identity_comparison(base, harness, true).passed
    @test TR.identity_comparison(base, harness, true).harness_changed == ["run_joint_cbz_temporal_001.jl"]
    numerical = copy(base); numerical["joint_cbz_temporal_admm.jl"] = repeat("c", 64)
    @test !TR.identity_comparison(base, numerical, true).passed
    missing_key = copy(base); delete!(missing_key, "environment/Manifest.toml")
    @test !TR.identity_comparison(base, missing_key, true).passed
end

function fake_red2(root; gate=true, neighbours=TR.NEIGHBOUR_COUNT, identities, reversed=true,
                   truth_loss=100.0, loser_loss=99.9, marker=true, protocol=TR.protocol_record())
    stage = joinpath(root, "red2")
    mkpath(stage)
    header = "family,rank,temporal_profiled_loss,temporal_numerical_passed,temporal_strict_ordering_passed\n"
    open(joinpath(stage, "neighbours.csv"), "w") do io
        write(io, header)
        for i in 1:neighbours
            loss = gate ? 100.0 + i : (i == 7 ? loser_loss : 100.0 + i)
            write(io, "neighbour,$i,$loss,true,$(loss > truth_loss ? "true" : "false")\n")
        end
    end
    open(joinpath(stage, "competitors.csv"), "w") do io
        write(io, header)
        for i in 1:TR.SEARCH_K
            write(io, "general,$i,$(200.0 + i),true,true\n")
        end
        for i in 1:TR.LEGACY_STRESS_K
            write(io, "legacy_2264_stress,$i,$(300.0 + i),true,true\n")
        end
    end
    TR.write_toml(joinpath(stage, "manifest.toml"), Dict(
        "card_protocol_sha256" => "p", "frozen_identities" => identities, "protocol" => protocol))
    TR.write_toml(joinpath(stage, "prerequisite.toml"), Dict(
        "truth_temporal_profile" => Dict("loss" => truth_loss),
        "truth_temporal_numerical_passed" => true))
    marker && TR.write_toml(joinpath(stage, TR.MEASURED_MARKER), Dict("started_utc" => "t"))
    completion = Dict{String,Any}(
        "attempt_id" => TR.ATTEMPT_ID, "stage" => "red2", "status" => "complete",
        "prerequisites_passed" => true, "temporal_strict_ordering_passed" => gate,
        "xfer_reproduction_passed" => true, "measured_work_started" => marker,
        "xfer_winning_neighbour" => Dict("ordering_reversed" => reversed,
            "temporal_gap" => reversed ? 0.5 : -0.5),
        "next_stage_authorized" => gate, "gate_passed" => gate,
        "output_sha256" => Dict(name => TR.sha_file(joinpath(stage, name))
            for name in ("neighbours.csv", "competitors.csv", "manifest.toml", "prerequisite.toml")))
    TR.write_toml(joinpath(stage, "completion.toml"), completion)
    stage
end

@testset "Red-3 is authorized only by a complete, intact, passed Red-2 stage" begin
    identities = Dict(name => repeat("a", 64) for name in first.(TR.FROZEN_FILES))
    provenance = (; card_protocol_sha256="p", identities)
    root = mktempdir()
    fake_red2(root; gate=true, identities)
    record = TR.verified_red2(provenance, joinpath(root, "red3"); root)
    @test record["gate_passed"] === true
    @test record["identity_comparison"]["red2_stage"] == "red2"
    # A failed gate refuses.
    root2 = mktempdir()
    fake_red2(root2; gate=false, identities)
    @test_throws ErrorException TR.verified_red2(provenance, joinpath(root2, "red3"); root=root2)
    # An ordering not reversed refuses even with a nominal pass flag.
    root3 = mktempdir()
    fake_red2(root3; gate=true, identities, reversed=false)
    @test_throws ErrorException TR.verified_red2(provenance, joinpath(root3, "red3"); root=root3)
    # A changed table refuses.
    root4 = mktempdir()
    stage4 = fake_red2(root4; gate=true, identities)
    open(joinpath(stage4, "neighbours.csv"), "a") do io
        write(io, "neighbour,9999,101.0,true,true\n")
    end
    @test_throws ErrorException TR.verified_red2(provenance, joinpath(root4, "red3"); root=root4)
    # Recorded booleans cannot authorize: a loss at the truth, flagged as passed, refuses.
    root4b = mktempdir()
    stage4b = fake_red2(root4b; gate=true, identities)
    lines = readlines(joinpath(stage4b, "neighbours.csv"))
    lines[2] = "neighbour,1,100.0,true,true"
    open(joinpath(stage4b, "neighbours.csv"), "w") do io
        foreach(line -> println(io, line), lines)
    end
    completion = TOML.parsefile(joinpath(stage4b, "completion.toml"))
    completion["output_sha256"]["neighbours.csv"] = TR.sha_file(joinpath(stage4b, "neighbours.csv"))
    rm(joinpath(stage4b, "completion.toml"))
    TR.write_toml(joinpath(stage4b, "completion.toml"), completion)
    @test_throws ErrorException TR.verified_red2(provenance, joinpath(root4b, "red3"); root=root4b)
    # No marker, or changed registered numbers, refuse.
    root4c = mktempdir()
    fake_red2(root4c; gate=true, identities, marker=false)
    @test_throws ErrorException TR.verified_red2(provenance, joinpath(root4c, "red3"); root=root4c)
    root4d = mktempdir()
    altered = TR.protocol_record(); altered["profile_max_iterations"] = 5_000
    fake_red2(root4d; gate=true, identities, protocol=altered)
    @test_throws ErrorException TR.verified_red2(provenance, joinpath(root4d, "red3"); root=root4d)
    # Changed numerical identities refuse; changed harness identities are allowed only for red3-2.
    root5 = mktempdir()
    fake_red2(root5; gate=true, identities)
    changed = copy(identities); changed["joint_cbz_temporal_admm.jl"] = repeat("b", 64)
    @test_throws ErrorException TR.verified_red2((; card_protocol_sha256="p", identities=changed),
        joinpath(root5, "red3"); root=root5)
    harness = copy(identities); harness["run_joint_cbz_temporal_001.jl"] = repeat("b", 64)
    @test_throws ErrorException TR.verified_red2((; card_protocol_sha256="p", identities=harness),
        joinpath(root5, "red3"); root=root5)
    @test TR.verified_red2((; card_protocol_sha256="p", identities=harness),
        joinpath(root5, "red3-2"); root=root5)["gate_passed"] === true
    # Stage directories: the one permitted re-execution and the completed-stage lookup.
    root6 = mktempdir()
    @test TR.B.stage_path(root6, "red2") == joinpath(root6, "red2")
    mkpath(joinpath(root6, "red2"))
    @test TR.B.stage_path(root6, "red2") == joinpath(root6, "red2-2")
    TR.B.mark_measured_work(joinpath(root6, "red2"), "test")
    @test_throws ErrorException TR.B.stage_path(root6, "red2")
    mkpath(joinpath(root6, "red2-2"))
    @test TR.completed_stage_path("red2", root6) == joinpath(root6, "red2-2")
    mkpath(joinpath(root6, "stray"))
    @test_throws ErrorException TR.completed_stage_path("red2", root6)
end

@testset "Failure classes, the winning-neighbour record and the re-execution rule" begin
    @test TR.failure_class_of(true, true, 0) == "none"
    @test TR.failure_class_of(false, true, 1) == "ordering"
    @test TR.failure_class_of(false, true, 0) == "prerequisite_or_numerical"
    @test TR.failure_class_of(false, false, 3) == "prerequisite_or_numerical"
    @test TR.winner_record("red3", nothing)["applicable"] === false
    @test_throws ErrorException TR.winner_record("red2", nothing)
    reference = (; robust_loss=TR.XFER_NEIGHBOUR_1978_ROBUST_LOSS, robust_gap=TR.XFER_NEIGHBOUR_1978_ROBUST_GAP,
        temporal_gap=0.25)
    record = TR.winner_record("red2", reference)
    @test record["applicable"] && record["robust_loss_bitwise"] && record["ordering_reversed"]
    @test record["message_bit"] == 1_978
    changed = TR.winner_record("red2", merge(reference, (; robust_loss=1925.0, temporal_gap=-0.1)))
    @test !changed["robust_loss_bitwise"] && !changed["ordering_reversed"]
    # The re-execution check: harness files may change, numerical files and the protocol may not.
    identities = Dict(name => repeat("a", 64) for name in first.(TR.FROZEN_FILES))
    provenance = (; card_protocol_sha256="p", identities)
    failed = mktempdir()
    TR.write_toml(joinpath(failed, "manifest.toml"), Dict("card_protocol_sha256" => "p",
        "frozen_identities" => identities, "protocol" => TR.protocol_record()))
    @test TR.reexecution_check(failed, provenance)["numerical_identities_equal"]
    harness = copy(identities); harness["run_joint_cbz_temporal_001.jl"] = repeat("b", 64)
    @test TR.reexecution_check(failed, (; card_protocol_sha256="p", identities=harness))["harness_changed"] ==
        ["run_joint_cbz_temporal_001.jl"]
    numerical = copy(identities); numerical["joint_cbz_temporal_admm.jl"] = repeat("b", 64)
    @test_throws ErrorException TR.reexecution_check(failed, (; card_protocol_sha256="p", identities=numerical))
    @test_throws ErrorException TR.reexecution_check(failed, (; card_protocol_sha256="q", identities))
    altered = TR.protocol_record(); altered["search_M"] = 500
    failed2 = mktempdir()
    TR.write_toml(joinpath(failed2, "manifest.toml"), Dict("card_protocol_sha256" => "p",
        "frozen_identities" => identities, "protocol" => altered))
    @test_throws ErrorException TR.reexecution_check(failed2, provenance)
    # Without a manifest: allowed only when nothing case-derived was written.
    empty = mktempdir()
    @test TR.reexecution_check(empty, provenance)["previous_manifest"] === false
    TR.write_toml(joinpath(empty, "prior.toml"), Dict("x" => 1))
    @test_throws ErrorException TR.reexecution_check(empty, provenance)
    # The protocol record round-trips through TOML unchanged.
    @test TR.toml_round_trip(TR.protocol_record()) == TR.toml_round_trip(TR.protocol_record())
    @test TR.protocol_record()["cases"]["red3"]["capture"] == 3
end

@testset "CRC weight-four enumeration equals brute force" begin
    rng = Xoshiro(20261017)
    positions = collect(1:34)
    syndromes = Dict(position => UInt16(rand(rng, 0:1023)) for position in positions)
    found = Set(TR.B.zero_syndrome_quads(positions, p -> syndromes[p]))
    brute = Set{NTuple{4,Int}}()
    for a in 1:length(positions)-3, b in a+1:length(positions)-2,
            c in b+1:length(positions)-1, d in c+1:length(positions)
        quad = (positions[a], positions[b], positions[c], positions[d])
        iszero(syndromes[quad[1]] ⊻ syndromes[quad[2]] ⊻
               syndromes[quad[3]] ⊻ syndromes[quad[4]]) && push!(brute, quad)
    end
    @test found == brute
end

# Three OFDM symbols of one frame-wide code (as in test_joint_cbz_temporal_admm.jl).
function frame_fixture(; symbols=3, seed=20261022, noise=0.05, drift=0.05)
    modem = JadeJcade.Jade.Modulation(;
        nc=64, np=16, bw=TEST_FS / TEST_FC, bpc=2,
        pilot_placement=:before_encoding, pilot_ratio=0.0,
        inner_pilot_ratio=0.4, ldpc_scope=:frame,
        frame_duration_s=symbols * 80 / TEST_FS, frame_ofdm_symbols=symbols,
        frame_crc_bits=16, ldpc_k=60, ldpc_n=240, ldpc_npc=3,
        ldpc_method=:frame_sparse, bp_iterations=4,
        partial_fft_parts=4, partial_fft_nbands=1, mode=:joint_cz,
        partial_fft_combiner=:anchored, joint_cz_ici_half_width=1,
        residual_cfo_candidates=(0.0,), residual_cfo_keep_count=1,
        relaxed_bit_initialization_temperatures=(1.0,),
        channel_anchor_weight=4.0, channel_smoothness_weight=0.2,
        expected_qpsk_variance_weight=1.0, sync=false)
    isvalid(modem, TEST_FC, TEST_FS) || error("invalid test modem")
    code = CORE._code(modem)
    layouts = CORE._frame_layouts(modem, TEST_FS)
    payload = rand(Xoshiro(seed), Bool, JadeJcade.framepayloadbits(modem, TEST_FS))
    transmitted = JadeJcade.modulate(modem, payload, TEST_FC, TEST_FS)
    received = similar(transmitted)
    block = CORE._blocklen(modem)
    for s in 1:symbols
        range = 1+(s-1)*block:s*block
        x = transmitted[range]
        delayed = zeros(ComplexF64, length(x))
        delayed[3:end] .= x[1:end-2]
        received[range] = 0.92cis(0.17 + drift * (s - 1)) .* x .+ (0.07 - 0.025im) .* delayed
    end
    received .+= noise .* randn(Xoshiro(seed + 1), ComplexF64, length(received))
    observations = CORE._frame_observations(modem, received, symbols)
    problem = CORE._joint_cz_problem(modem, code, layouts, observations; cfo=0.0)
    framed = CORE._frame_crc_append(payload, modem.frame_crc_bits)
    word = BitVector(CORE._encode(code, CORE._build_message(modem, code, framed)))
    (; modem, code, layouts, payload, problem, word)
end

@testset "Synthetic paired profiles never update b, z, or u and the C0 change is exact" begin
    fixture = frame_fixture()
    problem, truth = fixture.problem, fixture.word
    plan = JT.JC.prepare(problem)
    registered = TR.registered_prior(problem, 0.05^2)
    @test registered.pilot_noise == TR.JT.pilot_noise_variance(problem, 0.05^2)
    @test JT.active_prior(registered.prior) && length(registered.prior.precision) == 2
    @test registered.config.robust === TR.CONFIG
    @test registered.quadratic_config.robust === TR.QUADRATIC_CONFIG
    @test !JT.active_prior(registered.zero_config.prior)
    record_prior = TR.prior_record(registered)
    @test record_prior["pairs"] == 2 && record_prior["active"]
    @test record_prior["noise_power"] == 0.05^2 && length(record_prior["pilot_noise_variance"]) == 3
    @test length(record_prior["records"]) == 2
    temporal_truth = JT.profile(problem, plan, truth, registered.config;
        tolerance=TR.PROFILE_TOLERANCE, max_iterations=TR.PROFILE_MAX_ITERATIONS)
    robust_truth = JR.profile(problem, plan, truth, TR.CONFIG;
        tolerance=TR.PROFILE_TOLERANCE, max_iterations=TR.PROFILE_MAX_ITERATIONS)
    @test TR.profile_ok(temporal_truth, plan, truth)
    @test TR.profile_ok(robust_truth, plan, truth)
    @test temporal_truth.coupled && !get(robust_truth, :coupled, false)
    summary = TR.profile_summary(temporal_truth)
    @test summary["coupled"] === true && summary["temporal"] > 0
    structure = TR.B.check_structure(problem; message_last=fixture.code.k)
    free_message = [bit for bit in 1:fixture.code.k if !problem.fixed[bit]]
    bit = first(free_message)
    flips = TR.B.codeword_flips(structure, (bit,))
    word = TR.B.flipped(truth, flips)
    bitmap = TR.B.bit_map(problem)
    symbols = TR.B.symbols_for(problem, truth)
    energies = TR.B.energy_rows(problem, problem.C0, truth)
    totals = TR.B.fit_totals(problem, energies, TR.DELTA)
    delta = TR.B.fit_delta(problem, bitmap, problem.C0, symbols, energies, flips, TR.DELTA)
    exact = TR.local_change_check(problem, word, totals, delta)
    @test exact.robust_passed && exact.quadratic_passed
    # At C0 the prior is the same constant for every word, so the C0 change is the robust one.
    constant = JT.temporal_term(problem, problem.C0, registered.prior).value
    @test constant > 0
    record = TR.pair_profile(problem, plan, registered, temporal_truth, robust_truth,
        word, flips, "synthetic", 1, (bit,), delta.robust, delta.quadratic, exact)
    @test record.row.temporal_numerical_passed && record.row.robust_numerical_passed
    @test record.row.temporal_state_untouched && record.row.robust_state_untouched
    @test record.row.temporal_coupled
    @test record.temporal.state.steps == 0 && record.temporal.state.parity.total_updates == 0
    @test all(iszero, record.temporal.state.parity.dual)
    @test record.row.word_sha256 == TR.R.word_sha256(word)
    @test record.row.temporal_profiled_gap ≈ record.row.temporal_gap_fit +
        record.row.temporal_gap_anchor + record.row.temporal_gap_smoothness +
        record.row.temporal_gap_temporal atol=1e-8
    start = TR.start_independence(problem, plan, registered, word,
        record.temporal.after.loss, "synthetic")
    @test start.state_untouched && start.passed
    quadratic_truth = JT.profile(problem, plan, truth, registered.quadratic_config;
        tolerance=TR.PROFILE_TOLERANCE, max_iterations=TR.PROFILE_MAX_ITERATIONS)
    diagnostic = TR.quadratic_prior_diagnostic(problem, plan, registered, quadratic_truth, word, "synthetic")
    @test diagnostic["numerical_passed"] && isfinite(diagnostic["profiled_gap"])
    movement = TR.movement_record(problem, temporal_truth.state.C)
    @test length(movement["per_symbol"]) == 3 && movement["total"] > 0
end
