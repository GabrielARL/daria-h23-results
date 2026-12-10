# Single-carrier geometry for the upstream IRIS soft-information channel fit.
# Each block keeps all valid time-varying FIR coefficients free. Decoder
# information for a target's fold is absent from that fold's channel fit.

struct IrisSoftSymbols
    mean::Vector{ComplexF64}
    uncertainty::Vector{Float64}
    source::BitVector
    pilot::BitVector
end

function IrisSoftSymbols(observation::Observation)
    n = observation.plan.data_symbols_per_block
    [IrisSoftSymbols(zeros(ComplexF64, n), ones(n), trues(n), falses(n))
     for _ in 1:observation.plan.config.blocks]
end

function iris_soft_symbols!(softs::AbstractVector{IrisSoftSymbols},
                            observation::Observation, llr::AbstractVector{<:Real})
    plan = observation.plan
    length(llr) == plan.code.n || throw(DimensionMismatch("one LLR per coded bit is required"))
    all(isfinite, llr) || throw(ArgumentError("finite decoder information is required"))
    length(softs) == plan.config.blocks || throw(DimensionMismatch("one soft-symbol vector per block is required"))
    n = plan.data_symbols_per_block
    pilots = plan.config.pilot_symbols
    for block in eachindex(softs)
        soft = softs[block]
        length(soft.mean) == length(soft.uncertainty) == length(soft.source) ==
            length(soft.pilot) == n || throw(DimensionMismatch("soft symbols must cover the transmitted block"))
        ids = plan.bit_indices[block]
        for q in 1:pilots
            soft.mean[q] = plan.pilot_symbols[block][q]
            soft.uncertainty[q] = 0.0
            soft.source[q] = true
            soft.pilot[q] = true
        end
        for q in pilots+1:n
            mi = tanh(Float64(llr[ids[1, q]]) / 2)
            mq = tanh(Float64(llr[ids[2, q]]) / 2)
            soft.mean[q] = ComplexF64(mi, mq) / sqrt(2)
            soft.uncertainty[q] = clamp(1.0 - abs2(soft.mean[q]), 0.0, 1.0)
            soft.source[q] = true
            soft.pilot[q] = false
        end
    end
    softs
end

iris_soft_symbols(observation::Observation, llr::AbstractVector{<:Real}) =
    iris_soft_symbols!(IrisSoftSymbols(observation), observation, llr)

mutable struct IrisFitWorkspace
    current::Matrix{ComplexF64}
    trial::Matrix{ComplexF64}
    gradient::Matrix{ComplexF64}
    trial_gradient::Matrix{ComplexF64}
    curvature::Matrix{Float64}
    direction::Matrix{ComplexF64}
    effective::IrisSoftSymbols
end

struct IrisKernelWorkspace{O}
    observation::O
    data_fold::Vector{Int}
    fits::Vector{IrisFitWorkspace}
    assigned::BitVector
end

function IrisKernelWorkspace(observation::Observation;prepare_fits::Bool=true)
    plan = observation.plan
    n = plan.data_symbols_per_block
    folds = [q <= plan.config.pilot_symbols ? 0 : mod(q - 1, 3) + 1 for q in 1:n]
    kernel=IrisKernelWorkspace(observation, folds, IrisFitWorkspace[], falses(plan.code.n))
    prepare_fits && _iris_prepare_fits!(kernel)
    kernel
end

function _iris_prepare_fits!(kernel::IrisKernelWorkspace)
    isempty(kernel.fits) || return kernel
    observation=kernel.observation
    plan=observation.plan
    shape=(plan.config.taps,plan.observations_per_block)
    softs=IrisSoftSymbols(observation)
    sizehint!(kernel.fits,plan.config.blocks)
    for block in 1:plan.config.blocks
        push!(kernel.fits,IrisFitWorkspace(zeros(ComplexF64,shape),zeros(ComplexF64,shape),
            zeros(ComplexF64,shape),zeros(ComplexF64,shape),zeros(shape),
            zeros(ComplexF64,shape),softs[block]))
    end
    kernel
end

function iris_initial_responses(observation::Observation)
    [[copy(@view observation.problem.C0[:, :, block]) for _ in 1:3]
     for block in 1:observation.plan.config.blocks]
end

