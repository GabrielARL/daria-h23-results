module LogErrorTunedBackend

# Performance-only cleanup of the frozen s2-log implementation. Public loss,
# statistics and errors keep their exact original semantics. Only a private
# solve-owned weight stage drops its unused log-fit reduction.
using SHA, TOML
include("daria_speed_backend.jl")

export prepare!, make_config, configuration_record, solve,
       log_fit, log_weight, log_dual

const DIRECTORY = @__DIR__
const ROOT = normpath(joinpath(DIRECTORY, "..", ".."))
const CARD = joinpath(DIRECTORY, "log_error_tuned_card.toml")
const CARD_SHA256 = "ae41586e7c73d42bb410428df8f328309b3d04eb0285b230b6cd4e50369d8cbd"
const ATTEMPT = "DARIA-S2LOG-SPEED-20261211-001"
const LOSS_IDENTITY = :log_expected_residual_energy_derivative_matched
const INSTALLATIONS = IdDict{Module,Any}()
const INSTALL_LOCK = ReentrantLock()

struct LogRobustConfig{C}
    jc::C
    loss_identity::Symbol
end
struct LogTemporalConfig{R,P}
    robust::R
    prior::P
end

file_sha(path) = bytes2hex(open(sha256, path))
check_loss(identity) = identity === LOSS_IDENTITY || error("The explicit logarithmic loss identity changed")

function log_fit(E::Real)
    isfinite(E) && E >= 0 || throw(DomainError(E, "log fit requires finite nonnegative E"))
    2.0 * log1p(Float64(E) / 2.0)
end
function log_weight(E::Real)
    isfinite(E) && E >= 0 || throw(DomainError(E, "log weight requires finite nonnegative E"))
    weight = 2.0 / (2.0 + Float64(E))
    isfinite(weight) && 0 < weight <= 1 || throw(DomainError(weight, "invalid logarithmic tangent weight"))
    weight
end
function log_dual(w::Real)
    isfinite(w) && w > 0 || throw(DomainError(w, "log conjugate requires finite positive w"))
    # Do not use log1p(w-1) globally: for very small positive w, subtraction
    # rounds w-1 to -1 even though log(w) remains finite.
    value = Float64(w)
    2.0 * (value - 1.0 - log(value))
end

@noinline function _throw_energy_domain(E, active)
    # Cold path deliberately preserves the complete original invalid-row
    # payload and error message, including all bad rows in their original order.
    bad = [row for row in eachindex(E) if active[row] && (!isfinite(E[row]) || E[row] < 0)]
    throw(DomainError((; rows=bad, values=Float64.(E[bad])),
        "Active logarithmic energies must be finite and nonnegative; no floor, cap or fallback"))
end

function validate_energies(E, active)
    length(E) == length(active) || throw(DimensionMismatch("Energy and active mask differ"))
    for row in eachindex(E)
        active[row] || continue
        isfinite(E[row]) && E[row] >= 0 || _throw_energy_domain(E, active)
    end
    nothing
end

"""Identical scalar reductions for native/owned objective and weight paths.

Inactive rows are masked before every loss or derivative evaluation. Active
zero energies are valid, with fit=0, weight=1 and dual=0.
"""
function energy_stats!(w, E, active)
    validate_energies(E, active)
    w === nothing || (length(w) == length(E) || throw(DimensionMismatch("Weights and energies differ")))
    w === nothing || fill!(w, 1.0)
    total, minimum_weight, maximum_weight, fit = 0.0, Inf, 0.0, 0.0
    below_half, count_active = 0, 0
    for row in eachindex(E)
        active[row] || continue
        weight = log_weight(E[row])
        w === nothing || (w[row] = weight)
        fit += log_fit(E[row])
        total += weight
        minimum_weight = min(minimum_weight, weight)
        maximum_weight = max(maximum_weight, weight)
        below_half += weight < 0.5
        count_active += 1
    end
    (; robust_fit=fit, weight_mean=count_active == 0 ? 1.0 : total / count_active,
       weight_min=count_active == 0 ? 1.0 : minimum_weight,
       weight_max=count_active == 0 ? 1.0 : maximum_weight,
       weights_below_half=below_half, active_observations=count_active)
end

