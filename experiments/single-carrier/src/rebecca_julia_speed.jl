# REBECCA keeps its clipped check messages, fixed-bit posteriors and exact
# diagnostic accumulation order. Only its read-only Tanner incidence changes.

function _rebecca_initialize_messages(problem,applied,plan::JC.Plan,graph::IrisBPGraph)
    length(applied)==problem.code.n || throw(DimensionMismatch(
        "applied channel likelihood length differs from the code"))
    all(isfinite,applied) || throw(ArgumentError(
        "applied channel likelihoods must be finite"))
    parity=plan.parity
    offsets=copy(parity.offsets)
    qdata=Vector{Float64}(undef,parity.edge_count)
    rdata=zeros(Float64,parity.edge_count)
    lch=copy(applied)
    variables=graph.variables
    @inbounds for edge in eachindex(variables)
        bit=Int(variables[edge])
        qdata[edge]=problem.fixed[bit] ?
            PE._fixed_bipolar(problem,bit)*RC._LLR_CLIP : lch[bit]
    end
    posterior=copy(lch)
    bits=BitVector(posterior .< 0)
    @inbounds for bit in eachindex(bits)
        if problem.fixed[bit]
            bits[bit]=problem.fixed_bits[bit]
            posterior[bit]=PE._fixed_bipolar(problem,bit)*RC._LLR_CLIP
        end
    end
    PE.MessageState(lch,posterior,bits,PE._EdgeRows(qdata,offsets),
        PE._EdgeRows(rdata,offsets),zeros(Float64,parity.max_degree),
        _iris_flat_syndrome_weight(graph,bits),0,0)
end

function _rebecca_rebase_messages!(messages::PE.MessageState,problem,
                                    applied,plan::JC.Plan,graph::IrisBPGraph)
    length(messages.lch)==length(applied) || throw(DimensionMismatch(
        "persistent message state has the wrong code length"))
    all(isfinite,applied) || throw(ArgumentError(
        "applied channel likelihoods must be finite"))
    copyto!(messages.lch,applied)
    q=messages.q.data;r=messages.r.data
    offsets=graph.variable_offsets;edges=graph.variable_edges
    @inbounds for bit in eachindex(messages.lch)
        first_edge=Int(offsets[bit]);last_edge=Int(offsets[bit+1])-1
        if problem.fixed[bit]
            total=PE._fixed_bipolar(problem,bit)*RC._LLR_CLIP
            messages.posterior[bit]=total
            messages.bits[bit]=problem.fixed_bits[bit]
            for index in first_edge:last_edge
                q[edges[index]]=total
            end
        else
            total=messages.lch[bit]
            for index in first_edge:last_edge
                total+=r[edges[index]]
            end
            messages.posterior[bit]=total
            messages.bits[bit]=total<0
            for index in first_edge:last_edge
                edge=edges[index]
                q[edge]=total-r[edge]
            end
        end
    end
    messages.syndrome=_iris_flat_syndrome_weight(graph,messages.bits)
    messages.rebases+=1
    messages
end

function _rebecca_message_sweep!(messages::PE.MessageState,problem,
                                  plan::JC.Plan,graph::IrisBPGraph)
    length(messages.q)==length(problem.code.check_vars)==length(messages.r) ||
        throw(DimensionMismatch("persistent edge state differs from the Tanner graph"))
    plan.parity.max_degree<=length(messages.check_buffer) ||
        throw(DimensionMismatch("check-message workspace is too short"))
    q=messages.q.data;r=messages.r.data;buffer=messages.check_buffer
    check_offsets=graph.check_offsets
    max_message_change=0.0
    @inbounds for check in 1:length(check_offsets)-1
        first_edge=Int(check_offsets[check]);last_edge=Int(check_offsets[check+1])-1
        degree=last_edge-first_edge+1
        sign_product=1.0;minimum_magnitude=Inf;second_minimum_magnitude=Inf;minimum_index=0
        for edge in first_edge:last_edge
            value=q[edge]
            sign_product*=ifelse(value<0.0,-1.0,1.0)
            magnitude=abs(value)
            if magnitude<minimum_magnitude
                second_minimum_magnitude=minimum_magnitude
                minimum_magnitude=magnitude
                minimum_index=edge
            elseif magnitude<second_minimum_magnitude
                second_minimum_magnitude=magnitude
            end
        end
        for edge in first_edge:last_edge
            sign_without_recipient=sign_product*ifelse(q[edge]<0.0,-1.0,1.0)
            magnitude=edge==minimum_index ? second_minimum_magnitude : minimum_magnitude
            trial=degree==1 ? RC._LLR_CLIP : NMS_ALPHA*sign_without_recipient*magnitude
            buffer[edge-first_edge+1]=trial
            old=r[edge]
            # Preserve the native damping=1 expression, including signed zero.
            new=0.0*old+1.0*trial
            r[edge]=clamp(new,-RC._LLR_CLIP,RC._LLR_CLIP)
            max_message_change=max(max_message_change,abs(r[edge]-old))
        end
    end
    offsets=graph.variable_offsets;edges=graph.variable_edges
    posterior_square_change=0.0;edge_square_change=0.0;max_edge_change=0.0
    edge_count=0;hard_flips=0
    @inbounds for bit in eachindex(messages.lch)
        old_posterior=messages.posterior[bit];old_bit=messages.bits[bit]
        first_edge=Int(offsets[bit]);last_edge=Int(offsets[bit+1])-1
        if problem.fixed[bit]
            total=PE._fixed_bipolar(problem,bit)*RC._LLR_CLIP
            messages.posterior[bit]=total
            messages.bits[bit]=problem.fixed_bits[bit]
            for index in first_edge:last_edge
                edge=edges[index]
                difference=total-q[edge]
                q[edge]=total
                edge_square_change+=abs2(difference)
                max_edge_change=max(max_edge_change,abs(difference))
                edge_count+=1
            end
        else
            total=messages.lch[bit]
            for index in first_edge:last_edge
                total+=r[edges[index]]
            end
            messages.posterior[bit]=total
            messages.bits[bit]=total<0
            for index in first_edge:last_edge
                edge=edges[index]
                updated=total-r[edge]
                difference=updated-q[edge]
                q[edge]=updated
                edge_square_change+=abs2(difference)
                max_edge_change=max(max_edge_change,abs(difference))
                edge_count+=1
            end
        end
        posterior_square_change+=abs2(messages.posterior[bit]-old_posterior)
        hard_flips+=messages.bits[bit]!=old_bit
    end
    messages.syndrome=_iris_flat_syndrome_weight(graph,messages.bits)
    messages.sweeps+=1
    (;syndrome=messages.syndrome,hard_flips,
      posterior_rms_change=sqrt(posterior_square_change/length(messages.lch)),
      max_message_change,
      edge_fixed_point_rms=edge_count==0 ? 0.0 : sqrt(edge_square_change/edge_count),
      edge_fixed_point_max=max_edge_change)
end
