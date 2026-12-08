module G1B1P0E0ProductGD

using LinearAlgebra

export Problem, FixedSchedule, SolverWorkspace, ForwardTrace,
       constant_schedule, objective_x_gradient!, objective_x_gradient,
       objective_gradient!, objective_gradient, step!, fixed_depth_forward,
       fixed_depth_trace, hessian_u_vector!, hessian_u_vector,
       llr_pullback, hard_decision, syndrome_weight

"""One fixed product-cost problem with positive LLR favouring `x_i > 0`."""
struct Problem
    check_vars::Vector{Vector{Int}}
    llr::Vector{Float64}
    parity_weight::Float64
    binary_weight::Float64
    edge_count::Int
    maximum_check_degree::Int
end

function Problem(check_vars, llr::AbstractVector{<:Real};
                 parity_weight::Real=2.0,
                 binary_weight::Real=0.2)
    n = length(llr)
    n > 0 || throw(ArgumentError("the LLR vector must be nonempty"))
    llr64 = Float64.(llr)
    all(isfinite, llr64) ||
        throw(ArgumentError("the LLR vector must be finite"))
    wp = Float64(parity_weight)
    wb = Float64(binary_weight)
    isfinite(wp) && wp >= 0.0 ||
        throw(ArgumentError("parity_weight must be finite and nonnegative"))
    isfinite(wb) && wb >= 0.0 ||
        throw(ArgumentError("binary_weight must be finite and nonnegative"))

    checks = Vector{Vector{Int}}()
    incident = zeros(Int, n)
    edge_count = 0
    maximum_degree = 0
    for raw_check in check_vars
        check = Int.(raw_check)
        isempty(check) && throw(ArgumentError("empty checks are unsupported"))
        length(unique(check)) == length(check) ||
            throw(ArgumentError("a check cannot contain a bit more than once"))
        for bit in check
            1 <= bit <= n ||
                throw(ArgumentError("bit index $bit is outside 1:$n"))
            incident[bit] += 1
        end
        push!(checks, check)
        edge_count += length(check)
        maximum_degree = max(maximum_degree, length(check))
    end
    isempty(checks) && throw(ArgumentError("at least one check is required"))
    all(>(0), incident) ||
        throw(ArgumentError("isolated bits are unsupported"))
    Problem(checks, llr64, wp, wb, edge_count, maximum_degree)
end

"""A frozen update count, scalar step at every update, and smooth initialization."""
struct FixedSchedule
    steps::Vector{Float64}
    initialization_scale::Float64
    function FixedSchedule(steps::AbstractVector{<:Real};
                           initialization_scale::Real=0.5)
        converted = Float64.(steps)
        all(value -> isfinite(value) && value >= 0.0, converted) ||
            throw(ArgumentError("every fixed step must be finite and nonnegative"))
        scale = Float64(initialization_scale)
        isfinite(scale) ||
            throw(ArgumentError("initialization_scale must be finite"))
        new(converted, scale)
    end
end

function constant_schedule(updates::Integer, step::Real;
                           initialization_scale::Real=0.5)
    updates >= 0 || throw(ArgumentError("updates must be nonnegative"))
    FixedSchedule(fill(Float64(step), Int(updates)); initialization_scale)
end

"""Reusable `O(n+d_max)` scratch; no check-local value persists between updates."""
mutable struct SolverWorkspace
    x::Vector{Float64}
    gradient_x::Vector{Float64}
    gradient_u::Vector{Float64}
    direction_x::Vector{Float64}
    hessian_x_direction::Vector{Float64}
    hessian_u_direction::Vector{Float64}
    prefix::Vector{Float64}
    suffix::Vector{Float64}
    prefix_direction::Vector{Float64}
    suffix_direction::Vector{Float64}
end

function SolverWorkspace(problem::Problem)
    n = length(problem.llr)
    scratch = problem.maximum_check_degree + 1
    SolverWorkspace(
        zeros(n), zeros(n), zeros(n), zeros(n), zeros(n), zeros(n),
        zeros(scratch), zeros(scratch), zeros(scratch), zeros(scratch),
    )
end

function _validate_state(values, n::Int, name::AbstractString)
    length(values) == n ||
        throw(DimensionMismatch("$name length differs from the LLR vector"))
    all(value -> isfinite(Float64(value)), values) ||
        throw(ArgumentError("$name must contain only finite values"))
    nothing
end

