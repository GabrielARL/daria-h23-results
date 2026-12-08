using JadeJcade
using LinearAlgebra
using Random
using SHA
using Test
using TOML

include(joinpath(@__DIR__, "run_joint_cbz_temporal_receiver_001.jl"))
const RXR = TEMPORALRX001Runner
const T = RXR.T
const JT = RXR.JT
const RX = RXR.RX
const R = RXR.R
const B = RXR.B
const FROZEN = !all(==('0'), RXR.RUNNER_CANONICAL_SHA256)

@testset "Identity, scope and registered constants" begin
    @test RXR.ATTEMPT_ID == "R3-PARITY-ADMM-TEMPORAL-RECEIVER-001"
    @test endswith(RXR.RESULT_ROOT, "/r3-parity-admm-temporal-receiver-001")
    @test RXR.STAGES == ("red2",)
    @test RXR.SPEC === T.RED2 && RXR.SPEC.capture == 2
    @test RXR.MAX_UPDATES == 200 && RXR.CHANNEL_KKT_TOLERANCE == 1e-10
    @test RXR.NONINCREASE_RELATIVE_TOLERANCE == 1e-10 && RXR.REPLICA_TOLERANCE == 1e-10
    @test RXR.CONFIG === T.CONFIG && RXR.DELTA == 0.926
    @test RXR.JT === T.JT && RXR.RX.JT === T.JT
    @test RXR.TEMPORAL_RED2_COMPLETION_SHA256 ==
        "3a037dc12f922de894e98efddbbaf0c6d66df4f5e6c2364c14aa18e85c01469a"
    @test RXR.TEMPORAL_RED2_PRIOR_SHA256 ==
        "16c2bec8dde86b76c1308f6870715d5e2e254cb95fb493950cd705bd65722a6d"
    @test RXR.TEMPORAL_RED3_COMPLETION_SHA256 ==
        "da6315ecd9996f5a9d8978b613af2c74142ffa0ddfcb3309d0b9f844a3e39231"
    @test RXR.TEMPORAL_RED2_TRUTH_TEMPORAL_LOSS == 4042.938056371555
    @test RXR.TEMPORAL_RED2_MINIMUM_GAP == 0.4998892657340548
    @test Set(RXR.HARNESS_FILES) == Set(["run_joint_cbz_temporal_receiver_001.jl",
        "dryrun_joint_cbz_temporal_receiver_001.jl", "test_run_joint_cbz_temporal_receiver_001.jl"])
    @test all(name in first.(RXR.FROZEN_FILES) for name in RXR.HARNESS_FILES)
    @test all(name in first.(RXR.FROZEN_FILES) for name in first.(T.FROZEN_FILES))
    @test "run_joint_cbz_temporal_001.jl" in keys(RXR.EXPECTED_FROZEN_SHA256)
    @test RXR.EXPECTED_FROZEN_SHA256["run_joint_cbz_temporal_001.jl"] ==
        RXR.sha_file(joinpath(@__DIR__, "run_joint_cbz_temporal_001.jl"))
    @test RXR.EXPECTED_FROZEN_SHA256["joint_cbz_temporal_admm.jl"] ==
        RXR.sha_file(joinpath(@__DIR__, "joint_cbz_temporal_admm.jl"))
    for name in ("parity_admm_decoder.jl", "parity_admm_decoder_flat.jl", "parity_admm_awgn.jl",
                 "parity_admm_direct_awgn.jl")
        @test RXR.EXPECTED_FROZEN_SHA256[name] == RXR.sha_file(joinpath(@__DIR__, name))
    end
    @test :expected_prior in Base.kwarg_decl(first(methods(RXR.anchor_body)))
    @test :truth_override in Base.kwarg_decl(first(methods(RXR.anchor_body)))
    @test :mark_started in Base.kwarg_decl(first(methods(RXR.anchor_body)))
    record = RXR.protocol_record()
    @test record["max_updates"] == 200 && record["bit_block"] == "gershgorin_majorized_closed_form_jacobi"
    @test record["delta"] == 0.926 && record["cases"]["red2"]["capture"] == 2
    @test RXR.toml_round_trip(record) == RXR.toml_round_trip(RXR.protocol_record())
end

