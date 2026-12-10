using Serialization, TOML
function compare_smoke()
    bundle = abspath(joinpath(@__DIR__, "../outputs/daria-windows"))
    parent = joinpath(bundle, "campaign-results-windows-008/h1/campaign/cases")
    current = joinpath(bundle, "campaign-results-windows-009/h1/campaign/cases")
    compared = 0
    for (root, _, files) in walkdir(parent)
        "completion.toml" in files || continue
        receipt = TOML.parsefile(joinpath(root,"completion.toml"))
        receipt["ordinal"] <= 188 || continue
        other = joinpath(current, relpath(root,parent))
        for name in ("payload.bin", "decoder-bits.bin", "posterior.bin", "terminal-channel.bin")
            a = open(deserialize, joinpath(root,name))
            b = open(deserialize, joinpath(other,name))
            a == b || error("value mismatch: $(receipt["case_id"]) $name")
        end
        compared += 1
    end
    compared == 188 || error("expected 188 cases, got $compared")
    println("EXACT_SMOKE_VALUES_PASSED cases=188 artifacts=752")
end
compare_smoke()
