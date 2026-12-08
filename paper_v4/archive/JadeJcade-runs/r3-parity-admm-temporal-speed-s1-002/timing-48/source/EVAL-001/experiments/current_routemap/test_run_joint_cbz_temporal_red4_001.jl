using JadeJcade
using LinearAlgebra
using Random
using SHA
using Test
using TOML

include(joinpath(@__DIR__, "run_joint_cbz_temporal_red4_001.jl"))
const A = TEMPORALRED4001Runner
const T = A.T
const FROZEN = !all(==('0'), A.RUNNER_CANONICAL_SHA256)

@testset "Identity, scope and registered constants" begin
    @test A.ATTEMPT_ID == "R3-PARITY-ADMM-TEMPORAL-RED4-001"
    @test endswith(A.RESULT_ROOT, "/r3-parity-admm-temporal-red4-001")
    @test A.STAGES == ("red4",)
    @test A.CONTINGENT_RECEIVER_ATTEMPT_ID == "R3-PARITY-ADMM-TEMPORAL-RECEIVER-RED4-001"
    spec = A.RED4
    @test A.SPEC === spec && spec.stage == "red4" && spec.capture == 4 && spec.name == "red_4"
    @test spec.hydrophone == 1 && spec.frame == 1 && spec.snapshot == 1 && spec.snr_db == 18.0
    @test spec.payload_seed == 400_005 && spec.noise_seed == 10_401_005
    @test spec.payload_seed == T.payload_seed(4) && spec.noise_seed == T.noise_seed(4)
    @test basename(spec.capture_path) == "red_4.mat" && dirname(spec.capture_path) == T.EXPECTED_DATA_DIR
    for digest in (spec.capture_sha256, spec.payload_sha256, spec.transmitted_sha256,
                   spec.replayed_sha256, spec.noise_sha256, spec.received_sha256,
                   spec.corrected_sha256, spec.truth_word_sha256, spec.C0_sha256, spec.y_sha256)
        @test occursin(r"^[0-9a-f]{64}$", digest)
    end
    @test length(unique([spec.capture_sha256, spec.truth_word_sha256, spec.C0_sha256, spec.y_sha256])) == 4
    @test spec.capture_sha256 != T.RED2.capture_sha256 && spec.capture_sha256 != T.RED3.capture_sha256
    @test spec.truth_word_sha256 != T.RED2.truth_word_sha256 && spec.truth_word_sha256 != T.RED3.truth_word_sha256
    @test length(spec.variances) == 5 && all(v -> 0.3 < v < 0.34, spec.variances)
    @test spec.noise_power == spec.reference_power / 10.0^(spec.snr_db / 10.0)
    @test spec.acquisition_candidates == 11 && spec.selected_index == 6 && spec.selected_cfo == 0.0
    @test A.DELTA == 0.926 && A.PAYLOAD_BITS == T.PAYLOAD_BITS
    @test Set(A.HARNESS_FILES) == Set(["run_joint_cbz_temporal_red4_001.jl",
        "dryrun_joint_cbz_temporal_red4_001.jl", "test_run_joint_cbz_temporal_red4_001.jl"])
    @test all(name in first.(A.FROZEN_FILES) for name in A.HARNESS_FILES)
    @test all(name in first.(A.FROZEN_FILES) for name in first.(T.FROZEN_FILES))
    @test !any(name in first.(A.FROZEN_FILES) for name in A.RECEIVER_RED4_FILES)
    @test all(name in A.EXPECTED_CURRENT_ROUTEMAP_FILES for name in A.RECEIVER_RED4_FILES)
    @test all(name in A.EXPECTED_CURRENT_ROUTEMAP_FILES for name in A.HARNESS_FILES)
    @test length(unique(A.EXPECTED_CURRENT_ROUTEMAP_FILES)) == length(A.EXPECTED_CURRENT_ROUTEMAP_FILES)
    @test A.EXPECTED_FROZEN_SHA256["run_joint_cbz_temporal_001.jl"] ==
        "90b2bdb45505b072ee4cc5fb4f29187a72bc9f5d548dde9e595b435f3cc3d670" ==
        A.sha_file(joinpath(@__DIR__, "run_joint_cbz_temporal_001.jl"))
    for (name, digest) in T.EXPECTED_FROZEN_SHA256
        @test A.EXPECTED_FROZEN_SHA256[name] == digest
    end
    @test A.TEMPORAL_RED2_COMPLETION_SHA256 ==
        "3a037dc12f922de894e98efddbbaf0c6d66df4f5e6c2364c14aa18e85c01469a"
    @test A.TEMPORAL_RED3_COMPLETION_SHA256 ==
        "da6315ecd9996f5a9d8978b613af2c74142ffa0ddfcb3309d0b9f844a3e39231"
    @test A.RECEIVER_RED2_COMPLETION_SHA256 ==
        "9d57d37a5fea683500c88abcd815ca50823b992c3af70f3acedd3b467bc1e4a2"
    @test A.TEMPORAL_RED3_MINIMUM_GAP == 4.3154990831926625 && A.RECEIVER_RED2_UPDATES == 47
    record = A.protocol_record()
    @test Set(keys(record["cases"])) == Set(["red4"])
    @test record["cases"]["red4"]["capture"] == 4 && record["cases"]["red4"]["capture_sha256"] == spec.capture_sha256
    @test record["cases"]["red4"]["noise_power"] == spec.noise_power
    @test record["delta"] == 0.926 && record["neighbours"] == T.NEIGHBOUR_COUNT
    @test record["descriptive_overrides"] == collect(A.OVERRIDDEN_KEYS)
    # TEMPORAL-001's own registered numbers are carried unchanged.
    temporal = T.protocol_record()
    @test all(record[key] == temporal[key] for key in keys(temporal) if key != "cases")
    @test A.toml_round_trip(record) == A.toml_round_trip(A.protocol_record())
    @test :mark_measured in Base.kwarg_decl(first(methods(A.stage_body)))
