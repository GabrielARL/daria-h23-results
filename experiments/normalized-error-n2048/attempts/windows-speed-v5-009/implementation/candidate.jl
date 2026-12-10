"""
Experimental robust pilot-temporal-frequency parity-polytope receiver.

This module is a deliberately simplified Route-3 implementation.  Its
scientific objective applies a fixed pseudo-Huber fit to each standardized
expected observation energy, including the received-signal error and expected
QPSK symbol variance.  It also contains a variance-scaled Frobenius
anchor to the pilot-initialized channel, the binary-attraction term
`beta*sum(b_i*(1-b_i))`, and one pilot-derived quadratic coupling between
adjacent OFDM-symbol channel estimates.  A registered frequency penalty
smooths the correction `C-C0` across the frozen valid frequency edges.

The registered switch `noise_subtraction=1` changes one input of that coupling:
the pilot-estimate variance subtracted inside the frozen temporal-prior
derivation.  It is estimated by the receiver from the energy of its inactive
FFT bins, divided by the deterministic gain of its own front end (fractional
Lanczos resampling, carrier derotation, cyclic-prefix removal, FFT and
residual-offset rotation) at the acquisition parameters the receiver itself
estimated.  With the switch at zero the module is the immediate parent exactly.
The estimate uses no quantity that only the simulation knows.

It reuses
the retained coordinate solver's shared soft bits, check-local replicas,
scaled dual variables, bounded majorized bit update, and exact parity-polytope
projection without modifying that frozen source.

The channel and soft symbols multiply one another, so the complete problem is
not jointly convex.  The `b -> C -> (z,u)` schedule below is consequently a
block-coordinate, nonconvex ADMM implementation; it is not covered by the
classical two-block convex ADMM convergence theorem.  Parity-polytope
feasibility also permits fractional endpoints and does not by itself certify a
binary codeword.
"""
module LeastSquaresParityADMM

using LinearAlgebra
using SparseArrays
import JadeJcade

# Independent campaign cases may own the Julia threads. Keep their small
# internal kernels serial to avoid nested pools and shared scratch buffers.
const KERNEL_THREADS = parse(Int, get(ENV, "DARIA_KERNEL_THREADS", string(Threads.nthreads())))
1 <= KERNEL_THREADS <= Threads.nthreads() || error("invalid DARIA_KERNEL_THREADS")

# Require the already loaded frozen CAJODE type universe.  Loading another
# coordinate copy here would make its State incompatible with the frozen
# temporal assembly and is therefore deliberately unsupported.
const _INCLUDING_SCOPE = parentmodule(@__MODULE__)
if isdefined(_INCLUDING_SCOPE, :CoordinateADMM)
    const Coordinate = getfield(_INCLUDING_SCOPE, :CoordinateADMM)
elseif isdefined(_INCLUDING_SCOPE, :CAJODE)
    const Coordinate = getfield(_INCLUDING_SCOPE, :CAJODE).CoordinateADMM
elseif isdefined(Main, :CAJODE)
    const Coordinate = Main.CAJODE.CoordinateADMM
else
    error("load the frozen CAJODE facade or inject CoordinateADMM before including this candidate")
end

const Core = JadeJcade.ReceiverCore
const Parity = Coordinate.Parity
const Plan = Coordinate.Plan
const State = Coordinate.State
const BitWorkspace = Coordinate.BitWorkspace
const DEFAULT_MAX_UPDATES = Coordinate.DEFAULT_MAX_UPDATES

# The injected coordinate module is the exact one nested in the frozen robust
# and temporal implementations.  Recover those ancestors from the type
# universe instead of loading a second copy of the historical source.
const FrozenRobust = parentmodule(Coordinate)
const FrozenTemporal = parentmodule(FrozenRobust)
const FrozenSpeed1 = parentmodule(parentmodule(FrozenTemporal))
getfield(FrozenRobust, :JC) === Coordinate || error(
    "the frozen robust module does not own the injected coordinate module")
getfield(FrozenTemporal, :JC) === Coordinate || error(
    "the frozen temporal module does not own the injected coordinate module")
getfield(FrozenTemporal, :JR) === FrozenRobust || error(
    "the frozen temporal module does not own the recovered robust module")
getfield(FrozenTemporal, :Core) === Core || error(
    "the frozen temporal module does not share ReceiverCore with the candidate")
isdefined(FrozenTemporal, :coupled_system) || error(
    "the frozen temporal module does not expose coupled_system")
isdefined(FrozenTemporal, :block_residuals) || error(
    "the frozen temporal module does not expose block_residuals")
getfield(FrozenSpeed1, :JC) === Coordinate || error(
    "the frozen speed cache does not share the coordinate module")
getfield(FrozenSpeed1, :JR) === FrozenRobust || error(
    "the frozen speed cache does not share the robust objective")
getfield(FrozenSpeed1, :JT) === FrozenTemporal || error(
    "the frozen speed cache does not share the temporal objective")
const TemporalPrior = FrozenTemporal.TemporalPrior

const prepare = Coordinate.prepare
const initialize = Coordinate.initialize
const hard_word = Coordinate.hard_word
const syndrome_weight = Coordinate.syndrome_weight

export Config, Plan, State, BitWorkspace, Workspace, prepare_workspace,
       prepare, initialize, objective,
       augmented_objective, surrogate,
       huber_weight, huber_fit, huber_dual,
       observation_energies!, refresh_observation_weights!,
       TemporalPrior, derive_pilot_temporal_prior, pilot_temporal_context,
       temporal_config, temporal_term, frequency_term,
       frontend_record, lanczos_coefficients, inactive_bins,
       frontend_rows, inactive_noise_estimate,
       bit_workspace, coordinate_model, projected_coordinate_kkt,
       bit_sweep!, bit_block!, majorizer, bit_update!, majorized_bit_block!,
       channel_update!, consensus_update!, step!,
       solve, hard_word, syndrome_weight

"""
Coefficients of the simplified objective.

`lambda` multiplies each symbol's `sum(abs2, C_s - C0_s)/v_s`.
`expected_variance_weight` multiplies
the channel-weighted QPSK variance inside each observation term.
`beta` multiplies `b_i*(1-b_i)` for each
nonfixed bit. `rho` is the edge-wise scaled-ADMM consensus penalty in
probability-bit coordinates. `temporal_weight` scales the fixed pilot-only
adjacent-symbol precision; zero gives the parent receiver exactly and one is
the registered temporal prior. `delta=Inf` gives the immediate quadratic
parent exactly; the only finite registered value is `0.926`.
`frequency_weight` is zero for exact parent regression or `0.2` for the
registered correction-smoothness transfer.
`noise_subtraction` is zero for exact parent regression (no variance is
subtracted in the temporal precision) or one for the registered
front-end-normalized inactive-bin estimate; one requires `temporal_weight=1`
and a front-end record.
"""
Base.@kwdef struct Config
    lambda::Float64 = 4.0
    beta::Float64 = 0.8
    expected_variance_weight::Float64 = 1.0
    rho::Float64 = 3.0
    temporal_weight::Float64 = 0.0
    delta::Float64 = Inf
    frequency_weight::Float64 = 0.0
    noise_subtraction::Float64 = 0.0
end

@inline huber_weight(E::Real, delta::Real) =
    FrozenRobust.huber_weight(E, delta)
@inline huber_fit(E::Real, delta::Real) =
    FrozenRobust.huber_fit(E, delta)
@inline huber_dual(w::Real, delta::Real) =
    FrozenRobust.huber_dual(w, delta)

@inline _row_index(N::Int, symbol::Int, carrier::Int) =
    (symbol - 1) * N + carrier

function _active_observation_rows(problem)
    active = falses(length(problem.y))
    N = size(problem.y, 1)
    @inbounds for (symbol, local_problem) in enumerate(problem.locals)
        for carrier in local_problem.active
            active[_row_index(N, symbol, carrier)] = true
        end
    end
    active
end

"""
Solve-local scratch storage for the least-squares receiver.

The soft-symbol buffers are allocated once and refilled after every bit
change.  Sparse-assembly and bit-kernel buffers are allocated lazily on the
first bit update.  Symbols are never cached across a bit change, and public
`BitWorkspace` results own their sparse matrix and mutable vectors, so reuse
does not change the numerical schedule or alias one public result to the
next.  Internal updates may borrow the cached sparse matrix and vectors until
the next workspace refill.

A `Workspace` is solve-local and not thread-safe.  The problem topology must
remain unchanged after its lazy bit buffers have been prepared.
"""
mutable struct Workspace
    problem::Any
    symbols::Vector{Vector{ComplexF64}}
    active_carriers::Vector{Vector{Int}}
    row_bits::Vector{Int}
    row_coefficients::Vector{ComplexF64}
    matrix_rows::Vector{Int}
    matrix_columns::Vector{Int}
    matrix_values::Vector{Float64}
    sparse_last_touch::Vector{Int}
    sparse_row_pointer::Vector{Int}
    sparse_columns::Vector{Int}
    sparse_values::Vector{Float64}
    K::SparseMatrixCSC{Float64,Int}
    gradient_x::Vector{Float64}
    Kx::Vector{Float64}
    q::Vector{Float64}
    variance_concavity::Vector{Float64}
    diagonal::Vector{Float64}
    bit_prepared::Bool
    temporal_signature::Union{Nothing,Tuple{Float64,Float64,Float64}}
    temporal_context::Any
    frontend::Any
    temporal_observation_weights::Vector{Float64}
    temporal_prior_derivations::Int
    robust_energies::Vector{Float64}
    robust_energies_after::Vector{Float64}
    robust_active_rows::BitVector
    robust_weight_refreshes::Int
    channel_cache::FrozenSpeed1.SolveCache
    channel_solution::Vector{ComplexF64}
    channel_residual::Vector{ComplexF64}
    bit_b0::Vector{Float64}
    majorizer_off_diagonal::Vector{Float64}
    majorizer_stored_diagonal::Vector{Float64}
    majorizer_D::Vector{Float64}
    majorizer_diagonal_pos::Vector{Float64}
    majorizer_h::Vector{Float64}
    temporal_pairs::Vector{Vector{Tuple{Int,Int}}}
end

function prepare_workspace(problem; frontend=nothing)
    buffers = Vector{Vector{ComplexF64}}(undef, length(problem.locals))
    @inbounds for symbol in eachindex(problem.locals)
        buffers[symbol] = Vector{ComplexF64}(
            undef, length(problem.locals[symbol].fixed_symbols))
    end
    record = frontend === nothing ? nothing : frontend_record(frontend)
    nbits = problem.nbits
    Workspace(problem, buffers, Vector{Vector{Int}}(),
        Int[], ComplexF64[], Int[], Int[], Float64[],
        Int[], Int[], Int[], Float64[],
        spzeros(Float64, nbits, nbits),
        Float64[], Float64[], Float64[], Float64[], Float64[], false,
        nothing, nothing, record, ones(Float64, length(problem.y)), 0,
        zeros(Float64, length(problem.y)), zeros(Float64, length(problem.y)),
        _active_observation_rows(problem), 0,
        FrozenSpeed1.SolveCache(), ComplexF64[], ComplexF64[],
        zeros(Float64, nbits), zeros(Float64, nbits),
        zeros(Float64, nbits), zeros(Float64, nbits),
        zeros(Float64, nbits), zeros(Float64, nbits), Vector{Vector{Tuple{Int,Int}}}())
end

function _workspace(problem, workspace)
    work = workspace isa Workspace ? workspace : prepare_workspace(problem)
    work.problem === problem || throw(ArgumentError(
        "least-squares workspace belongs to another problem"))
    length(work.symbols) == length(problem.locals) ||
        throw(DimensionMismatch("symbol workspace count differs from the problem"))
    @inbounds for symbol in eachindex(problem.locals)
        length(work.symbols[symbol]) ==
            length(problem.locals[symbol].fixed_symbols) ||
            throw(DimensionMismatch(
                "symbol workspace length differs from the problem"))
    end
    if work.bit_prepared
        length(work.active_carriers) == length(problem.locals) ||
            throw(DimensionMismatch(
                "active-carrier workspace differs from the problem"))
        length(work.gradient_x) == length(work.Kx) == length(work.q) ==
            length(work.variance_concavity) == length(work.diagonal) ==
            problem.nbits ||
            throw(DimensionMismatch("bit workspace differs from the problem"))
        length(work.sparse_last_touch) == problem.nbits ||
            throw(DimensionMismatch(
                "sparse last-touch workspace differs from the problem"))
        length(work.sparse_row_pointer) == problem.nbits + 1 ||
            throw(DimensionMismatch(
                "sparse row-pointer workspace differs from the problem"))
        size(work.K) == (problem.nbits, problem.nbits) ||
            throw(DimensionMismatch(
                "cached sparse matrix differs from the problem"))
    end
    length(work.temporal_observation_weights) == length(problem.y) ||
        throw(DimensionMismatch(
            "temporal observation-weight workspace differs from the problem"))
    all(value -> isfinite(value) && 0.0 < value <= 1.0,
        work.temporal_observation_weights) || throw(ArgumentError(
        "observation weights must be finite and lie in (0,1]"))
    length(work.robust_energies) == length(problem.y) ==
        length(work.robust_energies_after) == length(work.robust_active_rows) ||
        throw(DimensionMismatch("robust observation workspace differs from the problem"))
    work
end

"""
Fill `energies` with the standardized expected observation energies.

Inactive FFT rows are exactly zero.  This helper never changes the frozen
observation-weight vector, which is important when a block certificate
evaluates both ends of one tangent surrogate.
"""
function observation_energies!(energies::AbstractVector{Float64}, problem,
                               state::State;
                               config::Config=Config(), workspace=nothing)
    _validate(config)
    _validate_problem(problem)
    size(state.C) == size(problem.C0) || throw(DimensionMismatch(
        "state channel shape differs from the problem"))
    all(isfinite, state.C) && all(isfinite, state.b) && all(isfinite, state.x) ||
        throw(ArgumentError("finite channel and bit state required"))
    all(value -> 0.0 <= value <= 1.0, state.b) || throw(ArgumentError(
        "soft bits must lie in [0,1]"))
    _validate_bit_mapping(problem, state)
    length(energies) == length(problem.y) || throw(DimensionMismatch(
        "energy vector differs from the observations"))
    fill!(energies, 0.0)
    work = _workspace(problem, workspace)
    N = size(problem.y, 1)
    @inbounds for (symbol, local_problem) in enumerate(problem.locals)
        symbols = Core._joint_cz_symbols!(
            work.symbols[symbol], local_problem, state.x)
        inverse_variance = 1.0 / Float64(problem.variances[symbol])
        for carrier in local_problem.active
            prediction = zero(ComplexF64)
            expected_variance = 0.0
            for response_slot in axes(state.C, 1)
                neighbor = local_problem.neighbor_idx[response_slot, carrier]
                neighbor == 0 && continue
                response = state.C[response_slot, carrier, symbol]
                prediction += response * symbols[neighbor]
                if local_problem.symbol_slots[neighbor] > 0
                    expected_variance += config.expected_variance_weight *
                        abs2(response) *
                        Core._joint_cz_expected_qpsk_variance(symbols[neighbor])
                end
            end
            energies[_row_index(N, symbol, carrier)] = inverse_variance *
                (abs2(prediction - problem.y[carrier, symbol]) +
                 expected_variance)
            energy = energies[_row_index(N, symbol, carrier)]
            isfinite(energy) && energy >= 0.0 || error(
                "nonfinite or negative expected observation energy")
        end
    end
    energies
