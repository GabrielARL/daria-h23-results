module BetheCCCPPhysical

using LinearAlgebra, SparseArrays
using JadeJcade
const RC = JadeJcade.ReceiverCore

export physical_value_gradient, bit_quadratic, bit_energy_value, channel_step

function symbol_variances(p,x)
    result = zeros(length(p.fixed_symbols))
    for (tone,k) in enumerate(p.data_idx)
        i,j = p.bit_indices[:,tone]
        a = p.inner_mask[i] ? RC._pm(p.inner_bits[i]) : x[i]
        b = j==0 ? 1.0 : p.inner_mask[j] ? RC._pm(p.inner_bits[j]) : x[j]
        # Equivalent to 1-abs2(E[S]), but exactly zero at hard signs.
        result[k] = ((1-a)*(1+a)+(1-b)*(1+b))/2
    end
    result
end

# Unnormalized physical likelihood: entropy and likelihood share temperature one.
# gradient_C is the Wirtinger derivative; the real directional derivative is
# 2real(dot(gradient_C, direction)). No scalar parity/binary penalty is used.
function physical_value_gradient(problem, C, x)
    size(C) == size(problem.C0) || throw(DimensionMismatch("channel shape"))
    length(x) == problem.nbits || throw(DimensionMismatch("bit count"))
    all(isfinite, C) && all(isfinite, x) && all(abs.(x) .<= 1) ||
        throw(ArgumentError("finite feasible channel/bit state required"))
    all(v -> isfinite(v) && v > 0, problem.variances) ||
        throw(ArgumentError("positive finite fixed noise variances required"))
    m = problem.m
    g = zero(C)
    h = zeros(Float64, size(C))
    fit = uncertainty = anchor = smoothness = 0.0
    for (t,p) in enumerate(problem.locals)
        s = RC._joint_cz_symbols(p,x)
        variances = symbol_variances(p,x)
        a = inv(problem.variances[t])
        for k in p.active
            predicted = zero(ComplexF64)
            for d in axes(C,1)
                q = p.neighbor_idx[d,k]
                q == 0 || (predicted += C[d,k,t]*s[q])
            end
            residual = predicted-problem.y[k,t]
            fit += a*abs2(residual)
            for d in axes(C,1)
                q = p.neighbor_idx[d,k]
                q == 0 && continue
                v = variances[q]
                delta = C[d,k,t]-problem.C0[d,k,t]
                uncertainty += a*abs2(C[d,k,t])*v
                anchor += a*m.channel_anchor_weight*abs2(delta)
                g[d,k,t] += a*(residual*conj(s[q])+v*C[d,k,t]+
                    m.channel_anchor_weight*delta)
                h[d,k,t] += a*(abs2(s[q])+v+m.channel_anchor_weight)
            end
        end
        b = a*m.channel_smoothness_weight
        for (l,r) in p.smooth_edges, d in axes(C,1)
            left,right = p.active[l],p.active[r]
            p.neighbor_idx[d,left] > 0 && p.neighbor_idx[d,right] > 0 || continue
            delta = (C[d,right,t]-problem.C0[d,right,t])-
                    (C[d,left,t]-problem.C0[d,left,t])
            smoothness += b*abs2(delta)
            g[d,right,t] += b*delta
            g[d,left,t] -= b*delta
            h[d,left,t] += b
            h[d,right,t] += b
        end
    end
    terms = (; fit,uncertainty,anchor,smoothness)
    (; value=sum(values(terms)), terms, gradient_C=g, curvature_C=h)
end

