module TrainedParityADMM

using LinearAlgebra

export ParityPlan, RawSchedule, Schedule, ForwardTape,
       prepare_plan, raw_schedule, initial_raw_schedule, materialize_schedule,
       project_even!, projection_vjp!, parity_polytope_contains,
       forward_step, forward, terminal_loss_gradient, loss_and_gradient,
       hard_terminal, syndrome_weight, consensus_residuals

const PARAMETER_EPS = 1.0e-10

"""Flat Tanner-graph indexing for degree-six checks and degree-three bits."""
struct ParityPlan
    nbits::Int
    nchecks::Int
    edge_count::Int
    check_offsets::Vector{Int}
    edge_bits::Vector{Int}
    variable_offsets::Vector{Int}
    variable_edges::Vector{Int}
    variable_degrees::Vector{Int}
end

"""Unconstrained learned parameters. Use `raw_schedule` to construct one."""
struct RawSchedule
    raw_rho::Vector{Float64}
    raw_gamma::Vector{Float64}
    raw_tau::Float64
end

"""Materialized, constrained ADMM parameters."""
struct Schedule
    rho::Vector{Float64}
    gamma::Vector{Float64}
    tau::Float64
    alpha::Float64
end

"""Complete scientific state required by the manual reverse pass."""
struct ForwardTape
    b::Matrix{Float64}
    z::Matrix{Float64}
    multipliers::Matrix{Float64}
end

"""
    prepare_plan(check_vars, nbits)

Build the flat `(3,6)` Tanner-graph plan used by the registered receiver.
Edges are ordered check by check, in the order supplied by `check_vars`.
"""
function prepare_plan(check_vars, nbits::Integer)
    n = Int(nbits)
    n > 0 || throw(ArgumentError("codeword length must be positive"))
    checks = [Int.(collect(check)) for check in check_vars]
    !isempty(checks) || throw(ArgumentError("at least one parity check is required"))

    edge_bits = Int[]
    check_offsets = Vector{Int}(undef, length(checks) + 1)
    check_offsets[1] = 1
    for (check_index, check) in enumerate(checks)
        length(check) == 6 || throw(ArgumentError(
            "registered projector requires degree-six parity checks"))
        length(unique(check)) == 6 || throw(ArgumentError(
            "a parity check contains a repeated variable"))
        for bit in check
            1 <= bit <= n || throw(ArgumentError(
                "parity variable lies outside the codeword"))
            push!(edge_bits, bit)
        end
        check_offsets[check_index + 1] = length(edge_bits) + 1
    end

    variable_degrees = zeros(Int, n)
    for bit in edge_bits
        variable_degrees[bit] += 1
    end
    all(==(3), variable_degrees) || throw(ArgumentError(
        "registered schedule parameterization requires degree-three variables"))

    variable_offsets = Vector{Int}(undef, n + 1)
    variable_offsets[1] = 1
    for bit in 1:n
        variable_offsets[bit + 1] = variable_offsets[bit] + variable_degrees[bit]
    end
    variable_edges = Vector{Int}(undef, length(edge_bits))
    next_slot = copy(variable_offsets[1:n])
    for (edge, bit) in enumerate(edge_bits)
        variable_edges[next_slot[bit]] = edge
        next_slot[bit] += 1
    end

    ParityPlan(n, length(checks), length(edge_bits), check_offsets, edge_bits,
               variable_offsets, variable_edges, variable_degrees)
end

@inline function _softplus(value::Float64)
    value > 30.0 ? value : log1p(exp(value))
end

@inline function _inverse_softplus(value::Float64)
    value > 30.0 ? value : log(expm1(value))
end

@inline function _sigmoid(value::Float64)
    if value >= 0.0
        inverse = exp(-value)
        return 1.0 / (1.0 + inverse)
    end
    exponential = exp(value)
    exponential / (1.0 + exponential)
end