end

function _weight_statistics(work::Workspace, config::Config, phase::Symbol)
    active_count = 0
    weight_sum = 0.0
    weight_squared_sum = 0.0
    minimum_weight = 1.0
    below_half = 0
    energy_sum = 0.0
    maximum_energy = 0.0
    @inbounds for row in eachindex(work.robust_active_rows)
        work.robust_active_rows[row] || continue
        weight = work.temporal_observation_weights[row]
        energy = work.robust_energies[row]
        active_count += 1
        weight_sum += weight
        weight_squared_sum += weight^2
        minimum_weight = min(minimum_weight, weight)
        below_half += weight < 0.5
        energy_sum += energy
        maximum_energy = max(maximum_energy, energy)
    end
    (; phase, delta=config.delta, refresh_index=work.robust_weight_refreshes,
       active_observations=active_count,
       weight_mean=active_count == 0 ? 1.0 : weight_sum / active_count,
       weight_min=minimum_weight, weights_below_half=below_half,
       weight_sum, weight_squared_sum,
       energy_mean=active_count == 0 ? 0.0 : energy_sum / active_count,
       energy_sum, energy_max=maximum_energy)
end

"""Refresh the eliminated pseudo-Huber weights at exactly one block boundary."""
function refresh_observation_weights!(work::Workspace, problem, state::State,
                                      config::Config=Config();
                                      phase::Symbol=:unspecified)
    _validate(config)
    _validate_problem(problem)
    _validate_bit_mapping(problem, state)
    observation_energies!(work.robust_energies, problem, state;
        config, workspace=work)
    @inbounds for row in eachindex(work.temporal_observation_weights)
        work.temporal_observation_weights[row] = work.robust_active_rows[row] ?
            huber_weight(work.robust_energies[row], config.delta) : 1.0
        isfinite(work.temporal_observation_weights[row]) &&
            0.0 < work.temporal_observation_weights[row] <= 1.0 || error(
            "nonfinite or invalid pseudo-Huber observation weight")
    end
    work.robust_weight_refreshes += 1
    _weight_statistics(work, config, phase)
end

function _block_weights!(work::Workspace, problem, state::State,
                         config::Config, supplied, phase::Symbol)
    if supplied === nothing
        refresh_observation_weights!(work, problem, state, config; phase)
        return work.temporal_observation_weights
    end
    length(supplied) == length(problem.y) || throw(DimensionMismatch(
        "weights differ from the observations"))
    all(value -> isfinite(value) && 0.0 < value <= 1.0, supplied) ||
        throw(ArgumentError("observation weights must lie in (0,1]"))
    supplied
end

function _prepare_bit_scratch!(workspace::Workspace, problem)
    workspace.bit_prepared && return workspace
    symbol_count = length(problem.locals)
    resize!(workspace.active_carriers, symbol_count)
    maximum_row_bits = 2 * size(problem.C0, 1)
    maximum_triplets = 0
    @inbounds for symbol in eachindex(problem.locals)
        # The retained builder emits Hessian contributions in ascending
        # observation-row order, irrespective of the order used to fill each
        # row.  Sorting here reproduces that order for direct row assembly.
        active = sort!(collect(Int, problem.locals[symbol].active))
        workspace.active_carriers[symbol] = active
        maximum_triplets += length(active) * maximum_row_bits^2
    end
    sizehint!(workspace.row_bits, maximum_row_bits)
    sizehint!(workspace.row_coefficients, maximum_row_bits)
    sizehint!(workspace.matrix_rows, maximum_triplets)
    sizehint!(workspace.matrix_columns, maximum_triplets)
    sizehint!(workspace.matrix_values, maximum_triplets)
    nbits = problem.nbits
    resize!(workspace.sparse_last_touch, nbits)
    resize!(workspace.sparse_row_pointer, nbits + 1)
    sizehint!(workspace.sparse_columns, maximum_triplets)
    sizehint!(workspace.sparse_values, maximum_triplets)
    resize!(workspace.gradient_x, nbits)
    resize!(workspace.Kx, nbits)
    resize!(workspace.q, nbits)
    resize!(workspace.variance_concavity, nbits)
    resize!(workspace.diagonal, nbits)
    workspace.bit_prepared = true
    workspace
end

function _refill_sparse_matrix!(workspace::Workspace, nbits::Int)
    triplet_count = length(workspace.matrix_rows)
    length(workspace.matrix_columns) == triplet_count ==
        length(workspace.matrix_values) ||
        throw(DimensionMismatch("sparse triplet buffers have different lengths"))
    resize!(workspace.sparse_columns, triplet_count)
    resize!(workspace.sparse_values, triplet_count)
    SparseArrays.sparse!(
        workspace.matrix_rows,
        workspace.matrix_columns,
        workspace.matrix_values,
        nbits,
        nbits,
        +,
        workspace.sparse_last_touch,
        workspace.sparse_row_pointer,
        workspace.sparse_columns,
        workspace.sparse_values,
        workspace.K.colptr,
        workspace.K.rowval,
        workspace.K.nzval)
    dropzeros!(workspace.K)
    workspace.K
end

function _validate(config::Config)
    isfinite(config.lambda) && config.lambda > 0 || throw(ArgumentError(
        "channel-anchor lambda must be finite and positive"))
    isfinite(config.beta) && config.beta >= 0 || throw(ArgumentError(
        "binary-attraction beta must be finite and nonnegative"))
    isfinite(config.expected_variance_weight) &&
        config.expected_variance_weight >= 0 || throw(ArgumentError(
            "expected-variance weight must be finite and nonnegative"))
    isfinite(config.rho) && config.rho > 0 || throw(ArgumentError(
        "consensus rho must be finite and positive"))
    (config.temporal_weight == 0.0 || config.temporal_weight == 1.0) ||
        throw(ArgumentError(
            "pilot-temporal weight must be exactly 0 (regression) or 1 (registered)"))
    (isinf(config.delta) || config.delta == 0.926) || throw(ArgumentError(
        "pseudo-Huber delta must be Inf (parent regression) or 0.926 (registered)"))
    config.delta > 0 || throw(ArgumentError(
        "pseudo-Huber delta must be positive"))
    (config.frequency_weight == 0.0 || config.frequency_weight == 0.2) ||
        throw(ArgumentError(
            "frequency weight must be exactly 0 (regression) or 0.2 (registered)"))
    (config.noise_subtraction == 0.0 || config.noise_subtraction == 1.0) ||
        throw(ArgumentError(
            "noise subtraction must be exactly 0 (regression) or 1 (registered)"))
    (config.noise_subtraction == 0.0 || config.temporal_weight == 1.0) ||
        throw(ArgumentError(
            "noise subtraction acts only through the registered temporal prior"))
    config
end

function _validate_problem(problem)
    ndims(problem.y) == 2 || throw(DimensionMismatch(
        "the observation array must be two-dimensional"))
    ndims(problem.C0) == 3 || throw(DimensionMismatch(
        "the channel array must be three-dimensional"))
    symbol_count = length(problem.locals)
    size(problem.y, 2) == symbol_count == size(problem.C0, 3) ==
        length(problem.variances) || throw(DimensionMismatch(
            "the observation, channel, variance, and local-symbol counts differ"))
    size(problem.y, 1) == size(problem.C0, 2) || throw(DimensionMismatch(
        "the observation and channel carrier counts differ"))
    all(isfinite, problem.y) && all(isfinite, problem.C0) ||
        throw(ArgumentError("finite observations and channel anchor required"))
    all(value -> isfinite(value) && value > 0, problem.variances) ||
        throw(ArgumentError("observation variances must be finite and positive"))
    nothing
end

function _validate_state(problem, state::State, plan::Plan)
    _validate_problem(problem)
    size(state.C) == size(problem.C0) || throw(DimensionMismatch(
        "state channel shape differs from the problem"))
    length(state.b) == length(state.x) == problem.nbits ||
        throw(DimensionMismatch("state bit vectors differ from the problem"))
    plan.parity.nbits == problem.nbits || throw(DimensionMismatch(
        "parity plan differs from the problem"))
    all(isfinite, state.C) && all(isfinite, state.b) && all(isfinite, state.x) ||
        throw(ArgumentError("finite channel and bit state required"))
    all(value -> 0 <= value <= 1, state.b) || throw(ArgumentError(
        "soft bits must lie in [0,1]"))
    _validate_bit_mapping(problem, state)
    nothing
end

function _validate_bit_mapping(problem, state::State)
    length(state.b) == length(state.x) == problem.nbits ||
        throw(DimensionMismatch("state bit vectors differ from the problem"))
    @inbounds for bit in eachindex(state.b)
        abs(state.x[bit] - (1.0 - 2.0state.b[bit])) <= 1e-12 ||
            throw(ArgumentError("state must satisfy x = 1 - 2b"))
        if problem.fixed[bit]
            state.b[bit] == Float64(problem.fixed_bits[bit]) ||
                throw(ArgumentError(
                    "fixed pilot bits must equal their prescribed values"))
        end
    end
    nothing
end

@inline function _coordinate_config(config::Config)
    _validate(config)
    # These frozen coordinate helpers are used only for bit/consensus state;
    # the channel block receives frequency_weight through temporal_config.
    Coordinate.Config(expected_variance_weight=config.expected_variance_weight,
        channel_anchor_weight=1.0, channel_smoothness_weight=0.0,
        beta=config.beta, rho=config.rho)
end

"""
Validate and normalize the receiver's own front-end acquisition record.

`input_samples` is the length of the modem-rate received vector that the
two-chirp acquisition corrected.  `payload_start` is the zero-based position of
the first payload sample in the nominal packet and `payload_samples` the number
of corrected payload samples.  `timing_samples`, `time_scale` and
`frequency_offset_hz` are the acquisition's estimates.  Every field is known
to, or estimated by, the receiver.
"""
function frontend_record(frontend)
    names = (:input_samples, :payload_start, :payload_samples, :fs,
             :timing_samples, :time_scale, :frequency_offset_hz)
    all(name -> hasproperty(frontend, name), names) || throw(ArgumentError(
        "front-end record must provide " * join(String.(names), ", ")))
    record = (;
        input_samples=Int(frontend.input_samples),
        payload_start=Int(frontend.payload_start),
        payload_samples=Int(frontend.payload_samples),
        fs=Float64(frontend.fs),
        timing_samples=Float64(frontend.timing_samples),
        time_scale=Float64(frontend.time_scale),
        frequency_offset_hz=Float64(frontend.frequency_offset_hz))
    record.input_samples > 0 || throw(ArgumentError(
        "front-end input length must be positive"))
    record.payload_start >= 0 && record.payload_samples > 0 ||
        throw(ArgumentError("front-end payload geometry is invalid"))
    isfinite(record.fs) && record.fs > 0 || throw(ArgumentError(
        "front-end sample rate must be finite and positive"))
    isfinite(record.timing_samples) && isfinite(record.time_scale) &&
        record.time_scale > 0 || throw(ArgumentError(
            "front-end timing must be finite with a positive time scale"))
    isfinite(record.frequency_offset_hz) || throw(ArgumentError(
        "front-end frequency offset must be finite"))
    record
end

"""
Coefficients with which the frozen normalized 32-tap Lanczos sampler reads a
vector of `input_length` samples at the zero-based coordinate `t`.  Returned
indices are one based.  The normalization sums all 32 weights even when some
taps fall outside the vector, which is the frozen zero-boundary rule.
"""
function lanczos_coefficients(input_length::Integer, t::Real)
    input_length > 0 || throw(ArgumentError("input length must be positive"))
    coordinate = Float64(t)
    isfinite(coordinate) || throw(ArgumentError(
        "interpolation coordinate must be finite"))
    nearest = round(Int, coordinate)
    if abs(coordinate - nearest) <= 8eps(max(abs(coordinate), 1.0))
        return 0 <= nearest < input_length ?
            (; indices=Int[nearest + 1], coefficients=Float64[1.0]) :
            (; indices=Int[], coefficients=Float64[])
    end
    center = floor(Int, coordinate)
    indices = Int[]
    weights = Float64[]
    normalization = 0.0
    for tap in center - 15:center + 16
        distance = coordinate - tap
        weight = sinc(distance) * sinc(distance / 16)
        normalization += weight
        if 0 <= tap < input_length
            push!(indices, tap + 1)
            push!(weights, weight)
        end
    end
    isfinite(normalization) && !iszero(normalization) || error(
        "Lanczos normalization is zero or nonfinite")
    (; indices, coefficients=weights ./ normalization)
end

"""The inactive FFT bins of each symbol: the complement of its active set."""
function inactive_bins(problem)
    N = size(problem.y, 1)
    bins = Vector{Vector{Int}}(undef, length(problem.locals))
    @inbounds for (symbol, local_problem) in enumerate(problem.locals)
        active = falses(N)
        for carrier in local_problem.active
            1 <= carrier <= N || error("active carrier lies outside the FFT")
            active[carrier] = true
        end
        bins[symbol] = findall(!, active)
    end
    bins
end

