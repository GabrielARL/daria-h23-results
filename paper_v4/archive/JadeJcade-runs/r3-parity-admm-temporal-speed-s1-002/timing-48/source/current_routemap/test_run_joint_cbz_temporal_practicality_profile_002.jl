using Test, TOML, SHA

include(joinpath(@__DIR__, "run_joint_cbz_temporal_practicality_profile_002.jl"))
const P = TEMPORALPRACTICALITYPROFILE002Runner
const FROZEN = isfile(P.EXTERNAL_LOCK)
const PREVIOUS_RUNNER = joinpath(@__DIR__, "run_joint_cbz_temporal_practicality_profile_001.jl")
# The frozen Red-4 receiver dry run's record of the same generated frame
# (seed offset 90,305, noise 0.01), built through the latest world.
const RECEIVER_RED4_DRYRUN_CASE =
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-temporal-receiver-red4-001-dryrun/faithful/completion.toml"
const RECEIVER_RED4_DRYRUN_CASE_SHA256 =
    "1f704f19accb07036a0ee1b28791cddfdf642041d336a15cb11a3a7fd1228c2e"

@testset "The registered lock entry count" begin
    @test P.EXTERNAL_LOCK_ENTRY_COUNT == 42
    @test P.sha_file(RECEIVER_RED4_DRYRUN_CASE) == RECEIVER_RED4_DRYRUN_CASE_SHA256
end

# ---------------------------------------------------- PROFILE-001's tests, unchanged

@testset "PAR-A2 frozen-lineage and terminal prerequisites" begin
    @test length(P.FROZEN_LINEAGE_SHA256) == 34
    observed = P.verify_lineage()
    @test observed == P.FROZEN_LINEAGE_SHA256
    @test P.lineage_tree_sha256(observed) == P.FROZEN_LINEAGE_TREE_SHA256
    terminal = P.verify_terminal_red4(observed)
    @test terminal.completion["gate_passed"] === true
    @test terminal.completion["updates_run"] == P.RED4_UPDATES
    @test P.sha_file(terminal.candidate_path) == P.RECEIVER_CANDIDATE_SHA256
end

@testset "PAR-A2 receiver-result fingerprint" begin
    updates = [(completed=true, after_update=3.0), (completed=true, after_update=2.0)]
    trace = (updates=updates, iterations_run=2, update_attempts=2, accepted=true,
        numerical_status=:passed, numerical_reason=:all_completed_updates_passed,
        termination_reason=:crc_accepted, first_accepted_iteration=2)
    state = (C=reshape(ComplexF64[1 + 2im, 3 + 4im], 1, 2, 1),
        b=[0.0, 1.0], parity=(z=[0.0, 1.0], dual=[0.25, -0.25]))
    history = BitVector[BitVector((false, false)), BitVector((false, true))]
    result = (state=state, word=BitVector((false, true)), syndrome=0,
        known_bits_valid=true, accepted=true, numerical_status=:passed,
        numerical_reason=:all_completed_updates_passed, termination_reason=:crc_accepted,
        trace=trace, hard_word_history=history)
    completion = Dict("evaluation" => Dict("ldpc_syndrome" => 0,
        "fixed_bits_valid" => true))
    archive = (word=result.word, C=state.C, b=state.b, z=state.parity.z,
        dual=state.parity.dual, hard_word_history=history, trace=trace)
    @test P.result_fingerprint(result) == P.archive_fingerprint(archive, completion)
    @test P.float_sha256([1.0, 2.0]) == P.float_sha256(Float64[1, 2])
end

@testset "PAR-A2 output hashing excludes completion" begin
    mktempdir() do directory
        write(joinpath(directory, "a.txt"), "a")
        mkpath(joinpath(directory, "nested"))
        write(joinpath(directory, "nested", "b.txt"), "b")
        write(joinpath(directory, "completion.toml"), "ignored")
        hashes = P.hash_outputs(directory)
        @test Set(keys(hashes)) == Set(["a.txt", joinpath("nested", "b.txt")])
        @test hashes["a.txt"] == P.sha_file(joinpath(directory, "a.txt"))
    end
