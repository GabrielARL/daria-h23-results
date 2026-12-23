using Test
include("shard_guard.jl")

function fixture(shard)
    ranges = shard == 1 ? [[1, 1504], [3009, 4512], [6017, 7520]] : [[1505, 3008], [4513, 6016], [7521, 9024]]
    start = ranges[1][1]
    Dict{String, Any}("shard"=>shard, "owner"=>shard == 1 ? "DESKTOP-BIIAJA2" : "DESKTOP-S3CP09N",
        "case_ranges"=>ranges, "assigned_case_indices"=>[i for (a,b) in ranges for i in a:b],
        "assigned_cases"=>4512, "assignment_plan_sha256"=>"8324ec1c42b5838f8b18ecf75613fd57a2ec7c3ec7be16b08f277a98c5ab9285",
        "N"=>2048, "rate"=>"1/4", "hydrophone"=>1, "threads"=>1,
        "input_completion_sha256"=>"4f91da83ff723bf18e2681fc344e6c9dd3ba567235392f0fe37fdc75a36b5aa6",
        "input_provenance_sha256"=>"13ddb82ece56115ded41ad53bf37339ef96f63e698846390501324c107ef6a74",
        "input_reference_sha256"=>"dd9c0cb71f8f9a3da5be86603700f4dd13662887a909a587fdd7286dbe0882d3",
        "preflight_case_indices"=>[start,start+705,start+6016,start+6721])
end

@testset "Pure shard guard; no receiver/array/state code" begin
    for shard in (1, 2)
        run = fixture(shard)
        owner = run["owner"]
        @test H1ShardGuard.validate(run, "daria", run["assigned_case_indices"], "campaign", owner)
        @test H1ShardGuard.validate(run, "iris", run["preflight_case_indices"], "preflight", owner)
        @test_throws ErrorException H1ShardGuard.validate(run, "iris", [shard == 1 ? 1505 : 1], "campaign", owner)
        @test_throws ErrorException H1ShardGuard.validate(run, "daria", collect(1:9024), "campaign", owner)
        @test_throws ErrorException H1ShardGuard.validate(run, "daria", run["preflight_case_indices"], "campaign", "gabiel-ThinkPad-L440")
        @test_throws ErrorException H1ShardGuard.validate(run, "daria", [run["assigned_case_indices"][1]], "preflight", owner)
        @test_throws ErrorException H1ShardGuard.validate(run, "daria", [true], "campaign", owner)
        for (key, value) in (("shard", true), ("hydrophone", 2), ("threads", true),
                             ("input_reference_sha256", repeat("f", 64)), ("assigned_cases", 9024),
                             ("legacy_run_sha256", repeat("f", 64)))
            bad = deepcopy(run)
            bad[key] = value
            @test_throws ErrorException H1ShardGuard.validate(bad, "daria", run["preflight_case_indices"], "campaign", owner)
        end
    end
end