# Private stage contract: daria_speed_steps reads only the weights and their
# summary fields, never robust_fit. Its solve-owned scratch may be overwritten
# on a failed stage; the public energy_stats! above retains its original
# validation-before-mutation/error precedence and full statistics.
function _weight_stats!(w, E, active)
    length(E) == length(active) || throw(DimensionMismatch("Energy and active mask differ"))
    if w !== nothing && length(w) != length(E)
        validate_energies(E, active)
        throw(DimensionMismatch("Weights and energies differ"))
    end
    w === nothing || fill!(w, 1.0)
    total, minimum_weight, maximum_weight = 0.0, Inf, 0.0
    below_half, count_active = 0, 0
    for row in eachindex(E)
        active[row] || continue
        isfinite(E[row]) && E[row] >= 0 || _throw_energy_domain(E, active)
        weight = log_weight(E[row])
        w === nothing || (w[row] = weight)
        total += weight
        minimum_weight = min(minimum_weight, weight)
        maximum_weight = max(maximum_weight, weight)
        below_half += weight < 0.5
        count_active += 1
    end
    (; weight_mean=count_active == 0 ? 1.0 : total / count_active,
       weight_min=count_active == 0 ? 1.0 : minimum_weight,
       weight_max=count_active == 0 ? 1.0 : maximum_weight,
       weights_below_half=below_half, active_observations=count_active)
end

function array_sha(arrays...)
    io = IOBuffer()
    for array in arrays
        write(io, string(eltype(array)), ':', string(size(array)), '\n')
        write(io, reinterpret(UInt8, vec(collect(array))))
    end
    bytes2hex(sha256(take!(io)))
end

function configuration_record(config::LogTemporalConfig)
    Dict("loss_identity" => String(config.robust.loss_identity), "fit_scale" => 1.0,
        "formula" => "2log1p(E/2)", "weight_formula" => "2/(2+E)",
        "fixed_derivative_matching_constant" => 2.0,
        "coordinate" => Dict(string(name) => getfield(config.robust.jc, name)
            for name in fieldnames(typeof(config.robust.jc))),
        "prior_gain_real" => real.(config.prior.gain), "prior_gain_imag" => imag.(config.prior.gain),
        "prior_precision" => copy(config.prior.precision),
        "prior_sha256" => array_sha(config.prior.gain, config.prior.precision),
        "iterations" => 50, "early_stop_on_accepted" => false,
        "channel_kkt_tolerance" => 1e-10, "nonincrease_tolerance" => 1e-10,
        "pseudo_huber_delta" => "not present or used; explicit fixed logarithmic loss configuration")
end

function make_config(prepared, native)
    prepared.base_solver.JC._validate(native.robust.jc)
    config = LogTemporalConfig(LogRobustConfig(native.robust.jc, LOSS_IDENTITY), native.prior)
    config.robust.jc === native.robust.jc && config.prior === native.prior || error("Prior/coordinate object changed")
    config
end

