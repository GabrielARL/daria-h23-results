# Included inside BetheCCCP. The Hessian is the covariance of the bit and
# check sufficient statistics. Only the linear system receives a shift;
# dual_value_gradient! and the outer Bethe objective are unchanged.
mutable struct DualHessianWorkspace
    bit_variances::Vector{Float64}
    bit_sums::Vector{Float64}
    covariances::Vector{Matrix{Float64}}
    preconditioners::Vector{Cholesky{Float64,Matrix{Float64}}}
    shift::Float64
end

function DualHessianWorkspace(graph::BetheGraph)
    covariances = [zeros(length(check), length(check)) for check in graph.checks]
    preconditioners = [cholesky(Matrix{Float64}(I, length(check), length(check)))
                       for check in graph.checks]
    DualHessianWorkspace(zeros(graph.n), zeros(graph.n), covariances,
                         preconditioners, 0.0)
end

function update_dual_hessian!(h::DualHessianWorkspace, w::DualWorkspace,
                              graph::BetheGraph)
    @inbounds for i in 1:graph.n
        # 1-tanh(field)^2 rounds to zero for concentrated probabilities.
        variance = 4exp(w.log_plus[i] + w.log_minus[i])
        diagonal = w.bit_diagonal[i]
        h.bit_variances[i] = diagonal == 0 ? variance : variance/(1+diagonal*variance)
    end
    largest_diagonal = 0.0
    @inbounds for c in eachindex(graph.checks)
        covariance = h.covariances[c]
        fill!(covariance, 0.0)
        patterns = graph.patterns[c]
        first_edge = graph.edge_offsets[c]
        first_p = graph.probability_offsets[c]
        d, states = size(patterns)
        # Centered products avoid subtracting two nearly equal moments.
        for k in 1:states
            probability = w.probabilities[first_p+k-1]
            for j in 1:d
                centered_j = patterns[j,k] - w.check_means[first_edge+j-1]
                weighted_j = probability * centered_j
                for l in 1:j
                    centered_l = patterns[l,k] - w.check_means[first_edge+l-1]
                    covariance[j,l] += weighted_j * centered_l
                end
            end
        end
        for j in 1:d
            for l in 1:(j-1)
                covariance[l,j] = covariance[j,l]
            end
            largest_diagonal = max(largest_diagonal, covariance[j,j] +
                h.bit_variances[graph.edge_bits[first_edge+j-1]])
        end
    end
    h.shift = max(1e-12, 1e-10 * largest_diagonal)
    @inbounds for c in eachindex(graph.checks)
        block = h.preconditioners[c].factors
        copyto!(block, h.covariances[c])
        first_edge = graph.edge_offsets[c]
        for j in axes(block, 1)
            block[j,j] += h.bit_variances[graph.edge_bits[first_edge+j-1]] + h.shift
        end
        factor = cholesky!(Symmetric(block, :L); check=false)
        isposdef(factor) || return false
        h.preconditioners[c] = factor
    end
    true
end

function dual_hessian_product!(result, direction, graph::BetheGraph,
                                h::DualHessianWorkspace; shifted::Bool=false)
    fill!(h.bit_sums, 0.0)
    @inbounds for e in eachindex(direction)
        h.bit_sums[graph.edge_bits[e]] += direction[e]
    end
    @inbounds for e in eachindex(direction)
        i = graph.edge_bits[e]
        result[e] = h.bit_variances[i] * h.bit_sums[i]
        shifted && (result[e] += h.shift * direction[e])
    end
    @inbounds for c in eachindex(graph.checks)
        covariance = h.covariances[c]
        first_edge = graph.edge_offsets[c]
        for j in axes(covariance, 1), l in axes(covariance, 2)
            result[first_edge+j-1] += covariance[j,l] * direction[first_edge+l-1]
        end
    end
    result
end

function apply_dual_preconditioner!(result, residual, graph::BetheGraph,
                                    h::DualHessianWorkspace)
    copyto!(result, residual)
    @inbounds for c in eachindex(graph.checks)
        range = graph.edge_offsets[c]:(graph.edge_offsets[c+1]-1)
        ldiv!(h.preconditioners[c], @view(result[range]))
    end
    result
end

"""Analytical Hessian product of the unchanged convex dual, without shift."""
function dual_hessian_product(lambda, base_field, direction, graph::BetheGraph;
                              bit_diagonal=zeros(graph.n))
    length(lambda) == length(direction) == length(graph.edge_bits) ||
        throw(DimensionMismatch("multiplier or direction length"))
    length(base_field) == graph.n || throw(DimensionMismatch("field length"))
    all(isfinite, lambda) && all(isfinite, base_field) && all(isfinite, direction) ||
        throw(ArgumentError("Hessian arguments must be finite"))
    w = DualWorkspace(graph; bit_diagonal)
    gradient = zeros(length(lambda))
    dual_value_gradient!(gradient, lambda, base_field, graph, w)
    h = DualHessianWorkspace(graph)
    update_dual_hessian!(h, w, graph) || error("Hessian preconditioner failed")
    dual_hessian_product!(similar(gradient), direction, graph, h)
end