"""
Rows `H` such that `H * received` equals the full-FFT values of `symbol` at
`bins`, for the modem-rate vector `received` that the front end corrected with
the recorded acquisition parameters.

Each useful sample `q` of the symbol is read at the zero-based coordinate
`t = timing + time_scale*(payload_start + i)`, with `i` its position in the
corrected payload, by the Lanczos sampler; it is then derotated by the
front-end frequency, rotated by the selected residual offset `problem.cfo`,
and enters the unnormalized FFT.
"""
function frontend_rows(problem, frontend, symbol::Integer; bins=nothing)
    record = frontend_record(frontend)
    N = size(problem.y, 1)
    Int(problem.m.nc) == N || throw(DimensionMismatch(
        "the modem FFT length differs from the problem"))
    cp = Int(problem.m.np)
    block = Int(Core._blocklen(problem.m))
    block == N + cp || throw(DimensionMismatch(
        "the OFDM block is not one FFT plus its cyclic prefix"))
    symbols = length(problem.locals)
    1 <= symbol <= symbols || throw(ArgumentError("symbol is out of range"))
    symbols * block <= record.payload_samples || throw(DimensionMismatch(
        "the corrected payload is shorter than the frame's OFDM blocks"))
    bins === nothing && (bins = inactive_bins(problem)[symbol])
    all(bin -> 1 <= bin <= N, bins) || throw(ArgumentError(
        "FFT bins must lie in 1:N"))
    residual_offset = Float64(problem.cfo)
    isfinite(residual_offset) || throw(ArgumentError(
        "the selected residual offset must be finite"))
    rows = zeros(ComplexF64, length(bins), record.input_samples)
    @inbounds for q in 0:N - 1
        position = (Int(symbol) - 1) * block + cp + q
        coordinate = record.timing_samples +
            record.time_scale * (record.payload_start + position)
        taps = lanczos_coefficients(record.input_samples, coordinate)
        rotation = cis(-2pi * record.frequency_offset_hz * coordinate /
                       record.fs) *
            cis(-2pi * residual_offset * position / N)
        for (row, bin) in enumerate(bins)
            factor = rotation * cis(-2pi * (bin - 1) * q / N)
            for tap in eachindex(taps.indices)
                rows[row, taps.indices[tap]] +=
                    factor * taps.coefficients[tap]
            end
        end
    end
    all(isfinite, rows) || error("front-end rows contain a nonfinite value")
    rows
end

"""
The registered receiver-side estimate of the per-sample variance of white
noise at the front-end input, and the pilot-estimate variances it implies.

    numerator = sum_s sum_(k inactive) |full_fft_s[k]|^2
    G         = sum_s sum_(k inactive) sum_j |row_(s,k)[j]|^2
    estimate  = numerator / G
    pilot_noise_s = N * estimate / scale_s^2

Every inactive bin of every symbol enters once.  Nothing is clipped, floored,
trimmed, selected by its gain, or multiplied by a fitted factor.
"""
function _frontend_gain_lane!(gains::Vector{Float64}, bins::Vector{Int},
                              indices::Matrix{Int},
                              coefficients::Matrix{Float64}, counts::Vector{Int},
                              rotations::Vector{ComplexF64},
                              phases::Matrix{ComplexF64}, columns::Vector{Int},
                              buffer::Vector{ComplexF64}, lane::Int, lanes::Int)
    N = length(rotations)
    @inbounds for row in lane:lanes:length(bins)
        fill!(buffer, 0)
        bin = bins[row]
        for q in 0:N - 1
            factor = rotations[q + 1] * phases[q + 1, columns[bin]]
            for tap in 1:counts[q + 1]
                buffer[indices[tap, q + 1]] += factor * coefficients[tap, q + 1]
            end
        end
        gains[row] = sum(abs2, buffer)
    end
    nothing
end

function _frontend_scratch(N, input_samples, bins)
    unique_bins = sort!(unique(bins))
    phases = Matrix{ComplexF64}(undef, N, length(unique_bins))
    columns = zeros(Int, N)
    for (column, bin) in enumerate(unique_bins)
        columns[bin] = column
        for q in 0:N-1
            phases[q + 1, column] = cis(-2pi * (bin - 1) * q / N)
        end
    end
    lanes = min(KERNEL_THREADS, length(unique_bins))
    (; indices=Matrix{Int}(undef, 32, N),
       coefficients=Matrix{Float64}(undef, 32, N), counts=zeros(Int, N),
       rotations=Vector{ComplexF64}(undef, N), phases, columns,
       buffers=[zeros(ComplexF64, input_samples) for _ in 1:lanes])
end

# Keep bounded tap metadata in reusable contiguous heap buffers. Scalar
# coordinates and weights stay local; no large arrays are placed on the stack.
function _lanczos_column!(scratch, column, input_length, coordinate)
    nearest = round(Int, coordinate)
    count = 0
    if abs(coordinate - nearest) <= 8eps(max(abs(coordinate), 1.0))
        if 0 <= nearest < input_length
            count = 1
            scratch.indices[1, column] = nearest + 1
            scratch.coefficients[1, column] = 1.0
        end
    else
        center = floor(Int, coordinate)
        normalization = 0.0
        for tap in center-15:center+16
            distance = coordinate - tap
            weight = sinc(distance) * sinc(distance / 16)
            normalization += weight
            if 0 <= tap < input_length
                count += 1
                scratch.indices[count, column] = tap + 1
                scratch.coefficients[count, column] = weight
            end
        end
        isfinite(normalization) && !iszero(normalization) || error(
            "Lanczos normalization is zero or nonfinite")
        for tap in 1:count
            scratch.coefficients[tap, column] /= normalization
        end
    end
    scratch.counts[column] = count
end

function _frontend_row_gains(problem, frontend, symbol::Integer; bins=nothing, scratch=nothing)
    record = frontend_record(frontend)
    N = size(problem.y, 1)
    Int(problem.m.nc) == N || throw(DimensionMismatch(
        "the modem FFT length differs from the problem"))
    cp = Int(problem.m.np)
    block = Int(Core._blocklen(problem.m))
    block == N + cp || throw(DimensionMismatch(
        "the OFDM block is not one FFT plus its cyclic prefix"))
    symbols = length(problem.locals)
    1 <= symbol <= symbols || throw(ArgumentError("symbol is out of range"))
    symbols * block <= record.payload_samples || throw(DimensionMismatch(
        "the corrected payload is shorter than the frame's OFDM blocks"))
    bins === nothing && (bins = inactive_bins(problem)[symbol])
    all(bin -> 1 <= bin <= N, bins) || throw(ArgumentError(
        "FFT bins must lie in 1:N"))
    residual_offset = Float64(problem.cfo)
    isfinite(residual_offset) || throw(ArgumentError(
        "the selected residual offset must be finite"))
    # Compute row norms directly, retaining only one input-length row per
    # thread. Each bin keeps the reference q/tap accumulation order.
    scratch === nothing && (scratch = _frontend_scratch(N, record.input_samples, bins))
    indices, coefficients, rotations = scratch.indices, scratch.coefficients, scratch.rotations
    @inbounds for q in 0:N - 1
        position = (Int(symbol) - 1) * block + cp + q
        coordinate = record.timing_samples +
            record.time_scale * (record.payload_start + position)
        _lanczos_column!(scratch, q + 1, record.input_samples, coordinate)
        rotations[q + 1] = cis(-2pi * record.frequency_offset_hz * coordinate /
                              record.fs) *
            cis(-2pi * residual_offset * position / N)
    end
    gains = Vector{Float64}(undef, length(bins))
    lanes = min(KERNEL_THREADS, length(bins))
    if lanes == 1
        _frontend_gain_lane!(gains, bins, indices, coefficients, scratch.counts, rotations,
                             scratch.phases, scratch.columns, scratch.buffers[1], 1, 1)
    else
        Threads.@threads :static for lane in 1:lanes
            _frontend_gain_lane!(gains, bins, indices, coefficients, scratch.counts, rotations,
                                 scratch.phases, scratch.columns, scratch.buffers[lane], lane, lanes)
        end
    end
    gains
end

function inactive_noise_estimate(problem, frontend)
    _validate_problem(problem)
    record = frontend_record(frontend)
    N = size(problem.y, 1)
    symbols = length(problem.locals)
    length(problem.scales) == symbols || throw(DimensionMismatch(
        "one scale per symbol is required"))
    all(value -> isfinite(value) && value > 0, problem.scales) ||
        throw(ArgumentError("symbol scales must be finite and positive"))
    bins = inactive_bins(problem)
    sum(length, bins) > 0 || error(
        "the estimate needs at least one inactive FFT bin")
    row_gains = Vector{Vector{Float64}}(undef, symbols)
    scratch = _frontend_scratch(N, record.input_samples, reduce(vcat, bins))
    bin_energies = Vector{Vector{Float64}}(undef, symbols)
    numerator = 0.0
    total_gain = 0.0
    for symbol in 1:symbols
        full_fft = problem.locals[symbol].full_fft
        length(full_fft) == N || throw(DimensionMismatch(
            "a full FFT does not cover every bin"))
        gains = _frontend_row_gains(problem, record, symbol; bins=bins[symbol], scratch)
        energies = Float64[abs2(full_fft[bin]) for bin in bins[symbol]]
        all(value -> isfinite(value) && value > 0, gains) || error(
            "a front-end row gain is not finite and positive")
        all(value -> isfinite(value) && value >= 0, energies) || error(
            "an inactive-bin energy is not finite and nonnegative")
        row_gains[symbol] = gains
        bin_energies[symbol] = energies
        numerator += sum(energies)
        total_gain += sum(gains)
    end
    isfinite(total_gain) && total_gain > 0 || error(
        "the pooled front-end gain is not finite and positive")
    isfinite(numerator) && numerator >= 0 || error(
        "the pooled inactive-bin energy is invalid")
    noise_input_estimate = numerator / total_gain
    pilot_noise = Float64[N * noise_input_estimate / Float64(scale)^2
        for scale in problem.scales]
    all(value -> isfinite(value) && value >= 0, pilot_noise) || error(
        "a pilot-estimate variance is not finite and nonnegative")
    (; definition=:pooled_inactive_bin_energy_over_frontend_row_gain,
       inactive_bins=bins,
       inactive_bin_count=sum(length, bins),
       row_gains, bin_energies, numerator, total_gain,
       pooled_gain_per_bin_over_N=total_gain / (N * sum(length, bins)),
       noise_input_estimate, pilot_noise,
       scales=Float64.(problem.scales),
       residual_offset=Float64(problem.cfo),
       frontend=record,
       clipping=false, gain_floor=false, fitted_multiplier=false,
       bin_selection=false)
end

"""
Derive the adjacent-symbol channel prior from shared diagonal pilots in `C0`.

This is the frozen temporal derivation.  With `pilot_noise === nothing` the
subtracted variance is zero, exactly as in the immediate parent.  Otherwise
`pilot_noise` must be the receiver's own estimate from
`inactive_noise_estimate`; simulation metadata is never accepted.
`temporal_weight` scales the resulting precision after the pilot regression
and registered anchor floor.
"""
function derive_pilot_temporal_prior(problem;
                                     anchor_weight::Real=4.0,
                                     temporal_weight::Real=1.0,
                                     pilot_noise=nothing)
    isfinite(anchor_weight) && anchor_weight > 0 || throw(ArgumentError(
        "pilot-temporal anchor weight must be finite and positive"))
    (temporal_weight == 0.0 || temporal_weight == 1.0) || throw(ArgumentError(
        "pilot-temporal weight must be exactly 0 (regression) or 1 (registered)"))
    symbol_count = length(problem.locals)
    estimated = pilot_noise !== nothing
    subtracted = estimated ? Float64.(collect(pilot_noise)) :
        zeros(Float64, symbol_count)
    length(subtracted) == symbol_count || throw(DimensionMismatch(
        "one pilot-estimate variance per symbol is required"))
    derived = FrozenTemporal.derive_prior(problem;
        anchor_weight=Float64(anchor_weight),
        pilot_noise=subtracted)
    gain = copy(derived.prior.gain)
    base_precision = copy(derived.prior.precision)
    precision = Float64(temporal_weight) .* base_precision
    prior = TemporalPrior(gain, precision)
    records = NamedTuple[]
    sizehint!(records, length(derived.records))
    @inbounds for (index, record) in enumerate(derived.records)
        base = (;
            pair=record.pair,
            shared_pilots=record.shared_pilots,
            gain=record.gain,
            gain_magnitude=record.gain_magnitude,
            gain_phase=record.gain_phase,
            raw=record.raw,
            floor=record.floor,
            floor_active=record.floor_active,
            innovation=record.innovation,
            base_precision=base_precision[index],
            temporal_weight=Float64(temporal_weight),
            precision=precision[index],
            anchor_precision_this=record.anchor_precision_this,
            anchor_precision_next=record.anchor_precision_next)
        push!(records, estimated ? merge(base, (;
            pilot_noise_this=record.pilot_noise_this,
            pilot_noise_next=record.pilot_noise_next,
            noise=record.noise,
            corrected=record.corrected)) : base)
    end
    (; prior, gain, base_precision, precision, records,
       anchor_weight=Float64(anchor_weight),
       temporal_weight=Float64(temporal_weight),
       derivation=:shared_diagonal_pilot_regression_raw_floor,
       noise_subtraction=estimated ?
           :frontend_normalized_inactive_bins : :none,
       noise_metadata_used=false,
       noise_estimate=nothing)
end

"""
The registered prior context for one problem/configuration.

`frontend` is required when `config.noise_subtraction` is one and is ignored
when it is zero.  There is no fallback from one to zero.
"""
function pilot_temporal_context(problem, config::Config=Config();
                                frontend=nothing)
    _validate(config)
    if iszero(config.temporal_weight)
        prior = FrozenTemporal.zero_prior(problem)
        return (; prior,
            gain=copy(prior.gain),
            base_precision=zeros(Float64, length(prior.precision)),
            precision=copy(prior.precision),
            records=NamedTuple[],
            anchor_weight=config.lambda,
            temporal_weight=0.0,
            derivation=:disabled_zero_weight,
            noise_subtraction=:none,
            noise_metadata_used=false,
            noise_estimate=nothing)
    end
    if iszero(config.noise_subtraction)
        return derive_pilot_temporal_prior(problem;
            anchor_weight=config.lambda,
            temporal_weight=config.temporal_weight)
    end
    frontend === nothing && throw(ArgumentError(
        "the registered noise subtraction needs the front-end record"))
    estimate = inactive_noise_estimate(problem, frontend)
    derived = derive_pilot_temporal_prior(problem;
        anchor_weight=config.lambda,
        temporal_weight=config.temporal_weight,
        pilot_noise=estimate.pilot_noise)
    merge(derived, (; noise_estimate=estimate))
end

function _pilot_temporal_context!(workspace::Workspace, problem,
                                  config::Config)
    signature = (config.lambda, config.temporal_weight,
                 config.noise_subtraction)
    if workspace.temporal_signature != signature
        workspace.temporal_context = pilot_temporal_context(
            problem, config; frontend=workspace.frontend)
        workspace.temporal_signature = signature
        !iszero(config.temporal_weight) &&
            (workspace.temporal_prior_derivations += 1)
    end
    workspace.temporal_context
end

"""
Build the frozen temporal-frequency assembly configuration for the quadratic
candidate.

Observation weights are supplied separately.  Frequency smoothness is
unweighted by those robust weights and acts on the correction `C-C0`.
"""
function temporal_config(problem, config::Config=Config();
                         context=pilot_temporal_context(problem, config))
    _validate(config)
    base = Coordinate.Config(
        expected_variance_weight=config.expected_variance_weight,
        channel_anchor_weight=config.lambda,
        channel_smoothness_weight=config.frequency_weight,
        beta=config.beta,
        rho=config.rho)
    robust = FrozenRobust.RobustConfig(base, config.delta)
    FrozenTemporal.TemporalConfig(robust, context.prior)
