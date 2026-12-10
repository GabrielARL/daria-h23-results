module CompatibleDARIA

using SHA, TOML

export decode_variant, variant_ids, recommended_iterations, load_variant!, source_record

const SOURCE_DIR = joinpath(@__DIR__, "sources", "daria")
const MANIFEST = TOML.parsefile(joinpath(SOURCE_DIR, "manifest.toml"))
const SOURCES = Dict(Symbol(x["id"]) => x for x in MANIFEST["sources"])
const MODULES = IdDict{Module,Dict{Symbol,Module}}()
const SPEEDS = [
    :speed_s1 => :JointCBZTemporalSpeedS1,
    :speed_s2 => :JointCBZTemporalSpeedS2,
    :speed_s3 => :JointCBZTemporalSpeedS3,
    :speed_s5 => :JointCBZTemporalSpeedS5,
    :speed_s6 => :JointCBZTemporalSpeedS6,
    :schedule_01 => :JointCBZTemporalSchedule01,
    :channel_pcg_01 => :JointCBZTemporalChannelPCG01,
    :terminal_c_elision_01 => :JointCBZTemporalTerminalCElision01,
    :objective_carry_01 => :JointCBZTemporalObjectiveCarry01,
    :objective_carry_02 => :JointCBZTemporalObjectiveCarry02,
    :objective_carry_03 => :JointCBZTemporalObjectiveCarry03,
]
const FOUNDATIONS = Dict(:projected_gradient => :ParityADMM,
    :coordinate => :CoordinateADMM, :robust => :RobustObjective,
    :temporal_coordinate => :TemporalObjective, :paper_daria => :TemporalReceiver)
const OBJECTIVES = [:ls_parity, :ls_beta, :ls_ev, :scaled_anchor, :majorized,
    :exact_ev, :pilot_temporal, :robust_pilot_temporal,
    :frequency_pilot_temporal, :full, :normalized]
const ABLATIONS = [:coef_two_term, :coef_beta_only, :coef_temporal_only,
    :coef_quadratic_core, :coef_freq_ev, :coef_freq, :coef_ev]
const ALIASES = Dict(:speed01 => :speed_s5, :speed02 => :speed_s6,
    :S1 => :speed_s1, :S2 => :speed_s2, :S3 => :speed_s3,
    :S5 => :speed_s5, :S6 => :speed_s6,
    :ls_parity_admm => :ls_parity, :normalized_error => :normalized)

canonical(id) = get(ALIASES, Symbol(id), Symbol(id))
variant_ids() = vcat(sort!(collect(keys(FOUNDATIONS))), OBJECTIVES, ABLATIONS, first.(SPEEDS))

"""Native update policy. S3 uses exactly ten updates at SNR <= 2 dB."""
function recommended_iterations(id, context)
    id = canonical(id)
    id == :speed_s3 && return context.snr_db <= 2.0 ? 10 : 50
    # The pinned ls-parity-admm-red-h1-curve-001 campaign registers 50 updates.
    id == :ls_parity && return 50
    id == :projected_gradient && return context.problem.m.iterative_refinement_rounds
    50
end

function checked_source(key)
    record = SOURCES[key]
    path = joinpath(SOURCE_DIR, record["file"])
    bytes2hex(open(sha256, path)) == record["sha256"] || error("DARIA source hash changed: $key")
    path
end

function source_record(id; optimized=false)
    id = canonical(id)
    key = id in ABLATIONS || id == :normalized ? :full : id
    optimized && id == :normalized && (key = :normalized_optimized)
    haskey(SOURCES, key) && return SOURCES[key]
    Dict("id" => String(id), "source" => "frozen CAJODE.$(get(FOUNDATIONS,id,:unknown))",
         "sha256" => "runtime-source-reported-separately")
end

function _bind!(holder, name, value)
    Core.eval(holder, :(const $(name) = $value))
end

"""Load hash-checked source while retaining the one frozen coordinate type universe."""
function load_variant!(id, context; optimized=false)
    id = canonical(id)
    id in variant_ids() || throw(ArgumentError("unregistered DARIA variant: $id"))
    cajode = context.cajode
    haskey(FOUNDATIONS,id) && return getproperty(cajode, FOUNDATIONS[id])
    modules = get!(MODULES,cajode) do
        Dict{Symbol,Module}()
    end
    if id in first.(SPEEDS)
        if !haskey(modules,:speed_s1)
            holder = Module(gensym(:CompatibleSpeedSources))
            _bind!(holder,:RX,cajode.TemporalReceiver)
            for (key,name) in SPEEDS
                Base.include(holder,checked_source(key))
                solver = Base.invokelatest(getfield,holder,name)
                if Base.invokelatest(isdefined,solver,:JC)
                    Base.invokelatest(getfield,solver,:JC) === cajode.CoordinateADMM || error("mixed coordinate types")
                end
                modules[key] = solver
            end
        end
        return modules[id]
    end
    key = id in ABLATIONS || id == :normalized ? :full : id
    optimized && id == :normalized && (key=:normalized_optimized)
    get!(modules,key) do
        holder=Module(gensym(:CompatibleObjectiveSource))
        _bind!(holder,:CoordinateADMM,cajode.CoordinateADMM)
        Base.include(holder,checked_source(key))
        solver=Base.invokelatest(getfield,holder,:LeastSquaresParityADMM)
        Base.invokelatest(getfield,solver,:Coordinate) === cajode.CoordinateADMM || error("mixed coordinate types")
        Base.invokelatest(getfield,solver,:Core) === context.core || error("mixed receiver types")
        solver
    end