"""
Evaluate the fixed cost `J(x; L)` and its analytical partial derivatives in
`x`. Returned vectors alias `workspace` and are overwritten by its next call.
"""
function objective_x_gradient!(workspace::SolverWorkspace,
                               problem::Problem,
                               x::AbstractVector{<:Real})
    n = length(problem.llr)
    _validate_state(x, n, "x")
    copyto!(workspace.x, x)
    @inbounds for bit in 1:n
        workspace.gradient_x[bit] = -problem.llr[bit] / (2n)
    end

    parity = 0.0
    parity_scale = problem.parity_weight / n
    @inbounds for check in problem.check_vars
        degree = length(check)
        workspace.prefix[1] = 1.0
        for slot in 1:degree
            workspace.prefix[slot + 1] =
                workspace.prefix[slot] * workspace.x[check[slot]]
        end
        product = workspace.prefix[degree + 1]
        parity += parity_scale * (1.0 - product)

        workspace.suffix[degree + 1] = 1.0
        for slot in degree:-1:1
            workspace.suffix[slot] =
                workspace.x[check[slot]] * workspace.suffix[slot + 1]
        end
        for slot in 1:degree
            bit = check[slot]
            leave_one_out =
                workspace.prefix[slot] * workspace.suffix[slot + 1]
            workspace.gradient_x[bit] -= parity_scale * leave_one_out
        end
    end

    binary = 0.0
    binary_scale = problem.binary_weight / n
    @inbounds for bit in 1:n
        value = workspace.x[bit]
        one_minus_square = 1.0 - value^2
        binary += binary_scale * one_minus_square^2
        workspace.gradient_x[bit] -=
            4.0 * binary_scale * value * one_minus_square
    end
    channel = -dot(problem.llr, workspace.x) / (2n)
    value = channel + parity + binary
    isfinite(value) || error("the fixed objective produced a nonfinite value")
    all(isfinite, workspace.gradient_x) ||
        error("the fixed objective produced a nonfinite partial derivative")
    (; value, terms=(; channel, parity, binary), x=workspace.x,
       gradient_x=workspace.gradient_x,
       work=(; prefix_slots=problem.edge_count,
              suffix_slots=problem.edge_count,
              derivative_slots=problem.edge_count))
end

function objective_x_gradient(problem::Problem,
                              x::AbstractVector{<:Real})
    evaluated = objective_x_gradient!(SolverWorkspace(problem), problem, x)
    (; evaluated.value, evaluated.terms, x=copy(evaluated.x),
       gradient_x=copy(evaluated.gradient_x), evaluated.work)
end

"""
Evaluate `J_tilde(u; L) = J(tanh.(u); L)` and its exact Euclidean gradient
in `u`. Returned vectors alias `workspace`.
"""
function objective_gradient!(workspace::SolverWorkspace,
                             problem::Problem,
                             u::AbstractVector{<:Real})
    n = length(problem.llr)
    _validate_state(u, n, "u")
    @inbounds for bit in 1:n
        workspace.x[bit] = tanh(Float64(u[bit]))
    end
    evaluated = objective_x_gradient!(workspace, problem, workspace.x)
    @inbounds for bit in 1:n
        x = workspace.x[bit]
        workspace.gradient_u[bit] =
            (1.0 - x^2) * workspace.gradient_x[bit]
    end
    (; evaluated.value, evaluated.terms, x=workspace.x,
       gradient_x=workspace.gradient_x,
       gradient_u=workspace.gradient_u, evaluated.work)
end

function objective_gradient(problem::Problem,
                            u::AbstractVector{<:Real})
    evaluated = objective_gradient!(SolverWorkspace(problem), problem, u)
    (; evaluated.value, evaluated.terms, x=copy(evaluated.x),
       gradient_x=copy(evaluated.gradient_x),
       gradient_u=copy(evaluated.gradient_u), evaluated.work)
end

"""Apply one exact scalar-step Euclidean gradient update in `u`."""
function step!(workspace::SolverWorkspace, problem::Problem,
               u::Vector{Float64}, step::Real)
    eta = Float64(step)
    isfinite(eta) && eta >= 0.0 ||
        throw(ArgumentError("step must be finite and nonnegative"))
    evaluated = objective_gradient!(workspace, problem, u)
    @inbounds for bit in eachindex(u)
        u[bit] -= eta * workspace.gradient_u[bit]
    end
    u
end

struct ForwardTrace
    u_states::Vector{Vector{Float64}}
    soft_output::Vector{Float64}
end

function _initial_u(problem::Problem, schedule::FixedSchedule)
    schedule.initialization_scale .* problem.llr
end

"""Run the fixed schedule and return only its smooth terminal soft output."""
function fixed_depth_forward(problem::Problem, schedule::FixedSchedule)
    u = _initial_u(problem, schedule)
    workspace = SolverWorkspace(problem)
    for eta in schedule.steps
        step!(workspace, problem, u, eta)
    end
    tanh.(u)
end

"""Run the same map while retaining `u^(0),...,u^(T)` for its pullback."""
function fixed_depth_trace(problem::Problem, schedule::FixedSchedule)
    u = _initial_u(problem, schedule)
    states = Vector{Vector{Float64}}(undef, length(schedule.steps) + 1)
    states[1] = copy(u)
    workspace = SolverWorkspace(problem)
    for (update, eta) in enumerate(schedule.steps)
        step!(workspace, problem, u, eta)
        states[update + 1] = copy(u)
    end
    ForwardTrace(states, tanh.(u))