"""Construct a validated unconstrained schedule from stored raw values."""
function raw_schedule(raw_rho::AbstractVector{<:Real},
                      raw_gamma::AbstractVector{<:Real}, raw_tau::Real)
    length(raw_rho) == length(raw_gamma) || throw(DimensionMismatch(
        "rho and gamma schedules must have the same depth"))
    !isempty(raw_rho) || throw(ArgumentError("schedule depth must be positive"))
    rho_values = Float64.(raw_rho)
    gamma_values = Float64.(raw_gamma)
    tau_value = Float64(raw_tau)
    all(isfinite, rho_values) && all(isfinite, gamma_values) && isfinite(tau_value) ||
        throw(ArgumentError("raw schedule values must be finite"))
    RawSchedule(rho_values, gamma_values, tau_value)
end

"""Create the registered constant initialization in unconstrained coordinates."""
function initial_raw_schedule(depth::Integer=100; rho::Real=3.0,
                              gamma::Real=1.0, tau::Real=1.0,
                              alpha::Real=0.8)
    updates = Int(depth)
    updates > 0 || throw(ArgumentError("schedule depth must be positive"))
    alpha_value = Float64(alpha)
    isfinite(alpha_value) && alpha_value >= 0.0 ||
        throw(ArgumentError("alpha must be finite and nonnegative"))
    rho_floor = 2.0 * alpha_value / 3.0
    rho_value = Float64(rho)
    gamma_value = Float64(gamma)
    tau_value = Float64(tau)
    rho_value > rho_floor + PARAMETER_EPS || throw(ArgumentError(
        "rho must exceed 2alpha/3"))
    PARAMETER_EPS < gamma_value < 2.0 - PARAMETER_EPS || throw(ArgumentError(
        "gamma must lie strictly between zero and two"))
    tau_value > PARAMETER_EPS || throw(ArgumentError("tau must be positive"))

    raw_rho_value = _inverse_softplus(rho_value - rho_floor - PARAMETER_EPS)
    gamma_probability = (gamma_value / 2.0 - PARAMETER_EPS) /
                        (1.0 - 2.0 * PARAMETER_EPS)
    raw_gamma_value = log(gamma_probability / (1.0 - gamma_probability))
    raw_tau_value = _inverse_softplus(tau_value - PARAMETER_EPS)
    raw_schedule(fill(raw_rho_value, updates),
                 fill(raw_gamma_value, updates), raw_tau_value)
end

"""Map raw parameters to `rho>2alpha/3`, `0<gamma<2`, and `tau>0`."""
function materialize_schedule(raw::RawSchedule; alpha::Real=0.8)
    alpha_value = Float64(alpha)
    isfinite(alpha_value) && alpha_value >= 0.0 ||
        throw(ArgumentError("alpha must be finite and nonnegative"))
    rho_floor = 2.0 * alpha_value / 3.0
    rho = similar(raw.raw_rho)
    gamma = similar(raw.raw_gamma)
    @inbounds for update in eachindex(rho)
        rho[update] = rho_floor + PARAMETER_EPS + _softplus(raw.raw_rho[update])
        probability = _sigmoid(raw.raw_gamma[update])
        gamma[update] = 2.0 * (PARAMETER_EPS +
                                      (1.0 - 2.0 * PARAMETER_EPS) * probability)
    end
    tau = PARAMETER_EPS + _softplus(raw.raw_tau)
    Schedule(rho, gamma, tau, alpha_value)
end

@inline function _validate_projection_workspace(out::AbstractVector{Float64},
                                                input::AbstractVector{Float64},
                                                signs::AbstractVector{Int8})
    length(input) == 6 == length(out) == length(signs) ||
        throw(DimensionMismatch("degree-six projection workspace required"))
    all(isfinite, input) || throw(ArgumentError("finite projection input required"))
    nothing
end

