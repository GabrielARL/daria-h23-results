module BetheCCCPDualDiagnostic

using LinearAlgebra

export stable_dual_difference, big_dual, frozen_direction_report

function binary_logs(z)
    if z >= 0
        tail = log1p(exp(-2z))
        return (-tail, -2z-tail)
    end
    tail = log1p(exp(2z))
    (2z-tail, -tail)
end

function normalized_logs(scores)
    pivot = argmax(scores)
    largest = scores[pivot]
    tail = sum(exp(scores[k]-largest) for k in eachindex(scores) if k != pivot)
    normalizer = log1p(tail)
    [scores[k]-largest-normalizer for k in eachindex(scores)]
end

# Generalized relative entropy. The linear terms cancel for normalized
# distributions; retaining them per entry avoids cancellation near equality.
function relative_entropy(logp, logq)
    p, q = exp(logp), exp(logq)
    p == 0 && return q
    difference = logp-logq
    if abs(difference) < 1e-3
        # difference + expm1(-difference), through eighth order.
        return p*difference^2*(1/2+difference*(-1/6+difference*(1/24+
            difference*(-1/120+difference*(1/720+difference*(-1/5040+difference/40320))))))
    end
    p*difference + q-p
end

function local_log_probabilities(BC, lambda, base_field, diagonal, graph)
    workspace = BC.DualWorkspace(graph;bit_diagonal=diagonal)
    gradient = zeros(length(lambda))
    value = BC.dual_value_gradient!(gradient,lambda,base_field,graph,workspace)
    bit_logs = Matrix{Float64}(undef,graph.n,2)
    for i in 1:graph.n
        z = (workspace.log_plus[i]-workspace.log_minus[i])/2
        bit_logs[i,1],bit_logs[i,2] = binary_logs(z)
    end
    check_logs = Vector{Vector{Float64}}(undef,length(graph.checks))
    stable_gradient = similar(gradient)
    for c in eachindex(graph.checks)
        patterns = graph.patterns[c]
        first_edge = graph.edge_offsets[c]
        scores = [-sum(lambda[first_edge+j-1]*patterns[j,k] for j in axes(patterns,1))
                  for k in axes(patterns,2)]
        logs = normalized_logs(scores)
        check_logs[c] = logs
        for j in axes(patterns,1)
            i = graph.edge_bits[first_edge+j-1]
            # Subtract small probabilities when both means are positive.
            if workspace.means[i] >= 0 && workspace.check_means[first_edge+j-1] >= 0
                check_minus = sum(exp(logs[k]) for k in eachindex(logs) if patterns[j,k] == -1)
                stable_gradient[first_edge+j-1] = 2*(check_minus-exp(bit_logs[i,2]))
            else
                check_plus = sum(exp(logs[k]) for k in eachindex(logs) if patterns[j,k] == 1)
                stable_gradient[first_edge+j-1] = 2*(exp(bit_logs[i,1])-check_plus)
            end
        end
    end
    (;value,gradient,stable_gradient,workspace,bit_logs,check_logs)
end

function stable_dual_difference(BC,lambda,trial,base_field,diagonal,graph)
    old = local_log_probabilities(BC,lambda,base_field,diagonal,graph)
    new = local_log_probabilities(BC,trial,base_field,diagonal,graph)
    change = trial-lambda
    bit_kl = 0.0
    quadratic_gap = 0.0
    for i in 1:graph.n
        for sign in 1:2
            bit_kl += relative_entropy(old.bit_logs[i,sign],new.bit_logs[i,sign])
        end
        mean_change = if old.workspace.means[i] >= 0 && new.workspace.means[i] >= 0
            2*(exp(old.bit_logs[i,2])-exp(new.bit_logs[i,2]))
        elseif old.workspace.means[i] <= 0 && new.workspace.means[i] <= 0
            2*(exp(new.bit_logs[i,1])-exp(old.bit_logs[i,1]))
        else
            new.workspace.means[i]-old.workspace.means[i]
        end
        quadratic_gap += (diagonal[i]/2)*mean_change^2
    end
    check_kl = sum(relative_entropy(old.check_logs[c][k],new.check_logs[c][k])
                   for c in eachindex(old.check_logs) for k in eachindex(old.check_logs[c]))
    slope = dot(old.gradient,change)
    stable_slope = dot(old.stable_gradient,change)
    gap = bit_kl+quadratic_gap+check_kl
    (;raw_difference=new.value-old.value,bregman_difference=stable_slope+gap,
      raw_gradient_bregman_difference=slope+gap,stable_slope,slope,bit_kl,check_kl,
      quadratic_gap,old_value=old.value,new_value=new.value,
      gradient_error=maximum(abs,old.stable_gradient-old.gradient),
      old_gradient_norm=maximum(abs,old.gradient),new_gradient_norm=maximum(abs,new.gradient),
      old,new)
