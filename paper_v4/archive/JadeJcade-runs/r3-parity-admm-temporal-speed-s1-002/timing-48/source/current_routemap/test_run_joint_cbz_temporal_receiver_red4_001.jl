using JadeJcade
using LinearAlgebra
using Random
using SHA
using Test
using TOML

include(joinpath(@__DIR__, "run_joint_cbz_temporal_receiver_red4_001.jl"))
const BR = TEMPORALRXRED4001Runner
const RXR = BR.RXR
const T = BR.T
const R = BR.R
const B = BR.B
const FROZEN = !all(==('0'), BR.RUNNER_CANONICAL_SHA256)

@testset "Identity, scope and registered constants" begin
    @test BR.ATTEMPT_ID == "R3-PARITY-ADMM-TEMPORAL-RECEIVER-RED4-001"
    @test endswith(BR.RESULT_ROOT, "/r3-parity-admm-temporal-receiver-red4-001")
    @test endswith(BR.RANKING_RESULT_ROOT, "/r3-parity-admm-temporal-red4-001")
    @test BR.STAGES == ("red4",)
    @test BR.RANKING_ATTEMPT_ID == "R3-PARITY-ADMM-TEMPORAL-RED4-001"
    @test BR.MAX_UPDATES == 200 && BR.DELTA == 0.926
    @test BR.RECEIVER_RED2_COMPLETION_SHA256 ==
        "9d57d37a5fea683500c88abcd815ca50823b992c3af70f3acedd3b467bc1e4a2"
    @test BR.RECEIVER_RED2_UPDATES == 47
    spec = BR.RED4
    @test BR.SPEC === spec && spec.stage == "red4" && spec.capture == 4 && spec.name == "red_4"
    @test spec.payload_seed == T.payload_seed(4) && spec.noise_seed == T.noise_seed(4)
    @test spec.truth_word_sha256 == "0236c0c63bb80a615f330a4e853ac60af9f0d1c00ac011f3ccfe5410165b6ccf"
    @test spec.capture_sha256 == "115ac3d1ae8b067858192f32a3fcfd073ee0220b3e2d0f5a6dc1dc7460bd27aa"
    @test Set(BR.HARNESS_FILES) == Set(["run_joint_cbz_temporal_receiver_red4_001.jl",
        "dryrun_joint_cbz_temporal_receiver_red4_001.jl",
        "test_run_joint_cbz_temporal_receiver_red4_001.jl"])
    @test all(name in first.(BR.FROZEN_FILES) for name in BR.HARNESS_FILES)
    @test all(name in first.(BR.FROZEN_FILES) for name in first.(RXR.FROZEN_FILES))
    @test all(name in first.(BR.FROZEN_FILES) for name in
              ("run_joint_cbz_temporal_red4_001.jl", "test_run_joint_cbz_temporal_red4_001.jl",
               "dryrun_joint_cbz_temporal_red4_001.jl"))
    @test all(name in BR.EXPECTED_CURRENT_ROUTEMAP_FILES for name in BR.RANKING_RED4_FILES)
    @test length(unique(BR.EXPECTED_CURRENT_ROUTEMAP_FILES)) == length(BR.EXPECTED_CURRENT_ROUTEMAP_FILES)
    @test BR.EXPECTED_FROZEN_SHA256["run_joint_cbz_temporal_receiver_001.jl"] ==
        "9cfd1934e7ec655f042231bfa4c64191c86bf2a1d12830ad7acf1d0853a2c2a1" ==
        BR.sha_file(joinpath(@__DIR__, "run_joint_cbz_temporal_receiver_001.jl"))
    for (name, digest) in RXR.EXPECTED_FROZEN_SHA256
        @test BR.EXPECTED_FROZEN_SHA256[name] == digest
    end
    record = BR.protocol_record()
    @test record["max_updates"] == 200 && record["bit_block"] == "gershgorin_majorized_closed_form_jacobi"
    @test record["cases"]["red4"]["capture"] == 4 && record["cases"]["red4"]["truth_word_sha256"] == spec.truth_word_sha256
    receiver = RXR.protocol_record()
    @test all(record[key] == receiver[key] for key in keys(receiver) if key != "cases")
    @test BR.toml_round_trip(record) == BR.toml_round_trip(BR.protocol_record())
    @test :expected_prior in Base.kwarg_decl(first(methods(BR.stage_body)))
    @test :truth_override in Base.kwarg_decl(first(methods(BR.stage_body)))
end

