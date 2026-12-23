module H1ShardGuard
"""Pure-stdlib policy validation, deliberately independent of numerical code."""
function validate(run, receiver, indices, mode, hostname)
    shard = run["shard"]
    shard isa Int && !(shard isa Bool) && shard in (1, 2) || error("Unknown shard")
    owner = shard == 1 ? "DESKTOP-BIIAJA2" : "DESKTOP-S3CP09N"
    run["owner"] == owner == uppercase(hostname) || error("Foreign shard host")
    ranges = shard == 1 ? ((1, 1504), (3009, 4512), (6017, 7520)) :
        ((1505, 3008), (4513, 6016), (7521, 9024))
    assigned = [i for (first, last) in ranges for i in first:last]
    run["assigned_case_indices"] == assigned && run["assigned_cases"] === 4512 || error("Shard coverage changed")
    run["case_ranges"] == [collect(pair) for pair in ranges] || error("Shard ranges changed")
    run["assignment_plan_sha256"] == "8324ec1c42b5838f8b18ecf75613fd57a2ec7c3ec7be16b08f277a98c5ab9285" || error("Foreign assignment")
    run["N"] === 2048 && run["rate"] == "1/4" && run["hydrophone"] === 1 && run["threads"] === 1 || error("Foreign geometry")
    run["input_completion_sha256"] == "4f91da83ff723bf18e2681fc344e6c9dd3ba567235392f0fe37fdc75a36b5aa6" || error("Foreign inputs")
    run["input_provenance_sha256"] == "13ddb82ece56115ded41ad53bf37339ef96f63e698846390501324c107ef6a74" || error("Foreign inputs")
    run["input_reference_sha256"] == "dd9c0cb71f8f9a3da5be86603700f4dd13662887a909a587fdd7286dbe0882d3" || error("Foreign inputs")
    any(startswith(k, "legacy_") for k in keys(run)) && error("Legacy receipt rebinding forbidden")
    receiver in ("daria", "iris") && mode in ("preflight", "campaign") || error("Foreign worker mode")
    !isempty(indices) && all(i -> i isa Int && !(i isa Bool), indices) && issorted(indices) &&
        length(unique(indices)) == length(indices) && all(i -> i in assigned, indices) || error("Case belongs to another owner")
    if mode == "preflight"
        start = ranges[1][1]
        required = [start, start + 705, start + 6016, start + 6721]
        indices == required == run["preflight_case_indices"] || error("Foreign shard preflight")
    end
    true
end
end