end

function objective_keywords(id)
    common=(lambda=4.0,beta=0.8,expected_variance_weight=1.0,rho=3.0)
    id == :ls_parity && return (lambda=4.0,rho=3.0)
    id == :ls_beta && return (lambda=4.0,beta=0.8,rho=3.0)
    id in (:ls_ev,:scaled_anchor,:majorized) && return common
    id == :exact_ev && return merge(common,(beta=0.0,temporal_weight=0.0,delta=Inf,frequency_weight=0.0,noise_subtraction=0.0))
    temporal=merge(common,(temporal_weight=1.0,))
    id == :pilot_temporal && return temporal
    robust=merge(temporal,(delta=0.926,))
    id == :robust_pilot_temporal && return robust
    frequency=merge(robust,(frequency_weight=0.2,))
    id == :frequency_pilot_temporal && return frequency
    full=merge(frequency,(noise_subtraction=1.0,))
    id == :full && return full
    id == :normalized && return merge(full,(delta=Inf,))
    id == :coef_two_term && return merge(full,(beta=0.0,expected_variance_weight=0.0,temporal_weight=0.0,delta=Inf,frequency_weight=0.0,noise_subtraction=0.0))
    id == :coef_beta_only && return merge(full,(expected_variance_weight=0.0,temporal_weight=0.0,delta=Inf,frequency_weight=0.0,noise_subtraction=0.0))
    id == :coef_temporal_only && return merge(full,(beta=0.0,expected_variance_weight=0.0,delta=Inf,frequency_weight=0.0))
    id == :coef_quadratic_core && return merge(full,(expected_variance_weight=0.0,delta=Inf,frequency_weight=0.0))
    id == :coef_freq_ev && return merge(full,(expected_variance_weight=0.0,frequency_weight=0.0))
    id == :coef_freq && return merge(full,(frequency_weight=0.0,))
    id == :coef_ev && return merge(full,(expected_variance_weight=0.0,))
    error("no registered coefficients for $id")
end

# The plan contains graph topology only, and solve never mutates it. Cache keys
# include every check edge and the module identity; different code graphs cannot
# share a plan by accident. Frame-dependent priors and workspaces are never cached.
function topology_key(context)
    io=IOBuffer()
    write(io,Int64(context.problem.nbits))
    for check in context.problem.code.check_vars
        write(io,Int64(length(check)))
        for bit in check
            write(io,Int64(bit))
        end
    end
    (context.cajode.CoordinateADMM,bytes2hex(sha256(take!(io))))
end

function prepare_plan(context, optimized)
    prepare=context.cajode.CoordinateADMM.prepare
    optimized || return Base.invokelatest(prepare,context.problem)
    plans=get!(context.cache,:daria_immutable_parity_plans) do
        Dict{Any,Any}()
    end
    get!(plans,topology_key(context)) do
        Base.invokelatest(prepare,context.problem)
    end
end

function temporal_config(context)
    ca=context.cajode
    coordinate=Base.invokelatest(ca.CoordinateADMM.Config)
    robust=Base.invokelatest(ca.RobustObjective.RobustConfig,coordinate,0.926)
    noise=Base.invokelatest(ca.TemporalObjective.pilot_noise_variance,context.problem,context.noise_power)
    prior=Base.invokelatest(ca.TemporalObjective.derive_prior,context.problem;
                           anchor_weight=coordinate.channel_anchor_weight,pilot_noise=noise)
    Base.invokelatest(ca.TemporalObjective.TemporalConfig,robust,prior.prior)
end

"""Common-input receiver adapter. Setup and solve allocations are reported separately.

`optimized=true` caches immutable graph topology only for historical objectives;
the normalized objective additionally selects its already optimized source.
Each invocation allocates a fresh mutable state, cache and workspace. No payload
truth enters decoding. CRC acceptance is recorded but does not end the budget.
"""
function decode_variant(variant_id,context;optimized=false)
    id=canonical(variant_id)
    solver=Base.invokelatest(load_variant!,id,context;optimized)
    Base.invokelatest(_decode_loaded,id,context,solver;optimized)
end

