using Serialization, Test, TOML

include(joinpath(@__DIR__, "run_joint_cbz_temporal_speed_s1_001.jl"))
const H = TEMPORALSPEEDS1001Runner

@testset "SPEED-S1 runner registration" begin
    @test H.ATTEMPT_ID == "R3-PARITY-ADMM-TEMPORAL-SPEED-S1-001"
    @test H.STAGES == ("equivalence-generated", "equivalence-red4",
                       "equivalence-48", "timing-48")
    @test H.NEXT_STAGE["equivalence-generated"] == "equivalence-red4"
    @test H.NEXT_STAGE["timing-48"] == "none"
    @test H.TOLERANCE == 1e-10
    @test H.TIME_THRESHOLD == 0.90
    @test H.ALLOCATION_THRESHOLD == 0.80
    @test length(H.NEW_FILES) == 7
    @test length(H.BASE_FILES) == 43
    @test length(H.EXPECTED_CURRENT_ROUTEMAP_FILES) == 50
    @test Set(H.NEW_FILES) == Set((
        "R3-PARITY-ADMM-TEMPORAL-SPEED-S1-001.md",
        "R3-PARITY-ADMM-TEMPORAL-SPEED-S1-001.sha256",
        "joint_cbz_temporal_speed_s1.jl", "test_joint_cbz_temporal_speed_s1.jl",
        "run_joint_cbz_temporal_speed_s1_001.jl",
        "test_run_joint_cbz_temporal_speed_s1_001.jl",
        "dryrun_joint_cbz_temporal_speed_s1_001.jl"))
    @test H.S1.RX === H.RX
    @test H.S1.JT === H.JT
    @test H.S1.JC === H.JC
end

@testset "continuous diagnostics use the frozen bound and bit diagnostics" begin
    a = Float64[0.0, -0.0, 1.0, -2.0]
    b = copy(a)
    b[3] = nextfloat(b[3])
    record = H.array_diagnostic("b", 4, a, b)
    @test record.passed
    @test record.bitwise_unequal_count == 1
    @test record.maximum_absolute_difference == eps(1.0)
    @test record.maximum_same_sign_ulp_distance == "1"
    relative = H.array_diagnostic("b", 5, [0.5], [0.6])
    @test relative.relative_two_norm_difference ≈ 0.1
    far = copy(b); far[4] += 2e-10
    failed = H.array_diagnostic("b", 5, a, far)
    @test !failed.passed
    @test failed.first_mismatch != "none"
    @test failed.worst_mismatch != "none"
    @test_throws H.IntegrityStop H.array_diagnostic("b", 1, [1.0], [1.0, 2.0])
    @test_throws H.IntegrityStop H.array_diagnostic("b", 1, [NaN], [NaN])
end