end

logtwo_cosh_big(z) = abs(z)+log1p(exp(-2abs(z)))

function big_bit_root(field::BigFloat,diagonal::BigFloat)
    diagonal == 0 && return field
    target = abs(field)
    target == 0 && return zero(field)
    lower,upper = max(zero(field),target-diagonal),target
    z = if target >= diagonal
        start = diagonal > 1 ? log(2diagonal)/2 : log1p(2diagonal)/2
        start -= log(max(start,one(start)))/2
        clamp(start,lower,upper)
    else
        atanh(target/diagonal)
    end
    for _ in 1:(precision(field)+32)
        tail_probability = exp(-2z)/(1+exp(-2z))
        tail = diagonal*2tail_probability
        residual = z+(diagonal-target)-tail
        scale = max(one(z),abs(z),abs(diagonal-target),tail)
        abs(residual) <= 8eps(field)*scale && return copysign(z,field)
        residual > 0 ? (upper=z) : (lower=z)
        derivative = 1+diagonal*4exp(-2logtwo_cosh_big(z))
        trial = z-residual/derivative
        trial == z && return copysign(z,field)
        if !(lower < trial < upper)
            trial = lower+(upper-lower)/2
        end
        trial == z && return copysign(z,field)
        z = trial
    end
    error("high-precision bit root did not converge")
end

# Independent arithmetic, with all source Float64 values converted exactly
# before summation. This is a diagnostic evaluator, not a receiver update.
function big_dual(lambda,base_field,diagonal,graph;bits=256)
    setprecision(BigFloat,bits) do
        fields = BigFloat.(base_field)
        multipliers = BigFloat.(lambda)
        for e in eachindex(multipliers)
            fields[graph.edge_bits[e]] += multipliers[e]
        end
        value = zero(BigFloat)
        means = Vector{BigFloat}(undef,graph.n)
        for i in 1:graph.n
            d = BigFloat(diagonal[i])
            z = big_bit_root(fields[i],d)
            means[i] = tanh(z)
            value += logtwo_cosh_big(z)+(d/2)*means[i]^2
        end
        gradient = Vector{BigFloat}(undef,length(lambda))
        for c in eachindex(graph.checks)
            patterns = graph.patterns[c]
            first_edge = graph.edge_offsets[c]
            scores = [-sum(multipliers[first_edge+j-1]*patterns[j,k] for j in axes(patterns,1))
                      for k in axes(patterns,2)]
            logs = normalized_logs(scores)
            largest = maximum(scores)
            value += largest+log(sum(exp(score-largest) for score in scores))
            for j in axes(patterns,1)
                check_mean = sum(patterns[j,k]*exp(logs[k]) for k in eachindex(logs))
                gradient[first_edge+j-1] = means[graph.edge_bits[first_edge+j-1]]-check_mean
            end
        end
        (;value,gradient,fields,means)
    end
end

function summaries(values)
    isempty(values) && return Dict("count"=>0)
    positive = filter(>(0),values)
    Dict("count"=>length(values),"minimum"=>minimum(values),"maximum"=>maximum(values),
         "zeros"=>count(iszero,values),"minimum_positive"=>isempty(positive) ? NaN : minimum(positive))
end