end

if FROZEN
    @testset "Card parser and independent freeze locks" begin
        identities = A.card_identities()
        frozen_names = Set(first.(A.FROZEN_FILES))
        @test Set(keys(identities)) == frozen_names
        @test all(value != repeat("0", 64) for value in values(identities))
        nonself = setdiff(frozen_names, Set(["run_joint_cbz_temporal_red4_001.jl"]))
        @test nonself == Set(keys(A.EXPECTED_FROZEN_SHA256))
        @test all(identities[name] == A.EXPECTED_FROZEN_SHA256[name] for name in nonself)
        @test all(value != repeat("0", 64) for value in values(A.EXPECTED_FROZEN_SHA256))
        @test identities["run_joint_cbz_temporal_red4_001.jl"] ==
            A.sha_file(joinpath(@__DIR__, "run_joint_cbz_temporal_red4_001.jl"))
        @test A.runner_canonical_sha256() == A.RUNNER_CANONICAL_SHA256
        @test A.card_protocol_sha256() == A.CARD_PROTOCOL_SHA256
        @test Set(readdir(@__DIR__)) == Set(A.EXPECTED_CURRENT_ROUTEMAP_FILES)
        lock = A.verify_external_lock()
        @test lock.entry_count == A.EXTERNAL_LOCK_ENTRY_COUNT
        @test length(A.expected_external_lock_paths()) == A.EXTERNAL_LOCK_ENTRY_COUNT
        @test !any(occursin(name, path) for name in A.RECEIVER_RED4_FILES for path in keys(lock.entries))
        @test any(endswith(path, "red_4.mat") for path in keys(lock.entries))
        @test any(endswith(path, "r3-parity-admm-temporal-receiver-001/red2/completion.toml")
                  for path in keys(lock.entries))
        for (name, digest) in T.EXPECTED_FROZEN_SHA256
            @test identities[name] == digest
        end
    end

    @testset "Read-only preflight plumbing and the authorization" begin
        preflight = A.preflight_checks()
        @test preflight.head == A.EXPECTED_HEAD
        @test preflight.sonique.clean_verified
        @test preflight.authorization.temporal["red3"]["gate_passed"] === true
        @test preflight.authorization.receiver["gate_passed"] === true
        @test !ispath(A.RESULT_ROOT) && !islink(A.RESULT_ROOT)
    end