@testset "timing reproduction checks the full stage-3 terminal artifact" begin
    parity = (q=[0.1], z=[0.2], dual=[0.3], total_updates=1,
        projection_calls=2, violated_facets=3, bisection_steps=4)
    state = (C=reshape(ComplexF64[1 + 2im], 1, 1, 1), b=[0.1], x=[0.8],
        parity, steps=1)
    trace = (iterations_run=1, update_attempts=1, acceptance_checks=0,
        first_valid_iteration=nothing, first_accepted_iteration=nothing,
        floating_history=[1.0, 0.5], discrete_history=[:passed])
    base = (state, word=BitVector((false,)), syndrome=1,
        known_bits_valid=true, accepted=false, numerical_status=:passed,
        numerical_reason=:all_completed_updates_passed,
        numerical_failure_update=nothing, termination_reason=:iteration_budget_exhausted,
        trace, hard_word_history=BitVector[BitVector((false,))])
    counters = (pattern_builds=1, symbolic_analyses=1, numeric_factorizations=1,
        numeric_refills=0, pattern_mismatches=0, pattern_fallbacks=0,
        postbuild_triplet_rebuilds=0, postbuild_sparse_rebuilds=0,
        postbuild_findnz_calls=0, audit_assemblies=0, system_audits=0,
        cache_present=true, pattern_intact=true)
    candidate = merge(base, (; cache_counters=counters))
    expected_reference = H.terminal_expected(base)
    expected_candidate = H.terminal_expected(candidate; counters)
    mktempdir() do directory
        reference = H.timing_reproduction(joinpath(directory, "reference"),
            :reference, expected_reference, (; result=base))
        candidate_record = H.timing_reproduction(joinpath(directory, "candidate"),
            :candidate, expected_candidate, (; result=candidate))
        @test reference["full_reproduction_passed"]
        @test candidate_record["implementation_counters_equal"]
        changed_trace = merge(trace, (; floating_history=[1.0, 0.5 + 2e-10]))
        changed = merge(candidate, (; trace=changed_trace))
        changed_directory = joinpath(directory, "changed")
        @test_throws H.GateStop H.timing_reproduction(changed_directory,
            :candidate, expected_candidate, (; result=changed))
        diagnostics = TOML.parsefile(joinpath(changed_directory, "reproduction.toml"))
        @test diagnostics["full_reproduction_passed"] === false
        @test diagnostics["first_mismatch"] != "none"
        @test diagnostics["worst_mismatch"] != "none"
    end
end

@testset "trace comparison separates floating tolerance from exact fields" begin
    left = (completed=true, status=:passed, value=1.0,
            terms=(fit=2.0, prior=3.0), counts=[1, 2])
    near = (completed=true, status=:passed, value=1.0 + 5e-11,
            terms=(fit=2.0, prior=3.0 + 5e-11), counts=[1, 2])
    comparison = H.compare_value!(H.ValueComparison(), left, near)
    @test comparison.passed
    @test comparison.maximum_absolute_difference > 0
    far = merge(near, (; value=1.0 + 2e-10))
    @test !H.compare_value!(H.ValueComparison(), left, far).passed
    changed = merge(near, (; status=:failed))
    exact = H.compare_value!(H.ValueComparison(), left, changed)
    @test !exact.passed
    @test occursin("status", exact.first_mismatch)
    @test exact.worst_mismatch != "none"
    @test exact.mismatch_count == 1
end

@testset "verified candidate archive and full scientific replay diagnostics" begin
    parity = (q=[0.1], z=[0.2], dual=[0.3], total_updates=1,
        projection_calls=2, violated_facets=3, bisection_steps=4)
    state = (C=reshape(ComplexF64[1 + 2im], 1, 1, 1), b=[0.1], x=[0.8],
        parity, steps=1)
    trace = (iterations_run=1, update_attempts=1, accepted=false,
        floating_history=[1.0, 0.5], discrete_history=[:passed])
    word = BitVector((false,))
    history = BitVector[copy(word)]
    archived = (word=copy(word), trace, state, hard_word_history=copy.(history),
        seconds=1.0, bytes=1, audit=(zero=true, values=Dict{String,Any}()))
    result = (word=copy(word), trace, state, hard_word_history=copy.(history))
    replay = H.archive_result_reproduction("synthetic", archived, result)
    @test replay.full_reproduction_passed
    @test replay.complete_discrete_decisions_equal
    @test replay.full_trace_passed
    @test replay.full_stored_state_passed
    @test Set(replay.stored_state_fields_compared) == Set(["C", "b", "x", "q", "z", "dual"])

    changed_state = merge(state, (; b=[0.1 + 2e-10]))
    changed = merge(result, (; state=changed_state))
    mismatch = H.archive_result_reproduction("synthetic", archived, changed)
    @test !mismatch.full_reproduction_passed
    @test mismatch.first_mismatch != "none"
    @test mismatch.worst_mismatch != "none"
    @test mismatch.maximum_absolute_difference > H.TOLERANCE

    mktempdir() do directory
        path = joinpath(directory, "candidate.bin")
        open(io -> serialize(io, archived), path, "w")
        completion = Dict{String,Any}("output_sha256" =>
            Dict("candidate.bin" => H.sha_file(path)))
        verified = H.verified_candidate_archive(directory, "candidate.bin", completion)
        @test verified.verified
        @test verified.sha256 == H.sha_file(path)
        open(path, "a") do io
            write(io, UInt8(0))
        end
        @test_throws ErrorException H.verified_candidate_archive(
            directory, "candidate.bin", completion)
    end