end

@testset "PAR-A2 process classifier" begin
    # This test process is excluded by PID. A language-server Julia is not a
    # scientific receiver job under the registered classifier.
    @test isempty(P.conflicting_processes())
end

@testset "The process classifier flags a process naming Julia and a run_joint file (positive control)" begin
    probe = run(pipeline(`bash -c 'exec -a "julia run_joint_classifier_probe" sleep 30'`); wait=false)
    try
        flagged = false
        for _ in 1:50
            flagged = any(row -> occursin("run_joint_classifier_probe", row), P.conflicting_processes())
            flagged && break
            sleep(0.1)
        end
        @test flagged
    finally
        kill(probe)
        wait(probe)
    end
    @test !any(row -> occursin("run_joint_classifier_probe", row), P.conflicting_processes())
end

# ------------------------------------------------------------ the repeat's premise

@testset "The closed PROFILE-001 record is intact and is the generated-case world-age failure" begin
    previous = P.verify_previous_attempt()
    @test previous.completion_sha256 == P.PREVIOUS_COMPLETION_SHA256
    @test previous.manifest_sha256 == P.PREVIOUS_MANIFEST_SHA256
    for (name, digest) in P.PREVIOUS_HARNESS_SHA256
        @test P.sha_file(joinpath(@__DIR__, name)) == digest
    end
    # A record whose terminal failure is anything else refuses.
    mktempdir() do root
        write(joinpath(root, "manifest.toml"), "attempt_id = \"x\"\n")
        P.write_toml(joinpath(root, "completion.toml"), Dict("attempt_id" => P.PREVIOUS_ATTEMPT_ID,
            "status" => "failed", "characterization_passed" => false,
            "error" => "ErrorException: some other failure"))
        @test_throws ErrorException P.verify_previous_attempt(; root,
            completion_sha256=P.sha_file(joinpath(root, "completion.toml")),
            manifest_sha256=P.sha_file(joinpath(root, "manifest.toml")))
    end
    # A changed harness file refuses.
    altered = copy(P.PREVIOUS_HARNESS_SHA256)
    altered["run_joint_cbz_temporal_practicality_profile_001.jl"] = repeat("0", 64)
    @test_throws ErrorException P.verify_previous_attempt(; harness=altered)
    # A changed completion hash refuses.
    @test_throws ErrorException P.verify_previous_attempt(; completion_sha256=repeat("0", 64))
end

