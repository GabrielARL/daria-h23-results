module CompatibleDARIA

using SHA, TOML
include("speed_s6_owned.jl")
include("daria_speed_backend.jl")

export decode_variant, variant_ids, recommended_iterations, load_variant!, source_record,
       compare_results, prepare_speed_backend!

const SOURCE_DIR = joinpath(@__DIR__, "sources", "daria")
const MANIFEST = TOML.parsefile(joinpath(SOURCE_DIR, "manifest.toml"))
const SOURCES = Dict(Symbol(x["id"]) => x for x in MANIFEST["sources"])
const MODULES = IdDict{Module,Dict{Symbol,Module}}()
const PROVENANCE = IdDict{Module,Any}()
const OWNED_S6_TRANSFORMS = IdDict{Module,String}()
const WORKSPACE_SPEED_IDS = (:paper_daria,:speed_s1,:speed_s2)
prepare_speed_backend!(solver::Module)=DariaSpeedBackend.prepare_speed_backend!(solver)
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
const FROZEN_SPEED_IDS = (:speed_s1,:speed_s2,:speed_s3)
const S4_SPEED_IDS = Tuple(first(p) for p in SPEEDS if first(p) ∉ FROZEN_SPEED_IDS)
const S4_STACK_IDS = (:s4_coordinate,:s4_robust,:s4_temporal,:s4_receiver,
                      :s4_speed_s1,:s4_speed_s2,:s4_parity)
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
    if haskey(FOUNDATIONS,id)
        if optimized && id==:paper_daria
            native=load_variant!(:speed_s2,context;optimized=false)
            Base.invokelatest(prepare_speed_backend!,native)
        end
        return getproperty(cajode, FOUNDATIONS[id])
    end
    modules = get!(MODULES,cajode) do
        Dict{Symbol,Module}()
    end
    if id in FROZEN_SPEED_IDS
        if !haskey(modules,:speed_s1)
            holder = Module(gensym(:CompatibleSpeedSources))
            _bind!(holder,:RX,cajode.TemporalReceiver)
            loaded=Dict{Symbol,Module}()
            for (key,name) in SPEEDS
                key in FROZEN_SPEED_IDS || continue
                Base.include(holder,checked_source(key))
                solver = Base.invokelatest(getfield,holder,name)
                if Base.invokelatest(isdefined,solver,:JC)
                    Base.invokelatest(getfield,solver,:JC) === cajode.CoordinateADMM || error("mixed coordinate types")
                end
                Base.invokelatest(getfield,solver,:Core) === context.core || error("mixed receiver types")
                loaded[key] = solver
            end
            merge!(modules,loaded)
        end
        if optimized && id in WORKSPACE_SPEED_IDS
            Base.invokelatest(prepare_speed_backend!,modules[:speed_s2])
        end
        return modules[id]
    end
    if id in S4_SPEED_IDS
        if !haskey(modules,:archived_s4_facade)
            # S4 has a distinct ParityState layout. Load the complete original
            # include hierarchy rather than replacing methods in the shared
            # frozen universe. All seven files are pinned immutable Git blobs.
            foreach(checked_source,S4_STACK_IDS)
            holder=Module(gensym(:ArchivedS4SpeedSources))
            Base.include(holder,checked_source(:s4_speed_s1))
            Base.include(holder,checked_source(:s4_speed_s2))
            s1=Base.invokelatest(getfield,holder,:JointCBZTemporalSpeedS1)
            Base.invokelatest(getfield,s1,:Core) === context.core || error("mixed receiver types in S4 stack")
            facade=Module(gensym(:ArchivedS4CAJODE))
            for (name,source_name) in ((:CoordinateADMM,:JC),(:RobustObjective,:JR),
                                      (:TemporalObjective,:JT),(:TemporalReceiver,:RX))
                _bind!(facade,name,Base.invokelatest(getfield,s1,source_name))
            end
            coordinate=Base.invokelatest(getfield,s1,:JC)
            _bind!(facade,:ParityADMM,Base.invokelatest(getfield,coordinate,:Parity))
            # Populate only after the whole stack loaded, so partial load errors
            # cannot leave an apparently complete backend in the module cache.
            loaded=Dict{Symbol,Module}()
            for (key,name) in SPEEDS
                key in S4_SPEED_IDS || continue
                Base.include(holder,checked_source(key))
                solver=Base.invokelatest(getfield,holder,name)
                Base.invokelatest(getfield,solver,:JC) === coordinate || error("mixed coordinate types in S4 stack")
                Base.invokelatest(getfield,solver,:Core) === context.core || error("mixed receiver types in S4 stack")
                loaded[key]=solver
            end
            merge!(modules,loaded)
            modules[:archived_s4_facade]=facade
        end
        if id==:speed_s6 && optimized
            return get!(modules,:speed_s6_owned) do
                loaded=Base.invokelatest(DARIAOwnedSpeedS6.load_solver,
                    checked_source(:speed_s6),modules[:speed_s5])
                OWNED_S6_TRANSFORMS[loaded.solver]=loaded.transformed_sha256
                loaded.solver
            end
        end
        return modules[id]
    end
    key = id in ABLATIONS || id == :normalized ? :full : id
    optimized && id == :normalized && (key=:normalized_optimized)
    loaded=get!(modules,key) do
        holder=Module(gensym(:CompatibleObjectiveSource))
        _bind!(holder,:CoordinateADMM,cajode.CoordinateADMM)
        Base.include(holder,checked_source(key))
        solver=Base.invokelatest(getfield,holder,:LeastSquaresParityADMM)
        Base.invokelatest(getfield,solver,:Coordinate) === cajode.CoordinateADMM || error("mixed coordinate types")
        Base.invokelatest(getfield,solver,:Core) === context.core || error("mixed receiver types")
        solver
    end
    if optimized && id==:normalized
        Base.invokelatest(DariaSpeedBackend.prepare_normalized_backend!,loaded)
    end
    loaded