# This is the finite active-set degree-six projector retained by
# R3-PARITY-ADMM-SPEED-S2-001, copied here so the differentiated receiver has
# no dependency on an archived run directory.
@inline function _violated_even_facet!(out::AbstractVector{Float64},
                                       input::AbstractVector{Float64},
                                       signs::AbstractVector{Int8})
    positive = 0
    closest = 1
    closest_distance = Inf
    @inbounds for bit in 1:6
        value = clamp(input[bit], 0.0, 1.0)
        out[bit] = value
        signs[bit] = value > 0.5 ? Int8(1) : Int8(-1)
        positive += signs[bit] == 1
        distance = abs(value - 0.5)
        if distance < closest_distance
            closest_distance = distance
            closest = bit
        end
    end
    if iseven(positive)
        signs[closest] = -signs[closest]
        positive += signs[closest] == 1 ? 1 : -1
    end
    bound = positive - 1
    violation = -Float64(bound)
    @inbounds for bit in 1:6
        violation += signs[bit] * out[bit]
    end
    bound, violation
end

@inline function _facet_residual(input::AbstractVector{Float64},
                                 signs::AbstractVector{Int8}, bound::Int,
                                 multiplier::Float64)
    residual = -Float64(bound)
    @inbounds for bit in 1:6
        sign = signs[bit]
        residual += sign * clamp(input[bit] - multiplier * sign, 0.0, 1.0)
    end
    residual
end

@inline function _right_active_count(input::AbstractVector{Float64},
                                     signs::AbstractVector{Int8},
                                     multiplier::Float64)
    active = 0
    @inbounds for bit in 1:6
        sign = signs[bit]
        shifted = input[bit] - multiplier * sign
        active += sign == 1 ? (0.0 < shifted <= 1.0) :
                              (0.0 <= shifted < 1.0)
    end
    active
end

@inline function _projection_breakpoint(input::AbstractVector{Float64},
                                        signs::AbstractVector{Int8}, event::Int)
    bit = (event + 1) >>> 1
    first = isodd(event)
    @inbounds if signs[bit] == 1
        first ? input[bit] - 1.0 : input[bit]
    else
        first ? -input[bit] : 1.0 - input[bit]
    end
end

function _project_even_bisection!(out::AbstractVector{Float64},
                                  input::AbstractVector{Float64},
                                  signs::AbstractVector{Int8})
    bound, violation = _violated_even_facet!(out, input, signs)
    violation <= 0.0 && return out
    low = 0.0
    high = maximum(abs, input) + 1.0
    for _ in 1:52
        multiplier = (low + high) / 2.0
        residual = _facet_residual(input, signs, bound, multiplier)
        if residual > 0.0
            low = multiplier
        else
            high = multiplier
        end
    end
    multiplier = (low + high) / 2.0
    @inbounds for bit in 1:6
        out[bit] = clamp(input[bit] - multiplier * signs[bit], 0.0, 1.0)
    end
    out
end

function _project_even_degree6!(out::AbstractVector{Float64},
                                input::AbstractVector{Float64},
                                signs::AbstractVector{Int8})
    bound, violation = _violated_even_facet!(out, input, signs)
    violation <= 0.0 && return out

    multiplier = 0.0
    solved = false
    for _ in 1:13
        residual = _facet_residual(input, signs, bound, multiplier)
        if residual <= 0.0
            solved = true
            break
        end
        next_breakpoint = Inf
        @inbounds for event in 1:12
            breakpoint = _projection_breakpoint(input, signs, event)
            if multiplier < breakpoint < next_breakpoint
                next_breakpoint = breakpoint
            end
        end
        active = _right_active_count(input, signs, multiplier)
        if active > 0
            root = multiplier + residual / active
            if root <= next_breakpoint
                multiplier = root
                solved = true
                break
            end
        end
        isfinite(next_breakpoint) || break
        multiplier = next_breakpoint
    end

    scale = max(1.0, abs(multiplier), maximum(abs, input))
    tolerance = 128.0 * eps(Float64) * scale
    residual = _facet_residual(input, signs, bound, multiplier)
    if !solved || !isfinite(multiplier) || multiplier < 0.0 ||
       !isfinite(residual) || abs(residual) > tolerance
        return _project_even_bisection!(out, input, signs)
    end
    @inbounds for bit in 1:6
        out[bit] = clamp(input[bit] - multiplier * signs[bit], 0.0, 1.0)
    end
    out