end

"""Evaluate only the pilot-derived temporal channel term."""
temporal_term(problem, C, prior::TemporalPrior) =
    FrozenTemporal.temporal_term(problem, C, prior)

function _cached_temporal_term!(workspace::Workspace, problem, C, prior::TemporalPrior)
    FrozenTemporal._validate_prior(problem, prior)
    size(C) == size(problem.C0) || throw(DimensionMismatch("channel shape differs"))
    problem === workspace.problem || error("temporal topology workspace belongs to another problem")
    if isempty(workspace.temporal_pairs)
        for symbol in 1:FrozenTemporal.pair_count(problem)
            push!(workspace.temporal_pairs, FrozenTemporal.coupled_indices(problem, symbol))
        end
    end
    pairs = Vector{Float64}(undef, length(workspace.temporal_pairs))
    total = 0.0
    # Topology and iteration order are frozen for this solve; coefficients and
    # channel values are read afresh, retaining the exact reference reduction.
    for symbol in eachindex(workspace.temporal_pairs)
        precision = prior.precision[symbol]
        value = 0.0
        if precision > 0
            gain = prior.gain[symbol]
            @inbounds for (i, j) in workspace.temporal_pairs[symbol]
                value += precision * abs2(C[j] - gain * C[i])
            end
        end
        pairs[symbol] = value
        total += value
    end
    (; value=total, pairs)
end

"""
Evaluate the registered frequency penalty on the channel correction.

For every frozen smooth edge, a response slot contributes only when both
endpoint carriers have valid neighbor indices.  The penalty is

    sum_s frequency_weight/v_s * sum_edges,slots
        |(C_right-C0_right) - (C_left-C0_left)|^2.

It is independent of the pseudo-Huber observation weights.
"""
function frequency_term(problem, C; weight::Real=0.2)
    _validate_problem(problem)
    size(C) == size(problem.C0) || throw(DimensionMismatch(
        "frequency-term channel shape differs from the problem"))
    all(isfinite, C) || throw(ArgumentError(
        "frequency-term channel must be finite"))
    weight64 = Float64(weight)
    (weight64 == 0.0 || weight64 == 0.2) || throw(ArgumentError(
        "frequency weight must be exactly 0 (regression) or 0.2 (registered)"))
    per_symbol = zeros(Float64, length(problem.locals))
    raw_per_symbol = zeros(Float64, length(problem.locals))
    valid_edge_slots = 0
    @inbounds for (symbol, local_problem) in enumerate(problem.locals)
        raw = 0.0
        for (left_slot, right_slot) in local_problem.smooth_edges
            left = local_problem.active[left_slot]
            right = local_problem.active[right_slot]
            for response_slot in axes(C, 1)
                local_problem.neighbor_idx[response_slot, left] != 0 &&
                    local_problem.neighbor_idx[response_slot, right] != 0 ||
                    continue
                delta = (C[response_slot, right, symbol] -
                         problem.C0[response_slot, right, symbol]) -
                        (C[response_slot, left, symbol] -
                         problem.C0[response_slot, left, symbol])
                raw += abs2(delta)
                valid_edge_slots += 1
            end
        end
        raw_per_symbol[symbol] = raw
        per_symbol[symbol] = weight64 * raw /
            Float64(problem.variances[symbol])
    end
    (; value=sum(per_symbol), per_symbol, raw_per_symbol,
       valid_edge_slots, weight=weight64,
       correction_target=:C_minus_C0, robust_weighted=false)
end

"""
Evaluate the registered robust objective.  With `augmented=true`, also
include the frozen-scaled-dual consensus quadratic:

    sum_sk H_delta(E_sk)
      + sum_s lambda*sum(abs2, C_s-C0_s)/v_s
      + sum_s frequency_weight/v_s * sum_edges |Delta(C_s-C0_s)|^2
      + beta*sum_i b_i*(1-b_i)
      + sum_s p_s*sum_(slot,k) |C_(s+1)-a_s*C_s|^2
      + rho/2*sum_edges(b_i-z_e+u_e)^2.

The last term is omitted when `augmented=false`.  The constant
`-rho/2*sum(abs2,u)` from the scaled augmented Lagrangian is intentionally
omitted, as it does not affect either primal block.
"""
function _objective_validated(problem, state::State, plan::Plan,
                              config::Config, augmented::Bool,
                              workspace::Workspace)
    physical = 0.0
    expected_variance = 0.0
    robust_fit = 0.0
    @inbounds for (symbol, local_problem) in enumerate(problem.locals)
        symbols = Core._joint_cz_symbols!(
            workspace.symbols[symbol], local_problem, state.x)
        inverse_variance = 1.0 / Float64(problem.variances[symbol])
        for carrier in local_problem.active
            prediction = zero(ComplexF64)
            row_expected_variance = 0.0
            for response_slot in axes(state.C, 1)
                neighbor = local_problem.neighbor_idx[response_slot, carrier]
                neighbor == 0 && continue
                prediction += state.C[response_slot, carrier, symbol] *
                    symbols[neighbor]
                if local_problem.symbol_slots[neighbor] > 0
                    contribution = inverse_variance *
                        config.expected_variance_weight *
                        abs2(state.C[response_slot, carrier, symbol]) *
                        Core._joint_cz_expected_qpsk_variance(symbols[neighbor])
                    expected_variance += contribution
                    row_expected_variance += contribution
                end
            end
            row_physical = inverse_variance * abs2(
                prediction - problem.y[carrier, symbol])
            physical += row_physical
            isinf(config.delta) ||
                (robust_fit += huber_fit(
                    row_physical + row_expected_variance, config.delta))
        end
    end
    quadratic_fit = physical + expected_variance
    isinf(config.delta) && (robust_fit = quadratic_fit)

    # This is the literal full-array Frobenius anchor from the requested
    # objective.  Padding entries are therefore part of the objective too.
    anchor_normalized = 0.0
    @inbounds for symbol in axes(state.C, 3)
        inverse_variance = 1.0 / Float64(problem.variances[symbol])
        for carrier in axes(state.C, 2), slot in axes(state.C, 1)
            anchor_normalized += inverse_variance * abs2(
                state.C[slot, carrier, symbol] -
                problem.C0[slot, carrier, symbol])
        end
    end
    anchor = config.lambda * anchor_normalized

    binary = 0.0
    @inbounds for bit in eachindex(state.b)
        problem.fixed[bit] && continue
        value = state.b[bit]
        binary += config.beta * value * (1.0 - value)
    end

    consensus = 0.0
    if augmented
        @inbounds for edge in eachindex(plan.parity.variables)
            bit = plan.parity.variables[edge]
            residual = state.b[bit] - state.parity.z[edge] +
                state.parity.dual[edge]
            consensus += 0.5 * config.rho * residual^2
        end
    end
    prior_context = _pilot_temporal_context!(workspace, problem, config)
    temporal_evaluation = _cached_temporal_term!(
        workspace, problem, state.C, prior_context.prior)
    temporal = temporal_evaluation.value
    frequency_evaluation = iszero(config.frequency_weight) ? nothing :
        frequency_term(problem, state.C; weight=config.frequency_weight)
    smoothness = frequency_evaluation === nothing ? 0.0 :
        frequency_evaluation.value
    terms = (; physical, anchor, binary, consensus, expected_variance,
        quadratic_fit, robust_fit, delta=config.delta, temporal,
        smoothness,
        scaled_dual_constant_omitted=augmented,
        full_array_anchor=true)
    # Keep the immediate parent's arithmetic order at delta=Inf.  The finite
    # candidate uses the robust fit exactly once.
    loss = if iszero(config.frequency_weight)
        isinf(config.delta) ?
            physical + expected_variance + anchor + binary + temporal + consensus :
            robust_fit + anchor + binary + temporal + consensus
    elseif isinf(config.delta)
        physical + expected_variance + anchor + smoothness + binary +
            temporal + consensus
    else
        robust_fit + anchor + smoothness + binary + temporal + consensus
    end
    (; loss, terms)
end

function objective(problem, state::State, plan::Plan=prepare(problem);
                   config::Config=Config(), augmented::Bool=false,
                   workspace=nothing)
    _validate(config)
    _validate_state(problem, state, plan)
    work = _workspace(problem, workspace)
    _objective_validated(problem, state, plan, config, augmented, work)
end

"""Evaluate the frozen-`z,u` augmented objective used by the ADMM blocks."""
function augmented_objective(problem, state::State,
                             plan::Plan=prepare(problem);
                             config::Config=Config(), workspace=nothing)
    objective(problem, state, plan; config, augmented=true, workspace)
end

"""
Evaluate the fixed-weight tangent half-quadratic surrogate.

The observation fit is `sum(w*E + huber_dual(w,delta))`; the anchor,
binary term, pilot-temporal prior and optional ADMM augmentation are added
unweighted.  The supplied weights are never modified.
"""
function surrogate(problem, state::State, plan::Plan,
                   weights::AbstractVector{<:Real};
                   config::Config=Config(), augmented::Bool=true,
                   workspace=nothing)
    _validate(config)
    _validate_state(problem, state, plan)
    length(weights) == length(problem.y) || throw(DimensionMismatch(
        "weights differ from the observations"))
    work = _workspace(problem, workspace)
    if isinf(config.delta)
        @inbounds for row in eachindex(weights)
            work.robust_active_rows[row] || continue
            isone(weights[row]) || throw(ArgumentError(
                "delta=Inf parent surrogate requires unit observation weights"))
        end
        # Preserve the immediate parent's separate physical/EV accumulation
        # and final addition order exactly, including its certificate values.
        return _objective_validated(
            problem, state, plan, config, augmented, work).loss
    end
    observation_energies!(work.robust_energies_after, problem, state;
        config, workspace=work)
    fit = 0.0
    @inbounds for row in eachindex(weights)
        work.robust_active_rows[row] || continue
        weight = Float64(weights[row])
        isfinite(weight) && 0.0 < weight <= 1.0 || throw(ArgumentError(
            "active observation weights must lie in (0,1]"))
        fit += weight * work.robust_energies_after[row] +
            huber_dual(weight, config.delta)
    end
    evaluation = _objective_validated(
        problem, state, plan, config, augmented, work)
    terms = evaluation.terms
    iszero(config.frequency_weight) ?
        fit + terms.anchor + terms.binary + terms.temporal + terms.consensus :
        fit + terms.anchor + terms.smoothness + terms.binary +
            terms.temporal + terms.consensus
end

# The signal part of the bit block is exactly the retained expected quadratic
# with its binary term enabled. The
# anchor is constant while C is frozen, so these wrappers reuse the tested
# coordinate machinery.
@inline function _combine_bits_noalloc!(bits::Vector{Int},
                                        coefficients::Vector{ComplexF64})
    count = length(bits)
    count == length(coefficients) || throw(DimensionMismatch(
        "row bit and coefficient counts differ"))
    # Stable insertion sort reproduces the retained sortperm order.  A banded
    # row has at most twice the channel response count, so this small quadratic
    # sort is cheaper than allocating a permutation for every carrier.
    @inbounds for index in 2:count
        bit = bits[index]
        coefficient = coefficients[index]
        cursor = index - 1
        while cursor >= 1 && bits[cursor] > bit
            bits[cursor + 1] = bits[cursor]
            coefficients[cursor + 1] = coefficients[cursor]
            cursor -= 1
        end
        bits[cursor + 1] = bit
        coefficients[cursor + 1] = coefficient
    end
    count <= 1 && return nothing
    write_index = 1
    @inbounds for read_index in 2:count
        if bits[write_index] == bits[read_index]
            coefficients[write_index] += coefficients[read_index]
        else
            write_index += 1
            bits[write_index] = bits[read_index]
            coefficients[write_index] = coefficients[read_index]
        end
    end
    resize!(bits, write_index)
    resize!(coefficients, write_index)
    nothing
end

function _bit_workspace_validated!(problem, state::State,
                                   workspace::Workspace,
                                   observation_weights;
                                   config::Config=Config(),
                                   borrow_buffers::Bool)
    _prepare_bit_scratch!(workspace, problem)
    fill!(workspace.gradient_x, 0.0)
    fill!(workspace.variance_concavity, 0.0)
    empty!(workspace.matrix_rows)
    empty!(workspace.matrix_columns)
    empty!(workspace.matrix_values)
    root_two = sqrt(2.0)
    N = size(problem.y, 1)

    @inbounds for (symbol, local_problem) in enumerate(problem.locals)
        symbols = Core._joint_cz_symbols!(
            workspace.symbols[symbol], local_problem, state.x)
        for carrier in workspace.active_carriers[symbol]
            row = _row_index(N, symbol, carrier)
            weight = Float64(observation_weights[row]) /
                Float64(problem.variances[symbol])
            empty!(workspace.row_bits)
            empty!(workspace.row_coefficients)
            prediction = zero(ComplexF64)
            for response_slot in axes(state.C, 1)
                neighbor = local_problem.neighbor_idx[response_slot, carrier]
                neighbor == 0 && continue
                response = state.C[response_slot, carrier, symbol]
                prediction += response * symbols[neighbor]
                tone = local_problem.symbol_slots[neighbor]
                tone == 0 && continue
                i_bit = local_problem.bit_indices[1, tone]
                j_bit = local_problem.bit_indices[2, tone]
                if !problem.fixed[i_bit]
                    push!(workspace.row_bits, i_bit)
                    push!(workspace.row_coefficients, response / root_two)
                    workspace.variance_concavity[i_bit] += 2.0 * weight *
                        config.expected_variance_weight * abs2(response)
                end
                if j_bit > 0 && !problem.fixed[j_bit]
                    push!(workspace.row_bits, j_bit)
                    push!(workspace.row_coefficients, im * response / root_two)
                    workspace.variance_concavity[j_bit] += 2.0 * weight *
                        config.expected_variance_weight * abs2(response)
                end
            end
            _combine_bits_noalloc!(
                workspace.row_bits, workspace.row_coefficients)
            residual = prediction - problem.y[carrier, symbol]
            for left_position in eachindex(workspace.row_bits)
                left_bit = workspace.row_bits[left_position]
                left_coefficient = workspace.row_coefficients[left_position]
                workspace.gradient_x[left_bit] += 2.0 * weight *
                    real(conj(left_coefficient) * residual)
                for right_position in eachindex(workspace.row_bits)
                    push!(workspace.matrix_rows, left_bit)
                    push!(workspace.matrix_columns,
                        workspace.row_bits[right_position])
                    push!(workspace.matrix_values, 2.0 * weight * real(
                        conj(left_coefficient) *
                        workspace.row_coefficients[right_position]))
                end
            end
        end
    end

    @inbounds for bit in eachindex(workspace.variance_concavity)
        problem.fixed[bit] && continue
        push!(workspace.matrix_rows, bit)
        push!(workspace.matrix_columns, bit)
        push!(workspace.matrix_values, -0.5 * workspace.variance_concavity[bit])
        workspace.gradient_x[bit] -=
            0.5 * workspace.variance_concavity[bit] * state.x[bit]
    end
    cached_K = _refill_sparse_matrix!(workspace, problem.nbits)
    K = borrow_buffers ? cached_K : copy(cached_K)
    Kx = borrow_buffers ? workspace.Kx : similar(workspace.Kx)
    q = borrow_buffers ? workspace.q : similar(workspace.q)
    variance_concavity = borrow_buffers ? workspace.variance_concavity :
        copy(workspace.variance_concavity)
    mul!(Kx, K, state.x)
    @inbounds for bit in eachindex(q)
        q[bit] = workspace.gradient_x[bit] - Kx[bit]
        workspace.diagonal[bit] = K[bit, bit]
    end
    BitWorkspace(K, q, Kx, variance_concavity)