if FROZEN
    @testset "Card parser and independent freeze locks" begin
        identities = RXR.card_identities()
        frozen_names = Set(first.(RXR.FROZEN_FILES))
        @test Set(keys(identities)) == frozen_names
        @test all(value != repeat("0", 64) for value in values(identities))
        nonself = setdiff(frozen_names, Set(["run_joint_cbz_temporal_receiver_001.jl"]))
        @test nonself == Set(keys(RXR.EXPECTED_FROZEN_SHA256))
        @test all(identities[name] == RXR.EXPECTED_FROZEN_SHA256[name] for name in nonself)
        @test all(value != repeat("0", 64) for value in values(RXR.EXPECTED_FROZEN_SHA256))
        @test identities["run_joint_cbz_temporal_receiver_001.jl"] ==
            RXR.sha_file(joinpath(@__DIR__, "run_joint_cbz_temporal_receiver_001.jl"))
        @test RXR.runner_canonical_sha256() == RXR.RUNNER_CANONICAL_SHA256
        @test RXR.card_protocol_sha256() == RXR.CARD_PROTOCOL_SHA256
        @test Set(readdir(@__DIR__)) == Set(RXR.EXPECTED_CURRENT_ROUTEMAP_FILES)
        lock = RXR.verify_external_lock()
        @test lock.entry_count == RXR.EXTERNAL_LOCK_ENTRY_COUNT
        @test length(RXR.expected_external_lock_paths()) == RXR.EXTERNAL_LOCK_ENTRY_COUNT
        # TEMPORAL-001's own identities are unchanged.
        for (name, digest) in T.EXPECTED_FROZEN_SHA256
            @test identities[name] == digest
        end
    end

    @testset "Read-only preflight plumbing and the authorization" begin
        preflight = RXR.preflight_checks()
        @test preflight.head == RXR.EXPECTED_HEAD
        @test preflight.sonique.clean_verified
        @test preflight.authorization.completion["gate_passed"] === true
        @test length(preflight.authorization.prior["precision"]) == 4
        @test !ispath(RXR.RESULT_ROOT) && !islink(RXR.RESULT_ROOT)
    end
else
    @info "pre-freeze run: the card, lock and preflight testsets are skipped"
end

@testset "The authorization is verified against the live TEMPORAL-001 records" begin
    authorization = RXR.verify_authorization()
    @test authorization.completion["gate_passed"] === true
    @test authorization.completion["minimum_temporal_profiled_gap"] == RXR.TEMPORAL_RED2_MINIMUM_GAP
    @test length(authorization.prior["precision"]) == 4
    @test all(p -> p > 0, authorization.prior["precision"])
    @test haskey(authorization.temporal_identities, "joint_cbz_temporal_admm.jl")
end

function fabricated_temporal(root; gate=true, loss=4042.938056371555, gap=0.4998892657340548)
    red2 = joinpath(root, "red2"); red3 = joinpath(root, "red3")
    mkpath(red2); mkpath(red3)
    RXR.write_toml(joinpath(red2, "prior.toml"), Dict("gain_real" => [1.0, 1.0, 1.0, 1.0],
        "gain_imag" => [0.0, 0.0, 0.0, 0.0], "precision" => [2.0, 2.0, 2.0, 2.0]))
    RXR.write_toml(joinpath(red2, "neighbours.csv"), Dict("x" => 1))
    protocol = RXR.toml_round_trip(T.protocol_record())
    RXR.write_toml(joinpath(red2, "manifest.toml"), Dict("protocol" => protocol,
        "frozen_identities" => Dict("joint_cbz_temporal_admm.jl" => repeat("a", 64))))
    RXR.write_toml(joinpath(red2, "completion.toml"), Dict(
        "attempt_id" => T.ATTEMPT_ID, "status" => "complete", "gate_passed" => gate,
        "failure_class" => gate ? "none" : "ordering",
        "truth_temporal_profile" => Dict("loss" => loss),
        "minimum_temporal_profiled_gap" => gap,
        "output_sha256" => Dict("neighbours.csv" => RXR.sha_file(joinpath(red2, "neighbours.csv")),
            "prior.toml" => RXR.sha_file(joinpath(red2, "prior.toml")))))
    RXR.write_toml(joinpath(red3, "completion.toml"), Dict("status" => "complete"))
    (; red2_completion_sha256=RXR.sha_file(joinpath(red2, "completion.toml")),
       red2_prior_sha256=RXR.sha_file(joinpath(red2, "prior.toml")),
       red3_completion_sha256=RXR.sha_file(joinpath(red3, "completion.toml")),
       truth_temporal_loss=4042.938056371555, minimum_gap=0.4998892657340548,
       attempt_id=T.ATTEMPT_ID)
end