end

@testset "timing authorization requires every explicit equivalence gate" begin
    keys = ("case_order_unique", "case_unique",
        "archive_full_reproduction_gate_passed",
        "exact_discrete_trajectory_passed", "continuous_trajectory_passed",
        "system_exact_gate_passed", "system_nzval_exact_gate_passed",
        "system_rhs_exact_gate_passed", "system_permutation_exact_gate_passed",
        "implementation_counters_passed", "certificates_passed",
        "forbidden_call_audits_zero", "full_reproduction_gate_passed")
    previous = Dict{String,Any}(key => true for key in keys)
    merge!(previous, Dict("stage" => "equivalence-48", "gate_passed" => true,
        "next_stage_authorized" => "timing-48"))
    provenance = (previous=(completion=previous, sha256="abc"),)
    @test H.timing_authorization(provenance).passed
    previous["system_rhs_exact_gate_passed"] = false
    authorization = H.timing_authorization(provenance)
    @test !authorization.passed
    @test "system_rhs_exact_gate_passed" in authorization.failed
end

@testset "terminal output hashes are closed over the stage file set" begin
    mktempdir() do directory
        write(joinpath(directory, "artifact.txt"), "frozen")
        completion = Dict{String,Any}(
            "attempt_id" => H.ATTEMPT_ID, "stage" => "equivalence-generated",
            "status" => "complete", "gate_passed" => true,
            "next_stage_authorized" => "equivalence-red4",
            "output_sha256" => H.output_hashes(directory))
        H.write_toml(joinpath(directory, "completion.toml"), completion)
        @test H.verify_declared_outputs(directory, TOML.parsefile(joinpath(directory, "completion.toml")))
        write(joinpath(directory, "artifact.txt"), "changed")
        @test_throws ErrorException H.verify_declared_outputs(directory,
            TOML.parsefile(joinpath(directory, "completion.toml")))
    end
end

@testset "external lock authenticates its digest, path set, and contents" begin
    mktempdir() do directory
        payload = joinpath(directory, "payload.txt")
        lock = joinpath(directory, "lock.sha256")
        write(payload, "frozen payload")
        write(lock, "$(H.sha_file(payload))  payload.txt\n")
        digest = H.sha_file(lock)
        verified = H.verify_external_lock_file(
            lock, "lock.sha256", directory, ["payload.txt"], digest)
        @test verified.lock_sha256 == digest
        @test verified.registered_digest == digest
        @test verified.entry_count == 1
        @test_throws ErrorException H.verify_external_lock_file(
            lock, "lock.sha256", directory, ["payload.txt"], repeat("0", 64))
        @test_throws ErrorException H.verify_external_lock_file(
            lock, "lock.sha256", directory, ["another.txt"], digest)
        write(payload, "tampered")
        @test_throws ErrorException H.verify_external_lock_file(
            lock, "lock.sha256", directory, ["payload.txt"], digest)
        write(payload, "frozen payload")
        write(lock, "not-a-lock-line\n")
        @test_throws ErrorException H.verify_external_lock_file(
            lock, "lock.sha256", directory, ["payload.txt"], H.sha_file(lock))
        line = "$(H.sha_file(payload))  payload.txt\n"
        write(lock, line * line)
        @test_throws ErrorException H.verify_external_lock_file(
            lock, "lock.sha256", directory, ["payload.txt"], H.sha_file(lock))
    end
end