end

function bit_workspace(problem, state::State; config::Config=Config(),
                       workspace=nothing, weights=nothing)
    _validate(config)
    _validate_problem(problem)
    _validate_bit_mapping(problem, state)
    work = _workspace(problem, workspace)
    frozen_weights = _block_weights!(
        work, problem, state, config, weights, :public_bit_workspace)
    _bit_workspace_validated!(
        problem, state, work, frozen_weights; config, borrow_buffers=false)
end

function coordinate_model(workspace::BitWorkspace, problem, state::State,
                          plan::Plan, bit::Integer;
                          config::Config=Config())
    _validate_bit_mapping(problem, state)
    Coordinate.coordinate_model(workspace, problem, state, plan, bit;
        config=_coordinate_config(config))
end

function projected_coordinate_kkt(workspace::BitWorkspace, problem,
                                  state::State,
                                  plan::Plan=prepare(problem);
                                  config::Config=Config())
    _validate_bit_mapping(problem, state)
    Coordinate.projected_coordinate_kkt(workspace, problem, state, plan;
        config=_coordinate_config(config))
end

function bit_sweep!(problem, state::State, plan::Plan=prepare(problem);
                    config::Config=Config(), workspace=nothing,
                    weights=nothing)
    _validate(config)
    _validate_state(problem, state, plan)
    if workspace isa BitWorkspace
        diagonal = Vector{Float64}(undef, problem.nbits)
        @inbounds for bit in eachindex(diagonal)
            diagonal[bit] = workspace.K[bit, bit]
        end
        return _ls_bit_sweep!(
            workspace, problem, state, plan, config.rho, config.beta,
            diagonal)
    end
    work = _workspace(problem, workspace)
    frozen_weights = _block_weights!(
        work, problem, state, config, weights, :public_bit_sweep)
    bit_work = _bit_workspace_validated!(
        problem, state, work, frozen_weights; config, borrow_buffers=false)
    _ls_bit_sweep!(
        bit_work, problem, state, plan, config.rho, config.beta,
        work.diagonal)
end

@inline function _ls_coordinate_gradient_curvature(
        bit_work::BitWorkspace, state::State, plan::Plan, bit::Int,
        rho::Float64, beta::Float64, diagonal::Vector{Float64})
    # Preserve the retained coordinate model's accumulation order exactly.
    b = state.b[bit]
    signal_gradient = -2.0 * (bit_work.q[bit] + bit_work.Kx[bit])
    signal_curvature = 4.0 * diagonal[bit]
    consensus_gradient = 0.0
    @inbounds for edge in plan.variable_edges[bit]
        consensus_gradient += rho * (b - state.parity.z[edge] +
            state.parity.dual[edge])
    end
    gradient = signal_gradient + beta * (1.0 - 2.0b) +
        consensus_gradient
    curvature = signal_curvature - 2.0 * beta +
        rho * length(plan.variable_edges[bit])
    gradient, curvature
end

function _ls_projected_coordinate_kkt(bit_work::BitWorkspace, problem,
                                      state::State, plan::Plan,
                                      rho::Float64, beta::Float64,
                                      diagonal::Vector{Float64})
    projected_squared = 0.0
    maximum_projected = 0.0
    maximum_violation = 0.0
    worst_bit = 0
    free_count = 0
    bound_tolerance = 64eps(Float64)
    @inbounds for bit in eachindex(state.b)
        problem.fixed[bit] && continue
        free_count += 1
        gradient, _ = _ls_coordinate_gradient_curvature(
            bit_work, state, plan, bit, rho, beta, diagonal)
        value = state.b[bit]
        projected = value - clamp(value - gradient, 0.0, 1.0)
        projected_magnitude = abs(projected)
        violation = if value <= bound_tolerance
            max(0.0, -gradient)
        elseif value >= 1.0 - bound_tolerance
            max(0.0, gradient)
        else
            abs(gradient)
        end
        projected_squared += projected_magnitude^2
        if projected_magnitude > maximum_projected
            maximum_projected = projected_magnitude
            worst_bit = bit
        end
        maximum_violation = max(maximum_violation, violation)
    end
    (; maximum_projected_residual=maximum_projected,
       projected_residual_rms=free_count == 0 ? 0.0 :
           sqrt(projected_squared / free_count),
       maximum_kkt_violation=maximum_violation,
       worst_bit, free_coordinates=free_count)
end

function _ls_bit_sweep!(bit_work::BitWorkspace, problem, state::State,
                        plan::Plan, rho::Float64, beta::Float64,
                        diagonal::Vector{Float64})
    maximum_predicted_increase = 0.0
    predicted_objective_change = 0.0
    changed = 0
    @inbounds for bit in eachindex(state.b)
        if problem.fixed[bit]
            state.b[bit] = Float64(problem.fixed_bits[bit])
            state.x[bit] = 1.0 - 2.0state.b[bit]
            continue
        end
        gradient, curvature = _ls_coordinate_gradient_curvature(
            bit_work, state, plan, bit, rho, beta, diagonal)
        old = state.b[bit]
        new = Coordinate._coordinate_minimizer(old, gradient, curvature)
        delta = new - old
        predicted_change = Coordinate._quadratic_change(
            gradient, curvature, delta)
        maximum_predicted_increase = max(maximum_predicted_increase,
            predicted_change)
        predicted_objective_change += predicted_change
        iszero(delta) && continue
        state.b[bit] = new
        delta_x = -2.0delta
        state.x[bit] += delta_x
        for pointer in nzrange(bit_work.K, bit)
            row = bit_work.K.rowval[pointer]
            bit_work.Kx[row] += bit_work.K.nzval[pointer] * delta_x
        end
        changed += 1
    end
    (; workspace=bit_work, changed_coordinates=changed,
       maximum_predicted_increase, predicted_objective_change)
end

@inline function _validate_bit_block_settings(tolerance::Real,
                                              max_sweeps::Integer)
    isfinite(tolerance) && tolerance >= 0 || throw(ArgumentError(
        "bit KKT tolerance must be finite and nonnegative"))
    max_sweeps >= 0 || throw(ArgumentError(
        "bit sweep budget must be nonnegative"))
    nothing
end

@inline function _validate_channel_tolerance(tolerance::Real)
    isfinite(tolerance) && tolerance >= 0 || throw(ArgumentError(
        "channel KKT tolerance must be finite and nonnegative"))
    nothing
end

"""
Solve the frozen-`C,z,u` box-constrained quadratic bit block to its projected
KKT tolerance.  The coordinate order and scalar minimizer match the retained
solver.  The robust objective is evaluated before and after the block, while
the intermediate history accumulates the frozen-weight quadratic coordinate
changes.  The registered solve uses the simultaneous majorized block below;
this cyclic helper is retained only for API compatibility and diagnostics.
"""
function bit_block!(problem, state::State, plan::Plan=prepare(problem);
                    config::Config=Config(), tolerance::Real=1e-8,
                    max_sweeps::Integer=50, workspace=nothing,
                    weights=nothing)
    _validate(config)
    _validate_state(problem, state, plan)
    _validate_bit_block_settings(tolerance, max_sweeps)
    work = _workspace(problem, workspace)
    frozen_weights = _block_weights!(
        work, problem, state, config, weights, :public_cyclic_bit_block)
    _bit_block_validated!(problem, state, plan, config,
        tolerance, max_sweeps, work, frozen_weights, false)
end

function _bit_block_validated!(problem, state::State, plan::Plan,
                               config::Config, tolerance::Real,
                               max_sweeps::Integer,
                               workspace::Workspace,
                               observation_weights,
                               borrow_buffers::Bool)
    _bit_block_validated!(problem, state, plan, config, tolerance,
        max_sweeps, workspace, observation_weights, borrow_buffers, Val(true))
end

function _bit_block_validated!(problem, state::State, plan::Plan,
                               config::Config, tolerance::Real,
                               max_sweeps::Integer,
                               workspace::Workspace,
                               observation_weights,
                               borrow_buffers::Bool,
                               ::Val{RECORD_HISTORY}) where RECORD_HISTORY
    bit_work = _bit_workspace_validated!(
        problem, state, workspace, observation_weights; config, borrow_buffers)
    before_evaluation = _objective_validated(
        problem, state, plan, config, true, workspace)
    before = before_evaluation.loss
    predicted_total = before
    predicted_history = RECORD_HISTORY ? Float64[before] : nothing
    RECORD_HISTORY && sizehint!(
        predicted_history, min(Int(max_sweeps), 1023) + 1)
    initial_kkt = _ls_projected_coordinate_kkt(
        bit_work, problem, state, plan, config.rho, config.beta,
        workspace.diagonal)
    current_kkt = initial_kkt
    sweeps_run = 0
    total_changed_coordinates = 0
    maximum_predicted_increase = 0.0
    converged = current_kkt.maximum_projected_residual <= tolerance
    while !converged && sweeps_run < Int(max_sweeps)
        sweep = _ls_bit_sweep!(bit_work, problem, state, plan,
            config.rho, config.beta, workspace.diagonal)
        sweeps_run += 1
        total_changed_coordinates += sweep.changed_coordinates
        maximum_predicted_increase = max(maximum_predicted_increase,
            sweep.maximum_predicted_increase)
        predicted_total += sweep.predicted_objective_change
        RECORD_HISTORY && push!(predicted_history, predicted_total)
        current_kkt = _ls_projected_coordinate_kkt(
            bit_work, problem, state, plan, config.rho, config.beta,
            workspace.diagonal)
        converged = current_kkt.maximum_projected_residual <= tolerance
    end
    after_evaluation = _objective_validated(
        problem, state, plan, config, true, workspace)
    after = after_evaluation.loss
    (; workspace=bit_work, before, after, sweeps_run,
       sweeps_requested=Int(max_sweeps), tolerance=Float64(tolerance),
       converged, initial_kkt, final_kkt=current_kkt,
       total_changed_coordinates, maximum_predicted_increase,
       predicted_objective_history=predicted_history,
       predicted_actual_discrepancy=predicted_total - after,
       before_terms=before_evaluation.terms,
       after_terms=after_evaluation.terms)
end

"""
Gershgorin majorant transferred from the retained temporal receiver.
The stored K includes -vc/2 on its diagonal. D majorizes K_pos, so
diag(4D-2vc) majorizes the signal Hessian in b. No objective term changes.
"""
function majorizer(K::SparseMatrixCSC{Float64,Int}, vc::AbstractVector{<:Real}, fixed)
    n = size(K, 1)
    size(K, 2) == n == length(vc) == length(fixed) ||
        throw(DimensionMismatch("majorizer dimensions differ"))
    off_diagonal = zeros(Float64, n)
    stored_diagonal = zeros(Float64, n)
    @inbounds for column in 1:n
        for pointer in nzrange(K, column)
            row = rowvals(K)[pointer]
            value = nonzeros(K)[pointer]
            isfinite(value) || error("nonfinite bit matrix")
            if row == column
                stored_diagonal[column] = value
            else
                off_diagonal[column] += abs(value)
            end
        end
    end
    D = zeros(Float64, n)
    diagonal_pos = zeros(Float64, n)
    h = zeros(Float64, n)
    zeroed = 0
    @inbounds for bit in 1:n
        isfinite(vc[bit]) && vc[bit] >= 0 || error("invalid variance curvature")
        diagonal_pos[bit] = stored_diagonal[bit] + 0.5 * vc[bit]
        D[bit] = off_diagonal[bit] + abs(diagonal_pos[bit])
        fixed[bit] && continue
        raw = 4.0 * D[bit] - 2.0 * vc[bit]
        tolerance = 64 * eps(Float64) * (4.0 * D[bit] + 2.0 * vc[bit])
        isfinite(raw) || error("nonfinite majorized bit curvature at bit $bit")
        raw < -tolerance && error("negative majorized curvature at bit $bit")
        zeroed += raw <= tolerance
        h[bit] = raw <= tolerance ? 0.0 : raw
    end
    (; D, h, diagonal_pos, zeroed_curvatures=zeroed, off_diagonal)
end

"""Refill the identical Gershgorin majorant in solve-local storage."""
function _majorizer_cached!(work::Workspace,
                            K::SparseMatrixCSC{Float64,Int},
                            vc::AbstractVector{<:Real}, fixed)
    n = size(K, 1)
    size(K, 2) == n == length(vc) == length(fixed) ==
        length(work.majorizer_h) || throw(DimensionMismatch(
        "cached majorizer dimensions differ"))
    off_diagonal = work.majorizer_off_diagonal
    stored_diagonal = work.majorizer_stored_diagonal
    D = work.majorizer_D
    diagonal_pos = work.majorizer_diagonal_pos
    h = work.majorizer_h
    fill!(off_diagonal, 0.0)
    fill!(stored_diagonal, 0.0)
    fill!(h, 0.0)
    rows = rowvals(K)
    values = nonzeros(K)
    @inbounds for column in 1:n
        for pointer in nzrange(K, column)
            row = rows[pointer]
            value = values[pointer]
            isfinite(value) || error("nonfinite bit matrix")
            if row == column
                stored_diagonal[column] = value
            else
                off_diagonal[column] += abs(value)
            end
        end
    end
    zeroed = 0
    @inbounds for bit in 1:n
        isfinite(vc[bit]) && vc[bit] >= 0 || error(
            "invalid variance curvature")
        diagonal_pos[bit] = stored_diagonal[bit] + 0.5 * vc[bit]
        D[bit] = off_diagonal[bit] + abs(diagonal_pos[bit])
        fixed[bit] && continue
        raw = 4.0 * D[bit] - 2.0 * vc[bit]
        tolerance = 64 * eps(Float64) * (4.0 * D[bit] + 2.0 * vc[bit])
        isfinite(raw) || error("nonfinite majorized bit curvature at bit $bit")
        raw < -tolerance && error("negative majorized curvature at bit $bit")
        zeroed += raw <= tolerance
        h[bit] = raw <= tolerance ? 0.0 : raw
    end
    (; D, h, diagonal_pos, zeroed_curvatures=zeroed, off_diagonal)