function _iris_effective_soft!(kernel::IrisKernelWorkspace, block::Int,
                               soft::IrisSoftSymbols, cap::Real, held_fold)
    plan = kernel.observation.plan
    n = plan.data_symbols_per_block
    length(soft.mean) == length(soft.uncertainty) == length(soft.source) ==
        length(soft.pilot) == n || throw(DimensionMismatch("soft symbols must cover the transmitted block"))
    isfinite(cap) && cap >= 0 || throw(ArgumentError("data_weight_cap must be finite and nonnegative"))
    held_fold === nothing || 1 <= Int(held_fold) <= 3 || throw(ArgumentError("held_fold must be in 1:3"))
    all(isfinite, soft.mean) && all(isfinite, soft.uncertainty) ||
        throw(ArgumentError("soft means and uncertainties must be finite"))
    effective = kernel.fits[block].effective
    copyto!(effective.mean, soft.mean)
    copyto!(effective.source, soft.source)
    copyto!(effective.pilot, soft.pilot)
    for q in 1:n
        effective.uncertainty[q] = clamp(soft.uncertainty[q], 0.0, 1.0)
    end
    pilots = plan.config.pilot_symbols
    for q in 1:pilots
        effective.mean[q] = plan.pilot_symbols[block][q]
        effective.uncertainty[q] = 0.0
        effective.source[q] = true
        effective.pilot[q] = true
    end
    for q in pilots+1:n
        effective.pilot[q] && continue
        effective.source[q] = true
        if held_fold !== nothing && kernel.data_fold[q] == Int(held_fold)
            effective.mean[q] = 0.0 + 0.0im
            effective.uncertainty[q] = 1.0
        end
    end
    variance = kernel.observation.problem.variances[block]
    pilot_information = 0.0
    data_information = 0.0
    useful_data = 0
    for q in 1:n
        effective.source[q] || continue
        information = abs2(effective.mean[q]) / variance
        if effective.pilot[q]
            pilot_information += information
        else
            data_information += information
            information > 0 && (useful_data += 1)
        end
    end
    data_scale = data_information > 0 && pilot_information > 0 ?
        min(1.0, Float64(cap) * pilot_information / data_information) : 0.0
    amplitude_scale = sqrt(data_scale)
    for q in pilots+1:n
        effective.pilot[q] && continue
        effective.mean[q] *= amplitude_scale
        effective.uncertainty[q] = clamp(1.0 - abs2(effective.mean[q]), 0.0, 1.0)
    end
    useful_data = data_scale > 0 ? useful_data : 0
    maximum_data_ratio = pilot_information > 0 ?
        data_scale * data_information / pilot_information : 0.0
    (; mean=effective.mean, uncertainty=effective.uncertainty,
       source=effective.source, pilot=effective.pilot, data_scale, useful_data,
       maximum_data_ratio, held_fold=held_fold === nothing ? nothing : Int(held_fold))
end

# The complex gradient uses the upstream convention: dF(C)[D] =
# 2real(dot(gradient, D)). Curvature is its diagonal scaling, not a full Hessian.
function _iris_objective_gradient!(gradient, curvature,
                                   kernel::IrisKernelWorkspace, block::Int, C,
                                   effective, anchor_weight::Float64,
                                   smoothness_weight::Float64)
    _iris_objective_gradient!(gradient, curvature, kernel, block, C, effective,
        anchor_weight, smoothness_weight, Val(true))
end

