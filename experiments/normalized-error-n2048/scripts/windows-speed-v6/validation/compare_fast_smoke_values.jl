using Serialization,TOML
function compare_fast_smoke()
    parent=abspath(joinpath(@__DIR__,"../outputs/daria-windows/campaign-results-windows-009/h1/campaign/cases"))
    current=abspath(joinpath(@__DIR__,"../outputs/daria-windows/validation-fast-frontend/smoke-run/h1/campaign/cases"))
    count=0
    for (root,_,files) in walkdir(current)
        "completion.toml" in files || continue
        receipt=TOML.parsefile(joinpath(root,"completion.toml"))
        1<=receipt["ordinal"]<=188 || error("smoke escaped its 188-case range")
        other=joinpath(parent,relpath(root,current))
        for name in ("payload.bin","decoder-bits.bin","posterior.bin","terminal-channel.bin")
            a=open(deserialize,joinpath(root,name))
            b=open(deserialize,joinpath(other,name))
            isequal(a,b) || error("value mismatch: $(receipt["case_id"]) $name")
        end
        count+=1
    end
    count==188 || error("expected 188 cases, got $count")
    println("EXACT_FAST_SMOKE_VALUES_PASSED cases=188 artifacts=752")
end
compare_fast_smoke()
