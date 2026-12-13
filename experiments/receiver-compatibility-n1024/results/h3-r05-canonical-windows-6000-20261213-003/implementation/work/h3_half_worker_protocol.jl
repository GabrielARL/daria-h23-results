"""Add command metadata without narrowing heterogeneous result value types."""
function finish_command(result, command, finished_utc)
    completed=Dict{String,Any}(result)
    merge!(completed,Dict("status"=>get(result,"paused",false) ? "paused" : "passed",
        "token"=>command["token"],"kind"=>command["kind"],"finished_utc"=>finished_utc))
    completed
end