@testset "gate failures retain machine-readable mismatch evidence" begin
    mktempdir() do directory
        stage = joinpath(directory, "stage")
        mkpath(stage)
        ledger = joinpath(directory, "ledger.md")
        write(ledger, "frozen ledger")
        provenance = (
            previous=(stage="none", path="", sha256="", completion=nothing),
            external_lock=(lock_sha256=repeat("a", 64),),
            source_archive_sha256=repeat("b", 64),
            source_archive_file_count=0,
            ledger_path=ledger,
            ledger_sha256=H.sha_file(ledger),
        )
        err, trace = try
            H.gate_stop("synthetic mismatch", "system-rhs", "case.C";
                evidence=Dict{String,Any}(
                    "worst_mismatch" => "case.rhs",
                    "maximum_absolute_difference" => 2e-10,
                    "system_rhs_exact_gate_passed" => false))
        catch caught
            (caught, catch_backtrace())
        end
        completion = H.failure_completion(
            "equivalence-generated", stage, H.utc(), provenance, err, trace)
        @test completion["status"] == "stopped"
        @test completion["gate_passed"] === false
        @test completion["mismatch_gate"] == "system-rhs"
        @test completion["first_mismatch"] == "case.C"
        @test completion["worst_mismatch"] == "case.rhs"
        @test completion["system_rhs_exact_gate_passed"] === false
        @test isfile(completion["failure_diagnostics_path"])
        @test haskey(completion["output_sha256"], "failure-diagnostics.toml")
    end
end

function fake_stage(root, name, next; lock_text="locked", ledger_sha=repeat("c", 64),
                    source_text="source")
    directory = joinpath(root, name)
    mkpath(directory)
    write(joinpath(directory, "artifact.txt"), name)
    mkpath(joinpath(directory, "source"))
    write(joinpath(directory, "source", "fixture.jl"), source_text)
    mkpath(joinpath(directory, "runtime", "JadeJcade"))
    write(joinpath(directory, "runtime", "JadeJcade", "Project.toml"), source_text)
    archive = H.source_archive_record(directory)
    lock_dir = joinpath(directory, "provenance", "lock")
    mkpath(lock_dir)
    lock_path = joinpath(lock_dir, basename(H.EXTERNAL_LOCK))
    write(lock_path, lock_text)
    lock_sha = H.sha_file(lock_path)
    index = findfirst(==(name), H.STAGES)
    previous_stage = index == 1 ? "none" : H.STAGES[index - 1]
    previous_path = index == 1 ? "" : joinpath(root, previous_stage, "completion.toml")
    previous_sha = index == 1 ? "" : H.sha_file(previous_path)
    H.write_toml(joinpath(directory, "manifest.toml"), Dict{String,Any}(
        "attempt_id" => H.ATTEMPT_ID, "stage" => name, "status" => "running",
        "previous_stage" => previous_stage,
        "previous_completion_path" => previous_path,
        "previous_completion_sha256" => previous_sha,
        "external_sha256_lock" => Dict("sha256" => lock_sha),
        "source_archive_sha256" => archive.sha256,
        "ledger_path" => H.LEDGER, "ledger_sha256" => ledger_sha))
    H.write_toml(joinpath(directory, "completion.toml"), Dict{String,Any}(
        "attempt_id" => H.ATTEMPT_ID, "stage" => name,
        "status" => "complete", "gate_passed" => true,
        "next_stage_authorized" => next,
        "previous_stage" => previous_stage,
        "previous_completion_path" => previous_path,
        "previous_completion_sha256" => previous_sha,
        "external_lock_sha256" => lock_sha,
        "source_archive_sha256" => archive.sha256,
        "ledger_path" => H.LEDGER, "ledger_sha256" => ledger_sha,
        "output_sha256" => H.output_hashes(directory)))
    (; directory, lock_sha, source_sha=archive.sha256)
end