@testset "The Red-4 case equals the ranking card's registration" begin
    source = read(joinpath(@__DIR__, "run_joint_cbz_temporal_red4_001.jl"), String)
    ranking = match(r"(?s)const RED4 = T\.CaseSpec\((.*?)\)\nconst SPEC", source)
    @test ranking !== nothing
    mine = match(r"(?s)const RED4 = T\.CaseSpec\((.*?)\)\nconst SPEC",
        read(joinpath(@__DIR__, "run_joint_cbz_temporal_receiver_red4_001.jl"), String))
    @test mine !== nothing
    @test ranking.captures[1] == mine.captures[1]
    record = Dict{String,Any}("capture" => 4, "capture_name" => "red_4", "hydrophone" => 1, "frame" => 1,
        "snr_db" => 18.0, "payload_seed" => 400_005, "noise_seed" => 10_401_005,
        "capture_sha256" => BR.RED4.capture_sha256,
        "truth_word_sha256" => BR.RED4.truth_word_sha256, "C0_sha256" => BR.RED4.C0_sha256,
        "observations_sha256" => BR.RED4.y_sha256, "variances" => collect(BR.RED4.variances),
        "noise_power" => BR.RED4.noise_power)
    @test BR.case_record_matches(record)
    @test !BR.case_record_matches(merge(record, Dict("truth_word_sha256" => repeat("0", 64))))
    @test !BR.case_record_matches(merge(record, Dict("variances" => collect(BR.RED4.variances) .* 1.0001)))
    @test !BR.case_record_matches(merge(record, Dict("capture" => 3)))
    @test !BR.case_record_matches(merge(record, Dict("observations_sha256" => repeat("0", 64))))
    @test !BR.case_record_matches(merge(record, Dict("noise_seed" => 1)))
    # The key names are the frozen case record's, not the protocol record's.
    source = read(joinpath(@__DIR__, "run_joint_cbz_temporal_001.jl"), String)
    @test occursin("\"observations_sha256\" => complex_array_sha256(case.problem.y)", source)
    @test_throws KeyError BR.case_record_matches(merge(Dict(k => v for (k, v) in record if k != "observations_sha256"),
        Dict("y_sha256" => BR.RED4.y_sha256)))
end

if FROZEN
    @testset "Card parser and independent freeze locks" begin
        identities = BR.card_identities()
        frozen_names = Set(first.(BR.FROZEN_FILES))
        @test Set(keys(identities)) == frozen_names
        @test all(value != repeat("0", 64) for value in values(identities))
        nonself = setdiff(frozen_names, Set(["run_joint_cbz_temporal_receiver_red4_001.jl"]))
        @test nonself == Set(keys(BR.EXPECTED_FROZEN_SHA256))
        @test all(identities[name] == BR.EXPECTED_FROZEN_SHA256[name] for name in nonself)
        @test all(value != repeat("0", 64) for value in values(BR.EXPECTED_FROZEN_SHA256))
        @test identities["run_joint_cbz_temporal_receiver_red4_001.jl"] ==
            BR.sha_file(joinpath(@__DIR__, "run_joint_cbz_temporal_receiver_red4_001.jl"))
        @test BR.runner_canonical_sha256() == BR.RUNNER_CANONICAL_SHA256
        @test BR.card_protocol_sha256() == BR.CARD_PROTOCOL_SHA256
        @test BR.ranking_runner_canonical_sha256() == BR.RANKING_RUNNER_CANONICAL_SHA256
        @test BR.card_protocol_sha256(joinpath(@__DIR__, "R3-PARITY-ADMM-TEMPORAL-RED4-001.md")) ==
            BR.RANKING_CARD_PROTOCOL_SHA256
        @test Set(readdir(@__DIR__)) == Set(BR.EXPECTED_CURRENT_ROUTEMAP_FILES)
        lock = BR.verify_external_lock()
        @test lock.entry_count == BR.EXTERNAL_LOCK_ENTRY_COUNT
        @test length(BR.expected_external_lock_paths()) == BR.EXTERNAL_LOCK_ENTRY_COUNT
        @test all(any(endswith(path, name) for path in keys(lock.entries)) for name in BR.RANKING_RED4_FILES)
        @test any(endswith(path, "red_4.mat") for path in keys(lock.entries))
        for (name, digest) in RXR.EXPECTED_FROZEN_SHA256
            @test identities[name] == digest
        end
    end

    @testset "Read-only preflight: refuses at the ranking authorization until the ranking has passed" begin
        outcome = try
            BR.preflight_checks()
        catch err
            err
        end
        if outcome isa Exception
            # Before the Red-4 ranking has run and passed, the preflight must fail at
            # the ranking authorization and nowhere earlier.
            @test occursin("the ranking gate has not run", sprint(showerror, outcome))
            @test !isdir(BR.RANKING_RESULT_ROOT)
        else
            @test outcome.authorization.ranking.completion["gate_passed"] === true
            @test outcome.authorization.receiver.completion["gate_passed"] === true
            @test outcome.head == BR.EXPECTED_HEAD
        end
        @test !ispath(BR.RESULT_ROOT) || isdir(BR.RESULT_ROOT)
    end
else
    @info "pre-freeze run: the card, lock and preflight testsets are skipped"
end

@testset "The receiver anchor and TEMPORAL-001 are verified against the live records" begin
    anchor = BR.verify_receiver_anchor()
    @test anchor.completion["gate_passed"] === true && anchor.completion["updates_run"] == 47
    @test haskey(anchor.receiver_identities, "joint_cbz_temporal_receiver.jl")
    temporal = RXR.verify_authorization()
    @test temporal.completion["gate_passed"] === true