end

function backend_context(id,context)
    id in S4_SPEED_IDS || return context
    merge(context,(cajode=MODULES[context.cajode][:archived_s4_facade],))
end

function _method_source(f)
    path=String(first(methods(f)).file)
    isfile(path) || error("cannot resolve loaded source: $path")
    (;source=path,sha256=bytes2hex(open(sha256,path)))
end

function backend_provenance(id,context,solver)
    record=get!(PROVENANCE,solver) do
        _backend_provenance(id,context,solver)
    end
    merge(record,(source_closure=copy(record.source_closure),))
end

function _backend_provenance(id,context,solver)
    parity=context.cajode.ParityADMM
    parity_source=_method_source(parity._project_even_segment!)
    closure=Dict{String,String}()
    if id in S4_SPEED_IDS
        for key in S4_STACK_IDS
            row=SOURCES[key]
            closure[row["source"]]=row["sha256"]
        end
        for key in (:speed_s5,:speed_s6,id)
            # S5 does not depend on S6. Descendants all follow the S6 stack
            # except SCHEDULE-01, which directly follows S5.
            key==:speed_s6 && id in (:speed_s5,:schedule_01) && continue
            row=SOURCES[key]
            closure[row["source"]]=row["sha256"]
        end
    else
        for module_name in (:CoordinateADMM,:RobustObjective,:TemporalObjective,:TemporalReceiver)
            row=_method_source(getproperty(context.cajode,module_name).solve)
            closure[row.source]=row.sha256
        end
        closure[parity_source.source]=parity_source.sha256
        for key in FROZEN_SPEED_IDS
            key==:speed_s3 && id!=:speed_s3 && continue
            key==:speed_s2 && id==:speed_s1 && continue
            id in FROZEN_SPEED_IDS || break
            row=SOURCES[key]
            closure[row["source"]]=row["sha256"]
        end
    end
    own=source_record(id;optimized=false)
    haskey(SOURCES,id) && (closure[own["source"]]=own["sha256"])
    owned=haskey(OWNED_S6_TRANSFORMS,solver)
    archive_sha=get(own,"sha256","runtime-source-reported-separately")
    implementation_sha=archive_sha
    effective_sha=archive_sha
    if owned
        implementation_path=joinpath(@__DIR__,"speed_s6_owned.jl")
        implementation_sha=bytes2hex(open(sha256,implementation_path))
        effective_sha=OWNED_S6_TRANSFORMS[solver]
        closure["experiments/receiver-compatibility-n1024/speed_s6_owned.jl"]=implementation_sha
        closure["derived:JointCBZTemporalSpeedS6Owned"]=effective_sha
    end
    (;parity_backend=id in S4_SPEED_IDS ? :archived_s4_active_set : :frozen_bisection52,
      parity_source_sha256=parity_source.sha256,source_closure=closure,
      archived_composite_reproduced=id in S4_SPEED_IDS && !owned,
      implementation_revision=owned ? :s6_owned_cholmod_workspaces : :archived,
      archive_source_sha256=archive_sha,implementation_source_sha256=implementation_sha,
      effective_source_sha256=effective_sha)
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