@testset "Fabricated authorization records refuse on every tampering" begin
    root = mktempdir()
    expected = fabricated_temporal(root)
    @test RXR.verify_authorization(; root, expected).completion["gate_passed"] === true
    # A failed gate.
    root2 = mktempdir(); expected2 = fabricated_temporal(root2; gate=false)
    @test_throws ErrorException RXR.verify_authorization(; root=root2, expected=expected2)
    # A changed registered value.
    root3 = mktempdir(); expected3 = fabricated_temporal(root3; gap=0.3)
    @test_throws ErrorException RXR.verify_authorization(; root=root3, expected=expected3)
    # A changed completion hash.
    root4 = mktempdir(); expected4 = fabricated_temporal(root4)
    @test_throws ErrorException RXR.verify_authorization(; root=root4,
        expected=merge(expected4, (; red2_completion_sha256=repeat("b", 64))))
    # A changed declared output.
    root5 = mktempdir(); expected5 = fabricated_temporal(root5)
    rm(joinpath(root5, "red2", "neighbours.csv"))
    RXR.write_toml(joinpath(root5, "red2", "neighbours.csv"), Dict("x" => 2))
    @test_throws ErrorException RXR.verify_authorization(; root=root5, expected=expected5)
    # Changed protocol numbers.
    root6 = mktempdir(); expected6 = fabricated_temporal(root6)
    altered = RXR.toml_round_trip(T.protocol_record()); altered["search_M"] = 500
    @test_throws ErrorException RXR.verify_authorization(; root=root6, expected=expected6, protocol=altered)
end

@testset "The re-execution rule names this card's harness files" begin
    identities = Dict(name => repeat("a", 64) for name in first.(RXR.FROZEN_FILES))
    provenance = (; card_protocol_sha256="p", identities)
    failed = mktempdir()
    RXR.write_toml(joinpath(failed, "manifest.toml"), Dict("card_protocol_sha256" => "p",
        "frozen_identities" => identities, "protocol" => RXR.protocol_record()))
    @test RXR.reexecution_check(failed, provenance)["numerical_identities_equal"]
    harness = copy(identities); harness["run_joint_cbz_temporal_receiver_001.jl"] = repeat("b", 64)
    @test RXR.reexecution_check(failed, (; card_protocol_sha256="p", identities=harness))["harness_changed"] ==
        ["run_joint_cbz_temporal_receiver_001.jl"]
    temporal_harness = copy(identities); temporal_harness["run_joint_cbz_temporal_001.jl"] = repeat("b", 64)
    @test_throws ErrorException RXR.reexecution_check(failed, (; card_protocol_sha256="p", identities=temporal_harness))
    numerical = copy(identities); numerical["joint_cbz_temporal_receiver.jl"] = repeat("b", 64)
    @test_throws ErrorException RXR.reexecution_check(failed, (; card_protocol_sha256="p", identities=numerical))
    altered = RXR.protocol_record(); altered["max_updates"] = 300
    failed2 = mktempdir()
    RXR.write_toml(joinpath(failed2, "manifest.toml"), Dict("card_protocol_sha256" => "p",
        "frozen_identities" => identities, "protocol" => altered))
    @test_throws ErrorException RXR.reexecution_check(failed2, provenance)
    empty = mktempdir()
    @test RXR.reexecution_check(empty, provenance)["previous_manifest"] === false
    RXR.write_toml(joinpath(empty, "prior.toml"), Dict("x" => 1))
    @test_throws ErrorException RXR.reexecution_check(empty, provenance)
end

@testset "The prior reproduction check" begin
    prior = JT.TemporalPrior([1.0 + 0.5im, 0.9 - 0.1im], [2.0, 3.0])
    registered = (; prior)
    record = Dict("gain_real" => [1.0, 0.9], "gain_imag" => [0.5, -0.1], "precision" => [2.0, 3.0])
    @test RXR.prior_reproduction(registered, record).passed
    @test !RXR.prior_reproduction(registered, merge(record, Dict("precision" => [2.0, 3.0000001]))).passed
    @test !RXR.prior_reproduction(registered, merge(record, Dict("gain_imag" => [0.5, 0.1]))).passed
    skipped = RXR.prior_reproduction(registered, nothing)
    @test skipped.passed && !skipped.checked
end

