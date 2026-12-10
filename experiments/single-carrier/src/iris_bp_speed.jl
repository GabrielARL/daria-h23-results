# Prepared Tanner incidence for IRIS. The graph is shared and read-only;
# directed messages and posterior buffers remain local to each decode.
struct IrisBPGraph{V<:Signed,E<:Signed}
    check_offsets::Vector{E}
    variables::Vector{V}
    variable_offsets::Vector{E}
    variable_edges::Vector{E}
end

const IrisBPGraphStorage=Union{IrisBPGraph{Int16,Int32},
    IrisBPGraph{Int32,Int32},IrisBPGraph{Int64,Int64}}

function IrisBPGraph(plan::JC.Plan, ::Type{V}, ::Type{E}) where {V<:Signed,E<:Signed}
    parity=plan.parity
    parity.nbits<=typemax(V) || throw(ArgumentError("IRIS bit indices exceed $V"))
    parity.edge_count<typemax(E) || throw(ArgumentError("IRIS edge offsets exceed $E"))
    offsets=Vector{E}(undef,parity.nbits+1)
    edges=Vector{E}(undef,parity.edge_count)
    cursor=1
    @inbounds for bit in 1:parity.nbits
        offsets[bit]=cursor
        for edge in plan.variable_edges[bit]
            edges[cursor]=edge
            cursor+=1
        end
    end
    offsets[end]=cursor
    IrisBPGraph(E.(parity.offsets),V.(parity.variables),offsets,edges)
end

function IrisBPGraph(plan::JC.Plan)
    # Widths are selected once when preparing the geometry. Offsets need the
    # sentinel edge_count+1, so signed Int16 is insufficient for 43,350 edges.
    compact_edges=plan.parity.edge_count<typemax(Int32)
    if compact_edges && plan.parity.nbits<=typemax(Int16)
        return IrisBPGraph(plan,Int16,Int32)
    elseif compact_edges && plan.parity.nbits<=typemax(Int32)
        return IrisBPGraph(plan,Int32,Int32)
    end
    IrisBPGraph(plan,Int64,Int64)
end

function _iris_flat_check_update!(r::Vector{Float64},q::Vector{Float64},graph::IrisBPGraph)
    offsets=graph.check_offsets
    @inbounds for check in 1:length(offsets)-1
        first_edge=Int(offsets[check])
        last_edge=Int(offsets[check+1])-1
        last_edge<first_edge && continue
        if last_edge==first_edge
            r[first_edge]=20.0
            continue
        end
        signtot=1.0;min1=Inf;min2=Inf;argmin1=0
        for edge in first_edge:last_edge
            value=q[edge]
            signtot*=ifelse(value<0.0,-1.0,1.0)
            magnitude=abs(value)
            if magnitude<min1
                min2=min1;min1=magnitude;argmin1=edge
            elseif magnitude<min2
                min2=magnitude
            end
        end
        for edge in first_edge:last_edge
            sign_without_self=signtot*ifelse(q[edge]<0.0,-1.0,1.0)
            magnitude=edge==argmin1 ? min2 : min1
            r[edge]=.8*sign_without_self*magnitude
        end
    end
    r
end

function _iris_flat_variable_update!(messages,graph::IrisBPGraph)
    offsets=graph.variable_offsets;edges=graph.variable_edges
    q=messages.q.data;r=messages.r.data
    @inbounds for bit in eachindex(messages.lch)
        first_edge=Int(offsets[bit]);last_edge=Int(offsets[bit+1])-1
        total=messages.lch[bit]
        for index in first_edge:last_edge
            total+=r[edges[index]]
        end
        messages.lpost[bit]=total
        messages.bits[bit]=total<0.0
        for index in first_edge:last_edge
            edge=edges[index]
            q[edge]=total-r[edge]
        end
    end
    messages
end

function _iris_flat_syndrome_weight(graph::IrisBPGraph,bits)
    offsets=graph.check_offsets;variables=graph.variables
    syndrome=0
    @inbounds for check in 1:length(offsets)-1
        value=false
        for edge in Int(offsets[check]):Int(offsets[check+1])-1
            value=xor(value,bits[variables[edge]])
        end
        syndrome+=value
    end
    syndrome
end

function _iris_flat_rebase_messages!(q,lch,applied,graph::IrisBPGraph)
    offsets=graph.variable_offsets;edges=graph.variable_edges
    @inbounds for bit in eachindex(lch)
        delta=applied[bit]-lch[bit]
        lch[bit]=applied[bit]
        for index in Int(offsets[bit]):Int(offsets[bit+1])-1
            q[edges[index]]+=delta
        end
    end
    q
end