`optimized=true` uses solve-owned numerical workspaces for paper DARIA/S1/S2,
and caches immutable graph topology for historical objectives;
the normalized objective additionally selects its already optimized source.
Each invocation allocates a fresh mutable state, cache and workspace. No payload
truth enters decoding. CRC acceptance is recorded but does not end the budget.
"""
function decode_variant(variant_id,context;optimized=true)
    id=canonical(variant_id)
    solver=Base.invokelatest(load_variant!,id,context;optimized)
    selected=Base.invokelatest(backend_context,id,context)
    Base.invokelatest(_decode_loaded,id,selected,solver;optimized)
end

function _decode_loaded(id,context,solver;optimized=false)
    setup=@timed begin
        plan=prepare_plan(context,optimized)
        iterations=Int(context.iterations)
        iterations > 0 || throw(ArgumentError("iterations must be positive"))
        early_stop_on_accepted=Bool(get(context,:early_stop_on_accepted,false))
        kwargs=(plan=plan,iterations=iterations,accept_word=context.accept_word,
                early_stop_on_accepted,channel_kkt_tolerance=1e-10)
        solve_problem=context.problem
        if optimized && id in WORKSPACE_SPEED_IDS
            native=load_variant!(:speed_s2,context;optimized=false)
            backend=Base.invokelatest(prepare_speed_backend!,native)
            solve_problem=Base.invokelatest(backend.wrap_problem,context.problem)
        elseif optimized && id==:normalized
            prepared=Base.invokelatest(DariaSpeedBackend.prepare_normalized_backend!,solver)
            solve_problem=Base.invokelatest(prepared.backend.wrap_problem,context.problem)
        end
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
            workspace=Base.invokelatest(solver.prepare_workspace,solve_problem)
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
        (;kwargs,effective,solve_problem,early_stop_on_accepted)
    end
    solved=@timed if id == :projected_gradient
        initial=(C=copy(context.problem.C0),x=1.0 .- 2.0 .* context.initial_b)
        Base.invokelatest(solver.solve,setup.value.solve_problem,initial;setup.value.kwargs...)
    else
        Base.invokelatest(solver.solve,setup.value.solve_problem,context.problem.C0,context.initial_b;setup.value.kwargs...)
    end
    raw=solved.value
    word=BitVector(id == :projected_gradient ? raw.best_word : raw.word)
    syndrome=count(check -> isodd(count(bit -> word[bit],check)),context.problem.code.check_vars)
    known_bits_valid=word[context.problem.fixed] == context.problem.fixed_bits[context.problem.fixed]
    numerical_status=hasproperty(raw,:numerical_status) ? raw.numerical_status : :not_reported
    iterations_run=hasproperty(raw.trace,:iterations_run) ? raw.trace.iterations_run : raw.trace.consensus_updates
    expected_updates=id==:projected_gradient ? 4Int(context.iterations) : Int(context.iterations)
    budget_complete=iterations_run==expected_updates
    early_stop_on_accepted=setup.value.early_stop_on_accepted && id!=:projected_gradient
    termination_reason=get(raw,:termination_reason,:native_outer_rounds_complete)
    accepted=get(raw,:accepted,false)
    accepted_early_exit=early_stop_on_accepted && accepted &&
        termination_reason==:crc_accepted && 0 < iterations_run <= expected_updates
    finite_state=all(isfinite,raw.state.C) && all(isfinite,raw.state.x)
    hasproperty(raw.state,:b) && (finite_state &= all(isfinite,raw.state.b))
    parity_state=hasproperty(raw.state,:parity) ? raw.state.parity : raw.parity
    for field in (:q,:z,:dual)
        finite_state &= all(isfinite,getproperty(parity_state,field))
    end
    numerical_valid=finite_state && known_bits_valid &&
        numerical_status in (:passed,:not_reported) && (budget_complete || accepted_early_exit)
    source=source_record(id;optimized)
    if haskey(FOUNDATIONS,id)
        source_path=String(first(methods(solver.solve)).file)
        isfile(source_path) || error("cannot resolve frozen source for $id: $source_path")
        source=Dict("source"=>source_path,"sha256"=>bytes2hex(open(sha256,source_path)))
    end
    provenance=backend_provenance(id,context,solver)
    provenance.source_closure[source["source"]]=source["sha256"]
    if optimized && (id in WORKSPACE_SPEED_IDS || id==:normalized)
        inventory=DariaSpeedBackend.source_inventory()
        merge!(provenance.source_closure,inventory)
        io=IOBuffer()
        write(io,source["sha256"])
        for name in sort!(collect(keys(inventory)))
            write(io,name); write(io,inventory[name])
        end
        if id==:normalized
            prepared=Base.invokelatest(DariaSpeedBackend.prepare_normalized_backend!,solver)
            provenance.source_closure["derived:normalized_owned_channel"]=prepared.transformed_sha256
            write(io,prepared.transformed_sha256)
        end
        implementation_sha=bytes2hex(sha256(take!(io)))
        provenance=merge(provenance,(implementation_revision=id==:normalized ? :normalized_owned_channel_workspaces : :decode_owned_julia_workspaces,
            implementation_source_sha256=implementation_sha,
            effective_source_sha256=implementation_sha))
    end
    (;variant_id=id,optimized,word,payload=context.payload_from_word(word),syndrome,
      known_bits_valid,numerical_status,iterations_run,requested_iterations=Int(context.iterations),
      numerical_valid,finite_state,budget_complete,expected_updates,accepted,
      early_stop_on_accepted,termination_reason,
      stopping_policy=early_stop_on_accepted ? :crc_acceptance_or_budget : :fixed_update_budget,
      iteration_unit=id==:projected_gradient ? :consensus_update : :admm_update,
      requested_iteration_unit=id==:projected_gradient ? :outer_round : :admm_update,
      raw_result=raw,solve_seconds=solved.time,allocated_bytes=solved.bytes,
      gc_seconds=solved.gctime,setup_seconds=setup.time,setup_allocated_bytes=setup.bytes,
      source_sha256=source["sha256"],source_path=source["source"],
      effective_config=setup.value.effective,provenance...,
      optimization=optimized ? (id in WORKSPACE_SPEED_IDS ? :decode_owned_julia_workspaces_and_immutable_plan : id==:normalized ? :optimized_normalized_source_owned_channel_and_immutable_plan : :immutable_parity_plan_reuse) : :original,
      timing_boundary=:solver_only_setup_separately_reported)
end

"""Compare scientific outputs across the S1/S2/S5/S6 implementations.