@testset "Dry-run output path guard rejects protected trees" begin
    @test_throws ErrorException RXR.assert_dryrun_output_path(RXR.RESULT_ROOT)
    @test_throws ErrorException RXR.assert_dryrun_output_path(joinpath(RXR.TEMPORAL_RESULT_ROOT, "x"))
    @test_throws ErrorException RXR.assert_dryrun_output_path(joinpath(RXR.WORKTREE, "dryrun"))
    @test_throws ErrorException RXR.assert_dryrun_output_path(joinpath(T.EXPECTED_DATA_DIR, "dryrun"))
    @test_throws ErrorException RXR.assert_dryrun_output_path(joinpath(RXR.ENVIRONMENT, "dryrun"))
    allowed = joinpath("/tmp", "r3-temporal-receiver-dryrun-path-test")
    @test RXR.assert_dryrun_output_path(allowed) == allowed
end

@testset "The gate logic on a generated clean frame" begin
    paper = R.load_paper_support(R.require_sonique())
    case = Base.invokelatest(RXR.generated_clean_case, T.RED2, paper)
    @test case.spec.name == "clean_" * T.RED2.name
    @test case.construction_forbidden_call_audit.zero
    warm = Base.invokelatest(RXR.warmup, case)
    @test warm.measured_payload_used === false && warm.measured_samples_used === false
    @test warm.candidate_updates >= 1
    truth = R.full_codeword(case.candidate, case.code, case.payload).word
    structure = B.check_structure(case.problem)
    other = B.flipped(truth, B.codeword_flips(structure, (RXR.XFER_WINNING_NEIGHBOUR,)))
    @test count(other .!= truth) > 0

    # Faithful: the frame's own codeword is the truth and every gate passes.
    faithful = mktempdir()
    completion = Base.invokelatest(RXR.anchor_body, faithful, case, warm; mark_started=false)
    @test completion["gate_passed"] === true
    @test completion["preprerequisites_passed"] && completion["numerical_gate_passed"] &&
        completion["correctness_gate_passed"]
    @test completion["clean_first_word"] && completion["accepted_as_returned"] && completion["accepted"]
    @test completion["evaluation"].coded_errors == 0
    @test completion["evaluation"].equals_xfer_winning_neighbour === false
    @test completion["case"]["selection_rule"] == RXR.SEEN_CASE_SELECTION_RULE
    @test completion["prior_reproduction"].checked === false
    @test completion["numerical_status"] == "passed" && completion["solver_exception"] == ""
    @test isempty(completion["post_run_profiles"])
    @test completion["stop_rule"] == "seen-case reachability pass; the two Red-4 cards may be registered; no transfer claim"
    for name in ("prior.toml", "prerequisite.toml", "candidate.bin", "updates.csv", "jade_trace.toml")
        @test isfile(joinpath(faithful, name))
    end
    @test !ispath(joinpath(faithful, RXR.MEASURED_MARKER))
    @test TOML.parsefile(joinpath(faithful, "prerequisite.toml"))["measured_work_started"] === false
    @test case.candidate.decoder_audit === nothing

    # A wrong valid word as the truth: the CRC accepts the returned word, the
    # correctness gate fails, the stop rule closes, the profiles run.
    swapped = mktempdir()
    wrong = Base.invokelatest(RXR.anchor_body, swapped, case, warm; truth_override=other, mark_started=false)
    @test wrong["accepted"] === true && wrong["accepted_as_returned"] === true
    @test wrong["numerical_gate_passed"] === true
    @test wrong["correctness_gate_passed"] === false && wrong["gate_passed"] === false
    @test wrong["evaluation"].coded_errors == count(other .!= truth)
    @test wrong["evaluation"].equals_xfer_winning_neighbour === true
    @test wrong["truth_overridden"] === true
    @test haskey(wrong["post_run_profiles"], "returned") && haskey(wrong["post_run_profiles"], "terminal")
    @test wrong["post_run_profiles"]["returned"]["coded_errors"] == count(other .!= truth)
    @test isfinite(wrong["post_run_profiles"]["returned"]["profiled_gap"])
    @test wrong["stop_rule"] == "the operator is closed for this objective; Red-4 preserved; no tuning, no rerun"

    # A prior that does not reproduce: terminal before measured work, nothing solved.
    failed = mktempdir()
    registered = T.registered_prior(case.problem, case.noise_power)
    record = T.prior_record(registered)
    record["precision"] = Float64.(record["precision"]) .* (1 + 1e-6)
    @test_throws ErrorException Base.invokelatest(RXR.anchor_body, failed, case, warm;
        expected_prior=record, mark_started=false)
    @test isfile(joinpath(failed, RXR.TERMINAL_PREREQUISITE_MARKER))
    prerequisite = TOML.parsefile(joinpath(failed, "prerequisite.toml"))
    @test prerequisite["preprerequisites_passed"] === false
    @test prerequisite["prior_reproduction"]["passed"] === false
    @test !ispath(joinpath(failed, "candidate.bin")) && !ispath(joinpath(failed, RXR.MEASURED_MARKER))
    terminal = RXR.failure_record(failed, "red2", "t", ErrorException("x"))
    @test terminal["failure_class"] == "terminal case prerequisite failure before measured work"
    @test terminal["re_execution_permitted"] === false && terminal["terminal_prerequisite_failed"] === true

    # An exception after the marker (nonfinite active observations make the
    # initialization refuse): the marker stands, nothing measured is written,
    # the audit is restored, and the class is terminal.
    broken = mktempdir()
    saved = copy(case.problem.y)
    case.problem.y[RXR.JR.active_rows(case.problem)] .= NaN
    try
        @test_throws ArgumentError Base.invokelatest(RXR.anchor_body, broken, case, warm; mark_started=true)
    finally
        case.problem.y .= saved
    end
    @test case.problem.y == saved
    @test ispath(joinpath(broken, RXR.MEASURED_MARKER)) && !ispath(joinpath(broken, "candidate.bin"))
    @test case.candidate.decoder_audit === nothing
    after_marker = RXR.failure_record(broken, "red2", "t", ErrorException("x"))
    @test after_marker["failure_class"] == "terminal exception after measured work started"
    @test after_marker["re_execution_permitted"] === false

    # A clean stage directory: an implementation failure, re-execution permitted once.
    implementation = RXR.failure_record(mktempdir(), "red2", "t", ErrorException("x"))
    @test implementation["failure_class"] == "implementation failure before measured work"
    @test implementation["re_execution_permitted"] === true

    # The faithful run reproduces bitwise: same word, same updates, same objective trace.
    again = mktempdir()
    repeat_completion = Base.invokelatest(RXR.anchor_body, again, case, warm; mark_started=false)
    @test repeat_completion["gate_passed"] === true
    @test repeat_completion["updates_run"] == completion["updates_run"]
    @test read(joinpath(again, "updates.csv"), String) == read(joinpath(faithful, "updates.csv"), String)