# The diagonal scaling depends on the soft-symbol moments and observation
# geometry, so the line search can retain its first evaluation. Keeping this
# as a type parameter removes its writes from all later gradient evaluations.
function _iris_objective_gradient!(gradient, curvature,
                                   kernel::IrisKernelWorkspace, block::Int, C,
                                   effective, anchor_weight::Float64,
                                   smoothness_weight::Float64,
                                   ::Val{ComputeCurvature}) where {ComputeCurvature}
    problem = kernel.observation.problem
    geometry = problem.locals[block]
    C0 = @view problem.C0[:, :, block]
    fill!(gradient, 0)
    ComputeCurvature && fill!(curvature, 0)
    physical = 0.0
    anchor = 0.0
    smoothness = 0.0
    weight = inv(problem.variances[block])
    @inbounds for k in geometry.active
        prediction = 0.0 + 0.0im
        for d in axes(C, 1)
            q = geometry.neighbor_idx[d, k]
            q == 0 && continue
            prediction += C[d, k] * effective.mean[q]
        end
        residual = prediction - problem.y[k, block]
        expected_variance = 0.0
        for d in axes(C, 1)
            q = geometry.neighbor_idx[d, k]
            q == 0 && continue
            coefficient = C[d, k]
            uncertainty = effective.uncertainty[q]
            expected_variance += abs2(coefficient) * uncertainty
            gradient[d, k] += weight *
                (residual * conj(effective.mean[q]) + coefficient * uncertainty)
            if ComputeCurvature
                curvature[d, k] += weight * (abs2(effective.mean[q]) + uncertainty)
            end
            delta = coefficient - C0[d, k]
            anchor += weight * anchor_weight * abs2(delta)
            gradient[d, k] += weight * anchor_weight * delta
            if ComputeCurvature
                curvature[d, k] += weight * anchor_weight
            end
        end
        physical += weight * (abs2(residual) + expected_variance)
    end
    @inbounds for (left, right) in geometry.smooth_edges, d in axes(C, 1)
        geometry.neighbor_idx[d, left] > 0 && geometry.neighbor_idx[d, right] > 0 || continue
        correction_left = C[d, left] - C0[d, left]
        correction_right = C[d, right] - C0[d, right]
        delta = correction_right - correction_left
        smooth_weight = smoothness_weight * 0.5 * (weight + weight)
        smoothness += smooth_weight * abs2(delta)
        gradient[d, right] += smooth_weight * delta
        gradient[d, left] -= smooth_weight * delta
        if ComputeCurvature
            curvature[d, right] += smooth_weight
            curvature[d, left] += smooth_weight
        end
    end
    terms = (; physical, anchor, smoothness)
    (; loss=sum(values(terms)), terms)
end

function iris_objective_gradient(observation::Observation, block::Integer, C,
                                 soft::IrisSoftSymbols;
                                 data_weight_cap::Real=1.0, held_fold=nothing,
                                 anchor_weight::Real=4.0,
                                 smoothness_weight::Real=0.2)
    1 <= block <= observation.plan.config.blocks || throw(BoundsError())
    size(C) == size(observation.problem.C0)[1:2] || throw(DimensionMismatch("the fitted response has the wrong shape"))
    all(isfinite, C) || throw(ArgumentError("the fitted response must be finite"))
    isfinite(anchor_weight) && anchor_weight >= 0 || throw(ArgumentError("anchor_weight must be finite and nonnegative"))
    isfinite(smoothness_weight) && smoothness_weight >= 0 || throw(ArgumentError("smoothness_weight must be finite and nonnegative"))
    kernel = IrisKernelWorkspace(observation)
    effective = _iris_effective_soft!(kernel, Int(block), soft, data_weight_cap, held_fold)
    work = kernel.fits[block]
    result = _iris_objective_gradient!(work.gradient, work.curvature, kernel,
        Int(block), C, effective, Float64(anchor_weight), Float64(smoothness_weight))
    (; result..., gradient=work.gradient, curvature=work.curvature, effective_soft=effective)
end