@testset "literal stage handoffs admit only the immediately authorized stage" begin
    mktempdir() do parent
        root = joinpath(parent, "run")
        @test H.verify_previous_stage(root, "equivalence-generated").path == ""
        mkpath(root)
        first = fake_stage(root, "equivalence-generated", "equivalence-red4")
        record = H.verify_previous_stage(root, "equivalence-red4")
        @test record.sha256 == H.sha_file(record.path)
        fake_stage(root, "equivalence-red4", "equivalence-48";
            ledger_sha=repeat("d", 64))
        @test H.verify_previous_stage(root, "equivalence-48").completion["gate_passed"]
        fake_stage(root, "equivalence-48", "timing-48")
        @test H.verify_previous_stage(root, "timing-48";
            current_lock_sha256=first.lock_sha,
            current_source_archive_sha256=first.source_sha).completion["next_stage_authorized"] == "timing-48"
        mkdir(joinpath(root, "unexpected"))
        @test_throws ErrorException H.verify_previous_stage(root, "timing-48")
    end
end

@testset "stage chain refuses changed lock, source archive, and completion links" begin
    mktempdir() do parent
        root = joinpath(parent, "lock"); mkpath(root)
        first = fake_stage(root, "equivalence-generated", "equivalence-red4")
        completion_path = joinpath(first.directory, "completion.toml")
        completion = TOML.parsefile(completion_path)
        completion["external_lock_sha256"] = repeat("0", 64)
        rm(completion_path)
        H.write_toml(completion_path, completion)
        @test_throws ErrorException H.verify_previous_stage(root, "equivalence-red4";
            current_lock_sha256=first.lock_sha,
            current_source_archive_sha256=first.source_sha)
    end
    mktempdir() do parent
        root = joinpath(parent, "source"); mkpath(root)
        first = fake_stage(root, "equivalence-generated", "equivalence-red4")
        write(joinpath(first.directory, "source", "fixture.jl"), "tampered")
        @test_throws ErrorException H.verify_previous_stage(root, "equivalence-red4";
            current_lock_sha256=first.lock_sha,
            current_source_archive_sha256=first.source_sha)
    end
    mktempdir() do parent
        root = joinpath(parent, "chain"); mkpath(root)
        first = fake_stage(root, "equivalence-generated", "equivalence-red4")
        second = fake_stage(root, "equivalence-red4", "equivalence-48")
        completion_path = joinpath(second.directory, "completion.toml")
        completion = TOML.parsefile(completion_path)
        completion["previous_completion_sha256"] = repeat("0", 64)
        rm(completion_path)
        H.write_toml(completion_path, completion)
        @test_throws ErrorException H.verify_previous_stage(root, "equivalence-48";
            current_lock_sha256=first.lock_sha,
            current_source_archive_sha256=first.source_sha)
    end
    mktempdir() do parent
        root = joinpath(parent, "intermediate-authorization"); mkpath(root)
        first = fake_stage(root, "equivalence-generated", "equivalence-red4")
        fake_stage(root, "equivalence-red4", "equivalence-48")
        first_completion_path = joinpath(first.directory, "completion.toml")
        first_completion = TOML.parsefile(first_completion_path)
        first_completion["next_stage_authorized"] = "timing-48"
        rm(first_completion_path)
        H.write_toml(first_completion_path, first_completion)
        @test_throws ErrorException H.verify_previous_stage(root, "equivalence-48";
            current_lock_sha256=first.lock_sha,
            current_source_archive_sha256=first.source_sha)
    end
    mktempdir() do parent
        root = joinpath(parent, "ledger-provenance"); mkpath(root)
        first = fake_stage(root, "equivalence-generated", "equivalence-red4")
        manifest_path = joinpath(first.directory, "manifest.toml")
        manifest = TOML.parsefile(manifest_path)
        manifest["ledger_sha256"] = repeat("e", 64)
        rm(manifest_path)
        H.write_toml(manifest_path, manifest)
        @test_throws ErrorException H.verify_previous_stage(root, "equivalence-red4";
            current_lock_sha256=first.lock_sha,
            current_source_archive_sha256=first.source_sha)
    end