@testset "Outside the 20 declared hunks the runner is PROFILE-001's, line for line" begin
    old = split(read(PREVIOUS_RUNNER, String), "\n"; keepempty=true)
    new = split(read(P.RUNNER, String), "\n"; keepempty=true)
    # The final empty field after the trailing newline is not a line.
    isempty(last(old)) && pop!(old); isempty(last(new)) && pop!(new)
    @test length(old) == 699 && length(new) == 791
    EQUAL = [(1, 3, 1, 3), (4, 4, 13, 13), (6, 20, 15, 29), (22, 26, 31, 35), (28, 34, 37, 43), (36, 36, 45, 45), (38, 38, 48, 48), (40, 40, 50, 50), (43, 245, 74, 276), (246, 273, 312, 339), (275, 342, 342, 409), (344, 473, 411, 540), (476, 482, 544, 550), (484, 545, 552, 613), (548, 610, 616, 678), (612, 613, 696, 697), (614, 624, 707, 717), (628, 687, 719, 778), (689, 692, 780, 783), (693, 697, 785, 789), (699, 699, 791, 791)]
    HUNKS = [(4, 3, 4, 12), (5, 5, 14, 14), (21, 21, 30, 30), (27, 27, 36, 36), (35, 35, 44, 44), (37, 37, 46, 47), (39, 39, 49, 49), (41, 42, 51, 73), (246, 245, 277, 311), (274, 274, 340, 341), (343, 343, 410, 410), (474, 475, 541, 543), (483, 483, 551, 551), (546, 547, 614, 615), (611, 611, 679, 695), (614, 613, 698, 706), (625, 627, 718, 718), (688, 688, 779, 779), (693, 692, 784, 784), (698, 698, 790, 790)]
    NEW_MARKERS = ["approved harness-only", "TEMPORALPRACTICALITYPROFILE002Runner", "PROFILE-002\"", "profile-002\"", "PROFILE-002.md", "dryrun_joint_cbz_temporal_practicality_profile_002.jl", "PROFILE-002.sha256", "PREVIOUS_HARNESS_SHA256", "function verify_previous_attempt", "previous = verify_previous_attempt()", "r3_temporal_practicality_profile_002", "expected_accepted_updates::Int=RED4_UPDATES", "acceptance ? expected_accepted_updates : iterations", "PREVIOUS_HARNESS_SHA256", "repeat_of", "generated_case(paper) = Base.invokelatest", "generated = generated_case(paper)", "profile_002.jl profile", "generated_case, characterize_case, verify_previous_attempt", "TEMPORALPRACTICALITYPROFILE002Runner.main()"]
    OLD_MARKERS = [nothing, "TEMPORALPRACTICALITYPROFILE001Runner", "PROFILE-001\"", "profile-001\"", "PROFILE-001.md", "test_run_joint_cbz_temporal_practicality_profile_001.jl", "PROFILE-001.sha256", "EXTERNAL_LOCK_ENTRY_COUNT = 37", nothing, "(; lineage, lock, inherited_lock, git_status, terminal)", "r3_temporal_practicality_profile_001", "archived_fingerprint=nothing)", "acceptance ? RED4_UPDATES : iterations", "basename(TEST), basename(EXTERNAL_LOCK)", "\"R3-PARITY-ADMM-TEMPORAL-RECEIVER-RED4-001\"]),", nothing, "generated = RXR.generated_clean_case(RED4RUN.RED4, paper;", "profile_001.jl profile", nothing, "TEMPORALPRACTICALITYPROFILE001Runner.main()"]
    for (i1, i2, j1, j2) in EQUAL
        @test old[i1:i2] == new[j1:j2]
    end
    # The equal blocks and the hunks tile both files exactly.
    covered_old = sort(vcat([collect(i1:i2) for (i1, i2, _, _) in EQUAL]..., [collect(i1:i2) for (i1, i2, _, _) in HUNKS]...))
    covered_new = sort(vcat([collect(j1:j2) for (_, _, j1, j2) in EQUAL]..., [collect(j1:j2) for (_, _, j1, j2) in HUNKS]...))
    @test covered_old == collect(1:length(old)) && covered_new == collect(1:length(new))
    @test length(HUNKS) == 20
    for (k, (i1, i2, j1, j2)) in enumerate(HUNKS)
        @test occursin(NEW_MARKERS[k], join(new[j1:j2], "\n"))
        OLD_MARKERS[k] === nothing || @test occursin(OLD_MARKERS[k], join(old[i1:i2], "\n"))
    end
end