end

function fabricated_anchor(root; gate=true, updates=47)
    anchor = joinpath(root, "red2")
    mkpath(anchor)
    BR.write_toml(joinpath(anchor, "updates.csv"), Dict("x" => 2))
    BR.write_toml(joinpath(anchor, "completion.toml"), Dict(
        "attempt_id" => RXR.ATTEMPT_ID, "status" => "complete", "gate_passed" => gate,
        "numerical_gate_passed" => gate, "correctness_gate_passed" => gate,
        "seen_case" => true, "updates_run" => updates,
        "output_sha256" => Dict("updates.csv" => BR.sha_file(joinpath(anchor, "updates.csv")))))
    BR.write_toml(joinpath(anchor, "manifest.toml"), Dict(
        "protocol" => BR.toml_round_trip(RXR.protocol_record()),
        "frozen_identities" => Dict("joint_cbz_temporal_receiver.jl" => repeat("a", 64))))
    BR.sha_file(joinpath(anchor, "completion.toml"))
end

@testset "Fabricated anchor records refuse on every tampering" begin
    root = mktempdir(); digest = fabricated_anchor(root)
    @test BR.verify_receiver_anchor(; root, expected_sha256=digest).completion["gate_passed"] === true
    root2 = mktempdir(); digest2 = fabricated_anchor(root2; gate=false)
    @test_throws ErrorException BR.verify_receiver_anchor(; root=root2, expected_sha256=digest2)
    root3 = mktempdir(); digest3 = fabricated_anchor(root3; updates=46)
    @test_throws ErrorException BR.verify_receiver_anchor(; root=root3, expected_sha256=digest3)
    root4 = mktempdir(); fabricated_anchor(root4)
    @test_throws ErrorException BR.verify_receiver_anchor(; root=root4, expected_sha256=repeat("b", 64))
    root5 = mktempdir(); digest5 = fabricated_anchor(root5)
    rm(joinpath(root5, "red2", "updates.csv")); BR.write_toml(joinpath(root5, "red2", "updates.csv"), Dict("x" => 3))
    @test_throws ErrorException BR.verify_receiver_anchor(; root=root5, expected_sha256=digest5)
    # Changed registered numbers in the anchor's manifest.
    root6 = mktempdir(); digest6 = fabricated_anchor(root6)
    altered = BR.toml_round_trip(RXR.protocol_record()); altered["max_updates"] = 300
    rm(joinpath(root6, "red2", "manifest.toml"))
    BR.write_toml(joinpath(root6, "red2", "manifest.toml"), Dict("protocol" => altered,
        "frozen_identities" => Dict("joint_cbz_temporal_receiver.jl" => repeat("a", 64))))
    @test_throws ErrorException BR.verify_receiver_anchor(; root=root6, expected_sha256=digest6)
end

const RANKING_CARD_SHA256 = BR.sha_file(joinpath(@__DIR__, "R3-PARITY-ADMM-TEMPORAL-RED4-001.md"))

function fabricated_ranking(root; stage="red4", gate=true, attempt=BR.RANKING_ATTEMPT_ID,
                            contingent=BR.ATTEMPT_ID, blind=true, receiver_run=false,
                            stopped=!receiver_run, status="complete", case_stage="red4",
                            protocol="p", runner_identity=repeat("a", 64), head=BR.EXPECTED_HEAD,
                            card_sha256=RANKING_CARD_SHA256, case_override=Dict{String,Any}(),
                            prior=true, completion=true)
    dir = joinpath(root, stage)
    mkpath(dir)
    # The key names of TEMPORAL-001's frozen case_record.
    record = merge(Dict{String,Any}("stage" => "red4", "capture" => 4, "capture_name" => "red_4",
        "hydrophone" => 1, "frame" => 1, "snapshot" => 1, "snr_db" => 18.0,
        "payload_seed" => 400_005, "noise_seed" => 10_401_005,
        "capture_sha256" => BR.RED4.capture_sha256, "reference_power" => BR.RED4.reference_power,
        "truth_word_sha256" => BR.RED4.truth_word_sha256, "C0_sha256" => BR.RED4.C0_sha256,
        "observations_sha256" => BR.RED4.y_sha256, "variances" => collect(BR.RED4.variances),
        "noise_power" => BR.RED4.noise_power), case_override)
    prior && BR.write_toml(joinpath(dir, "prior.toml"), Dict("gain_real" => [1.0, 1.0, 1.0, 1.0],
        "gain_imag" => [0.0, 0.0, 0.0, 0.0], "precision" => [2.0, 2.0, 2.0, 2.0]))
    BR.write_toml(joinpath(dir, "neighbours.csv"), Dict("x" => 1))
    outputs = Dict("neighbours.csv" => BR.sha_file(joinpath(dir, "neighbours.csv")))
    prior && (outputs["prior.toml"] = BR.sha_file(joinpath(dir, "prior.toml")))
    BR.write_toml(joinpath(dir, "manifest.toml"), Dict("attempt_id" => attempt,
        "card_protocol_sha256" => protocol, "card_sha256" => card_sha256, "head" => head,
        "frozen_identities" => runner_identity === nothing ?
            Dict("joint_cbz_temporal_admm.jl" => repeat("c", 64)) :
            Dict("run_joint_cbz_temporal_red4_001.jl" => runner_identity,
                 "joint_cbz_temporal_admm.jl" => repeat("c", 64))))
    outputs["manifest.toml"] = BR.sha_file(joinpath(dir, "manifest.toml"))
    completion && BR.write_toml(joinpath(dir, "completion.toml"), Dict(
        "attempt_id" => attempt, "status" => status, "stage" => stage, "case_stage" => case_stage,
        "gate_passed" => gate,
        "ranking_gate_passed" => gate, "failure_class" => gate ? "none" : "ordering",
        "objective_blind_to_scoring" => blind, "seen_case" => false,
        "receiver_run" => receiver_run, "stopped_before_receiver" => stopped,
        "next_stage_authorized" => gate, "receiver_authorized" => gate,
        "contingent_receiver_attempt_id" => contingent, "case" => record,
        "minimum_temporal_profiled_gap" => 2.5, "baseline_fails_on_this_case" => true,
        "output_sha256" => outputs))
    dir