end

@testset "competing-process scan is broad and excludes self ancestry" begin
    table = """
      10 1 julia /opt/julia/bin/julia parent_job.jl
      20 10 bash bash runner-wrapper.sh
      30 1 julia /opt/julia/bin/julia unrelated_analysis.jl
      40 1 julia /opt/julia/bin/julia --project Languageserver.jl julialang.language-julia
      50 1 pdflatex pdflatex paper.tex
      60 1 python python analysis.py
    """
    conflicts = H.conflicting_processes(; process_table=table, current_pid=20)
    @test length(conflicts) == 2
    @test any(row -> occursin("unrelated_analysis", row), conflicts)
    @test any(row -> occursin("pdflatex", row), conflicts)
    @test !any(row -> occursin("parent_job", row), conflicts)
    @test !any(row -> occursin("Languageserver", row), conflicts)
end

@testset "case uniqueness is a gate" begin
    unique_specs = [(case_id="a",), (case_id="b",)]
    @test H.require_unique_cases(unique_specs; expected_count=2) == ["a", "b"]
    @test_throws ErrorException H.require_unique_cases(
        [(case_id="a",), (case_id="a",)]; expected_count=2)
    @test_throws ErrorException H.require_unique_cases(unique_specs; expected_count=3)
end

@testset "fixed prerequisite records and case order" begin
    runtime = H.verify_environment()
    @test runtime.runtime_jadejcade_path == realpath(H.RUNTIME_WORKTREE)
    @test runtime.runtime_jadejcade_branch == H.RUNTIME_BRANCH
    @test runtime.runtime_jadejcade_head == H.EXPECTED_HEAD
    @test runtime.runtime_jadejcade_tracked_clean
    @test runtime.runtime_jadejcade_pathof == realpath(pathof(H.JadeJcade))
    prerequisites = H.verify_prerequisites()
    @test prerequisites.profile["characterization_passed"] === true
    @test prerequisites.evaluation["cases_completed"] == 48
    @test prerequisites.red4["updates_run"] == 37
    @test length(prerequisites.specs.specs) == 48
    @test length(unique(getfield.(prerequisites.specs.specs, :case_id))) == 48
    paths = H.required_lock_paths(prerequisites)
    @test length(paths) == length(unique(paths))
    @test H.EVAL_RUNNER in paths
    @test H.EVAL_CASE_MANIFEST in paths
    @test joinpath(H.RUNTIME_WORKTREE, "tools", "ldpc", "make-ldpc") in paths
    @test "experiments/jade_red12/run_paper_graph.jl" in paths
    @test joinpath(H.EVAL_ROOT, "source", "tools", "ldpc", "make-ldpc") in paths
    @test all(path -> path in paths, H.TOOL_PATHS)
    @test realpath(pathof(H.JadeJcade)) in realpath.(filter(isfile, paths))
    @test count(path -> endswith(path, ".mat"), paths) == 4
    @test !(H.EXTERNAL_LOCK_RELATIVE in paths)
end

@testset "card and harness contain the frozen protocol boundaries" begin
    card = read(H.CARD, String)
    runner = read(H.RUNNER, String)
    @test occursin("same candidate", card) && occursin("pre-channel state", card)
    @test occursin("equivalence-generated", card)
    @test occursin("timing-48", card)
    @test occursin("audit_systems=true", runner)
    @test occursin("audit_systems=false", runner)
    @test occursin("GC.gc(true)", runner)
    sampling = findfirst("push!(timed_samples", runner)
    reproduction = findfirst("for sample in timed_samples", runner)
    @test sampling !== nothing && reproduction !== nothing && first(sampling) < first(reproduction)
    @test !occursin("degree_decode", match(r"(?s)function run_timing_48.*?\nend\n", runner).match)
end