@testset "Registration constants: every profiling and lineage value equals PROFILE-001's" begin
    @test P.ATTEMPT_ID == "R3-PARITY-ADMM-TEMPORAL-PRACTICALITY-PROFILE-002"
    @test endswith(P.RESULT_ROOT, "/r3-parity-admm-temporal-practicality-profile-002")
    @test P.PREVIOUS_RESULT_ROOT != P.RESULT_ROOT
    previous = read(PREVIOUS_RUNNER, String)
    current = read(P.RUNNER, String)
    value(source, name) = begin
        found = match(Regex("(?m)^const $name =\\s*(.+?)\$"), source)
        found === nothing && return nothing
        strip(found.captures[1])
    end
    for name in ("WORKTREE", "BRANCH", "EXPECTED_HEAD", "ENVIRONMENT", "EXPECTED_JULIA_EXECUTABLE",
                 "ENV_PROJECT_SHA256", "ENV_MANIFEST_SHA256", "EXCLUSIVE_LOCK", "LOCK_FD_ENV",
                 "GENERATED_UPDATES", "CPU_PROFILE_DELAY_SECONDS", "CPU_PROFILE_BUFFER_ENTRIES",
                 "ALLOCATION_SAMPLE_RATE", "RED4_UPDATES", "CHANNEL_KKT_TOLERANCE",
                 "NONINCREASE_RELATIVE_TOLERANCE", "PAYLOAD_BITS", "RANKING_COMPLETION_SHA256",
                 "RECEIVER_COMPLETION_SHA256", "RECEIVER_CANDIDATE_SHA256", "RANKING_STAGE",
                 "RECEIVER_STAGE", "FROZEN_LINEAGE_TREE_SHA256")
        @test value(previous, name) !== nothing
        @test value(previous, name) == value(current, name)
    end
    # Multi-line constants compared by value.
    for name in ("RANKING_COMPLETION_SHA256", "RECEIVER_COMPLETION_SHA256",
                 "RECEIVER_CANDIDATE_SHA256", "RANKING_STAGE", "RECEIVER_STAGE",
                 "FROZEN_LINEAGE_TREE_SHA256", "WORKTREE")
        pattern = Regex("const $name =\\s*\\n?\\s*(\"[^\"]+\")")
        @test match(pattern, previous).captures[1] == match(pattern, current).captures[1]
    end
    lineage_block(source) = match(r"(?s)const FROZEN_LINEAGE_SHA256 = Dict\((.*?)\n\)", source).captures[1]
    @test lineage_block(previous) == lineage_block(current)
    @test P.GENERATED_UPDATES == 5 && P.RED4_UPDATES == 37 && P.RXR.MAX_UPDATES == 200
    @test P.CPU_PROFILE_DELAY_SECONDS == 0.001 && P.ALLOCATION_SAMPLE_RATE == 0.001
    # The profiling, fingerprint and output functions are PROFILE-001's, text for text.
    function body(source, name)
        found = match(Regex("(?s)\\nfunction $name\\(.*?\\nend\\n"), source)
        found === nothing && return nothing
        found.match
    end
    for name in ("run_control", "run_cpu_profile", "run_allocation_profile", "write_cpu_outputs",
                 "write_allocation_outputs", "require_result", "result_fingerprint",
                 "archive_fingerprint", "verify_terminal_red4", "verify_lineage",
                 "verify_external_lock", "verify_lock_fd", "conflicting_processes",
                 "verify_git_state", "hash_outputs", "completed_objectives", "word_history_sha256")
        @test body(previous, name) !== nothing
        @test body(previous, name) == body(current, name)
    end
    # solve_call differs only in its audit label.
    @test replace(body(previous, "solve_call"), "profile_001" => "profile_002") == body(current, "solve_call")
    # characterize_case differs only in the two keywords with registered defaults.
    normalized = replace(body(current, "characterize_case"),
        ",\n                           archived_fingerprint=nothing, root::AbstractString=RESULT_ROOT,\n                           expected_accepted_updates::Int=RED4_UPDATES)" =>
            ",\n                           archived_fingerprint=nothing)",
        "joinpath(root, label)" => "joinpath(RESULT_ROOT, label)",
        "acceptance ? expected_accepted_updates : iterations" => "acceptance ? RED4_UPDATES : iterations")
    @test normalized == body(previous, "characterize_case")
end