# Exactly E[fit] = constant + q'm + m'K*m/2 under independent symbol beliefs.
# Diagonal symbol energy cancels its uncertainty term. Keep sparse off-diagonal
# coupling; do not use belief-dependent LLR noise inflation as this derivative.
function bit_quadratic(problem, C, free_indices, fixed_x)
    length(fixed_x) == problem.nbits || throw(DimensionMismatch("fixed state"))
    length(unique(free_indices)) == length(free_indices) ||
        throw(ArgumentError("repeated free bit"))
    all(i -> 1 <= i <= problem.nbits,free_indices) ||
        throw(ArgumentError("free bit index"))
    any(problem.fixed[free_indices]) && throw(ArgumentError("known pilot declared free"))
    x0 = Float64.(fixed_x)
    x0[free_indices] .= 0.0
    map = zeros(Int,problem.nbits)
    map[free_indices] .= eachindex(free_indices)
    rows,cols = Int[],Int[]
    vals = ComplexF64[]
    residual = ComplexF64[]
    row = 0
    for (t,p) in enumerate(problem.locals)
        s0 = RC._joint_cz_symbols(p,x0)
        scale = inv(sqrt(problem.variances[t]))
        for k in p.active
            row += 1
            prediction = zero(ComplexF64)
            for d in axes(C,1)
                q = p.neighbor_idx[d,k]
                q == 0 && continue
                response = C[d,k,t]
                prediction += response*s0[q]
                slot = p.symbol_slots[q]
                slot == 0 && continue
                for coordinate in 1:2
                    fullbit = p.bit_indices[coordinate,slot]
                    fullbit == 0 && continue
                    j = map[fullbit]
                    j == 0 && continue
                    push!(rows,row); push!(cols,j)
                    push!(vals,scale*response*(coordinate==1 ? 1.0 : 1.0im)/sqrt(2.0))
                end
            end
            push!(residual,scale*(problem.y[k,t]-prediction))
        end
    end
    B = sparse(rows,cols,vals,row,length(free_indices))
    linear = -2real.(B'*residual)
    gram = real.(B'*B)
    energy_diagonal = diag(gram)
    K = 2gram
    K -= spdiagm(0=>diag(K))
    dropzeros!(K)
    base = physical_value_gradient(problem,C,x0)
    constant = base.value
    regularization = base.terms.anchor+base.terms.smoothness
    (; q=linear, K, constant, B, residual, energy_diagonal, regularization)
end

# Evaluate the same quadratic through its expected squared residual. Expanded
# constant+q'm+m'Km/2 loses precision when a confident word fits a clean frame.
function bit_energy_value(energy,means)
    length(means)==length(energy.q) || throw(DimensionMismatch("bit mean count"))
    all(isfinite,means) && all(abs.(means).<=1) ||
        throw(ArgumentError("finite feasible means required"))
    residual = energy.residual-energy.B*means
    uncertainty = sum(energy.energy_diagonal[i]*(1-means[i])*(1+means[i])
        for i in eachindex(means))
    sum(abs2,residual)+uncertainty+energy.regularization
end

function channel_step(problem,C,x; deadline=Inf)
    old = physical_value_gradient(problem,C,x)
    direction = zero(C)
    for i in eachindex(direction)
        old.curvature_C[i] > 0 &&
            (direction[i] = -old.gradient_C[i]/old.curvature_C[i])
    end
    slope = 2real(dot(old.gradient_C,direction))
    isfinite(slope) && slope <= 0 || error("channel direction is not descent")
    time() >= deadline && return (; accepted=false,status=:time_limit,C,
        before=old.value,after=old.value,step=0.0,backtracks=0,slope)
    iszero(slope) && return (; accepted=true,status=:stationary,C,
        before=old.value,after=old.value,step=0.0,backtracks=0,slope)
    for backtracks in 0:40
        time() >= deadline && return (; accepted=false,status=:time_limit,C,
            before=old.value,after=old.value,step=0.0,backtracks,slope)
        step = 0.5^backtracks
        trial = C+step*direction
        after = physical_value_gradient(problem,trial,x).value
        rounding = 8eps(Float64)*(1+abs(old.value))
        if isfinite(after) && after <= old.value+1e-4*step*slope+rounding
            return (; accepted=true,status=:accepted,C=trial,
                before=old.value,after,step,backtracks,slope)
        end
    end
    (; accepted=false,status=:line_search_failed,C,
       before=old.value,after=old.value,step=0.0,backtracks=40,slope)
end

end