function install_facades!(holder, base)
    Core.eval(holder, :(const BaseSolver = $base))
    Core.eval(holder, :(const ParentBackend = $(@__MODULE__)))
    definitions = quote
        module LogJR
            const P = getfield(parentmodule(@__MODULE__), :ParentBackend)
            const B = getfield(parentmodule(@__MODULE__), :BaseSolver)
            const Original = B.JR
            const JC = B.JC
            const Core = B.Core
            const RobustConfig = P.LogRobustConfig
            const rows_count = Original.rows_count
            const active_rows = Original.active_rows
            const observation_energies! = Original.observation_energies!
            # Compatibility names are private interfaces, not delta sentinels.
            huber_weight(E, identity) = (P.check_loss(identity); P.log_weight(E))
            huber_fit(E, identity) = (P.check_loss(identity); P.log_fit(E))
            huber_dual(w, identity) = (P.check_loss(identity); P.log_dual(w))
            # Only the original weighted algebra sees this carrier config.
            # It reads jc, not delta, the observation loss or its derivative.
            kernel_config(config::RobustConfig) = Original.RobustConfig(config.jc, Inf)
            function weights(problem, state::JC.State, config::RobustConfig)
                P.check_loss(config.loss_identity)
                E = observation_energies!(zeros(rows_count(problem)), problem, state.C, state.x,
                    config.jc.expected_variance_weight)
                active, w = active_rows(problem), ones(length(E))
                stats = P.energy_stats!(w, E, active)
                (; w, E, active, stats...)
            end
            function objective(problem, state::JC.State, plan::JC.Plan=JC.prepare(problem);
                               config::RobustConfig, augmented::Bool=true)
                P.check_loss(config.loss_identity)
                base = JC.objective(problem, state, plan; config=config.jc, augmented)
                E = observation_energies!(zeros(rows_count(problem)), problem, state.C, state.x,
                    config.jc.expected_variance_weight)
                stats = P.energy_stats!(nothing, E, active_rows(problem))
                t = base.terms
                loss = stats.robust_fit + t.anchor + t.smoothness + t.binary + t.consensus
                (; loss, terms=merge(t, (; robust_fit=stats.robust_fit,
                    quadratic_fit=t.physical + t.expected_variance,
                    loss_identity=config.loss_identity, weight_mean=stats.weight_mean,
                    weight_min=stats.weight_min, weights_below_half=stats.weights_below_half)))
            end
            function surrogate(problem, state::JC.State, plan::JC.Plan, w::AbstractVector{<:Real};
                               config::RobustConfig, augmented::Bool=true)
                P.check_loss(config.loss_identity)
                base = JC.objective(problem, state, plan; config=config.jc, augmented)
                E = observation_energies!(zeros(rows_count(problem)), problem, state.C, state.x,
                    config.jc.expected_variance_weight)
                active = active_rows(problem)
                P.validate_energies(E, active)
                fit = 0.0
                for row in eachindex(E)
                    active[row] || continue
                    fit += w[row] * E[row] + P.log_dual(w[row])
                end
                t = base.terms
                fit + t.anchor + t.smoothness + t.binary + t.consensus
            end
            bit_workspace(problem, state::JC.State, w; config::RobustConfig) =
                Original.bit_workspace(problem, state, w; config=kernel_config(config))
            assemble_channel_system(problem, state::JC.State, w, s, local_problem; config::RobustConfig) =
                Original.assemble_channel_system(problem, state, w, s, local_problem; config=kernel_config(config))
            channel_update!(problem, state::JC.State, w; config::RobustConfig, kwargs...) =
                Original.channel_update!(problem, state, w; config=kernel_config(config), kwargs...)
            channel_kkt(problem, state::JC.State, w; config::RobustConfig, kwargs...) =
                Original.channel_kkt(problem, state, w; config=kernel_config(config), kwargs...)
        end
        module LogJT
            const P = getfield(parentmodule(@__MODULE__), :ParentBackend)
            const B = getfield(parentmodule(@__MODULE__), :BaseSolver)
            const JR = getfield(parentmodule(@__MODULE__), :LogJR)
            const JC, Core, Original = B.JC, B.Core, B.JT
            const TemporalConfig = P.LogTemporalConfig
            const TemporalPrior = Original.TemporalPrior
            const active_prior = Original.active_prior
            const zero_prior = Original.zero_prior
            const pair_count = Original.pair_count
            const coupled_indices = Original.coupled_indices
            const _validate_prior = Original._validate_prior
            const block_residuals = Original.block_residuals
            kernel_config(config::TemporalConfig) = Original.TemporalConfig(JR.kernel_config(config.robust), config.prior)
            function objective(problem, state::JC.State, plan::JC.Plan=JC.prepare(problem);
                               config::TemporalConfig, augmented::Bool=true)
                base = JR.objective(problem, state, plan; config=config.robust, augmented)
                active_prior(config.prior) || return (; loss=base.loss,
                    terms=merge(base.terms, (; temporal=0.0)))
                temporal = Original.temporal_term(problem, state.C, config.prior).value
                (; loss=base.loss + temporal, terms=merge(base.terms, (; temporal)))
            end
            function surrogate(problem, state::JC.State, plan::JC.Plan, w; config::TemporalConfig, augmented::Bool=true)
                base = JR.surrogate(problem, state, plan, w; config=config.robust, augmented)
                active_prior(config.prior) || return base
                base + Original.temporal_term(problem, state.C, config.prior).value
            end
            coupled_system(problem, state::JC.State, w; config::TemporalConfig) =
                Original.coupled_system(problem, state, w; config=kernel_config(config))
            channel_update!(problem, state::JC.State, w; config::TemporalConfig, kwargs...) =
                Original.channel_update!(problem, state, w; config=kernel_config(config), kwargs...)
            channel_kkt(problem, state::JC.State, w; config::TemporalConfig, kwargs...) =
                Original.channel_kkt(problem, state, w; config=kernel_config(config), kwargs...)
        end
        module RX
            const B = getfield(parentmodule(@__MODULE__), :BaseSolver)
            const JT = getfield(parentmodule(@__MODULE__), :LogJT)
            const JR = getfield(parentmodule(@__MODULE__), :LogJR)
            const JC = B.JC
            const _nonincrease = B.RX._nonincrease
            const _exception_record = B.RX._exception_record
            const bit_update! = B.RX.bit_update!
            function majorized_bit_block!(problem, state, plan, w; config)
                solver = getfield(parentmodule(@__MODULE__), :JointCBZTemporalSpeedS2)
                solver.majorized_bit_block!(problem, state, plan, w, solver.SolveCache(); config)
            end
        end
    end
    # A module AST must be evaluated individually at the holder's top level.
    for definition in definitions.args
        definition isa LineNumberNode && continue
        definition isa Expr && definition.head === :module ||
            error("Unexpected non-module facade installation expression")
        Core.eval(holder, definition)
    end