function pcg_newton_direction!(direction, gradient, graph, h, residual,
                                preconditioned, search, product; deadline)
    fill!(direction, 0.0)
    @. residual = -gradient
    initial_norm = norm(residual)
    relative_tolerance = min(0.5, sqrt(maximum(abs, gradient)))
    target = relative_tolerance * initial_norm
    apply_dual_preconditioner!(preconditioned, residual, graph, h)
    copyto!(search, preconditioned)
    rz = dot(residual, preconditioned)
    products = 0
    isfinite(rz) && rz > 0 ||
        return (; status=:linear_solve_failed, iterations=0, products,
                  residual_norm=initial_norm, relative_tolerance)
    for iteration in 1:200
        time() >= deadline && return (; status=:time_limit, iterations=iteration-1,
                                       products, residual_norm=norm(residual), relative_tolerance)
        dual_hessian_product!(product, search, graph, h; shifted=true)
        products += 1
        curvature = dot(search, product)
        isfinite(curvature) && curvature > 0 ||
            return (; status=:linear_solve_failed, iterations=iteration-1,
                      products, residual_norm=norm(residual), relative_tolerance)
        step = rz / curvature
        @. direction += step * search
        @. residual -= step * product
        residual_norm = norm(residual)
        if !isfinite(residual_norm)
            return (; status=:linear_solve_failed, iterations=iteration,
                      products, residual_norm, relative_tolerance)
        end
        if residual_norm <= target
            return (; status=:converged, iterations=iteration, products,
                      residual_norm, relative_tolerance)
        end
        apply_dual_preconditioner!(preconditioned, residual, graph, h)
        new_rz = dot(residual, preconditioned)
        isfinite(new_rz) && new_rz > 0 ||
            return (; status=:linear_solve_failed, iterations=iteration,
                      products, residual_norm, relative_tolerance)
        @. search = preconditioned + (new_rz / rz) * search
        rz = new_rz
    end
    (; status=:iteration_limit, iterations=200, products,
       residual_norm=norm(residual), relative_tolerance)
end

function newton_cg_bound!(lambda, base_field, graph, workspace;
                          max_inner, history, gradient_tol, deadline,
                          accept_candidate=nothing, acceptance_gradient_limit=0.0,
                          dual_evaluator=dual_value_gradient!)
    length(lambda) == length(graph.edge_bits) || throw(DimensionMismatch("multiplier length"))
    length(base_field) == graph.n || throw(DimensionMismatch("field length"))
    max_inner >= 0 && history > 0 || throw(ArgumentError("invalid solver budgets"))
    isfinite(gradient_tol) && gradient_tol > 0 && !isnan(deadline) &&
        isfinite(acceptance_gradient_limit) && acceptance_gradient_limit >= 0 ||
        throw(ArgumentError("invalid solver tolerances"))
    dimension = length(lambda)
    grad = zeros(dimension)
    trial_grad = similar(grad)
    trial = similar(lambda)
    direction = similar(lambda)
    residual = similar(grad)
    preconditioned = similar(grad)
    search = similar(grad)
    product = similar(grad)
    hessian = DualHessianWorkspace(graph)
    value = dual_evaluator(grad, lambda, base_field, graph, workspace)
    evaluations = 1
    cg_iterations = 0
    hessian_products = 0
    newton_trace = NamedTuple[]
    result(status, iterations) = (; status, iterations, evaluations,
        gradient_norm=maximum(abs, grad), value, cg_iterations,
        hessian_products, newton_trace)
    (!isfinite(value) || !all(isfinite, grad)) && return result(:nonfinite, 0)
    for iteration in 0:min(max_inner, 80)
        norm_inf = maximum(abs, grad)
        time() >= deadline && return result(:time_limit, iteration)
        norm_inf <= gradient_tol && return result(:converged, iteration)
        if accept_candidate !== nothing && norm_inf <= acceptance_gradient_limit &&
           accept_candidate(workspace)
            return result(time() < deadline ? :sufficient_decrease : :time_limit, iteration)
        end
        iteration == min(max_inner, 80) && return result(:iteration_limit, iteration)
        update_dual_hessian!(hessian, workspace, graph) ||
            return result(:linear_solve_failed, iteration)
        cg = pcg_newton_direction!(direction, grad, graph, hessian, residual,
            preconditioned, search, product; deadline)
        cg_iterations += cg.iterations
        hessian_products += cg.products
        if !(cg.status in (:converged, :iteration_limit))
            push!(newton_trace, (iteration=iteration+1, value=value,
                gradient_norm=norm_inf, shift=hessian.shift, step=0.0,
                cg_iterations=cg.iterations, hessian_products=cg.products,
                linear_residual=cg.residual_norm, linear_tolerance=cg.relative_tolerance,
                cg_status=cg.status, status=cg.status))
            return result(cg.status, iteration)
        end
        slope = dot(grad, direction)
        all(isfinite, direction) && isfinite(slope) && slope < 0 ||
            return result(:linear_solve_failed, iteration)
        step = 1.0
        accepted = false
        trial_value = Inf
        for _ in 1:60
            time() >= deadline && return result(:time_limit, iteration)
            @. trial = lambda + step * direction
            trial_value = dual_evaluator(trial_grad, trial, base_field, graph, workspace)
            evaluations += 1
            rounding = 8eps(Float64) * (1 + abs(value))
            if isfinite(trial_value) && all(isfinite, trial_grad) &&
               trial_value <= value + 1e-4 * step * slope + rounding
                accepted = true
                break
            end
            step *= 0.5
        end
        if !accepted
            dual_evaluator(grad, lambda, base_field, graph, workspace)
            return result(:line_search_failed, iteration)
        end
        copyto!(lambda, trial)
        copyto!(grad, trial_grad)
        value = trial_value
        push!(newton_trace, (iteration=iteration+1, value=value,
            gradient_norm=maximum(abs, grad), shift=hessian.shift, step=step,
            cg_iterations=cg.iterations, hessian_products=cg.products,
            linear_residual=cg.residual_norm, linear_tolerance=cg.relative_tolerance,
            cg_status=cg.status, status=:accepted))
    end
    error("unreachable Newton exit")
end
