"""
Build a synthetic Tanner graph with the public protocol-scale structural
statistics used by the kernel diagnostic.  No channel samples are read.

The degree histograms are constructive solutions of the recorded totals:

- bits: 5,046 x 0, 732 x 3, 1,818 x 4, 1,896 x 14;
- checks: 1,000 x 2, 1,000 x 3, 1,163 x 4, 174 x 5,
  4,015 x 6, 100 x 14.
"""
function synthetic_protocol_checks()
    n = 9_492
    bit_degrees = vcat(fill(3,732),fill(4,1_818),fill(14,1_896),fill(0,5_046))
    check_degrees = vcat(fill(2,1_000),fill(3,1_000),fill(4,1_163),
                         fill(5,174),fill(6,4_015),fill(14,100))

    stubs = Int[]
    sizehint!(stubs,sum(bit_degrees))
    for round in 1:14
        for bit in 1:n
            bit_degrees[bit] >= round && push!(stubs,bit)
        end
    end
    length(stubs) == sum(check_degrees) || error("synthetic stub count mismatch")

    checks = Vector{Vector{Int}}(undef,length(check_degrees))
    cursor = 1
    for check in eachindex(check_degrees)
        degree = check_degrees[check]
        local_check = collect(@view stubs[cursor:(cursor+degree-1)])
        length(unique(local_check)) == degree ||
            error("synthetic construction repeated a bit in a check")
        checks[check] = local_check
        cursor += degree
    end
    cursor == length(stubs)+1 || error("synthetic edge cursor mismatch")
    checks,n
end

function validate_synthetic_protocol_graph(graph)
    check_degrees = length.(graph.checks)
    @assert graph.n == 9_492
    @assert length(graph.checks) == 7_452
    @assert length(graph.edge_bits) == 36_012
    @assert maximum(graph.degrees) == 14
    @assert maximum(check_degrees) == 14
    @assert sum(abs2,graph.degrees) == 407_292
    @assert sum(abs2,check_degrees) == 200_098
    true
end