end

@testset "The contingent authorization refuses every tampering of the ranking record" begin
    root = mktempdir(); fabricated_ranking(root)
    ok = BR.verify_ranking(; root, expected_card_protocol="p")
    @test ok.completion["gate_passed"] === true
    @test length(ok.prior["precision"]) == 4
    # No ranking score is returned to the receiver's harness.
    @test !haskey(ok, :minimum_temporal_gap) && !haskey(ok, :baseline_fails)
    @test Set(keys(ok)) == Set([:stage, :completion, :manifest, :prior, :completion_sha256, :prior_sha256, :manifest_sha256])
    # The archived evidence carries hashes and the pass flag only.
    archive_stage = mktempdir()
    archived = BR.archive_ranking_evidence(archive_stage, ok)
    @test Set(keys(archived)) == Set(["stage", "archived", "completion_sha256", "prior_sha256", "manifest_sha256", "gate_passed"])
    @test archived["completion_sha256"] == BR.sha_file(joinpath(archive_stage, "provenance", "ranking", "completion.toml"))
    @test archived["prior_sha256"] == BR.sha_file(joinpath(archive_stage, "provenance", "ranking", "prior.toml"))
    @test archived["manifest_sha256"] == BR.sha_file(joinpath(archive_stage, "provenance", "ranking", "manifest.toml"))
    @test archived["archived"] == joinpath("provenance", "ranking")
    observed = Dict("run_joint_cbz_temporal_red4_001.jl" => repeat("a", 64),
                    "joint_cbz_temporal_admm.jl" => repeat("c", 64))
    @test BR.verify_ranking(; root, expected_card_protocol="p", observed_identities=observed).stage == joinpath(root, "red4")
    # The re-executed stage is preferred when present.
    fabricated_ranking(root; stage="red4-2")
    @test BR.verify_ranking(; root, expected_card_protocol="p").stage == joinpath(root, "red4-2")
    # Absent root: the gate has not run.
    @test_throws ErrorException BR.verify_ranking(; root=joinpath(mktempdir(), "absent"), expected_card_protocol="p")
    # A failed gate, a wrong attempt, a wrong contingent card, a non-blind record, a receiver run.
    @test_throws ErrorException BR.verify_ranking(; root=fabricated_ranking(mktempdir(); gate=false) |> dirname, expected_card_protocol="p")
    @test_throws ErrorException BR.verify_ranking(; root=fabricated_ranking(mktempdir(); attempt="OTHER") |> dirname, expected_card_protocol="p")
    @test_throws ErrorException BR.verify_ranking(; root=fabricated_ranking(mktempdir(); contingent="OTHER") |> dirname, expected_card_protocol="p")
    @test_throws ErrorException BR.verify_ranking(; root=fabricated_ranking(mktempdir(); blind=false) |> dirname, expected_card_protocol="p")
    @test_throws ErrorException BR.verify_ranking(; root=fabricated_ranking(mktempdir(); receiver_run=true) |> dirname, expected_card_protocol="p")
    # Another case, another card protocol, another HEAD, a changed output, a missing prior.
    @test_throws ErrorException BR.verify_ranking(; root=fabricated_ranking(mktempdir();
        case_override=Dict{String,Any}("truth_word_sha256" => repeat("0", 64))) |> dirname, expected_card_protocol="p")
    @test_throws ErrorException BR.verify_ranking(; root=fabricated_ranking(mktempdir()) |> dirname, expected_card_protocol="q")
    @test_throws ErrorException BR.verify_ranking(; root=fabricated_ranking(mktempdir(); head=repeat("0", 40)) |> dirname, expected_card_protocol="p")
    tampered = fabricated_ranking(mktempdir())
    rm(joinpath(tampered, "neighbours.csv")); BR.write_toml(joinpath(tampered, "neighbours.csv"), Dict("x" => 9))
    @test_throws ErrorException BR.verify_ranking(; root=dirname(tampered), expected_card_protocol="p")
    @test_throws ErrorException BR.verify_ranking(; root=fabricated_ranking(mktempdir(); prior=false) |> dirname, expected_card_protocol="p")
    # A stage without a completion, a failed status, a receiver not stopped, another stage name,
    # another card file, a manifest lacking the runner identity.
    @test_throws ErrorException BR.verify_ranking(; root=fabricated_ranking(mktempdir(); completion=false) |> dirname, expected_card_protocol="p")
    @test_throws ErrorException BR.verify_ranking(; root=fabricated_ranking(mktempdir(); status="failed") |> dirname, expected_card_protocol="p")
    @test_throws ErrorException BR.verify_ranking(; root=fabricated_ranking(mktempdir(); stopped=false) |> dirname, expected_card_protocol="p")
    @test_throws ErrorException BR.verify_ranking(; root=fabricated_ranking(mktempdir(); case_stage="red3") |> dirname, expected_card_protocol="p")
    @test_throws ErrorException BR.verify_ranking(; root=fabricated_ranking(mktempdir(); card_sha256=repeat("d", 64)) |> dirname, expected_card_protocol="p")
    @test_throws ErrorException BR.verify_ranking(; root=fabricated_ranking(mktempdir(); runner_identity=nothing) |> dirname, expected_card_protocol="p")
    # An identity the ranking froze that is absent here.
    missing = Dict("run_joint_cbz_temporal_red4_001.jl" => repeat("a", 64))
    @test_throws ErrorException BR.verify_ranking(; root=fabricated_ranking(mktempdir()) |> dirname,
        expected_card_protocol="p", observed_identities=missing)
    # The ranking's frozen identities must be frozen here at the same values.
    other = Dict("run_joint_cbz_temporal_red4_001.jl" => repeat("b", 64), "joint_cbz_temporal_admm.jl" => repeat("c", 64))
    @test_throws ErrorException BR.verify_ranking(; root=fabricated_ranking(mktempdir()) |> dirname,
        expected_card_protocol="p", observed_identities=other)
    unexpected = mktempdir(); mkpath(joinpath(unexpected, "red5"))
    @test_throws ErrorException BR.verify_ranking(; root=unexpected, expected_card_protocol="p")
