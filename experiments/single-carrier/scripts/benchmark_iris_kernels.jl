using SingleCarrierReceivers,Random,Statistics,Printf
const SC=SingleCarrierReceivers
const RC=SC.RC
const result_sink=Ref{Any}(nothing)
function original_checks!(messages)
    @inbounds for check in eachindex(messages.q)
        RC._bp_check_normalized_min_sum!(messages.r[check],messages.q[check])
    end
end
function original_variables!(messages,plan)
    @inbounds for bit in eachindex(messages.lch)
        total=messages.lch[bit]
        edges=plan.parity_plan.variable_edges[bit]
        for edge in edges
            total+=messages.r.data[edge]
        end
        messages.lpost[bit]=total
        messages.bits[bit]=total<0.0
        for edge in edges
            messages.q.data[edge]=total-messages.r.data[edge]
        end
    end
end
function timed(f; count=100,reps=15)
    for _ in 1:3;f();end
    times=Float64[]
    for _ in 1:reps
        t=time_ns()
        for _ in 1:count;result_sink[]=f();end
        push!(times,(time_ns()-t)/count)
    end
    median(times)/1000
end
function main()
    rng=MersenneTwister(5432)
    plan=SC.prepare()
    messages=SC.IrisBPState(plan)
    messages.q.data .= 20randn(rng,length(messages.q.data))
    messages.r.data .= randn(rng,length(messages.r.data))
    messages.bits .= bitrand(rng,length(messages.bits))
    reference=deepcopy(messages)
    original_checks!(reference)
    original_variables!(reference,plan)
    # Keep every timed kernel's inputs fixed, and alternate widths in each
    # repetition so branch histories and machine load are comparable.
    checkstate=deepcopy(messages);varstate=deepcopy(messages)
    checks=Function[()->original_checks!(checkstate)]
    variables=Function[()->original_variables!(varstate,plan)]
    syndromes=Function[()->SC._flat_syndrome_weight(plan.parity_plan,messages.bits)]
    names=["native"]
    for (V,E) in ((Int16,Int32),(Int32,Int32),(Int16,Int64),(Int64,Int64))
        graph=SC.IrisBPGraph(plan.parity_plan,V,E)
        actual=deepcopy(messages)
        SC._iris_flat_check_update!(actual.r.data,actual.q.data,graph)
        SC._iris_flat_variable_update!(actual,graph)
        @assert isequal(reference.r.data,actual.r.data)
        @assert isequal(reference.q.data,actual.q.data)
        @assert isequal(reference.lpost,actual.lpost)
        @assert reference.bits==actual.bits
        @assert SC._flat_syndrome_weight(plan.parity_plan,actual.bits)==SC._iris_flat_syndrome_weight(graph,actual.bits)
        checkstate=deepcopy(messages);varstate=deepcopy(messages)
        push!(checks,let state=checkstate,g=graph;()->SC._iris_flat_check_update!(state.r.data,state.q.data,g);end)
        push!(variables,let state=varstate,g=graph;()->SC._iris_flat_variable_update!(state,g);end)
        push!(syndromes,let g=graph;()->SC._iris_flat_syndrome_weight(g,messages.bits);end)
        push!(names,"$V/$E $(Base.summarysize(graph)) bytes")
    end
    for functions in (checks,variables,syndromes), f in functions;f();end
    checktimes=[Float64[] for _ in names];vartimes=deepcopy(checktimes);syndtimes=deepcopy(checktimes)
    for repetition in 1:31
        for index in shuffle(rng,eachindex(names))
            push!(checktimes[index],timed(checks[index];count=50,reps=1))
            push!(vartimes[index],timed(variables[index];count=50,reps=1))
            push!(syndtimes[index],timed(syndromes[index];count=50,reps=1))
        end
    end
    for index in eachindex(names)
        println(names[index]," check us ",median(checktimes[index]),
            " variable us ",median(vartimes[index])," syndrome us ",median(syndtimes[index]))
    end
end
abspath(PROGRAM_FILE)==(@__FILE__) && main()
