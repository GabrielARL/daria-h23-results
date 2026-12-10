# Prepared Tanner incidence for the existing REBECCA fast-full adapter.
# The graph is shared and read-only;
# directed messages and posterior buffers remain local to each decode.
struct RebeccaGraph{V<:Signed,E<:Signed}
    check_offsets::Vector{E}
    variables::Vector{V}
    variable_offsets::Vector{E}
    variable_edges::Vector{E}
end

const RebeccaGraphStorage=Union{RebeccaGraph{Int16,Int32},
    RebeccaGraph{Int32,Int32},RebeccaGraph{Int64,Int64}}

function _rebecca_check_widths(nbits,edge_count,::Type{V},::Type{E}) where {V<:Signed,E<:Signed}
    0<nbits<typemax(Int) || throw(ArgumentError("invalid REBECCA bit count"))
    0<=edge_count<typemax(Int) || throw(ArgumentError("invalid REBECCA edge count"))
    nbits<=typemax(V) || throw(ArgumentError("REBECCA bit indices exceed $V"))
    edge_count<typemax(E) || throw(ArgumentError("REBECCA edge offsets exceed $E"))
    nothing
end

function _rebecca_index_types(nbits,edge_count)
    if edge_count<typemax(Int32) && nbits<=typemax(Int16)
        widths=(Int16,Int32)
    elseif edge_count<typemax(Int32) && nbits<=typemax(Int32)
        widths=(Int32,Int32)
    else
        widths=(Int64,Int64)
    end
    _rebecca_check_widths(nbits,edge_count,widths...)
    widths
end

function RebeccaGraph(plan::JC.Plan, ::Type{V}, ::Type{E}) where {V<:Signed,E<:Signed}
    parity=plan.parity
    _rebecca_check_widths(parity.nbits,parity.edge_count,V,E)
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
    RebeccaGraph(E.(parity.offsets),V.(parity.variables),offsets,edges)
end

function RebeccaGraph(plan::JC.Plan)
    # Widths are selected once when preparing the geometry. Offsets need the
    # sentinel edge_count+1, so signed Int16 is insufficient for 43,350 edges.
    RebeccaGraph(plan,_rebecca_index_types(plan.parity.nbits,plan.parity.edge_count)...)
end

function _rebecca_syndrome_weight(graph::RebeccaGraph,bits)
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