@testset "The measured call sites keep the registered defaults and cross the world boundary" begin
    source = read(P.RUNNER, String)
    run_profile = match(r"(?s)\nfunction run_profile\(\).*?\nend\n", source).match
    @test occursin("generated = generated_case(paper)", run_profile)
    @test !occursin("RXR.generated_clean_case", run_profile)
    @test occursin("characterize_case(\"generated\", generated;\n            iterations=GENERATED_UPDATES, acceptance=false)", run_profile)
    @test occursin("characterize_case(\"red4_seen\", red4;\n            iterations=RXR.MAX_UPDATES, acceptance=true, archived_fingerprint)", run_profile)
    @test !occursin("root=", run_profile) && !occursin("expected_accepted_updates", run_profile)
    @test occursin("Base.invokelatest(RXR.generated_clean_case, RED4RUN.RED4, paper;", source)
    @test occursin("payload_seed_offset=RXR.DRYRUN_SEED_OFFSET, noise_sigma=RXR.WARMUP_NOISE_SIGMA", source)
    @test :root in Base.kwarg_decl(first(methods(P.characterize_case)))
    @test :expected_accepted_updates in Base.kwarg_decl(first(methods(P.characterize_case)))
end

# ---------------------------------------- the fresh-process world-age regression

function fresh_process(script_body::AbstractString)
    directory = mktempdir()
    script = joinpath(directory, "profile002_world_boundary.jl")
    write(script, "include(" * repr(P.RUNNER) * ")\nconst PP = TEMPORALPRACTICALITYPROFILE002Runner\n" *
        script_body)
    command = addenv(Cmd([P.EXPECTED_JULIA_EXECUTABLE, "--startup-file=no",
            "--project=$(P.ENVIRONMENT)", script]),
        "JULIA_NUM_THREADS" => "1", "OMP_NUM_THREADS" => "1", "OPENBLAS_NUM_THREADS" => "1",
        "SONIQUE_ROOT" => P.R.EXPECTED_SONIQUE_ROOT)
    output = IOBuffer()
    process = run(pipeline(ignorestatus(command), stdout=output, stderr=output))
    (; exitcode=process.exitcode, output=String(take!(output)))
end

marker(text, key) = begin
    found = match(Regex("(?m)^$key=(.*)\$"), text)
    found === nothing ? nothing : strip(found.captures[1])
end