function _iris_fit!(kernel::IrisKernelWorkspace, block::Int, initial_C,
                    soft::IrisSoftSymbols, cap::Real, held_fold, parameters)
    problem = kernel.observation.problem
    geometry = problem.locals[block]
    work = kernel.fits[block]
    size(initial_C) == size(work.current) || throw(DimensionMismatch("the initial response has the wrong shape"))
    all(isfinite, initial_C) || throw(ArgumentError("the initial response must be finite"))
    effective = _iris_effective_soft!(kernel, block, soft, cap, held_fold)
    copyto!(work.current, initial_C)
    @inbounds for k in axes(work.current, 2), d in axes(work.current, 1)
        geometry.neighbor_idx[d, k] == 0 && (work.current[d, k] = 0.0 + 0.0im)
    end
    # Preserve an independent starting response for damping and history.
    initial = copy(work.current)
    current = _iris_objective_gradient!(work.gradient, work.curvature, kernel,
        block, work.current, effective, parameters.anchor_weight,
        parameters.smoothness_weight)
    objective_history = Float64[current.loss]
    step_sizes = Float64[]
    directional_derivatives = Float64[]
    sizehint!(objective_history, parameters.channel_steps + 1)
    sizehint!(step_sizes, parameters.channel_steps)
    sizehint!(directional_derivatives, parameters.channel_steps)
    status = :steps_completed
    fill!(work.direction, 0)
    for _ in 1:parameters.channel_steps
        @inbounds for k in geometry.active, d in axes(work.current, 1)
            geometry.neighbor_idx[d, k] == 0 && continue
            work.direction[d, k] = -work.gradient[d, k] /
                max(work.curvature[d, k], eps(Float64))
        end
        derivative = 2real(dot(work.gradient, work.direction))
        if !isfinite(derivative) || derivative >= -eps(Float64)
            status = :stationary
            break
        end
        accepted = false
        for backtrack in 0:parameters.maximum_backtracks
            step = parameters.channel_step_size * 0.5^backtrack
            for i in eachindex(work.trial, work.current, work.direction)
                work.trial[i] = work.current[i] + step * work.direction[i]
            end
            trial = _iris_objective_gradient!(work.trial_gradient, work.curvature,
                kernel, block, work.trial, effective, parameters.anchor_weight,
                parameters.smoothness_weight, Val(false))
            if isfinite(trial.loss) && trial.loss < current.loss
                push!(directional_derivatives, derivative)
                push!(step_sizes, step)
                work.current, work.trial = work.trial, work.current
                work.gradient, work.trial_gradient = work.trial_gradient, work.gradient
                current = trial
                push!(objective_history, current.loss)
                accepted = true
                break
            end
        end
        if !accepted
            status = :line_search_stalled
            break
        end
    end
    response = similar(initial)
    for i in eachindex(response, initial, work.current)
        response[i] = initial[i] + parameters.channel_damping * (work.current[i] - initial[i])
        work.direction[i] = response[i] - initial[i]
    end
    final = _iris_objective_gradient!(work.trial_gradient, work.curvature, kernel,
        block, response, effective, parameters.anchor_weight,
        parameters.smoothness_weight, Val(false))
    change = isempty(geometry.active) ? 0.0 :
        norm(work.direction) / sqrt(length(geometry.active) * size(response, 1))
    trace = (; held_fold=held_fold === nothing ? nothing : Int(held_fold),
        initial_objective=first(objective_history), fitted_objective=current.loss,
        final_objective=final.loss, objective_history, step_sizes,
        directional_derivatives, accepted_steps=length(step_sizes),
        steps_requested=parameters.channel_steps, status, response_change=change,
        data_scale=effective.data_scale, useful_data=effective.useful_data,
        maximum_data_ratio=effective.maximum_data_ratio)
    # Effective-soft storage is workspace-owned and is deliberately not exposed
    # from this internal fit: the next held-out fold reuses it.
    (; response, trace)
end

function iris_crossfit!(kernel::IrisKernelWorkspace, initial_responses, softs;
                        data_weight_cap::Real, parameters)
    parameters.folds == 3 || throw(ArgumentError("IRIS requires three held-out folds"))
    blocks = kernel.observation.plan.config.blocks
    length(initial_responses) == length(softs) == blocks ||
        throw(DimensionMismatch("one response group and soft-symbol vector per block is required"))
    responses = Vector{Vector{Matrix{ComplexF64}}}(undef, blocks)
    traces = Vector{Vector{NamedTuple}}(undef, blocks)
    squared_change = 0.0
    useful_data = 0
    maximum_data_ratio = 0.0
    for block in 1:blocks
        length(initial_responses[block]) == 3 || throw(DimensionMismatch("one initial response per fold is required"))
        responses[block] = Vector{Matrix{ComplexF64}}(undef, 3)
        traces[block] = Vector{NamedTuple}(undef, 3)
        block_squared_change = 0.0
        for fold in 1:3
            fitted = _iris_fit!(kernel, block, initial_responses[block][fold],
                softs[block], data_weight_cap, fold, parameters)
            responses[block][fold] = fitted.response
            traces[block][fold] = fitted.trace
            useful_data += fitted.trace.useful_data
            maximum_data_ratio = max(maximum_data_ratio, fitted.trace.maximum_data_ratio)
            block_squared_change += fitted.trace.response_change^2
        end
        block_change = sqrt(block_squared_change / 3)
        squared_change += block_change^2
    end
    (; responses, traces, change=sqrt(squared_change / blocks), useful_data,
       maximum_data_ratio)