function _decode_loaded(id,context,solver;optimized=false)
    setup=@timed begin
        plan=prepare_plan(context,optimized)
        iterations=Int(context.iterations)
        iterations > 0 || throw(ArgumentError("iterations must be positive"))
        kwargs=(plan=plan,iterations=iterations,accept_word=context.accept_word,
                early_stop_on_accepted=false,channel_kkt_tolerance=1e-10)
        solve_problem=context.problem
        if id == :projected_gradient
            config=nothing
            # The historical receiver wrapper disables the polynomial parity
            # penalty when exact check-local polytopes are active. Retain that
            # objective without temporarily mutating the shared receiver.
            receiver=deepcopy(context.problem.m)
            receiver.parity_penalty_weight=0.0
            solve_problem=merge(context.problem,(m=receiver,))
            effective=(rho=context.problem.m.lagrangian_penalty,
                outer_steps=iterations,consensus_updates_per_round=4,
                gradient_steps_per_round=context.problem.m.projected_gradient_steps,
                initial_step=context.problem.m.projected_gradient_step_size,max_backtracks=16)
            kwargs=merge((plan=plan.parity,),effective)
        elseif id in OBJECTIVES || id in ABLATIONS
            effective=objective_keywords(id)
            config=Base.invokelatest(solver.Config;effective...)
            if get(effective,:noise_subtraction,0.0) == 1.0
                context.frontend === nothing && throw(ArgumentError("$id requires authenticated frontend metadata"))
            end
            workspace=Base.invokelatest(solver.prepare_workspace,context.problem)
            kwargs=merge(kwargs,(config=config,workspace=workspace,
                bit_kkt_tolerance=1e-8,bit_max_sweeps=50))
            if id == :exact_ev || id == :full || id == :normalized || id in ABLATIONS
                kwargs=merge(kwargs,(frontend=context.frontend,))
            end
        elseif id == :coordinate
            config=Base.invokelatest(solver.Config)
            effective=NamedTuple{fieldnames(typeof(config))}(Tuple(getfield(config,n) for n in fieldnames(typeof(config))))
            kwargs=merge(kwargs,(config=config,bit_kkt_tolerance=1e-8,bit_max_sweeps=50))
        elseif id == :robust
            config=Base.invokelatest(solver.RobustConfig;delta=0.926)
            effective=(delta=0.926,expected_variance_weight=1.0,channel_anchor_weight=4.0,channel_smoothness_weight=0.2,beta=0.8,rho=3.0)
            kwargs=merge(kwargs,(config=config,bit_kkt_tolerance=1e-8,bit_max_sweeps=50))
        else
            config=temporal_config(context)
            effective=(delta=0.926,expected_variance_weight=1.0,channel_anchor_weight=4.0,channel_smoothness_weight=0.2,beta=0.8,rho=3.0,
                       temporal_prior=:native_pilot_noise_variance)
            kwargs=merge(kwargs,(config=config,))
            if id == :temporal_coordinate
                kwargs=merge(kwargs,(bit_kkt_tolerance=1e-8,bit_max_sweeps=50))
            elseif id == :speed_s3
                kwargs=merge(kwargs,(specified_snr_db=context.snr_db,))
            end
        end
        (;kwargs,effective,solve_problem)
    end
    solved=@timed if id == :projected_gradient
        initial=(C=copy(context.problem.C0),x=1.0 .- 2.0 .* context.initial_b)
        Base.invokelatest(solver.solve,setup.value.solve_problem,initial;setup.value.kwargs...)
    else
        Base.invokelatest(solver.solve,context.problem,context.problem.C0,context.initial_b;setup.value.kwargs...)
    end
    raw=solved.value
    word=BitVector(id == :projected_gradient ? raw.best_word : raw.word)
    syndrome=count(check -> isodd(count(bit -> word[bit],check)),context.problem.code.check_vars)
    known_bits_valid=word[context.problem.fixed] == context.problem.fixed_bits[context.problem.fixed]
    numerical_status=hasproperty(raw,:numerical_status) ? raw.numerical_status : :not_reported
    iterations_run=hasproperty(raw.trace,:iterations_run) ? raw.trace.iterations_run : raw.trace.consensus_updates
    source=source_record(id;optimized)
    if haskey(FOUNDATIONS,id)
        source_path=String(first(methods(solver.solve)).file)
        isfile(source_path) || error("cannot resolve frozen source for $id: $source_path")
        source=Dict("source"=>source_path,"sha256"=>bytes2hex(open(sha256,source_path)))
    end
    (;variant_id=id,optimized,word,payload=context.payload_from_word(word),syndrome,
      known_bits_valid,numerical_status,iterations_run,requested_iterations=Int(context.iterations),
      iteration_unit=id==:projected_gradient ? :consensus_update : :admm_update,
      requested_iteration_unit=id==:projected_gradient ? :outer_round : :admm_update,
      raw_result=raw,solve_seconds=solved.time,allocated_bytes=solved.bytes,
      gc_seconds=solved.gctime,setup_seconds=setup.time,setup_allocated_bytes=setup.bytes,
      source_sha256=source["sha256"],source_path=source["source"],
      effective_config=setup.value.effective,
      optimization=optimized ? (id==:normalized ? :optimized_normalized_source_and_immutable_plan : :immutable_parity_plan_reuse) : :original,
      timing_boundary=:solver_only_setup_separately_reported)
end

end