end

function replace_region(source, start, stop, replacement)
    count(start, source) == count(stop, source) == 1 || error("Pinned transform region is not unique")
    first_region, after_region = findfirst(start, source), findfirst(stop, source)
    first(first_region) < first(after_region) || error("Pinned transform regions reversed")
    source[1:prevind(source, first(first_region))] * replacement * source[first(after_region):end]
end

function transformed_objectives(source)
    source = replace_region(source,
        "function _objective_weight_stats(problem::WorkspaceProblem, config::JR.RobustConfig)",
        "# Internal stage weights", """
function _objective_weight_stats(problem::WorkspaceProblem, config::JR.RobustConfig)
    JR.P.check_loss(config.loss_identity)
    stats = JR.P.energy_stats!(nothing, problem.energy, problem.active)
    (; E=problem.energy, active=problem.active, stats...)
end

""")
    source = replace_region(source,
        "function _solve_weights!(problem::WorkspaceProblem, state::JC.State,",
        "# The eliminated weight", """
function _solve_weights!(problem::WorkspaceProblem, state::JC.State,
                         config::JR.RobustConfig; energy_ready::Bool=false)
    JR.P.check_loss(config.loss_identity)
    energy_ready || JR.observation_energies!(problem.energy, problem, state.C, state.x,
        config.jc.expected_variance_weight)
    resize!(problem.daria_weights, length(problem.energy))
    stats = JR.P._weight_stats!(problem.daria_weights, problem.energy, problem.active)
    (; w=problem.daria_weights, E=problem.energy, active=problem.active, stats...)
end

""")
    source = replace_region(source,
        "function _objective_fit_stats(problem::WorkspaceProblem, config::JR.RobustConfig,",
        "function JR.objective(problem::WorkspaceProblem", """
function _objective_fit_stats(problem::WorkspaceProblem, config::JR.RobustConfig,
                              quadratic_fit::Float64)
    JR.P.check_loss(config.loss_identity)
    JR.P.energy_stats!(nothing, problem.energy, problem.active)
end

""")
    source = replace(source, "delta=config.delta" => "loss_identity=config.loss_identity",
        "config.delta" => "config.loss_identity")
    any(text -> occursin(text, source), ("delta_squared", "sqrt(1.0 +", "isinf(config.")) &&
        error("A hardcoded pseudo-Huber objective survived the owned transform")
    source
end

function transformed_native(source)
    count("delta=config.robust.delta", source) == 1 || error("Unexpected native trace config fields")
    transformed = replace(source, "delta=config.robust.delta" => "loss_identity=config.robust.loss_identity",
        "pseudo_huber_of_expected_residual_energy" => "derivative_matched_log_of_expected_residual_energy",
        "pseudo_huber_temporal_prior" => "derivative_matched_log_expected_error_temporal_prior")
    occursin("config.robust.delta", transformed) && error("Native loss selector survived transform")
    transformed
end