else
    @info "pre-freeze run: the card, lock and preflight testsets are skipped"
end

@testset "The authorization is verified against the live records" begin
    authorization = A.verify_authorization()
    @test authorization.temporal["red2"]["gate_passed"] === true
    @test authorization.temporal["red3"]["gate_passed"] === true
    @test authorization.temporal["red3"]["objective_blind_to_scoring"] === true
    @test authorization.receiver["gate_passed"] === true && authorization.receiver["updates_run"] == 47
    @test authorization.receiver["seen_case"] === true
    @test haskey(authorization.temporal_identities, "joint_cbz_temporal_admm.jl")
end

function fabricated_records(temporal_root, receiver_root; red3_gate=true, receiver_gate=true,
                            red3_gap=4.3154990831926625, updates=47, blind=true)
    red2 = joinpath(temporal_root, "red2"); red3 = joinpath(temporal_root, "red3")
    anchor = joinpath(receiver_root, "red2")
    mkpath(red2); mkpath(red3); mkpath(anchor)
    for (stage, gate, extra) in ((red2, true, Dict("minimum_temporal_profiled_gap" => 0.5)),
                                 (red3, red3_gate, Dict("minimum_temporal_profiled_gap" => red3_gap,
                                     "objective_blind_to_scoring" => blind)))
        A.write_toml(joinpath(stage, "neighbours.csv"), Dict("x" => 1))
        A.write_toml(joinpath(stage, "completion.toml"), merge(Dict(
            "attempt_id" => T.ATTEMPT_ID, "status" => "complete", "gate_passed" => gate,
            "failure_class" => gate ? "none" : "ordering", "receiver_run" => false,
            "objective_blind_to_scoring" => stage == red3,
            "output_sha256" => Dict("neighbours.csv" => A.sha_file(joinpath(stage, "neighbours.csv")))), extra))
    end
    A.write_toml(joinpath(red3, "manifest.toml"), Dict("protocol" => A.toml_round_trip(T.protocol_record()),
        "frozen_identities" => Dict("joint_cbz_temporal_admm.jl" => repeat("a", 64))))
    A.write_toml(joinpath(anchor, "updates.csv"), Dict("x" => 2))
    A.write_toml(joinpath(anchor, "completion.toml"), Dict(
        "attempt_id" => A.RECEIVER_ATTEMPT_ID, "status" => "complete", "gate_passed" => receiver_gate,
        "numerical_gate_passed" => receiver_gate, "correctness_gate_passed" => receiver_gate,
        "seen_case" => true, "updates_run" => updates,
        "output_sha256" => Dict("updates.csv" => A.sha_file(joinpath(anchor, "updates.csv")))))
    (; temporal_attempt_id=T.ATTEMPT_ID,
       temporal_red2_completion_sha256=A.sha_file(joinpath(red2, "completion.toml")),
       temporal_red3_completion_sha256=A.sha_file(joinpath(red3, "completion.toml")),
       temporal_red3_minimum_gap=4.3154990831926625,
       receiver_attempt_id=A.RECEIVER_ATTEMPT_ID,
       receiver_red2_completion_sha256=A.sha_file(joinpath(anchor, "completion.toml")),
       receiver_red2_updates=47)
end