function frozen_direction_report(BC,graph,lambda,base_field,diagonal;
        steps=[1.0,0.5,0.25,0.125,0.0625,0.015625,0.0009765625],
        high_precision_steps=[1.0],precision_bits=256)
    old = local_log_probabilities(BC,lambda,base_field,diagonal,graph)
    hessian = BC.DualHessianWorkspace(graph)
    hessian_ok = BC.update_dual_hessian!(hessian,old.workspace,graph)
    dimension = length(lambda)
    direction,residual,preconditioned,search,product = [zeros(dimension) for _ in 1:5]
    hessian_ok || error("frozen preconditioner is not positive definite")
    cg = BC.pcg_newton_direction!(direction,old.gradient,graph,hessian,residual,
                                  preconditioned,search,product;deadline=Inf)
    BC.dual_hessian_product!(product,direction,graph,hessian;shifted=true)
    true_linear_residual = norm(product+old.gradient)
    curvature = [hessian.covariances[c][j,j] for c in eachindex(graph.checks)
                 for j in eachindex(graph.checks[c])]
    full_diagonal = curvature+hessian.bit_variances[graph.edge_bits]
    worst = sortperm(abs.(old.gradient);rev=true)[1:min(10,dimension)]
    edge_checks = zeros(Int,dimension)
    for c in eachindex(graph.checks)
        edge_checks[graph.edge_offsets[c]:graph.edge_offsets[c+1]-1] .= c
    end
    report = Dict{String,Any}(
        "dual_value"=>old.value,"dual_gradient_norm"=>maximum(abs,old.gradient),
        "stable_gradient_difference"=>maximum(abs,old.gradient-old.stable_gradient),
        "lambda"=>summaries(abs.(lambda)),"fields"=>summaries(abs.(old.workspace.fields)),
        "bit_diagonal"=>summaries(diagonal),"bit_curvature"=>summaries(hessian.bit_variances),
        "check_curvature"=>summaries(curvature),"full_diagonal"=>summaries(full_diagonal),
        "bit_log_minimum"=>min(minimum(old.workspace.log_plus),minimum(old.workspace.log_minus)),
        "check_probability"=>summaries(old.workspace.probabilities),
        "bit_probability"=>summaries(vcat(exp.(old.workspace.log_plus),exp.(old.workspace.log_minus))),
        "hessian_shift"=>hessian.shift,
        "diagonals_below_shift"=>count(<=(hessian.shift),full_diagonal),
        "cg_status"=>string(cg.status),"cg_iterations"=>cg.iterations,
        "cg_recursive_residual"=>cg.residual_norm,"cg_true_residual"=>true_linear_residual,
        "cg_relative_tolerance"=>cg.relative_tolerance,
        "direction_inf_norm"=>maximum(abs,direction),"slope"=>dot(old.gradient,direction),
        "dual_rounding_allowance"=>8eps(Float64)*(1+abs(old.value)),
        "worst_edges"=>[Dict("edge"=>e,"bit"=>graph.edge_bits[e],"check"=>edge_checks[e],
            "bit_degree"=>graph.degrees[graph.edge_bits[e]],"residual"=>old.gradient[e],
            "bit_mean"=>old.workspace.means[graph.edge_bits[e]],
            "check_mean"=>old.workspace.check_means[e],"hessian_diagonal"=>full_diagonal[e]) for e in worst])
    old_big = isempty(high_precision_steps) ? nothing : big_dual(lambda,base_field,diagonal,graph;bits=precision_bits)
    if old_big !== nothing
        report["high_precision_gradient_difference"] = maximum(abs,Float64.(old_big.gradient)-old.gradient)
        report["high_precision_field_difference"] = maximum(abs,Float64.(old_big.fields)-old.workspace.fields)
        report["high_precision_mean_difference"] = maximum(abs,Float64.(old_big.means)-old.workspace.means)
        report["high_precision_dual_value"] = string(old_big.value)
        report["high_precision_bits"] = precision_bits
    end
    trials = Dict{String,Any}[]
    for step in steps
        trial = lambda+step*direction
        difference = stable_dual_difference(BC,lambda,trial,base_field,diagonal,graph)
        predicted = 1e-4*step*report["slope"]
        row = Dict{String,Any}("step"=>step,"raw_difference"=>difference.raw_difference,
            "bregman_difference"=>difference.bregman_difference,
            "raw_gradient_bregman_difference"=>difference.raw_gradient_bregman_difference,
            "bit_kl"=>difference.bit_kl,"check_kl"=>difference.check_kl,
            "quadratic_gap"=>difference.quadratic_gap,
            "new_gradient_norm"=>difference.new_gradient_norm,
            "armijo_prediction"=>predicted,
            "rounding_allowance"=>report["dual_rounding_allowance"],
            "registered_acceptance"=>difference.new_value <= old.value+predicted+report["dual_rounding_allowance"],
            "unchanged_multipliers"=>count(==(0),trial-lambda))
        if step in high_precision_steps
            new_big = big_dual(trial,base_field,diagonal,graph;bits=precision_bits)
            big_difference = new_big.value-old_big.value
            row["high_precision_difference"] = Float64(big_difference)
            row["high_precision_difference_text"] = string(big_difference)
            row["high_precision_new_gradient_norm"] = Float64(maximum(abs,new_big.gradient))
            row["high_precision_gradient_difference"] = maximum(abs,Float64.(new_big.gradient)-difference.new.gradient)
        end
        push!(trials,row)
    end
    report["trials"] = trials
    (;report,direction,cg)
end

end # module