end

@testset "The re-execution rule names this card's harness files" begin
    identities = Dict(name => repeat("a", 64) for name in first.(BR.FROZEN_FILES))
    provenance = (; card_protocol_sha256="p", identities)
    failed = mktempdir()
    BR.write_toml(joinpath(failed, "manifest.toml"), Dict("card_protocol_sha256" => "p",
        "frozen_identities" => identities, "protocol" => BR.protocol_record()))
    @test BR.reexecution_check(failed, provenance)["numerical_identities_equal"]
    harness = copy(identities); harness["dryrun_joint_cbz_temporal_receiver_red4_001.jl"] = repeat("b", 64)
    @test BR.reexecution_check(failed, (; card_protocol_sha256="p", identities=harness))["harness_changed"] ==
        ["dryrun_joint_cbz_temporal_receiver_red4_001.jl"]
    body = copy(identities); body["run_joint_cbz_temporal_receiver_001.jl"] = repeat("b", 64)
    @test_throws ErrorException BR.reexecution_check(failed, (; card_protocol_sha256="p", identities=body))
    ranking = copy(identities); ranking["run_joint_cbz_temporal_red4_001.jl"] = repeat("b", 64)
    @test_throws ErrorException BR.reexecution_check(failed, (; card_protocol_sha256="p", identities=ranking))
    empty = mktempdir()
    @test BR.reexecution_check(empty, provenance)["previous_manifest"] === false
    BR.write_toml(joinpath(empty, "candidate.bin"), Dict("x" => 1))
    @test_throws ErrorException BR.reexecution_check(empty, provenance)
    # Another card protocol or other registered numbers in the failed stage refuse.
    @test_throws ErrorException BR.reexecution_check(failed, (; card_protocol_sha256="q", identities))
    altered = BR.protocol_record(); altered["max_updates"] = 300
    failed2 = mktempdir()
    BR.write_toml(joinpath(failed2, "manifest.toml"), Dict("card_protocol_sha256" => "p",
        "frozen_identities" => identities, "protocol" => altered))
    @test_throws ErrorException BR.reexecution_check(failed2, provenance)
    altered2 = BR.protocol_record(); altered2["ranking_card_protocol_sha256"] = repeat("e", 64)
    failed3 = mktempdir()
    BR.write_toml(joinpath(failed3, "manifest.toml"), Dict("card_protocol_sha256" => "p",
        "frozen_identities" => identities, "protocol" => altered2))
    @test_throws ErrorException BR.reexecution_check(failed3, provenance)
