include("fixtures.jl")
using .CompatibleN1024Fixtures
using TOML

function probe(runtime)
    fixture=authenticated_fixture(runtime)
    context=decoder_context(fixture)
    degrees=sort!(unique(length.(context.check_vars)))
    variable_degrees=zeros(Int,context.problem.nbits)
    for check in context.check_vars, bit in check
        variable_degrees[bit]+=1
    end
    record=Dict("case_id"=>context.case_id,"payload_bits"=>length(fixture.truth),
        "nbits"=>context.problem.nbits,"k"=>context.code.k,
        "checks"=>length(context.check_vars),"check_degrees"=>degrees,
        "variable_degrees"=>sort!(unique(variable_degrees)),
        "fixed_bits"=>count(context.fixed),"input_sha256"=>input_digest(context))
    TOML.print(stdout,record;sorted=true)
end

runtime=load_runtime()
Base.invokelatest(probe,runtime)