end

"""Exact Euclidean projection onto the degree-six even-parity polytope."""
function project_even!(out::AbstractVector{Float64},
                       input::AbstractVector{Float64})
    signs = Vector{Int8}(undef, 6)
    _validate_projection_workspace(out, input, signs)
    _project_even_degree6!(out, input, signs)
end

"""
    projection_vjp!(input_adjoint, input, output_adjoint)

Apply the exact local vector-Jacobian product of the active affine projection
face. At nondifferentiable boundaries the deterministic active branch is used;
the registered derivative test stays on stable faces.
"""
function projection_vjp!(input_adjoint::AbstractVector{Float64},
                         input::AbstractVector{Float64},
                         output_adjoint::AbstractVector{Float64})
    signs = Vector{Int8}(undef, 6)
    projected = Vector{Float64}(undef, 6)
    _validate_projection_workspace(projected, input, signs)
    length(input_adjoint) == 6 == length(output_adjoint) ||
        throw(DimensionMismatch("degree-six projection adjoints required"))
    all(isfinite, output_adjoint) ||
        throw(ArgumentError("finite projection adjoint required"))
    _projection_vjp_degree6!(input_adjoint, input, output_adjoint,
                             projected, signs)
end

function _projection_vjp_degree6!(input_adjoint::AbstractVector{Float64},
                                  input::AbstractVector{Float64},
                                  output_adjoint::AbstractVector{Float64},
                                  projected::AbstractVector{Float64},
                                  signs::AbstractVector{Int8})
    _, violation = _violated_even_facet!(projected, input, signs)
    fill!(input_adjoint, 0.0)
    if violation <= 0.0
        @inbounds for bit in 1:6
            if 0.0 < input[bit] < 1.0
                input_adjoint[bit] = output_adjoint[bit]
            end
        end
        return input_adjoint
    end

    _project_even_degree6!(projected, input, signs)
    signed_sum = 0.0
    free_count = 0
    @inbounds for bit in 1:6
        if 0.0 < projected[bit] < 1.0
            signed_sum += signs[bit] * output_adjoint[bit]
            free_count += 1
        end
    end
    free_count == 0 && return input_adjoint
    correction = signed_sum / free_count
    @inbounds for bit in 1:6
        if 0.0 < projected[bit] < 1.0
            input_adjoint[bit] = output_adjoint[bit] - signs[bit] * correction
        end
    end
    input_adjoint
end

"""Check all odd-set inequalities defining one even-parity polytope."""
function parity_polytope_contains(value::AbstractVector{<:Real};
                                  atol::Real=1.0e-10)
    length(value) == 6 || return false
    tolerance = Float64(atol)
    all(v -> isfinite(v) && -tolerance <= v <= 1.0 + tolerance, value) ||
        return false
    for mask in 1:63
        isodd(count_ones(mask)) || continue
        lhs = 0.0
        cardinality = 0
        @inbounds for bit in 1:6
            if ((mask >>> (bit - 1)) & 1) == 1
                lhs += value[bit]
                cardinality += 1
            else
                lhs -= value[bit]
            end
        end
        lhs <= cardinality - 1 + tolerance || return false
    end
    true
end

@inline function _validate_state(plan::ParityPlan, llr::AbstractVector{<:Real},
                                 z::AbstractVector{<:Real},
                                 multipliers::AbstractVector{<:Real})
    length(llr) == plan.nbits || throw(DimensionMismatch(
        "one LLR is required per code bit"))
    length(z) == plan.edge_count == length(multipliers) ||
        throw(DimensionMismatch("one replica and multiplier are required per edge"))
    all(isfinite, llr) && all(isfinite, z) && all(isfinite, multipliers) ||
        throw(ArgumentError("forward state must be finite"))
    nothing
end