@testset "Fabricated authorization records refuse on every tampering" begin
    t1 = mktempdir(); r1 = mktempdir(); e1 = fabricated_records(t1, r1)
    @test A.verify_authorization(; temporal_root=t1, receiver_root=r1, expected=e1).receiver["gate_passed"] === true
    # A failed Red-3 gate.
    t2 = mktempdir(); r2 = mktempdir(); e2 = fabricated_records(t2, r2; red3_gate=false)
    @test_throws ErrorException A.verify_authorization(; temporal_root=t2, receiver_root=r2, expected=e2)
    # A failed receiver anchor.
    t3 = mktempdir(); r3 = mktempdir(); e3 = fabricated_records(t3, r3; receiver_gate=false)
    @test_throws ErrorException A.verify_authorization(; temporal_root=t3, receiver_root=r3, expected=e3)
    # A changed registered value.
    t4 = mktempdir(); r4 = mktempdir(); e4 = fabricated_records(t4, r4; red3_gap=4.0)
    @test_throws ErrorException A.verify_authorization(; temporal_root=t4, receiver_root=r4, expected=e4)
    t5 = mktempdir(); r5 = mktempdir(); e5 = fabricated_records(t5, r5; updates=46)
    @test_throws ErrorException A.verify_authorization(; temporal_root=t5, receiver_root=r5, expected=e5)
    # Red-3 not recorded as blind.
    t6 = mktempdir(); r6 = mktempdir(); e6 = fabricated_records(t6, r6; blind=false)
    @test_throws ErrorException A.verify_authorization(; temporal_root=t6, receiver_root=r6, expected=e6)
    # A changed completion hash and a changed output.
    t7 = mktempdir(); r7 = mktempdir(); e7 = fabricated_records(t7, r7)
    e7b = merge(e7, (; receiver_red2_completion_sha256=repeat("b", 64)))
    @test_throws ErrorException A.verify_authorization(; temporal_root=t7, receiver_root=r7, expected=e7b)
    rm(joinpath(r7, "red2", "updates.csv")); A.write_toml(joinpath(r7, "red2", "updates.csv"), Dict("x" => 3))
    @test_throws ErrorException A.verify_authorization(; temporal_root=t7, receiver_root=r7, expected=e7)
    # Changed protocol numbers.
    t8 = mktempdir(); r8 = mktempdir(); e8 = fabricated_records(t8, r8)
    altered = A.toml_round_trip(T.protocol_record()); altered["search_M"] = 500
    @test_throws ErrorException A.verify_authorization(; temporal_root=t8, receiver_root=r8, expected=e8, protocol=altered)
end

@testset "The re-execution rule names this card's harness files" begin
    identities = Dict(name => repeat("a", 64) for name in first.(A.FROZEN_FILES))
    provenance = (; card_protocol_sha256="p", identities)
    failed = mktempdir()
    A.write_toml(joinpath(failed, "manifest.toml"), Dict("card_protocol_sha256" => "p",
        "frozen_identities" => identities, "protocol" => A.protocol_record()))
    @test A.reexecution_check(failed, provenance)["numerical_identities_equal"]
    harness = copy(identities); harness["run_joint_cbz_temporal_red4_001.jl"] = repeat("b", 64)
    @test A.reexecution_check(failed, (; card_protocol_sha256="p", identities=harness))["harness_changed"] ==
        ["run_joint_cbz_temporal_red4_001.jl"]
    body = copy(identities); body["run_joint_cbz_temporal_001.jl"] = repeat("b", 64)
    @test_throws ErrorException A.reexecution_check(failed, (; card_protocol_sha256="p", identities=body))
    numerical = copy(identities); numerical["joint_cbz_temporal_admm.jl"] = repeat("b", 64)
    @test_throws ErrorException A.reexecution_check(failed, (; card_protocol_sha256="p", identities=numerical))
    altered = A.protocol_record(); altered["neighbours"] = 10
    failed2 = mktempdir()
    A.write_toml(joinpath(failed2, "manifest.toml"), Dict("card_protocol_sha256" => "p",
        "frozen_identities" => identities, "protocol" => altered))
    @test_throws ErrorException A.reexecution_check(failed2, provenance)
    empty = mktempdir()
    @test A.reexecution_check(empty, provenance)["previous_manifest"] === false
    A.write_toml(joinpath(empty, "neighbours.csv"), Dict("x" => 1))
    @test_throws ErrorException A.reexecution_check(empty, provenance)