The input/source checks and timing boundary belong to the runner. This compares
the complete retained numerical state and semantic update receipts, while
excluding allocation, timing, sparse-pattern and projector-operation counters.
Matching failed or truncated solves is never accepted as numerical equivalence.
"""
function compare_results(reference,candidate;rtol=1e-10,atol=1e-12)
    issues=String[]
    bitwise_equal=Ref(true)
    max_abs_difference=Ref(0.0)
    function compare_value(path,a,b)
        equal=isequal(a,b)
        bitwise_equal[] &= equal
        if a isa Number && b isa Number
            if a isa Integer && b isa Integer
                equal || push!(issues,"$path differs")
                return
            end
            difference=abs(a-b)
            max_abs_difference[]=max(max_abs_difference[],isfinite(difference) ? Float64(difference) : Inf)
            isapprox(a,b;rtol,atol) || push!(issues,"$path differs beyond tolerance")
        elseif a isa AbstractArray && b isa AbstractArray
            if size(a)!=size(b)
                push!(issues,"$path shape differs")
                return
            end
            if eltype(a)<:Number && eltype(b)<:Number
                if !isempty(a)
                    difference=maximum(abs,a .- b)
                    max_abs_difference[]=max(max_abs_difference[],isfinite(difference) ? Float64(difference) : Inf)
                end
                # Elementwise tolerance prevents a large state norm from hiding
                # a mismatched small-magnitude coordinate.
                all(isapprox(x,y;rtol,atol) for (x,y) in zip(a,b)) ||
                    push!(issues,"$path differs beyond tolerance")
            else
                for (i,(x,y)) in enumerate(zip(a,b))
                    compare_value("$path[$i]",x,y)
                end
            end
        elseif a isa NamedTuple && b isa NamedTuple
            if keys(a)!=keys(b)
                push!(issues,"$path fields differ")
                return
            end
            for name in keys(a)
                compare_value("$path.$name",getproperty(a,name),getproperty(b,name))
            end
        else
            equal || push!(issues,"$path differs")
        end
    end
    function compare_property(path,a,b,name;required=false)
        ha=hasproperty(a,name);hb=hasproperty(b,name)
        if ha && hb
            compare_value("$path.$name",getproperty(a,name),getproperty(b,name))
        elseif ha!=hb || required
            bitwise_equal[]=false
            push!(issues,"$path.$name is missing")
        end
    end
    for name in (:word,:payload,:syndrome,:numerical_status,:numerical_valid,
                 :requested_iterations,:iterations_run,:expected_updates,
                 :iteration_unit,:requested_iteration_unit,:budget_complete,
                 :known_bits_valid,:early_stop_on_accepted,:stopping_policy,
                 :accepted,:termination_reason,:effective_config)
        compare_property("result",reference,candidate,name;required=true)
    end
    for (name,result) in (("reference",reference),("candidate",candidate))
        get(result,:numerical_valid,false) || push!(issues,"$name is not numerically valid")
        if !get(result,:early_stop_on_accepted,false) && !get(result,:budget_complete,false)
            push!(issues,"$name did not complete its fixed budget")
        end
    end
    a=reference.raw_result;b=candidate.raw_result
    for name in (:C,:b,:x,:steps)
        compare_property("state",a.state,b.state,name;required=true)
    end
    pa=hasproperty(a.state,:parity) ? a.state.parity : a.parity
    pb=hasproperty(b.state,:parity) ? b.state.parity : b.parity
    for name in (:q,:z,:dual,:hard,:total_updates)
        compare_property("parity",pa,pb,name;required=true)
    end
    compare_property("raw",a,b,:hard_word_history)
    for name in (:iterations_requested,:iterations_run,:update_attempts,
                 :persistent_parity_state,:parity_state_initializations,
                 :exact_local_parity_projections,:prior_gain,:prior_precision,
                 :delta,:expected_variance_weight,:channel_anchor_weight,
                 :channel_smoothness_weight,:beta,:rho,:acceptance_checks,
                 :first_valid_iteration,:first_accepted_iteration,:accepted,
                 :final_consensus_available,:final_consensus_update,
                 :numerical_status,:numerical_reason,:termination_reason,
                 :decoder_calls,:bp_calls,:minsum_calls)
        compare_property("trace",a.trace,b.trace,name)
    end
    if hasproperty(a.trace,:updates) && hasproperty(b.trace,:updates)
        au=a.trace.updates;bu=b.trace.updates
        compare_value("trace.update_count",length(au),length(bu))
        for (i,(x,y)) in enumerate(zip(au,bu))
            for name in (:attempt,:completed,:completed_update,:stopped_after,
                         :channel_ran,:consensus_ran,:before_b,:after_b,
                         :bit_surrogate_before,:bit_surrogate_after,
                         :before_C,:after_C,:after_update,:after_update_terms,
                         :bit_monotonicity_passed,:bit_surrogate_monotonicity_passed,
                         :channel_monotonicity_passed,:stationarity_passed,
                         :primal_rms,:dual_rms,:integrality_rms,:integrality_max,
                         :maximum_abs_b_minus_z,:syndrome,:fixed_bits_valid,
                         :numerical_status,:numerical_reason)
                compare_property("trace.updates[$i]",x,y,name)
            end
        end
    else
        push!(issues,"per-update semantic receipts are missing")
        bitwise_equal[]=false
    end
    (;passed=isempty(issues),bitwise_equal=bitwise_equal[],
      max_abs_difference=max_abs_difference[],issues)
end

end