function _forward_step!(plan::ParityPlan, llr::AbstractVector{<:Real},
                        z_previous::AbstractVector{<:Real},
                        lambda_previous::AbstractVector{<:Real},
                        rho::Float64, gamma::Float64, alpha::Float64,
                        b::Vector{Float64}, z::Vector{Float64},
                        multipliers::Vector{Float64},
                        projection_input::Vector{Float64},
                        projection_output::Vector{Float64},
                        projection_signs::Vector{Int8})
    @inbounds for bit in 1:plan.nbits
        replica_sum = 0.0
        multiplier_sum = 0.0
        for slot in plan.variable_offsets[bit]:(plan.variable_offsets[bit + 1] - 1)
            edge = plan.variable_edges[slot]
            replica_sum += z_previous[edge]
            multiplier_sum += lambda_previous[edge]
        end
        degree = plan.variable_degrees[bit]
        denominator = rho * degree - 2.0 * alpha
        numerator = rho * replica_sum - multiplier_sum - llr[bit] - alpha
        b[bit] = clamp(numerator / denominator, 0.0, 1.0)
    end

    @inbounds for check in 1:plan.nchecks
        edge_start = plan.check_offsets[check]
        for local_bit in 1:6
            edge = edge_start + local_bit - 1
            projection_input[local_bit] = b[plan.edge_bits[edge]] +
                                          lambda_previous[edge] / rho
        end
        _project_even_degree6!(projection_output, projection_input,
                               projection_signs)
        for local_bit in 1:6
            edge = edge_start + local_bit - 1
            z[edge] = projection_output[local_bit]
        end
    end

    @inbounds for edge in 1:plan.edge_count
        residual = b[plan.edge_bits[edge]] - z[edge]
        multipliers[edge] = lambda_previous[edge] + gamma * rho * residual
    end
    nothing
end

"""Apply one registered forward update from a common supplied state."""
function forward_step(plan::ParityPlan, llr::AbstractVector{<:Real},
                      z_previous::AbstractVector{<:Real},
                      multipliers_previous::AbstractVector{<:Real},
                      rho::Real, gamma::Real; alpha::Real=0.8)
    _validate_state(plan, llr, z_previous, multipliers_previous)
    rho_value = Float64(rho)
    gamma_value = Float64(gamma)
    alpha_value = Float64(alpha)
    rho_value > 2.0 * alpha_value / 3.0 ||
        throw(ArgumentError("rho must exceed 2alpha/3"))
    0.0 < gamma_value < 2.0 || throw(ArgumentError(
        "gamma must lie strictly between zero and two"))
    b = Vector{Float64}(undef, plan.nbits)
    z = Vector{Float64}(undef, plan.edge_count)
    multipliers = Vector{Float64}(undef, plan.edge_count)
    projection_input = Vector{Float64}(undef, 6)
    projection_output = similar(projection_input)
    projection_signs = Vector{Int8}(undef, 6)
    _forward_step!(plan, llr, z_previous, multipliers_previous,
                   rho_value, gamma_value, alpha_value, b, z, multipliers,
                   projection_input, projection_output, projection_signs)
    (soft=b, z=z, multipliers=multipliers)
end

function _initialize_state(plan::ParityPlan, llr::AbstractVector{<:Real},
                           tau::Float64)
    length(llr) == plan.nbits || throw(DimensionMismatch(
        "one LLR is required per code bit"))
    all(isfinite, llr) || throw(ArgumentError("LLRs must be finite"))
    b = Vector{Float64}(undef, plan.nbits)
    @inbounds for bit in 1:plan.nbits
        b[bit] = _sigmoid(-Float64(llr[bit]) / tau)
    end
    z = Vector{Float64}(undef, plan.edge_count)
    multipliers = zeros(Float64, plan.edge_count)
    projection_input = Vector{Float64}(undef, 6)
    projection_output = similar(projection_input)
    projection_signs = Vector{Int8}(undef, 6)
    @inbounds for check in 1:plan.nchecks
        edge_start = plan.check_offsets[check]
        for local_bit in 1:6
            edge = edge_start + local_bit - 1
            projection_input[local_bit] = b[plan.edge_bits[edge]]
        end
        _project_even_degree6!(projection_output, projection_input,
                               projection_signs)
        for local_bit in 1:6
            z[edge_start + local_bit - 1] = projection_output[local_bit]
        end
    end
    b, z, multipliers