end

@testset "The three failure classes from the stage markers" begin
    clean = mktempdir()
    implementation = A.failure_record(clean, "red4", "t", ErrorException("x"))
    @test implementation["failure_class"] == "implementation failure before measured work"
    @test implementation["re_execution_permitted"] === true && implementation["gate_passed"] === false
    @test implementation["stopped_before_receiver"] === true && implementation["receiver_authorized"] === false
    terminal = mktempdir()
    A.write_toml(joinpath(terminal, A.TERMINAL_PREREQUISITE_MARKER), Dict("x" => 1))
    record = A.failure_record(terminal, "red4", "t", ErrorException("x"))
    @test record["failure_class"] == "terminal case prerequisite failure before measured work"
    @test record["re_execution_permitted"] === false
    measured = mktempdir()
    A.write_toml(joinpath(measured, A.MEASURED_MARKER), Dict("x" => 1))
    record2 = A.failure_record(measured, "red4", "t", ErrorException("x"))
    @test record2["failure_class"] == "terminal exception after measured work started"
    @test record2["re_execution_permitted"] === false
end

function fabricated_completion(; gate=true, failure_class="none", robust=true)
    Dict{String,Any}(
        "gate_passed" => gate, "ranking_gate_passed" => gate, "failure_class" => failure_class,
        "robust_strict_ordering_diagnostic" => robust,
        "classification" => "objective-only ranking under the temporal prior",
        "objective_blind_to_scoring" => false, "seen_case" => false,
        "next_stage_authorized" => false, "receiver_authorized" => false,
        "stopped_before_receiver" => true, "receiver_run" => false,
        "stop_rule" => "terminal one-case blind ranking pass; stop before any receiver",
        "minimum_temporal_profiled_gap" => 1.5, "minimum_robust_profiled_gap" => 1.2,
        "prerequisites_passed" => true, "ordering_failures" => 0,
        "neighbours" => Dict("count" => 1790), "prior" => Dict("precision" => [1.0, 2.0, 3.0, 4.0]))
end

@testset "The annotations restate only the descriptive keys" begin
    completion = fabricated_completion()
    before = deepcopy(completion)
    A.annotate!(completion)
    @test completion["objective_blind_to_scoring"] === true
    @test completion["next_stage_authorized"] === true && completion["receiver_authorized"] === true
    @test completion["stop_rule"] == A.stop_rule_text(true, "none")
    @test occursin("R3-PARITY-ADMM-TEMPORAL-RECEIVER-RED4-001", completion["stop_rule"])
    @test completion["classification"] != before["classification"]
    @test completion["descriptive_overrides"]["keys"] == collect(A.OVERRIDDEN_KEYS)
    @test completion["descriptive_overrides"]["original"] == Dict(k => before[k] for k in A.OVERRIDDEN_KEYS)
    @test completion["baseline_fails_on_this_case"] === false
    @test completion["contingent_receiver_attempt_id"] == A.CONTINGENT_RECEIVER_ATTEMPT_ID
    added = ("descriptive_overrides", "contingent_receiver_attempt_id", "baseline_fails_on_this_case",
             "jade_jcade_receiver_runs_disclosed")
    for key in keys(before)
        key in A.OVERRIDDEN_KEYS && continue
        @test completion[key] == before[key]
    end
    @test Set(keys(completion)) == union(Set(keys(before)), Set(added))
    # The gate and every numerical key are untouched whatever their values.
    ordering = fabricated_completion(; gate=false, failure_class="ordering", robust=false)
    A.annotate!(ordering)
    @test ordering["gate_passed"] === false && ordering["ranking_gate_passed"] === false
    @test ordering["failure_class"] == "ordering" && ordering["ordering_failures"] == 0
    @test ordering["next_stage_authorized"] === false && ordering["receiver_authorized"] === false
    @test ordering["baseline_fails_on_this_case"] === true
    @test occursin("this frozen prior is closed", ordering["stop_rule"])
    @test occursin("the contingent receiver does not run", ordering["stop_rule"])
    inconclusive = fabricated_completion(; gate=false, failure_class="prerequisite_or_numerical")
    A.annotate!(inconclusive)
    @test occursin("inconclusive", inconclusive["stop_rule"])
    @test occursin("the contingent receiver does not run", inconclusive["stop_rule"])
    @test inconclusive["next_stage_authorized"] === false
    # A completion lacking a frozen-body key is refused.
    partial = fabricated_completion(); delete!(partial, "stop_rule")
    @test_throws ErrorException A.annotate!(partial)
    @test_throws KeyError A.annotate!(Dict{String,Any}(k => 1 for k in A.OVERRIDDEN_KEYS))