end

"""One simultaneous surrogate minimization, with unchanged z and u."""
function bit_update!(b::AbstractVector{Float64}, b0::AbstractVector{<:Real},
                     g::AbstractVector{<:Real}, h::AbstractVector{<:Real},
                     plan::Plan, parity::Parity.ParityState, fixed, fixed_bits;
                     rho::Real, beta::Real)
    n = length(b)
    n == length(b0) == length(g) == length(h) == length(fixed) == length(fixed_bits) ||
        throw(DimensionMismatch("bit update vectors differ"))
    rho64, beta64 = Float64(rho), Float64(beta)
    isfinite(rho64) && rho64 > 0 && isfinite(beta64) && beta64 >= 0 ||
        throw(ArgumentError("invalid surrogate coefficients"))
    changed = 0
    clipped = 0
    @inbounds for bit in 1:n
        if fixed[bit]
            b[bit] = Float64(fixed_bits[bit])
            continue
        end
        isfinite(b0[bit]) && isfinite(g[bit]) && isfinite(h[bit]) && h[bit] >= 0 ||
            error("nonfinite or invalid bit surrogate at bit $bit")
        consensus = 0.0
        edges = plan.variable_edges[bit]
        for edge in edges
            consensus += parity.z[edge] - parity.dual[edge]
        end
        denominator = rho64 * length(edges) - 2beta64 + h[bit]
        isfinite(denominator) && denominator > 0 ||
            error("nonpositive or nonfinite bit denominator at bit $bit")
        unclipped = (rho64 * consensus - g[bit] - beta64 + h[bit] * b0[bit]) / denominator
        isfinite(unclipped) || error("nonfinite bit proposal at bit $bit")
        value = clamp(unclipped, 0.0, 1.0)
        clipped += value != unclipped
        changed += value != b0[bit]
        b[bit] = value
    end
    (; changed_coordinates=changed, clipped_coordinates=clipped)
end

function majorized_bit_block!(problem, state::State, plan::Plan=prepare(problem);
                              config::Config=Config(), tolerance::Real=1e-8,
                              workspace=nothing, weights=nothing)
    _validate(config)
    _validate_state(problem, state, plan)
    _validate_bit_block_settings(tolerance, 0)
    work = _workspace(problem, workspace)
    weight_refresh = weights === nothing ? refresh_observation_weights!(
        work, problem, state, config; phase=:public_majorized_bit_block) : nothing
    frozen_weights = weights === nothing ? work.temporal_observation_weights :
        _block_weights!(work, problem, state, config, weights,
            :public_majorized_bit_block)
    result = _majorized_bit_block_validated!(problem, state, plan, config,
        tolerance, work, frozen_weights)
    merge(result, (; weight_refresh))
end

function _majorized_bit_block_validated!(problem, state::State, plan::Plan,
                                        config::Config, tolerance::Real,
                                        work::Workspace,
                                        observation_weights)
    config.expected_variance_weight <= 1 || throw(ArgumentError(
        "majorized operator requires expected variance weight at most one"))
    bit_work = _bit_workspace_validated!(problem, state, work,
        observation_weights;
        config, borrow_buffers=true)
    before_evaluation = _objective_validated(problem, state, plan, config, true, work)
    # At delta=Inf the registered surrogate delegates to this exact objective
    # with unit weights.  Reuse the already computed scalar so the certificate
    # retains the same arithmetic result without evaluating the cost twice.
    frozen_weight_surrogate_before = isinf(config.delta) ?
        before_evaluation.loss : surrogate(
            problem, state, plan, observation_weights;
            config, augmented=true, workspace=work)
    tangent_touch = _relative_equality(
        before_evaluation.loss, frozen_weight_surrogate_before)
    initial_kkt = _ls_projected_coordinate_kkt(bit_work, problem, state, plan,
        config.rho, config.beta, work.diagonal)
    b0 = work.bit_b0
    copyto!(b0, state.b)
    gradient = work.gradient_x
    @inbounds for bit in eachindex(gradient)
        gradient[bit] = -2.0 * (bit_work.q[bit] + bit_work.Kx[bit])
    end
    curvature = _majorizer_cached!(
        work, bit_work.K, work.variance_concavity, problem.fixed)
    changed = bit_update!(state.b, b0, gradient, curvature.h, plan, state.parity,
        problem.fixed, problem.fixed_bits; rho=config.rho, beta=config.beta)
    surrogate_change = 0.0
    @inbounds for bit in eachindex(state.b)
        state.x[bit] = 1.0 - 2.0 * state.b[bit]
        problem.fixed[bit] && continue
        delta = state.b[bit] - b0[bit]
        surrogate_change += gradient[bit] * delta + 0.5 * curvature.h[bit] * delta^2
        surrogate_change += config.beta *
            (state.b[bit] * (1.0 - state.b[bit]) - b0[bit] * (1.0 - b0[bit]))
        for edge in plan.variable_edges[bit]
            old_residual = b0[bit] - state.parity.z[edge] + state.parity.dual[edge]
            new_residual = state.b[bit] - state.parity.z[edge] + state.parity.dual[edge]
            surrogate_change += 0.5 * config.rho * (new_residual^2 - old_residual^2)
        end
    end
    mul!(bit_work.Kx, bit_work.K, state.x)
    final_kkt = _ls_projected_coordinate_kkt(bit_work, problem, state, plan,
        config.rho, config.beta, work.diagonal)
    after_evaluation = _objective_validated(problem, state, plan, config, true, work)
    frozen_weight_surrogate_after = isinf(config.delta) ?
        after_evaluation.loss : surrogate(
            problem, state, plan, observation_weights;
            config, augmented=true, workspace=work)
    before, after = before_evaluation.loss, after_evaluation.loss
    # The inner Gershgorin majorant upper-bounds the frozen-weight quadratic;
    # that tangent quadratic in turn upper-bounds the nonlinear robust fit.
    surrogate_after = frozen_weight_surrogate_before + surrogate_change
    surrogate_descent = _block_nonincrease(
        frozen_weight_surrogate_before, surrogate_after)
    majorization = _block_nonincrease(
        surrogate_after, frozen_weight_surrogate_after)
    half_quadratic_majorization = _block_nonincrease(
        frozen_weight_surrogate_after, after)
    actual_descent = _block_nonincrease(before, after)
    certificate_passed = tangent_touch.passed && surrogate_descent.passed &&
        majorization.passed && half_quadratic_majorization.passed &&
        actual_descent.passed
    (; before, after, surrogate_after, surrogate_descent, majorization,
       frozen_weight_surrogate_before, frozen_weight_surrogate_after,
       tangent_touch, half_quadratic_majorization,
       actual_descent, certificate_passed, initial_kkt, final_kkt,
       converged=final_kkt.maximum_projected_residual <= tolerance,
       tolerance=Float64(tolerance), total_changed_coordinates=changed.changed_coordinates,
       clipped_coordinates=changed.clipped_coordinates,
       before_terms=before_evaluation.terms, after_terms=after_evaluation.terms,
       conditional_bit_minimization=false, bit_kkt_gate=false,
       bit_kkt_scope=:frozen_weight_quadratic_surrogate,
       conditional_surrogate_exact=false, bit_updates=1)
end

"""
Return the exact ridge solution for one received row.

This allocation-friendly reference helper is retained for tests; the channel
block evaluates the same closed form directly in its preallocated loops:

    argmin_c (|x^T c-y|^2 + lambda*||c-c0||^2)/variance.

The result is

    c0 + conj(x)*(y-x^T*c0)/(||x||^2 + lambda).
"""
function _ridge_row_solution(x, y, c0, variance::Real, lambda::Real)
    length(x) == length(c0) || throw(DimensionMismatch(
        "row symbols and channel anchor differ"))
    all(isfinite, x) && all(isfinite, c0) && isfinite(y) ||
        throw(ArgumentError("finite row data required"))
    isfinite(variance) && variance > 0 || throw(ArgumentError(
        "row variance must be finite and positive"))
    isfinite(lambda) && lambda > 0 || throw(ArgumentError(
        "row anchor lambda must be finite and positive"))
    anchor_prediction = zero(ComplexF64)
    symbol_energy = 0.0
    @inbounds for index in eachindex(x, c0)
        symbol_value = ComplexF64(x[index])
        anchor_prediction += symbol_value * ComplexF64(c0[index])
        symbol_energy += abs2(symbol_value)
    end
    correction = (ComplexF64(y) - anchor_prediction) /
        (symbol_energy + Float64(lambda))
    solution = Vector{ComplexF64}(undef, length(x))
    @inbounds for index in eachindex(x, c0)
        solution[index] = ComplexF64(c0[index]) +
            conj(ComplexF64(x[index])) * correction
    end
    solution
end

function _ridge_row_solution(x::Number, y::Number, c0::Number,
                             variance::Real, lambda::Real)
    only(_ridge_row_solution(ComplexF64[x], y, ComplexF64[c0],
        variance, lambda))
end

"""
Solve the frozen-weight quadratic channel surrogate with the soft bits fixed.

Every stored coefficient is first reset to `C0`, which is the minimizer for
inactive padding under the literal full-array Frobenius anchor. For a valid
row, the expected-symbol variance supplies a diagonal addition to the channel
normal matrix. The remaining data-fit matrix has rank one, so the exact
diagonal-plus-rank-one solution is retained as the exact zero-temporal-weight
parent path.  A positive temporal or frequency weight, or a finite robust
delta, instead uses the frozen checked coupled sparse normal equations below.
At finite delta this is not exact conditional minimization of the nonlinear
robust objective.
"""
function channel_update!(problem, state::State;
                         config::Config=Config(),
                         kkt_tolerance::Real=1e-10,
                         workspace=nothing, weights=nothing)
    _validate(config)
    _validate_problem(problem)
    size(state.C) == size(problem.C0) || throw(DimensionMismatch(
        "state channel shape differs from the problem"))
    _validate_bit_mapping(problem, state)
    _validate_channel_tolerance(kkt_tolerance)
    work = _workspace(problem, workspace)
    weight_refresh = weights === nothing ? refresh_observation_weights!(
        work, problem, state, config; phase=:public_channel_block) : nothing
    frozen_weights = weights === nothing ? work.temporal_observation_weights :
        _block_weights!(work, problem, state, config, weights,
            :public_channel_block)
    result = _channel_update_validated!(problem, state, config,
        kkt_tolerance, work, frozen_weights)
    merge(result, (; weight_refresh))
end

function _independent_channel_update_validated!(problem, state::State,
                                                config::Config,
                                                kkt_tolerance::Real,
                                                workspace::Workspace)
    copyto!(state.C, problem.C0)
    solved_variables = 0
    maximum_absolute_kkt = 0.0
    maximum_relative_kkt = 0.0
    symbol_kkt = NamedTuple[]

    @inbounds for (symbol, local_problem) in enumerate(problem.locals)
        symbols = Core._joint_cz_symbols!(
            workspace.symbols[symbol], local_problem, state.x)
        variance = Float64(problem.variances[symbol])
        symbol_residual_squared = 0.0
        symbol_rhs_squared = 0.0
        symbol_variables = 0

        for carrier in local_problem.active
            anchor_prediction = zero(ComplexF64)
            symbol_energy = 0.0
            row_variables = 0
            for response_slot in axes(state.C, 1)
                neighbor = local_problem.neighbor_idx[response_slot, carrier]
                neighbor == 0 && continue
                row_symbol = symbols[neighbor]
                symbol_variance = local_problem.symbol_slots[neighbor] > 0 ?
                    Core._joint_cz_expected_qpsk_variance(row_symbol) : 0.0
                diagonal = config.lambda +
                    config.expected_variance_weight * symbol_variance
                base = config.lambda / diagonal *
                    problem.C0[response_slot, carrier, symbol]
                anchor_prediction += row_symbol * base
                symbol_energy += abs2(row_symbol) / diagonal
                row_variables += 1
            end
            row_variables == 0 && continue
            observation = problem.y[carrier, symbol]
            correction = (observation - anchor_prediction) /
                (1.0 + symbol_energy)
            for response_slot in axes(state.C, 1)
                neighbor = local_problem.neighbor_idx[response_slot, carrier]
                neighbor == 0 && continue
                row_symbol = symbols[neighbor]
                symbol_variance = local_problem.symbol_slots[neighbor] > 0 ?
                    Core._joint_cz_expected_qpsk_variance(row_symbol) : 0.0
                diagonal = config.lambda +
                    config.expected_variance_weight * symbol_variance
                state.C[response_slot, carrier, symbol] =
                    (config.lambda *
                        problem.C0[response_slot, carrier, symbol] +
                        conj(row_symbol) * correction) / diagonal
            end

            prediction = anchor_prediction + symbol_energy * correction
            row_residual = prediction - observation
            for response_slot in axes(state.C, 1)
                neighbor = local_problem.neighbor_idx[response_slot, carrier]
                neighbor == 0 && continue
                row_symbol = symbols[neighbor]
                anchor = problem.C0[response_slot, carrier, symbol]
                solution = state.C[response_slot, carrier, symbol]
                symbol_variance = local_problem.symbol_slots[neighbor] > 0 ?
                    Core._joint_cz_expected_qpsk_variance(row_symbol) : 0.0
                normal_residual = conj(row_symbol) * row_residual /
                    variance + config.lambda * (solution - anchor) / variance +
                    config.expected_variance_weight * symbol_variance *
                        solution / variance
                rhs = conj(row_symbol) * observation / variance +
                    config.lambda * anchor / variance
                symbol_residual_squared += abs2(normal_residual)
                symbol_rhs_squared += abs2(rhs)
            end
            symbol_variables += row_variables
        end

        absolute_kkt = sqrt(symbol_residual_squared)
        rhs_norm = sqrt(symbol_rhs_squared)
        relative_kkt = absolute_kkt / max(1.0, rhs_norm)
        isfinite(relative_kkt) || error(
            "nonfinite channel normal-equation residual")
        maximum_absolute_kkt = max(maximum_absolute_kkt, absolute_kkt)
        maximum_relative_kkt = max(maximum_relative_kkt, relative_kkt)
        solved_variables += symbol_variables
        push!(symbol_kkt, (; symbol, variables=symbol_variables,
            absolute_residual=absolute_kkt,
            relative_residual=relative_kkt, rhs_norm))
    end

    (; solved_variables, maximum_absolute_kkt, maximum_relative_kkt,
       kkt_tolerance=Float64(kkt_tolerance),
       stationarity_passed=maximum_relative_kkt <= kkt_tolerance,
       symbol_kkt, solver=:rowwise_closed_form_ridge,
       conditional_exact=true, conditional_surrogate_exact=true,
       kkt_scope=:quadratic_parent_and_frozen_weight_surrogate,
       coupled=false, observation_weights_unit=true,
       pseudo_huber_active=false,
       residual_checked_before_mutation=false,
       mutation_performed=true, full_array_padding_reset=true,
       full_array_anchor=true)