end

"""Run a fixed-depth differentiable forward pass, optionally retaining tape."""
function forward(plan::ParityPlan, llr::AbstractVector{<:Real},
                 raw::RawSchedule; alpha::Real=0.8, return_tape::Bool=false)
    schedule = materialize_schedule(raw; alpha=alpha)
    forward(plan, llr, schedule; return_tape=return_tape)
end

function forward(plan::ParityPlan, llr::AbstractVector{<:Real},
                 schedule::Schedule; return_tape::Bool=false)
    depth = length(schedule.rho)
    length(schedule.gamma) == depth && depth > 0 || throw(DimensionMismatch(
        "rho and gamma schedules must have one value per update"))
    b, z, multipliers = _initialize_state(plan, llr, schedule.tau)
    tape = if return_tape
        b_states = Matrix{Float64}(undef, plan.nbits, depth + 1)
        z_states = Matrix{Float64}(undef, plan.edge_count, depth + 1)
        multiplier_states = Matrix{Float64}(undef, plan.edge_count, depth + 1)
        b_states[:, 1] .= b
        z_states[:, 1] .= z
        multiplier_states[:, 1] .= multipliers
        ForwardTape(b_states, z_states, multiplier_states)
    else
        nothing
    end

    next_b = similar(b)
    next_z = similar(z)
    next_multipliers = similar(multipliers)
    projection_input = Vector{Float64}(undef, 6)
    projection_output = similar(projection_input)
    projection_signs = Vector{Int8}(undef, 6)
    @inbounds for update in 1:depth
        _forward_step!(plan, llr, z, multipliers, schedule.rho[update],
                       schedule.gamma[update], schedule.alpha, next_b, next_z,
                       next_multipliers, projection_input, projection_output,
                       projection_signs)
        b, next_b = next_b, b
        z, next_z = next_z, z
        multipliers, next_multipliers = next_multipliers, multipliers
        if return_tape
            tape.b[:, update + 1] .= b
            tape.z[:, update + 1] .= z
            tape.multipliers[:, update + 1] .= multipliers
        end
    end
    (soft=b, z=z, multipliers=multipliers, schedule=schedule, tape=tape)
end