end

@testset "The three failure classes from the stage markers" begin
    implementation = BR.failure_record(mktempdir(), "red4", "t", ErrorException("x"))
    @test implementation["failure_class"] == "implementation failure before measured work"
    @test implementation["re_execution_permitted"] === true
    @test implementation["blind_end_to_end_decode_one_frame"] === false
    terminal = mktempdir()
    BR.write_toml(joinpath(terminal, BR.TERMINAL_PREREQUISITE_MARKER), Dict("x" => 1))
    @test BR.failure_record(terminal, "red4", "t", ErrorException("x"))["failure_class"] ==
        "terminal case prerequisite failure before measured work"
    measured = mktempdir()
    BR.write_toml(joinpath(measured, BR.MEASURED_MARKER), Dict("x" => 1))
    record = BR.failure_record(measured, "red4", "t", ErrorException("x"))
    @test record["failure_class"] == "terminal exception after measured work started"
    @test record["re_execution_permitted"] === false
end

function fabricated_receiver_completion(; gate=true, accepted=true, errors=0, numerical="passed",
                                        reason="all_completed_updates_passed", numerical_gate=true,
                                        prerequisites=true, clean=true, as_returned=true, updates=47)
    Dict{String,Any}(
        "gate_passed" => gate, "preprerequisites_passed" => prerequisites,
        "numerical_status" => numerical, "numerical_reason" => reason,
        "numerical_gate_passed" => numerical_gate, "correctness_gate_passed" => gate,
        "accepted" => accepted, "accepted_as_returned" => as_returned, "clean_first_word" => clean,
        "updates_run" => updates, "evaluation" => (; coded_errors=errors, payload_errors=0),
        "classification" => "receiver-operator reachability anchor on the seen Red-2 case",
        "seen_case" => true, "transfer_claimed" => false,
        "receiver_authorized_by" => "R3-PARITY-ADMM-TEMPORAL-001 red2",
        "stop_rule" => "seen-case reachability pass; the two Red-4 cards may be registered; no transfer claim",
        "case" => Dict{String,Any}("selection_rule" => RXR.SEEN_CASE_SELECTION_RULE, "capture" => 4),
        "numerical_checks" => (; blocks_certified=true), "post_run_profiles" => Dict{String,Any}())
end

@testset "The annotations restate only the descriptive keys and read the failure mode" begin
    completion = fabricated_receiver_completion()
    before = deepcopy(completion)
    BR.annotate!(completion)
    @test completion["seen_case"] === false && completion["transfer_claimed"] === false
    @test completion["failure_mode"] == "none" && completion["blind_end_to_end_decode_one_frame"] === true
    @test completion["stop_rule"] == BR.stop_rule_text(true, "none")
    @test completion["case"]["selection_rule"] == BR.RED4_SELECTION_RULE
    @test completion["case"]["capture"] == 4
    @test occursin(BR.RANKING_ATTEMPT_ID, completion["receiver_authorized_by"])
    @test completion["descriptive_overrides"]["original"]["seen_case"] === true
    @test completion["descriptive_overrides"]["original"]["case.selection_rule"] == RXR.SEEN_CASE_SELECTION_RULE
    @test completion["xfer_winning_neighbour_diagnostic_applicable"] === false
    added = ("descriptive_overrides", "failure_mode", "blind_end_to_end_decode_one_frame",
             "xfer_winning_neighbour_diagnostic_applicable", "jade_jcade_receiver_runs_disclosed")
    for key in keys(before)
        key in BR.OVERRIDDEN_KEYS && continue
        key == "case" && continue
        @test completion[key] == before[key]
    end
    @test Set(keys(completion)) == union(Set(keys(before)), Set(added))
    # Failure modes, each from the frozen body's own fields; gates untouched.
    wrong = fabricated_receiver_completion(; gate=false, errors=15)
    BR.annotate!(wrong)
    @test wrong["failure_mode"] == "a wrong word passed the CRC and was returned"
    @test wrong["gate_passed"] === false && wrong["blind_end_to_end_decode_one_frame"] === false
    @test occursin("the operator is closed for blind cases", wrong["stop_rule"])
    @test occursin("the Red-4 ranking stands", wrong["stop_rule"])
    budget = fabricated_receiver_completion(; gate=false, accepted=false, updates=200, as_returned=false)
    BR.annotate!(budget)
    @test budget["failure_mode"] == "the update budget was exhausted without a CRC-accepted word"
    numerical = fabricated_receiver_completion(; gate=false, accepted=false, numerical="failed",
        reason="bit_surrogate_increase", numerical_gate=false, as_returned=false)
    BR.annotate!(numerical)
    @test numerical["failure_mode"] == "numerical failure: bit_surrogate_increase"
    unclean = fabricated_receiver_completion(; gate=false, clean=false)
    BR.annotate!(unclean)
    @test unclean["failure_mode"] == "the transmitted word was returned after an earlier valid word failed the CRC"
    prerequisite = fabricated_receiver_completion(; gate=false, prerequisites=false)
    BR.annotate!(prerequisite)
    @test prerequisite["failure_mode"] == "prerequisite failure before the solve"
    early = fabricated_receiver_completion(; gate=false, accepted=false, updates=12, as_returned=false)
    BR.annotate!(early)
    @test early["failure_mode"] == "the solve ended without a CRC-accepted word"
    numerical_gate = fabricated_receiver_completion(; gate=false, numerical_gate=false)
    BR.annotate!(numerical_gate)
    @test numerical_gate["failure_mode"] == "numerical gate failed after a completed solve"
    not_returned = fabricated_receiver_completion(; gate=false, as_returned=false)
    BR.annotate!(not_returned)
    @test not_returned["failure_mode"] == "an accepted word was not the returned word"
    other = fabricated_receiver_completion(; gate=false)
    BR.annotate!(other)
    @test other["failure_mode"] == "correctness gate failed"
    @test occursin("no other case", other["stop_rule"])
    partial = fabricated_receiver_completion(); delete!(partial, "receiver_authorized_by")
    @test_throws ErrorException BR.annotate!(partial)