end

function _iris_channel_metrics_block!(metrics, assigned, responses, soft,
                                      neighbor_idx, ids, folds, received,
                                      variance0, block, n, taps)
    # Validation stays outside this hot loop. Small fixed tap tuples for the
    # usual FIR shapes allow Julia to specialize both
    # delay loops without changing their summation order.
    @inbounds for q in 1:n
        fold = folds[q]
        fold == 0 && (fold = 1)
        1 <= fold <= length(responses) || throw(BoundsError(responses, fold))
        C = responses[fold]
        sufficient = 0.0 + 0.0im
        for target in taps
            k = q + target - 1
            coefficient = C[target, k]
            iszero(coefficient) && continue
            residual = received[k, block]
            variance = variance0
            for d in taps
                neighbor = neighbor_idx[d, k]
                (neighbor == 0 || neighbor == q) && continue
                interference = C[d, k]
                residual -= interference * soft.mean[neighbor]
                variance += abs2(interference) * clamp(soft.uncertainty[neighbor], 0.0, 1.0)
            end
            variance = max(variance, floatmin(Float64))
            sufficient += conj(coefficient) * residual / variance
        end
        value = -2sqrt(2.0) * sufficient
        for coordinate in 1:2
            bit = ids[coordinate, q]
            1 <= bit <= length(metrics) && !assigned[bit] ||
                throw(ArgumentError("symbol mapping must assign each coded bit exactly once"))
            metrics[bit] = clamp(coordinate == 1 ? real(value) : imag(value), -20.0, 20.0)
            assigned[bit] = true
        end
    end
    metrics
end

function _iris_channel_metrics_block!(metrics, assigned, responses, soft,
                                      neighbor_idx, ids, folds, received,
                                      variance0, block, n, taps::Int)
    if taps == 1
        _iris_channel_metrics_block!(metrics, assigned, responses, soft,
            neighbor_idx, ids, folds, received, variance0, block, n, (1,))
    elseif taps == 3
        _iris_channel_metrics_block!(metrics, assigned, responses, soft,
            neighbor_idx, ids, folds, received, variance0, block, n, (1, 2, 3))
    elseif taps == 5
        _iris_channel_metrics_block!(metrics, assigned, responses, soft,
            neighbor_idx, ids, folds, received, variance0, block, n, (1, 2, 3, 4, 5))
    else
        _iris_channel_metrics_block!(metrics, assigned, responses, soft,
            neighbor_idx, ids, folds, received, variance0, block, n, 1:taps)
    end
end

function iris_channel_metrics!(metrics::AbstractVector{Float64},
                              kernel::IrisKernelWorkspace, responses, softs)
    observation = kernel.observation
    plan = observation.plan
    problem = observation.problem
    length(metrics) == plan.code.n || throw(DimensionMismatch("one metric per coded bit is required"))
    length(responses) == length(softs) == plan.config.blocks ||
        throw(DimensionMismatch("one response group and soft-symbol vector per block is required"))
    fill!(kernel.assigned, false)
    for block in 1:plan.config.blocks
        length(responses[block]) == 3 || throw(DimensionMismatch("one response per fold is required"))
        soft = softs[block]
        length(soft.mean) == length(soft.uncertainty) == plan.data_symbols_per_block ||
            throw(DimensionMismatch("the interference soft symbols have the wrong length"))
        all(isfinite, soft.mean) && all(isfinite, soft.uncertainty) ||
            throw(ArgumentError("the interference soft symbols must be finite"))
        for C in responses[block]
            size(C) == (plan.config.taps, plan.observations_per_block) || throw(DimensionMismatch("a fold response has the wrong shape"))
            all(isfinite, C) || throw(ArgumentError("the fitted response must be finite"))
        end
        geometry = problem.locals[block]
        ids = plan.bit_indices[block]
        _iris_channel_metrics_block!(metrics, kernel.assigned, responses[block], soft,
            geometry.neighbor_idx, ids, kernel.data_fold, problem.y,
            problem.variances[block], block, plan.data_symbols_per_block,
            plan.config.taps)
    end
    all(kernel.assigned) || throw(ArgumentError("symbol mapping omitted coded bits"))
    all(isfinite, metrics) || throw(ArgumentError("IRIS channel metrics must be finite"))
    metrics
end