"""
Return normalized terminal soft-bit MSE and exact manual reverse derivatives.
The returned raw gradients have the same unconstrained coordinates as `raw`.
"""
function terminal_loss_gradient(plan::ParityPlan,
                                llr::AbstractVector{<:Real},
                                target::AbstractVector{<:Real},
                                raw::RawSchedule; alpha::Real=0.8)
    length(target) == plan.nbits || throw(DimensionMismatch(
        "one target value is required per code bit"))
    all(isfinite, target) || throw(ArgumentError("target values must be finite"))
    result = forward(plan, llr, raw; alpha=alpha, return_tape=true)
    schedule = result.schedule
    tape = result.tape
    depth = length(schedule.rho)
    n = plan.nbits
    edge_count = plan.edge_count

    loss = 0.0
    bar_b_terminal = Vector{Float64}(undef, n)
    @inbounds for bit in 1:n
        difference = result.soft[bit] - target[bit]
        loss += difference * difference
        bar_b_terminal[bit] = 2.0 * difference / n
    end
    loss /= n

    gradient_rho = zeros(Float64, depth)
    gradient_gamma = zeros(Float64, depth)
    gradient_llr = zeros(Float64, n)
    bar_z_state = zeros(Float64, edge_count)
    bar_lambda_state = zeros(Float64, edge_count)

    projection_input = Vector{Float64}(undef, 6)
    projection_output_adjoint = Vector{Float64}(undef, 6)
    projection_input_adjoint = Vector{Float64}(undef, 6)
    projection_output = Vector{Float64}(undef, 6)
    projection_signs = Vector{Int8}(undef, 6)

    for update in depth:-1:1
        rho = schedule.rho[update]
        gamma = schedule.gamma[update]
        z_previous = @view tape.z[:, update]
        lambda_previous = @view tape.multipliers[:, update]
        b = @view tape.b[:, update + 1]
        z = @view tape.z[:, update + 1]

        bar_b = update == depth ? copy(bar_b_terminal) : zeros(Float64, n)
        bar_z = copy(bar_z_state)
        bar_lambda_previous = zeros(Float64, edge_count)
        bar_z_previous = zeros(Float64, edge_count)

        # lambda <- lambda_previous + gamma*rho*(S*b-z)
        @inbounds for edge in 1:edge_count
            bit = plan.edge_bits[edge]
            incoming = bar_lambda_state[edge]
            residual = b[bit] - z[edge]
            bar_lambda_previous[edge] += incoming
            bar_b[bit] += gamma * rho * incoming
            bar_z[edge] -= gamma * rho * incoming
            gradient_gamma[update] += rho * residual * incoming
            gradient_rho[update] += gamma * residual * incoming
        end

        # z <- Pi(S*b + lambda_previous/rho)
        @inbounds for check in 1:plan.nchecks
            edge_start = plan.check_offsets[check]
            for local_bit in 1:6
                edge = edge_start + local_bit - 1
                projection_input[local_bit] = b[plan.edge_bits[edge]] +
                                              lambda_previous[edge] / rho
                projection_output_adjoint[local_bit] = bar_z[edge]
            end
            _projection_vjp_degree6!(projection_input_adjoint,
                                     projection_input,
                                     projection_output_adjoint,
                                     projection_output, projection_signs)
            for local_bit in 1:6
                edge = edge_start + local_bit - 1
                bit = plan.edge_bits[edge]
                incoming = projection_input_adjoint[local_bit]
                bar_b[bit] += incoming
                bar_lambda_previous[edge] += incoming / rho
                gradient_rho[update] -= incoming * lambda_previous[edge] /
                                        (rho * rho)
            end
        end

        # b <- clip((rho*sum(z_previous)-sum(lambda_previous)-L-alpha)
        #           /(rho*d-2alpha), 0, 1)
        @inbounds for bit in 1:n
            replica_sum = 0.0
            multiplier_sum = 0.0
            for slot in plan.variable_offsets[bit]:(plan.variable_offsets[bit + 1] - 1)
                edge = plan.variable_edges[slot]
                replica_sum += z_previous[edge]
                multiplier_sum += lambda_previous[edge]
            end
            degree = plan.variable_degrees[bit]
            denominator = rho * degree - 2.0 * schedule.alpha
            numerator = rho * replica_sum - multiplier_sum - llr[bit] -
                        schedule.alpha
            preclip = numerator / denominator
            bar_preclip = 0.0 < preclip < 1.0 ? bar_b[bit] : 0.0
            gradient_rho[update] += bar_preclip *
                (replica_sum - preclip * degree) / denominator
            gradient_llr[bit] -= bar_preclip / denominator
            for slot in plan.variable_offsets[bit]:(plan.variable_offsets[bit + 1] - 1)
                edge = plan.variable_edges[slot]
                bar_z_previous[edge] += bar_preclip * rho / denominator
                bar_lambda_previous[edge] -= bar_preclip / denominator
            end
        end
        bar_z_state = bar_z_previous
        bar_lambda_state = bar_lambda_previous
    end

    # z_0 <- Pi(S*b_0); lambda_0 is a fixed zero vector.
    bar_b_initial = zeros(Float64, n)
    b_initial = @view tape.b[:, 1]
    @inbounds for check in 1:plan.nchecks
        edge_start = plan.check_offsets[check]
        for local_bit in 1:6
            edge = edge_start + local_bit - 1
            projection_input[local_bit] = b_initial[plan.edge_bits[edge]]
            projection_output_adjoint[local_bit] = bar_z_state[edge]
        end
        _projection_vjp_degree6!(projection_input_adjoint, projection_input,
                                 projection_output_adjoint, projection_output,
                                 projection_signs)
        for local_bit in 1:6
            edge = edge_start + local_bit - 1
            bar_b_initial[plan.edge_bits[edge]] +=
                projection_input_adjoint[local_bit]
        end
    end

    # b_0 <- sigmoid(-L/tau)
    gradient_tau = 0.0
    @inbounds for bit in 1:n
        sigmoid_derivative = b_initial[bit] * (1.0 - b_initial[bit])
        incoming = bar_b_initial[bit]
        gradient_llr[bit] -= incoming * sigmoid_derivative / schedule.tau
        gradient_tau += incoming * sigmoid_derivative * llr[bit] /
                        (schedule.tau * schedule.tau)
    end

    gradient_raw_rho = similar(gradient_rho)
    gradient_raw_gamma = similar(gradient_gamma)
    @inbounds for update in 1:depth
        gradient_raw_rho[update] = gradient_rho[update] *
                                   _sigmoid(raw.raw_rho[update])
        gamma_probability = _sigmoid(raw.raw_gamma[update])
        gamma_derivative = 2.0 * (1.0 - 2.0 * PARAMETER_EPS) *
                           gamma_probability * (1.0 - gamma_probability)
        gradient_raw_gamma[update] = gradient_gamma[update] * gamma_derivative
    end
    gradient_raw_tau = gradient_tau * _sigmoid(raw.raw_tau)

    (loss=loss, raw_rho=gradient_raw_rho,
     raw_gamma=gradient_raw_gamma, raw_tau=gradient_raw_tau,
     llr=gradient_llr, terminal=result.soft, schedule=schedule)