end

"""
Apply the Hessian of `J_tilde(u; L)` to `direction` without forming a dense
matrix. Products and their directional derivatives use zero-safe prefix and
suffix recurrences.
"""
function hessian_u_vector!(workspace::SolverWorkspace,
                           problem::Problem,
                           u::AbstractVector{<:Real},
                           direction::AbstractVector{<:Real})
    n = length(problem.llr)
    _validate_state(direction, n, "direction")
    evaluated = objective_gradient!(workspace, problem, u)
    @inbounds for bit in 1:n
        x = workspace.x[bit]
        workspace.direction_x[bit] =
            (1.0 - x^2) * Float64(direction[bit])
        workspace.hessian_x_direction[bit] =
            4.0 * problem.binary_weight / n * (3.0x^2 - 1.0) *
            workspace.direction_x[bit]
    end

    parity_scale = problem.parity_weight / n
    @inbounds for check in problem.check_vars
        degree = length(check)
        workspace.prefix[1] = 1.0
        workspace.prefix_direction[1] = 0.0
        for slot in 1:degree
            bit = check[slot]
            x = workspace.x[bit]
            dx = workspace.direction_x[bit]
            workspace.prefix[slot + 1] = workspace.prefix[slot] * x
            workspace.prefix_direction[slot + 1] =
                workspace.prefix_direction[slot] * x +
                workspace.prefix[slot] * dx
        end
        workspace.suffix[degree + 1] = 1.0
        workspace.suffix_direction[degree + 1] = 0.0
        for slot in degree:-1:1
            bit = check[slot]
            x = workspace.x[bit]
            dx = workspace.direction_x[bit]
            workspace.suffix[slot] = x * workspace.suffix[slot + 1]
            workspace.suffix_direction[slot] =
                dx * workspace.suffix[slot + 1] +
                x * workspace.suffix_direction[slot + 1]
        end
        for slot in 1:degree
            bit = check[slot]
            directional_leave_one_out =
                workspace.prefix_direction[slot] *
                    workspace.suffix[slot + 1] +
                workspace.prefix[slot] *
                    workspace.suffix_direction[slot + 1]
            workspace.hessian_x_direction[bit] -=
                parity_scale * directional_leave_one_out
        end
    end

    @inbounds for bit in 1:n
        x = workspace.x[bit]
        s = 1.0 - x^2
        v = Float64(direction[bit])
        workspace.hessian_u_direction[bit] =
            s * workspace.hessian_x_direction[bit] -
            2.0 * x * s * workspace.gradient_x[bit] * v
    end
    workspace.hessian_u_direction
end

function hessian_u_vector(problem::Problem,
                          u::AbstractVector{<:Real},
                          direction::AbstractVector{<:Real})
    copy(hessian_u_vector!(SolverWorkspace(problem), problem, u, direction))
end

"""
Analytical reverse derivative of the fixed map `L -> x^(T)`. The hard decision
and syndrome are deliberately outside this soft-output pullback.
"""
function llr_pullback(problem::Problem, schedule::FixedSchedule,
                      trace::ForwardTrace,
                      terminal_adjoint::AbstractVector{<:Real})
    n = length(problem.llr)
    _validate_state(terminal_adjoint, n, "terminal_adjoint")
    length(trace.u_states) == length(schedule.steps) + 1 ||
        throw(DimensionMismatch("trace length differs from the fixed schedule"))
    length(trace.soft_output) == n ||
        throw(DimensionMismatch("trace soft-output length differs from the problem"))

    bar_u = Vector{Float64}(undef, n)
    @inbounds for bit in 1:n
        x = trace.soft_output[bit]
        bar_u[bit] = (1.0 - x^2) * Float64(terminal_adjoint[bit])
    end
    bar_llr = zeros(Float64, n)
    previous_bar = similar(bar_u)
    workspace = SolverWorkspace(problem)
    for update in length(schedule.steps):-1:1
        eta = schedule.steps[update]
        u_before = trace.u_states[update]
        evaluated = objective_gradient!(workspace, problem, u_before)
        @inbounds for bit in 1:n
            x = evaluated.x[bit]
            bar_llr[bit] += eta * (1.0 - x^2) * bar_u[bit] / (2n)
        end
        hessian_action =
            hessian_u_vector!(workspace, problem, u_before, bar_u)
        @inbounds for bit in 1:n
            previous_bar[bit] = bar_u[bit] - eta * hessian_action[bit]
        end
        bar_u, previous_bar = previous_bar, bar_u
    end
    @inbounds for bit in 1:n
        bar_llr[bit] += schedule.initialization_scale * bar_u[bit]
    end
    bar_llr
end

hard_decision(x::AbstractVector{<:Real}) =
    BitVector(Float64(value) < 0.0 for value in x)

function syndrome_weight(check_vars, bits::AbstractVector{Bool})
    count(check -> isodd(sum(bits[bit] for bit in check)), check_vars)
end

end # module