end

@testset "The measured body contains no decoder, selection or tuning call" begin
    source = read(joinpath(@__DIR__, "run_joint_cbz_temporal_receiver_001.jl"), String)
    found = match(r"(?s)function anchor_body\(.*?\nend\n\n# -+ archives", source)
    @test found !== nothing
    body = found.match
    for forbidden in ("JR.solve(", "JT.solve(", "B.candidate_solve(", "JadeJcade.receive(",
                      "bit_block!(", "JR.step!(", "JT.step!(", "best_valid", "sortperm(")
        @test !occursin(forbidden, body)
    end
    @test occursin("candidate_solve(case, plan, config)", body)
    @test occursin("\"decoder_calls\" => 0, \"bp_calls\" => 0, \"minsum_calls\" => 0", body)
    # The candidate output is serialized before the JADE control runs.
    serialized = findfirst("joinpath(stage, \"candidate.bin\")", body)
    control = findfirst("R.degree_decode, \"jade_bp\"", body)
    @test serialized !== nothing && control !== nothing && first(serialized) < first(control)
    # The marker precedes the candidate solve; the prior and the prerequisites precede the marker.
    marker = findfirst("mark_measured_work(stage, \"receiver candidate solve\")", body)
    solve = findfirst("candidate = candidate_solve(", body)
    prior_at = findfirst("registered = T.registered_prior(problem, case.noise_power)", body)
    @test marker !== nothing && solve !== nothing && prior_at !== nothing
    @test first(prior_at) < first(marker) < first(solve)
    # The candidate solve uses the registered budget, tolerance, initialization and exit rule.
    solver = match(r"(?s)function candidate_solve\(.*?\nend\n", source).match
    @test occursin("iterations=MAX_UPDATES", solver)
    @test occursin("channel_kkt_tolerance=CHANNEL_KKT_TOLERANCE", solver)
    @test occursin("R.candidate_initialization(problem; materialize_state=false)", solver)
    @test occursin("R.acceptance_predicate(modem, case.code, word, PAYLOAD_BITS)", solver)
    @test occursin("early_stop_on_accepted=true", solver)
    @test !occursin("bit_max_sweeps", solver) && !occursin("bit_kkt_tolerance", solver)
end