end

loss_and_gradient(args...; kwargs...) = terminal_loss_gradient(args...; kwargs...)

"""Syndrome weight of a hard word under the flat parity plan."""
function syndrome_weight(plan::ParityPlan, word::AbstractVector{Bool})
    length(word) == plan.nbits || throw(DimensionMismatch(
        "hard word length differs from the parity plan"))
    weight = 0
    @inbounds for check in 1:plan.nchecks
        parity = false
        for edge in plan.check_offsets[check]:(plan.check_offsets[check + 1] - 1)
            parity = xor(parity, word[plan.edge_bits[edge]])
        end
        weight += parity
    end
    weight
end

"""Hard terminal readout and syndrome, outside the differentiable graph."""
function hard_terminal(plan::ParityPlan, soft::AbstractVector{<:Real})
    length(soft) == plan.nbits || throw(DimensionMismatch(
        "soft output length differs from the parity plan"))
    all(isfinite, soft) || throw(ArgumentError("soft output must be finite"))
    word = Bool[value > 0.5 for value in soft]
    weight = syndrome_weight(plan, word)
    (word=word, syndrome_weight=weight, syndrome=weight, valid=weight == 0)
end

"""Primal and scaled dual consensus residual norms for diagnostics."""
function consensus_residuals(plan::ParityPlan, soft::AbstractVector{<:Real},
                             z::AbstractVector{<:Real},
                             z_previous::AbstractVector{<:Real}, rho::Real)
    length(soft) == plan.nbits || throw(DimensionMismatch("soft state differs"))
    length(z) == plan.edge_count == length(z_previous) ||
        throw(DimensionMismatch("replica state differs"))
    rho_value = Float64(rho)
    isfinite(rho_value) && rho_value > 0.0 ||
        throw(ArgumentError("rho must be positive and finite"))
    primal_squared = 0.0
    dual_by_bit = zeros(Float64, plan.nbits)
    @inbounds for edge in 1:plan.edge_count
        bit = plan.edge_bits[edge]
        residual = soft[bit] - z[edge]
        primal_squared += residual * residual
        dual_by_bit[bit] += rho_value * (z[edge] - z_previous[edge])
    end
    (primal=norm(sqrt(primal_squared)), dual=norm(dual_by_bit))
end

end # module