end


@testset "Stage admission and the reconstruction marker on fabricated roots" begin
    M = BR
    # A fresh root is created; the first stage is `red4`.
    root = joinpath(mktempdir(), "root")
    admitted = M.admit_stage(root, "red4")
    @test admitted.stage == joinpath(root, "red4") && admitted.reexecution === false
    # A completed stage refuses; a failed stage after the measured marker refuses.
    completed = joinpath(mktempdir(), "root"); mkpath(joinpath(completed, "red4"))
    M.write_toml(joinpath(completed, "red4", "completion.toml"), Dict("status" => "complete"))
    @test_throws ErrorException M.admit_stage(completed, "red4")
    measured = joinpath(mktempdir(), "root"); mkpath(joinpath(measured, "red4"))
    M.write_toml(joinpath(measured, "red4", "completion.toml"), Dict("status" => "failed"))
    M.write_toml(joinpath(measured, "red4", M.MEASURED_MARKER), Dict("x" => 1))
    @test_throws ErrorException M.admit_stage(measured, "red4")
    # A failed stage before the marker yields the one re-execution; an existing one refuses.
    failed = joinpath(mktempdir(), "root"); mkpath(joinpath(failed, "red4"))
    M.write_toml(joinpath(failed, "red4", "completion.toml"), Dict("status" => "failed"))
    again = M.admit_stage(failed, "red4")
    @test again.stage == joinpath(failed, "red4-2") && again.reexecution === true
    mkpath(joinpath(failed, "red4-2"))
    @test_throws ErrorException M.admit_stage(failed, "red4")
    # A terminal marker anywhere refuses; an unexpected entry refuses.
    terminal = joinpath(mktempdir(), "root"); mkpath(joinpath(terminal, "red4"))
    M.write_toml(joinpath(terminal, "red4", M.TERMINAL_PREREQUISITE_MARKER), Dict("x" => 1))
    @test_throws ErrorException M.admit_stage(terminal, "red4")
    stray = joinpath(mktempdir(), "root"); mkpath(joinpath(stray, "notes"))
    @test_throws ErrorException M.admit_stage(stray, "red4")
    # A reconstruction failure writes the terminal marker and is classified terminal.
    stage = mktempdir()
    @test_throws ErrorException M.reconstruct_or_mark(stage, M.RED4; reconstruct=spec -> error("identity mismatch"))
    @test isfile(joinpath(stage, M.TERMINAL_PREREQUISITE_MARKER))
    marker = TOML.parsefile(joinpath(stage, M.TERMINAL_PREREQUISITE_MARKER))
    @test marker["case_reconstruction_failed"] === true && occursin("identity mismatch", marker["error"])
    @test M.failure_record(stage, "red4", "t", ErrorException("x"))["failure_class"] ==
        "terminal case prerequisite failure before measured work"
    # A reconstruction that succeeds returns the case and writes nothing.
    clean = mktempdir()
    @test M.reconstruct_or_mark(clean, M.RED4; reconstruct=spec -> (; spec)).spec === M.RED4
    @test isempty(readdir(clean))
end

@testset "Dry-run output path guard rejects protected trees" begin
    @test_throws ErrorException BR.assert_dryrun_output_path(BR.RESULT_ROOT)
    @test_throws ErrorException BR.assert_dryrun_output_path(joinpath(BR.RANKING_RESULT_ROOT, "x"))
    @test_throws ErrorException BR.assert_dryrun_output_path(joinpath(BR.TEMPORAL_RESULT_ROOT, "x"))
    @test_throws ErrorException BR.assert_dryrun_output_path(joinpath(BR.RECEIVER_RESULT_ROOT, "x"))
    @test_throws ErrorException BR.assert_dryrun_output_path(joinpath(BR.WORKTREE, "dryrun"))
    @test_throws ErrorException BR.assert_dryrun_output_path(joinpath(T.EXPECTED_DATA_DIR, "dryrun"))
    @test_throws ErrorException BR.assert_dryrun_output_path(joinpath(BR.ENVIRONMENT, "dryrun"))
    allowed = joinpath("/tmp", "r3-temporal-receiver-red4-dryrun-path-test")
    @test BR.assert_dryrun_output_path(allowed) == allowed