@testset "Fresh-process regression: PROFILE-001's direct call fails, the corrected path builds the registered case" begin
    # Negative control: PROFILE-001's call, from a function started before the
    # Sonique include, reproduces the world-age MethodError in a fresh process.
    direct = fresh_process("""
        function direct_path()
            paper = PP.R.load_paper_support(PP.R.require_sonique())
            PP.RXR.generated_clean_case(PP.RED4RUN.RED4, paper;
                payload_seed_offset=PP.RXR.DRYRUN_SEED_OFFSET, noise_sigma=PP.RXR.WARMUP_NOISE_SIGMA)
        end
        outcome = try
            direct_path()
            "DIRECT_SUCCEEDED"
        catch err
            text = sprint(showerror, err)
            err isa MethodError && occursin("read_configuration", text) &&
                occursin("too new to be called from this world context", text) ?
                "DIRECT_WORLD_AGE_METHOD_ERROR" : "DIRECT_OTHER_ERROR"
        end
        println("OUTCOME=", outcome)
        """)
    @test marker(direct.output, "OUTCOME") == "DIRECT_WORLD_AGE_METHOD_ERROR"

    # Corrected path: the runner's own `generated_case`, from a function started
    # before the Sonique include, as `run_profile` calls it.
    corrected = fresh_process("""
        function corrected_path()
            paper = PP.R.load_paper_support(PP.R.require_sonique())
            PP.generated_case(paper)
        end
        case = corrected_path()
        println("CAPTURE=", case.spec.capture)
        println("NAME=", case.spec.name)
        println("TRUTH=", case.spec.truth_word_sha256)
        println("C0=", case.spec.C0_sha256)
        println("Y=", case.spec.y_sha256)
        println("AUDIT_ZERO=", case.construction_forbidden_call_audit.zero)
        println("OUTCOME=CORRECTED_OK")
        """)
    @test corrected.exitcode == 0
    @test marker(corrected.output, "OUTCOME") == "CORRECTED_OK"
    @test marker(corrected.output, "CAPTURE") == "4"
    @test marker(corrected.output, "NAME") == "clean_red_4"
    @test marker(corrected.output, "AUDIT_ZERO") == "true"
    # It is the registered generated case: the same case the frozen Red-4
    # receiver dry run built with the same seed offset and noise rule.
    archived = TOML.parsefile(RECEIVER_RED4_DRYRUN_CASE)["case"]
    @test marker(corrected.output, "TRUTH") == archived["truth_word_sha256"]
    @test marker(corrected.output, "C0") == archived["C0_sha256"]
    @test marker(corrected.output, "Y") == archived["observations_sha256"]

    # The registered run includes Sonique twice from the same running task: once
    # for the generated case and again inside the frozen Red-4 reconstruction.
    # A second include and a second boundary-crossing call from one function
    # build the same case again (the second load's objects may be the first
    # module's, as an old-world access to a replaced binding returns; both are
    # recorded).
    double = fresh_process("""
        function double_path()
            first_paper = PP.R.load_paper_support(PP.R.require_sonique())
            first_case = PP.generated_case(first_paper)
            second_paper = PP.R.load_paper_support(PP.R.require_sonique())
            second_case = PP.generated_case(second_paper)
            (; first_case, second_case, same_campaign=second_paper.campaign === first_paper.campaign)
        end
        cases = double_path()
        println("TRUTH1=", cases.first_case.spec.truth_word_sha256)
        println("TRUTH2=", cases.second_case.spec.truth_word_sha256)
        println("C01=", cases.first_case.spec.C0_sha256)
        println("C02=", cases.second_case.spec.C0_sha256)
        println("Y1=", cases.first_case.spec.y_sha256)
        println("Y2=", cases.second_case.spec.y_sha256)
        println("SAME_CAMPAIGN=", cases.same_campaign)
        println("OUTCOME=DOUBLE_OK")
        """)
    @test double.exitcode == 0
    @test marker(double.output, "OUTCOME") == "DOUBLE_OK"
    for suffix in ("1", "2")
        @test marker(double.output, "TRUTH" * suffix) == archived["truth_word_sha256"]
        @test marker(double.output, "C0" * suffix) == archived["C0_sha256"]
        @test marker(double.output, "Y" * suffix) == archived["observations_sha256"]
    end
    @test marker(double.output, "SAME_CAMPAIGN") in ("true", "false")
    @info "second Sonique load returned the first campaign module" marker(double.output, "SAME_CAMPAIGN")
end

# ------------------------------------------------------------- after freezing

if FROZEN
    @testset "The frozen lock covers the lineage, PROFILE-001's harness and this attempt's files" begin
        lock = P.verify_external_lock()
        @test lock.entry_count == P.EXTERNAL_LOCK_ENTRY_COUNT == 42
        names = Set(basename(split(line, "  "; limit=2)[2])
                    for line in filter(!isempty, split(read(P.EXTERNAL_LOCK, String), '\n')))
        @test issubset(Set(keys(P.FROZEN_LINEAGE_SHA256)), names)
        @test issubset(Set(keys(P.PREVIOUS_HARNESS_SHA256)), names)
        @test issubset(Set(basename.([P.CARD, P.RUNNER, P.TEST, P.DRYRUN])), names)
        @test !(basename(P.EXTERNAL_LOCK) in names)
        @test !ispath(P.RESULT_ROOT) && !islink(P.RESULT_ROOT)
    end
else
    @info "pre-freeze run: the lock testset is skipped"
end