end

function _coupled_channel_update_validated!(problem, state::State,
                                            config::Config,
                                            kkt_tolerance::Real,
                                            workspace::Workspace,
                                            observation_weights)
    context = _pilot_temporal_context!(workspace, problem, config)
    frozen_config = temporal_config(problem, config; context)
    cache = workspace.channel_cache
    cache.poisoned && error(
        "the cached channel solver is poisoned after a failed factorization or solve")

    try
        channel = cache.channel
        if channel === nothing
            # Preserve the frozen empty-system behavior.  Registered temporal
            # campaign cases are nonempty; this one-time assembly only guards
            # the general public entry point and is not repeated by the solve.
            # Variable existence depends only on active topology. Avoid an
            # entire throwaway sparse assembly before build_channel_cache.
            nonempty = any(local_problem -> any(carrier ->
                any(slot -> local_problem.neighbor_idx[slot, carrier] != 0,
                    axes(state.C, 1)), local_problem.active), problem.locals)
            if !nonempty
                initial_system = FrozenTemporal.coupled_system(
                    problem, state, observation_weights; config=frozen_config)
                copyto!(state.C, problem.C0)
                return (; solved_variables=0,
                    maximum_absolute_kkt=0.0,
                    maximum_relative_kkt=0.0,
                    system_relative_kkt=0.0,
                    kkt_tolerance=Float64(kkt_tolerance),
                    stationarity_passed=true,
                    symbol_kkt=NamedTuple[],
                    solver=:sparse_cholesky_weighted_normal_equations_coupled,
                    conditional_exact=isinf(config.delta),
                    conditional_surrogate_exact=true,
                    kkt_scope=:frozen_weight_quadratic_surrogate,
                    coupled=true,
                    coupled_entries=initial_system.coupled_entries,
                    observation_weights_unit=all(isone, observation_weights),
                    pseudo_huber_active=isfinite(config.delta),
                    channel_smoothness_weight=config.frequency_weight,
                    residual_checked_before_mutation=true,
                    mutation_performed=true,
                    full_array_padding_reset=true,
                    full_array_anchor=true)
            end
            channel = FrozenSpeed1.build_channel_cache(
                problem, state, observation_weights; config=frozen_config,
                counters=cache.counters)
            cache.channel = channel
        else
            system = FrozenSpeed1.refill!(
                channel, problem, state, observation_weights;
                config=frozen_config, counters=cache.counters)
            cache.counters.numeric_factorization_attempts += 1
            cholesky!(channel.factor, Hermitian(system.normal); check=true)
            cache.counters.numeric_factorizations += 1
        end

        system = FrozenSpeed1.cached_system(channel)
        solution = workspace.channel_solution
        residual = workspace.channel_residual
        resize!(solution, system.variable_count)
        resize!(residual, system.variable_count)
        cache.counters.linear_solve_attempts += 1
        ldiv!(solution, channel.factor, system.rhs)
        cache.counters.linear_solves += 1
        all(isfinite, solution) || error(
            "nonfinite coupled channel solution")
        mul!(residual, Hermitian(system.normal), solution)
        @inbounds for index in eachindex(residual)
            residual[index] -= system.rhs[index]
        end
        blocks = FrozenTemporal.block_residuals(system, residual)
    stationarity_passed =
        blocks.maximum_relative_kkt <= Float64(kkt_tolerance)

    # The normal-equation residual is certified before state.C is changed.
    # A failed certificate therefore cannot expose a partially written channel.
        if !stationarity_passed
            return (; solved_variables=system.variable_count,
            maximum_absolute_kkt=blocks.maximum_absolute_kkt,
            maximum_relative_kkt=blocks.maximum_relative_kkt,
            system_relative_kkt=blocks.system_relative_kkt,
            kkt_tolerance=Float64(kkt_tolerance),
            stationarity_passed=false,
            symbol_kkt=blocks.symbol_kkt,
            solver=:sparse_cholesky_weighted_normal_equations_coupled,
            conditional_exact=false,
            conditional_surrogate_exact=false,
            kkt_scope=:frozen_weight_quadratic_surrogate,
            coupled=true,
            coupled_entries=system.coupled_entries,
            observation_weights_unit=all(isone, observation_weights),
            pseudo_huber_active=isfinite(config.delta),
            channel_smoothness_weight=config.frequency_weight,
            residual_checked_before_mutation=true,
            mutation_performed=false,
            full_array_padding_reset=false,
                full_array_anchor=true)
        end

    # Frozen assembly solves only active coefficients.  Reset the complete
    # stored band first so inactive carriers and invalid edge slots attain the
    # literal full-array anchor minimizer exactly.
        copyto!(state.C, problem.C0)
        @inbounds for (local_id, global_index) in
            enumerate(system.global_indices)
            state.C[global_index] = solution[local_id]
        end
        (; solved_variables=system.variable_count,
       maximum_absolute_kkt=blocks.maximum_absolute_kkt,
       maximum_relative_kkt=blocks.maximum_relative_kkt,
       system_relative_kkt=blocks.system_relative_kkt,
       kkt_tolerance=Float64(kkt_tolerance),
       stationarity_passed=true,
       symbol_kkt=blocks.symbol_kkt,
       solver=:sparse_cholesky_weighted_normal_equations_coupled,
       conditional_exact=isinf(config.delta),
       conditional_surrogate_exact=true,
       kkt_scope=:frozen_weight_quadratic_surrogate,
       coupled=true,
       coupled_entries=system.coupled_entries,
       observation_weights_unit=all(isone, observation_weights),
       pseudo_huber_active=isfinite(config.delta),
       channel_smoothness_weight=config.frequency_weight,
       residual_checked_before_mutation=true,
       mutation_performed=true,
           full_array_padding_reset=true,
           full_array_anchor=true)
    catch
        # A failed numeric factorization or triangular solve can leave the
        # retained CHOLMOD factor unusable; never rebuild it silently.
        cache.poisoned = true
        rethrow()
    end
end

function _channel_update_validated!(problem, state::State,
                                    config::Config,
                                    kkt_tolerance::Real,
                                    workspace::Workspace,
                                    observation_weights)
    iszero(config.temporal_weight) && iszero(config.frequency_weight) &&
        isinf(config.delta) &&
        return _independent_channel_update_validated!(
            problem, state, config, kkt_tolerance, workspace)
    _coupled_channel_update_validated!(
        problem, state, config, kkt_tolerance, workspace,
        observation_weights)
end

function consensus_update!(problem, state::State,
                           plan::Plan=prepare(problem);
                           config::Config=Config())
    _validate(config)
    _validate_state(problem, state, plan)
    _consensus_update_validated!(problem, state, plan, config)
end

function _project_checks_lane!(plan::Parity.ParityPlan, state::Parity.ParityState,
                               lane::Int, lanes::Int)
    checks = length(plan.offsets) - 1
    first_check = fld((lane - 1) * checks, lanes) + 1
    last_check = fld(lane * checks, lanes)
    violated = steps = 0
    @inbounds for check in first_check:last_check
        first_edge = plan.offsets[check]
        last_edge = plan.offsets[check + 1] - 1
        for edge in first_edge:last_edge
            bit = plan.variables[edge]
            state.projection_input[edge] = state.q[bit] + state.dual[edge]
        end
        projection = Parity._project_even_segment!(state.projection_output,
            state.projection_input, state.signs, first_edge, last_edge)
        violated += projection.violated
        steps += projection.bisection_steps
    end
    (violated, steps)
end

function _consensus_update_validated!(problem, state::State, plan::Plan,
                                      config::Config)
    parity_plan, parity_state = plan.parity, state.parity
    Parity._set_q!(parity_state, state.x, problem.fixed, problem.fixed_bits)
    fill!(parity_state.variable_accumulator, 0.0)
    checks = length(parity_plan.offsets) - 1
    lanes = min(KERNEL_THREADS, checks)
    counters = Vector{Tuple{Int,Int}}(undef, lanes)
    # Each check owns a disjoint edge segment, including its Int8 sign buffer.
    # Projection reads the frozen q/dual values; updates wait for this barrier.
    if lanes == 1
        counters[1] = _project_checks_lane!(parity_plan, parity_state, 1, 1)
    else
        Threads.@threads :static for lane in 1:lanes
            counters[lane] = _project_checks_lane!(parity_plan, parity_state, lane, lanes)
        end
    end
    parity_state.projection_calls += checks
    for (violated, steps) in counters
        parity_state.violated_facets += violated
        parity_state.bisection_steps += steps
    end
    # Keep reductions and dual updates in the original edge order, preserving
    # floating-point arithmetic and avoiding races in the shared bit accumulator.
    primal_squared = 0.0
    @inbounds for check in 1:checks
        for edge in parity_plan.offsets[check]:parity_plan.offsets[check + 1]-1
            bit = parity_plan.variables[edge]
            projected = parity_state.projection_output[edge]
            parity_state.variable_accumulator[bit] += projected - parity_state.z[edge]
            parity_state.z[edge] = projected
            residual = parity_state.q[bit] - projected
            parity_state.dual[edge] += residual
            primal_squared += residual * residual
        end
    end
    parity_state.total_updates += 1
    primal_rms = sqrt(primal_squared / parity_plan.edge_count)
    dual_rms = config.rho * sqrt(sum(abs2, parity_state.variable_accumulator) / parity_plan.nbits)
    free_count = count(!, problem.fixed)
    integrality_squared = integrality_max = 0.0
    @inbounds for bit in eachindex(parity_state.q)
        problem.fixed[bit] && continue
        distance = min(parity_state.q[bit], 1.0 - parity_state.q[bit])
        integrality_squared += distance * distance
        integrality_max = max(integrality_max, distance)
    end
    integrality_rms = free_count == 0 ? 0.0 : sqrt(integrality_squared / free_count)
    syndrome = Parity._syndrome_weight(parity_plan, parity_state.hard)
    maximum_abs_b_minus_z = 0.0
    @inbounds for edge in eachindex(parity_plan.variables)
        bit = parity_plan.variables[edge]
        maximum_abs_b_minus_z = max(maximum_abs_b_minus_z,
            abs(state.b[bit] - parity_state.z[edge]))
    end
    (; primal_rms, dual_rms, integrality_rms, integrality_max, syndrome,
       fixed_bits_valid=all(parity_state.hard[problem.fixed] .== problem.fixed_bits[problem.fixed]),
       maximum_abs_b_minus_z)
end

function _consensus_term(state::State, plan::Plan, config::Config)
    consensus = 0.0
    @inbounds for edge in eachindex(plan.parity.variables)
        bit = plan.parity.variables[edge]
        residual = state.b[bit] - state.parity.z[edge] +
            state.parity.dual[edge]
        consensus += 0.5 * config.rho * residual^2
    end
    consensus
end

function _with_current_consensus(evaluation, state::State, plan::Plan,
                                 config::Config)
    consensus = _consensus_term(state, plan, config)
    terms = merge(evaluation.terms, (; consensus))
    loss = if iszero(config.frequency_weight)
        isinf(config.delta) ?
            terms.physical + terms.expected_variance + terms.anchor +
                terms.binary + terms.temporal + consensus :
            terms.robust_fit + terms.anchor + terms.binary + terms.temporal +
                consensus
    elseif isinf(config.delta)
        terms.physical + terms.expected_variance + terms.anchor +
            terms.smoothness + terms.binary + terms.temporal + consensus
    else
        terms.robust_fit + terms.anchor + terms.smoothness + terms.binary +
            terms.temporal + consensus
    end
    (; loss, terms)
end

@inline function _block_nonincrease(before::Real, after::Real)
    tolerance = 1e-10 * max(1.0, abs(Float64(before)))
    finite = isfinite(before) && isfinite(after)
    (; passed=finite && after <= before + tolerance,
       finite, tolerance, change=Float64(after - before))
end

@inline function _relative_equality(left::Real, right::Real)
    tolerance = 1e-10 * max(1.0, abs(Float64(left)), abs(Float64(right)))
    finite = isfinite(left) && isfinite(right)
    residual = abs(Float64(left) - Float64(right))
    (; passed=finite && residual <= tolerance,
       finite, tolerance, residual, left=Float64(left), right=Float64(right))
end

function _bit_failure_reason(bit, monotonicity)
    !monotonicity.finite && return :bit_objective_nonfinite
    !bit.tangent_touch.passed && return :bit_tangent_not_touching
    !bit.surrogate_descent.passed && return :bit_surrogate_increase
    !bit.majorization.passed && return :bit_majorization_violation
    !bit.half_quadratic_majorization.passed &&
        return :bit_half_quadratic_majorization_violation
    :bit_objective_increase
end

function _channel_failure_reason(channel, monotonicity)
    !monotonicity.finite && return :channel_objective_nonfinite
    hasproperty(channel, :tangent_touch) && !channel.tangent_touch.passed &&
        return :channel_tangent_not_touching
    hasproperty(channel, :surrogate_descent) &&
        !channel.surrogate_descent.passed && return :channel_surrogate_increase
    hasproperty(channel, :half_quadratic_majorization) &&
        !channel.half_quadratic_majorization.passed &&
        return :channel_half_quadratic_majorization_violation
    !channel.stationarity_passed && !monotonicity.passed &&
        return :channel_kkt_and_monotonicity_not_met
    !channel.stationarity_passed && return :channel_relative_kkt_not_met
    :channel_objective_increase
end

function _fixed_bits_valid(problem, word)
    @inbounds for bit in eachindex(word)
        if problem.fixed[bit] && word[bit] != problem.fixed_bits[bit]
            return false
        end
    end
    true
end


function _hard_word_owned(problem, state::State)
    word = falses(problem.nbits)
    @inbounds for bit in eachindex(word)
        word[bit] = problem.fixed[bit] ? problem.fixed_bits[bit] :
            state.b[bit] >= 0.5
    end
    word
end

"""
Perform one experimental block-coordinate ADMM update in the order
`b -> C -> (z,u)`.  The bit block is one simultaneous majorized update;
the channel block solves only its frozen-weight quadratic surrogate exactly
to the supplied tolerance.  It is not an exact conditional minimizer of the
finite-delta nonlinear robust objective.
The legacy cyclic settings are recorded for compatibility but do not govern
this bit operator. This does not make the joint bilinear
problem convex and does not supply a global convergence guarantee.
"""
function step!(problem, state::State, plan::Plan=prepare(problem);
               config::Config=Config(),
               bit_kkt_tolerance::Real=1e-8,
               bit_max_sweeps::Integer=50,
               channel_kkt_tolerance::Real=1e-10,
               workspace=nothing)
    _validate(config)
    _validate_state(problem, state, plan)
    _validate_bit_block_settings(bit_kkt_tolerance, bit_max_sweeps)
    _validate_channel_tolerance(channel_kkt_tolerance)
    work = _workspace(problem, workspace)
    _step_validated!(problem, state, plan, config, bit_kkt_tolerance,
        bit_max_sweeps, channel_kkt_tolerance, work)