end

@testset "The measured body is the frozen anchor body, called once, with no decoder" begin
    source = read(joinpath(@__DIR__, "run_joint_cbz_temporal_receiver_red4_001.jl"), String)
    found = match(r"(?s)function stage_body\(.*?\nend\n", source)
    @test found !== nothing
    body = found.match
    @test count("RXR.anchor_body", body) == 1
    @test occursin("annotate!(completion)", body)
    for forbidden in ("JR.solve(", "JT.solve(", "RX.solve(", "JadeJcade.receive(", "degree_decode",
                      "bit_block!(", "profile(", "sortperm(", "best_valid", "candidate_solve(")
        @test !occursin(forbidden, body)
    end
    annotate = match(r"(?s)function annotate!\(.*?\nend\n", source).match
    for forbidden in ("gate_passed\"] = ", "correctness_gate_passed\"] = ", "numerical_gate_passed\"] = ",
                      "accepted\"] = ", "evaluation\"] = ", "updates_run\"] = ")
        @test !occursin(forbidden, annotate)
    end
    @test BR.sha_file(joinpath(@__DIR__, "run_joint_cbz_temporal_receiver_001.jl")) ==
        "9cfd1934e7ec655f042231bfa4c64191c86bf2a1d12830ad7acf1d0853a2c2a1"
    @test BR.sha_file(joinpath(@__DIR__, "joint_cbz_temporal_receiver.jl")) ==
        "47f94e61203c48a9ebb9f3b72308a992fc6333e198006621f6e28ab5668dc35c"
end

@testset "The stage body on a generated clean frame: the annotations around the frozen gates" begin
    paper = R.load_paper_support(R.require_sonique())
    case = Base.invokelatest(RXR.generated_clean_case, BR.RED4, paper)
    @test case.spec.capture == 4 && case.spec.name == "clean_red_4"
    warm = Base.invokelatest(RXR.warmup, case)
    truth = R.full_codeword(case.candidate, case.code, case.payload).word
    structure = B.check_structure(case.problem)
    other = B.flipped(truth, B.codeword_flips(structure, (RXR.XFER_WINNING_NEIGHBOUR,)))
    faithful = mktempdir()
    completion = Base.invokelatest(BR.stage_body, faithful, case, warm; mark_started=false)
    @test completion["gate_passed"] === true && completion["failure_mode"] == "none"
    @test completion["seen_case"] === false && completion["blind_end_to_end_decode_one_frame"] === true
    @test completion["case"]["selection_rule"] == BR.RED4_SELECTION_RULE
    @test completion["prior_reproduction"].checked === false
    @test !ispath(joinpath(faithful, BR.MEASURED_MARKER)) && isfile(joinpath(faithful, "candidate.bin"))
    # The frozen case record, as the ranking body writes it, matches this registration's comparison.
    @test BR.case_record_matches(completion["case"], case.spec)
    @test BR.case_record_matches(BR.toml_round_trip(completion["case"]), case.spec)
    @test !BR.case_record_matches(completion["case"], BR.RED4)
    # The frozen body's record under the same inputs is identical except for the restated keys.
    plain = mktempdir()
    reference = Base.invokelatest(RXR.anchor_body, plain, case, warm; mark_started=false)
    timed = ("case", "candidate_elapsed_seconds", "candidate_allocated_bytes", "jade_reporting_control")
    differing = [key for key in keys(reference)
                 if !(key in BR.OVERRIDDEN_KEYS) && !(key in timed) && completion[key] != reference[key]]
    @test isempty(differing)
    @test completion["jade_reporting_control"]["payload_errors"] == reference["jade_reporting_control"]["payload_errors"]
    @test completion["jade_reporting_control"]["crc_valid"] == reference["jade_reporting_control"]["crc_valid"]
    for key in keys(reference["case"])
        key == "selection_rule" && continue
        @test completion["case"][key] == reference["case"][key]
    end
    @test read(joinpath(plain, "updates.csv"), String) == read(joinpath(faithful, "updates.csv"), String)
    swapped = mktempdir()
    wrong = Base.invokelatest(BR.stage_body, swapped, case, warm; truth_override=other, mark_started=false)
    @test wrong["gate_passed"] === false && wrong["accepted"] === true
    @test wrong["failure_mode"] == "a wrong word passed the CRC and was returned"
    @test wrong["stop_rule"] == BR.stop_rule_text(false, wrong["failure_mode"])
    @test wrong["evaluation"].coded_errors == count(other .!= truth)
end