end

@testset "Dry-run output path guard rejects protected trees" begin
    @test_throws ErrorException A.assert_dryrun_output_path(A.RESULT_ROOT)
    @test_throws ErrorException A.assert_dryrun_output_path(joinpath(A.TEMPORAL_RESULT_ROOT, "x"))
    @test_throws ErrorException A.assert_dryrun_output_path(joinpath(A.RECEIVER_RESULT_ROOT, "x"))
    @test_throws ErrorException A.assert_dryrun_output_path(joinpath(A.WORKTREE, "dryrun"))
    @test_throws ErrorException A.assert_dryrun_output_path(joinpath(T.EXPECTED_DATA_DIR, "dryrun"))
    @test_throws ErrorException A.assert_dryrun_output_path(joinpath(A.ENVIRONMENT, "dryrun"))
    allowed = joinpath("/tmp", "r3-temporal-red4-dryrun-path-test")
    @test A.assert_dryrun_output_path(allowed) == allowed
end

@testset "The measured body is the frozen ranking body, called once, with no decoder" begin
    source = read(joinpath(@__DIR__, "run_joint_cbz_temporal_red4_001.jl"), String)
    found = match(r"(?s)function stage_body\(.*?\nend\n", source)
    @test found !== nothing
    body = found.match
    @test count("T.ranking_body", body) == 1
    @test occursin("annotate!(completion)", body)
    for forbidden in ("JR.solve(", "JT.solve(", "RX.solve(", "JadeJcade.receive(", "degree_decode",
                      "bit_block!(", "profile(", "sortperm(", "best_valid", "candidate_solve")
        @test !occursin(forbidden, body)
    end
    annotate = match(r"(?s)function annotate!\(.*?\nend\n", source).match
    for forbidden in ("gate_passed\"] = ", "ranking_gate_passed\"] = ", "failure_class\"] = ",
                      "minimum_temporal_profiled_gap\"] = ", "prerequisites_passed\"] = ")
        @test !occursin(forbidden, annotate)
    end
    # The frozen body file is unchanged from its TEMPORAL-001 hash.
    @test A.sha_file(joinpath(@__DIR__, "run_joint_cbz_temporal_001.jl")) ==
        "90b2bdb45505b072ee4cc5fb4f29187a72bc9f5d548dde9e595b435f3cc3d670"
    # No Red-4 objective value is registered anywhere in this harness or its card.
    for name in (A.HARNESS_FILES..., "R3-PARITY-ADMM-TEMPORAL-RED4-001.md")
        text = read(joinpath(@__DIR__, name), String)
        @test !occursin(r"(minimum_temporal_profiled_gap|minimum_robust_profiled_gap|profiled_loss|temporal_loss|robust_loss)\s*[=:]\s*[0-9]", text)
    end
end

@testset "Stage admission and the reconstruction marker on fabricated roots" begin
    M = A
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