end

function _step_validated!(problem, state::State, plan::Plan,
                          config::Config,
                          bit_kkt_tolerance::Real,
                          bit_max_sweeps::Integer,
                          channel_kkt_tolerance::Real,
                          work::Workspace)
    attempt = state.steps + 1

    bit_weight_refresh = refresh_observation_weights!(
        work, problem, state, config; phase=:before_bit)
    bit = _majorized_bit_block_validated!(problem, state, plan, config,
        bit_kkt_tolerance, work, work.temporal_observation_weights)
    before_b = bit.before
    after_b = bit.after
    bit_monotonicity = _block_nonincrease(before_b, after_b)
    bit_trace = (; attempt, completed=false, completed_update=nothing,
        stopped_after=:bit_block, channel_ran=false, consensus_ran=false,
        before_b, after_b,
        before_b_terms=bit.before_terms,
        after_b_terms=bit.after_terms,
        bit_monotonicity_tolerance=bit_monotonicity.tolerance,
        bit_monotonicity_passed=bit_monotonicity.passed,
        bit_objective_change=bit_monotonicity.change,
        bit_operator=:simultaneous_gershgorin_majorized,
        bit_weight_refresh,
        bit_updates=1, bit_sweeps=0, bit_sweep_budget=0,
        conditional_bit_minimization=false, bit_kkt_gate=false,
        bit_kkt_tolerance=bit.tolerance,
        bit_kkt_converged=bit.converged,
        bit_initial_kkt=bit.initial_kkt,
        bit_final_kkt=bit.final_kkt,
        bit_changed_coordinates=bit.total_changed_coordinates,
        bit_surrogate_after=bit.surrogate_after,
        bit_frozen_weight_surrogate_before=
            bit.frozen_weight_surrogate_before,
        bit_frozen_weight_surrogate_after=
            bit.frozen_weight_surrogate_after,
        bit_tangent_touch=bit.tangent_touch,
        bit_surrogate_descent=bit.surrogate_descent,
        bit_majorization=bit.majorization,
        bit_half_quadratic_majorization=
            bit.half_quadratic_majorization,
        bit_certificate_passed=bit.certificate_passed,
        bit_nested_certificate_passed=bit.certificate_passed,
        bit_kkt_scope=bit.bit_kkt_scope,
        bit_majorant_gap=bit.surrogate_after -
            bit.frozen_weight_surrogate_after)
    if !bit.certificate_passed || !bit_monotonicity.passed
        return merge(bit_trace, (;
            numerical_status=:failed,
            numerical_reason=_bit_failure_reason(bit, bit_monotonicity)))
    end

    channel_weight_refresh = refresh_observation_weights!(
        work, problem, state, config; phase=:before_channel)
    before_C_evaluation = _objective_validated(
        problem, state, plan, config, true, work)
    before_C = before_C_evaluation.loss
    channel_frozen_weight_surrogate_before = isinf(config.delta) ?
        before_C : surrogate(
            problem, state, plan, work.temporal_observation_weights;
            config, augmented=true, workspace=work)
    channel_tangent_touch = _relative_equality(
        before_C, channel_frozen_weight_surrogate_before)
    channel = _channel_update_validated!(problem, state, config,
        channel_kkt_tolerance, work, work.temporal_observation_weights)
    after_C_evaluation = _objective_validated(
        problem, state, plan, config, true, work)
    after_C = after_C_evaluation.loss
    channel_frozen_weight_surrogate_after = isinf(config.delta) ?
        after_C : surrogate(
            problem, state, plan, work.temporal_observation_weights;
            config, augmented=true, workspace=work)
    channel_surrogate_descent = _block_nonincrease(
        channel_frozen_weight_surrogate_before,
        channel_frozen_weight_surrogate_after)
    channel_half_quadratic_majorization = _block_nonincrease(
        channel_frozen_weight_surrogate_after, after_C)
    channel_monotonicity = _block_nonincrease(before_C, after_C)
    channel_nested_certificate_passed = channel_tangent_touch.passed &&
        channel_surrogate_descent.passed &&
        channel_half_quadratic_majorization.passed &&
        channel_monotonicity.passed && channel.stationarity_passed &&
        channel.conditional_surrogate_exact
    channel_trace = (; channel_ran=true, before_C, after_C,
        before_C_terms=before_C_evaluation.terms,
        after_C_terms=after_C_evaluation.terms,
        channel_weight_refresh,
        channel_frozen_weight_surrogate_before,
        channel_frozen_weight_surrogate_after,
        channel_tangent_touch,
        channel_surrogate_descent,
        channel_half_quadratic_majorization,
        channel_nested_certificate_passed,
        channel_monotonicity_tolerance=channel_monotonicity.tolerance,
        channel_monotonicity_passed=channel_monotonicity.passed,
        channel_objective_change=channel_monotonicity.change,
        channel...)
    if !channel_nested_certificate_passed
        return merge(bit_trace, channel_trace, (;
            stopped_after=:channel_block,
            numerical_status=:failed,
            numerical_reason=_channel_failure_reason(
                channel, channel_monotonicity)))
    end

    consensus = _consensus_update_validated!(problem, state, plan, config)
    state.steps += 1
    after_update_evaluation = _with_current_consensus(
        after_C_evaluation, state, plan, config)
    merge(bit_trace, channel_trace, (;
        step=state.steps, completed=true, completed_update=state.steps,
        stopped_after=:complete_update, consensus_ran=true,
        after_update=after_update_evaluation.loss,
        after_update_terms=after_update_evaluation.terms,
        numerical_status=:passed, numerical_reason=:complete_update_passed),
        consensus)
end

"""
Run a bounded number of experimental least-squares parity-ADMM updates.

`accept_word` is consulted only after a complete update whose thresholded word
has zero syndrome and valid fixed coordinates.  Such acceptance is separate
from continuous ADMM feasibility, convergence, stationarity, or proof that the
relaxed endpoint is binary.
"""
function solve(problem, initial_C, initial_b;
               plan::Plan=prepare(problem), config::Config=Config(),
               iterations::Integer=DEFAULT_MAX_UPDATES,
               bit_kkt_tolerance::Real=1e-8,
               bit_max_sweeps::Integer=50,
               channel_kkt_tolerance::Real=1e-10,
               accept_word::Function=word -> false,
               early_stop_on_accepted::Bool=true,
               workspace=nothing,
               frontend=nothing)
    _validate(config)
    _validate_problem(problem)
    iterations > 0 || throw(ArgumentError("iteration count must be positive"))
    _validate_bit_block_settings(bit_kkt_tolerance, bit_max_sweeps)
    _validate_channel_tolerance(channel_kkt_tolerance)
    state = initialize(problem, initial_C, initial_b; plan)
    work = _workspace(problem, workspace)
    if frontend !== nothing
        record = frontend_record(frontend)
        work.frontend === nothing || work.frontend == record ||
            throw(ArgumentError(
                "the workspace already carries another front-end record"))
        work.frontend = record
    end
    prior_context = _pilot_temporal_context!(work, problem, config)
    traces = NamedTuple[]
    sizehint!(traces, min(Int(iterations), 1024))
    accepted = false
    first_accepted_iteration = nothing
    acceptance_checks = 0
    numerical_status = :passed
    numerical_reason = :all_completed_updates_passed
    numerical_failure_update = nothing
    termination_reason = :iteration_budget_exhausted

    for iteration in 1:Int(iterations)
        update = _step_validated!(problem, state, plan, config,
            bit_kkt_tolerance, bit_max_sweeps,
            channel_kkt_tolerance, work)
        push!(traces, update)
        if !update.completed
            numerical_status = :failed
            numerical_reason = update.numerical_reason
            numerical_failure_update = iteration
            termination_reason = :numerical_failure
            accepted = false
            break
        end
        word = _hard_word_owned(problem, state)
        valid = syndrome_weight(plan, word) == 0 &&
            _fixed_bits_valid(problem, word)
        candidate_accepted = false
        if valid
            acceptance_checks += 1
            candidate_accepted = Bool(accept_word(word))
        end
        if candidate_accepted
            accepted = true
            first_accepted_iteration === nothing &&
                (first_accepted_iteration = iteration)
            if early_stop_on_accepted
                termination_reason = :crc_accepted
                break
            end
        end
    end

    word = _hard_word_owned(problem, state)
    syndrome = syndrome_weight(plan, word)
    known_bits_valid = _fixed_bits_valid(problem, word)
    last_consensus = nothing
    for update in Iterators.reverse(traces)
        if update.consensus_ran
            last_consensus = update
            break
        end
    end
    final_consensus_available = last_consensus !== nothing
    final_consensus_update = final_consensus_available ?
        last_consensus.completed_update : nothing
    final_primal_rms = final_consensus_available ?
        last_consensus.primal_rms : nothing
    final_dual_rms = final_consensus_available ?
        last_consensus.dual_rms : nothing
    final_integrality_rms = final_consensus_available ?
        last_consensus.integrality_rms : nothing
    final_integrality_max = final_consensus_available ?
        last_consensus.integrality_max : nothing
    final_maximum_abs_b_minus_z = final_consensus_available ?
        last_consensus.maximum_abs_b_minus_z : nothing

    trace = (;
        algorithm=iszero(config.frequency_weight) ?
            (isinf(config.delta) ?
                (iszero(config.temporal_weight) ?
                    :expected_quadratic_majorized_parity_admm :
                    :expected_quadratic_pilot_temporal_majorized_parity_admm) :
                :robust_pilot_temporal_majorized_parity_admm) :
            :robust_pilot_temporal_frequency_majorized_parity_admm,
        formulation=iszero(config.frequency_weight) ?
            (isinf(config.delta) ?
                (iszero(config.temporal_weight) ?
                    :experimental_route3_majorized_bit_operator :
                    :experimental_route3_pilot_temporal_majorized_bit_operator) :
                :experimental_route3_robust_pilot_temporal_majorized_bit_operator) :
            :experimental_route3_robust_pilot_temporal_frequency_majorized_bit_operator,
        convergence_class=:nonconvex_block_coordinate_admm,
        parameterization=:full_banded_C_bit_probabilities_edge_replicas,
        x_from_b=:one_minus_two_b,
        iterations_requested=Int(iterations), iterations_run=state.steps,
        update_attempts=length(traces),
        persistent_parity_state=true,
        parity_state_initializations=1,
        exact_local_parity_projections=true,
        channel_solver=iszero(config.temporal_weight) &&
            iszero(config.frequency_weight) && isinf(config.delta) ?
            :rowwise_closed_form_ridge :
            :sparse_cholesky_weighted_normal_equations_coupled,
        conditional_channel_minimization=isinf(config.delta),
        conditional_surrogate_solve_available=true,
        conditional_surrogate_exact=any(
            update -> update.channel_ran, traces) && all(update ->
                !update.channel_ran ||
                (hasproperty(update, :conditional_surrogate_exact) &&
                 update.conditional_surrogate_exact &&
                 update.stationarity_passed), traces),
        channel_kkt_scope=isinf(config.delta) ?
            :quadratic_parent_and_frozen_weight_surrogate :
            :frozen_weight_quadratic_surrogate,
        bit_operator=:simultaneous_gershgorin_majorized,
        conditional_bit_minimization=false, bit_kkt_gate=false,
        bit_updates_per_outer=1,
        full_array_anchor=true,
        variance_scaled_anchor=true,
        lambda=config.lambda, beta=config.beta, rho=config.rho,
        expected_variance_weight=config.expected_variance_weight,
        temporal_weight=config.temporal_weight,
        frequency_weight=config.frequency_weight,
        delta=config.delta,
        data_fit=isinf(config.delta) ?
            :quadratic_expected_observation_energy :
            :pseudo_huber_of_expected_observation_energy,
        robust_objective_counted_once=true,
        half_quadratic_weights=isinf(config.delta) ? :unit_regression :
            :one_per_observation_recomputed_before_each_block,
        weight_refreshes=work.robust_weight_refreshes,
        robust_weight_refreshes=work.robust_weight_refreshes,
        expected_weight_refreshes=sum(
            update -> 1 + (update.channel_ran ? 1 : 0), traces),
        weights_refreshed_before_bit=all(
            update -> hasproperty(update, :bit_weight_refresh), traces),
        weights_refreshed_before_channel=all(
            update -> !update.channel_ran ||
                hasproperty(update, :channel_weight_refresh), traces),
        channel_smoothness_weight=config.frequency_weight,
        frequency_objective_counted_once=true,
        frequency_observation_weighting=:unweighted,
        frequency_correction_target=:C_minus_C0,
        temporal_prior_gain=copy(prior_context.gain),
        temporal_prior_base_precision=copy(prior_context.base_precision),
        temporal_prior_precision=copy(prior_context.precision),
        temporal_prior_records=copy(prior_context.records),
        temporal_prior_derivation=prior_context.derivation,
        temporal_prior_derivations=work.temporal_prior_derivations,
        temporal_prior_cached=work.temporal_prior_derivations == 1,
        temporal_noise_subtraction=prior_context.noise_subtraction,
        temporal_noise_metadata_used=prior_context.noise_metadata_used,
        noise_subtraction=config.noise_subtraction,
        temporal_noise_estimate=prior_context.noise_estimate,
        temporal_noise_estimate_source=iszero(config.noise_subtraction) ?
            :none : :receiver_inactive_fft_bins_and_own_acquisition_record,
        frontend_record_supplied=work.frontend !== nothing,
        frontend_record=work.frontend,
        temporal_observation_weights=isinf(config.delta) ? :unit :
            :eliminated_pseudo_huber_weights,
        pseudo_huber_active=isfinite(config.delta),
        frozen_robust_delta_is_infinite=isinf(config.delta),
        bit_kkt_tolerance=Float64(bit_kkt_tolerance),
        bit_max_sweeps=Int(bit_max_sweeps),
        channel_kkt_tolerance=Float64(channel_kkt_tolerance),
        crc_role=:post_update_acceptance_only,
        acceptance_checks,
        final_consensus_available, final_consensus_update,
        final_primal_rms, final_dual_rms,
        final_integrality_rms, final_integrality_max,
        final_maximum_abs_b_minus_z,
        numerical_status, numerical_reason, numerical_failure_update,
        termination_reason,
        decoder_calls=0, bp_calls=0, minsum_calls=0,
        first_accepted_iteration, accepted, updates=traces)
    (; state, word, syndrome, known_bits_valid, accepted,
       numerical_status, numerical_reason, numerical_failure_update,
       termination_reason, trace)
end

end # module LeastSquaresParityADMM