function checked_inventory(base)
    file_sha(CARD) == CARD_SHA256 || error("Frozen s2-log performance card changed")
    card = TOML.parsefile(CARD)
    card["attempt_id"] == ATTEMPT && card["registered_before_implementation_and_measurement"] ||
        error("s2-log performance registration missing")
    file_sha(joinpath(DIRECTORY, "log_error_backend.jl")) == card["baseline_backend_sha256"] ||
        error("Frozen baseline logarithmic backend changed")
    DariaSpeedBackend.checked_sources(base)
    plan = TOML.parsefile(joinpath(DIRECTORY, "results", "paper-speed-007", "plan.toml"))
    inventory = Dict{String,String}()
    for (label, digest) in DariaSpeedBackend.source_inventory()
        plan["source_hashes"][basename(label)] == digest || error("Owned source differs from run007: $label")
        inventory[joinpath(ROOT, label)] = digest
    end
    for name in ("log_error_backend.jl", "log_error_test.jl", "log_error_card.toml",
                 "log_error_tuned_backend.jl", "log_error_tuned_test.jl", "log_error_tuned_card.toml")
        path = joinpath(DIRECTORY, name)
        inventory[path] = file_sha(path)
    end
    JC = base.JC
    argument_types = Tuple{NamedTuple,JC.State,JC.Plan}
    native_methods = (which(JC.objective, argument_types), which(base.JR.objective, argument_types),
        which(base.JT.objective, argument_types), which(base.RX.step!, argument_types),
        which(base.S1.channel_update!, Tuple{NamedTuple,JC.State,Vector{Float64},base.S1.SolveCache}),
        which(base.step!, Tuple{NamedTuple,JC.State,JC.Plan,base.SolveCache}))
    # Include native S1/S2 before cache comparison, not only when installing.
    for method in native_methods
        path = String(method.file)
        inventory[path] = file_sha(path)
    end
    inventory
end

function _prepare_current!(base)
    inventory = checked_inventory(base)
    lock(INSTALL_LOCK) do
        if haskey(INSTALLATIONS, base)
            prepared = INSTALLATIONS[base]
            prepared.source_inventory == inventory || error("Frozen logarithmic source inventory changed")
            return prepared
        end
        JC = getfield(base, :JC)
        s1_path = String(which(base.S1.channel_update!,
            Tuple{NamedTuple,JC.State,Vector{Float64},base.S1.SolveCache}).file)
        s2_path = String(which(base.step!, Tuple{NamedTuple,JC.State,JC.Plan,base.SolveCache}).file)
        original_paths = [("native_s1", s1_path), ("native_s2", s2_path),
            ("owned_objectives", joinpath(DIRECTORY, "daria_speed_objectives.jl")),
            ("owned_bit_update", joinpath(DIRECTORY, "daria_speed_bit_update.jl"))]
        transformed_sources = NamedTuple[]
        for (label, path) in original_paths
            source = read(path, String)
            transformed = label in ("native_s1", "native_s2") ? transformed_native(source) :
                label == "owned_objectives" ? transformed_objectives(source) :
                replace(source, "config.robust.delta" => "config.robust.loss_identity")
            push!(transformed_sources, (; label, path, original_sha256=file_sha(path),
                transformed_sha256=bytes2hex(sha256(transformed)), source=transformed))
        end
        holder = Module(gensym(:DerivativeMatchedLogTunedS2))
        install_facades!(holder, base)
        Base.include_string(holder, transformed_sources[1].source, s1_path)
        Base.include_string(holder, transformed_sources[2].source, s2_path)
        solver = Base.invokelatest(getfield, holder, :JointCBZTemporalSpeedS2)
        workspace = Module(gensym(:DerivativeMatchedLogTunedOwnedWorkspace))
        for (name, value) in ((:S2, solver), (:JT, Base.invokelatest(getfield, solver, :JT)),
            (:JR, Base.invokelatest(getfield, solver, :JR)), (:JC, JC), (:RC, base.Core))
            Core.eval(workspace, :(const $(name) = $value))
        end
        transformed_map = Dict(record.path => record.source for record in transformed_sources[3:4])
        Core.eval(workspace, quote
            const TRANSFORMED = $transformed_map
            function include(path::AbstractString)
                resolved = isabspath(path) ? normpath(path) : normpath(joinpath($DIRECTORY, path))
                haskey(TRANSFORMED, resolved) ? Base.include_string($workspace, TRANSFORMED[resolved], resolved) :
                    Base.include($workspace, resolved)
            end
        end)
        Base.include(workspace, joinpath(DIRECTORY, "daria_speed_workspace.jl"))
        Base.invokelatest(getfield, solver, :Core) === base.Core &&
            Base.invokelatest(getfield, workspace, :RC) === base.Core || error("Log backend core mismatch")
        prepared = (; solver, backend=workspace, base_solver=base, loss_identity=LOSS_IDENTITY,
            source_inventory=inventory, transformed_sources, attempt_id=ATTEMPT)
        INSTALLATIONS[base] = prepared
        prepared
    end
end

prepare!(base::Module) = Base.invokelatest(_prepare_current!, base)

function solve(prepared, raw, C0, b0; owned=true, kwargs...)
    problem = owned ? prepared.backend.wrap_problem(raw) : raw
    prepared.solver.solve(problem, C0, b0; kwargs...)
end

end # module
