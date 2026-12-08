using Test

include(joinpath(@__DIR__, "run_joint_cbz_temporal_practicality_profile_001.jl"))
const P = TEMPORALPRACTICALITYPROFILE001Runner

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
