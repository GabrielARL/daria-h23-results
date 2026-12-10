module CompatibleRebecca

using SHA

export decode_variant, prepare_variant!, available_variants, verify_guard_workspace!,
       GuardWorkspace, guarded_call!, clear_guard!

const SOURCE_ROOT = joinpath(@__DIR__, "sources", "rebecca")
const EXPERIMENTS = joinpath(SOURCE_ROOT, "runtime", "experiments")
include("rebecca_speed_backend.jl")
const VARIANTS = (
    :rebecca_fast_full, :rebecca_point_nms2pass,
    :rebecca_physical_gaussian, :rebecca_physical_gaussian_speed002,
    :rebecca_cccp, :rebecca_analytic_dense, :rebecca_analytic_structured,
    :rebecca_warmstart, :rebecca_coordinate, :rebecca_anderson,
    :rebecca_fast_lbfgs, :rebecca_fast_moment, :rebecca_droot,
    :bethe_cccp_penalized,
)
available_variants() = VARIANTS

mutable struct GuardWorkspace
    buffer::Any
    lock::ReentrantLock
end
GuardWorkspace() = GuardWorkspace(nothing, ReentrantLock())
function clear_guard!(guard::GuardWorkspace)
    guard.buffer === nothing || fill!(guard.buffer, zero(eltype(guard.buffer)))
    nothing
end
function verify_guard_workspace!(guard::GuardWorkspace)
    guard.buffer === nothing || all(iszero, guard.buffer) || error("waveform guard retained frame data")
    true
end

"""Reuse only the waveform immutability-check buffer, clearing it even on failure.

The arithmetic and receiver stopping policy are untouched. A private lock keeps
this scratch buffer independent of concurrent or repeated frame invocations.
"""
function guarded_call!(operation, guard::GuardWorkspace, waveform)
    lock(guard.lock)
    try
        if guard.buffer === nothing || typeof(guard.buffer) !== typeof(waveform) ||
                axes(guard.buffer) != axes(waveform)
            guard.buffer = similar(waveform)
        end
        copyto!(guard.buffer, waveform)
        result = operation()
        waveform == guard.buffer || error("receiver modified the supplied waveform")
        result
    finally
        clear_guard!(guard)
        unlock(guard.lock)
    end
end

function state(context)
    get!(context.cache, :rebecca_adapter_state) do
        (loaded=Dict{Symbol,Any}(), modules_by_source=Dict{String,Module}(),
         guards=Dict{Symbol,GuardWorkspace}())
    end
end

function full_module(context)
    candidate = context.modules.candidate
    isdefined(candidate, :Curve) && isdefined(candidate, :_decode_locked) ||
        error("REBECCA adapters require the canonical FixFastFullC01 module in context.modules.candidate")
    candidate.RC === context.core || error("mixed JadeJcade ReceiverCore type universes")
    candidate
end

function source_path(id)
    id === :rebecca_fast_full && return joinpath(EXPERIMENTS,"fix_fast_fullc_01","fullc_nms_2pass.jl")
    id === :rebecca_point_nms2pass && return joinpath(EXPERIMENTS,"rebecca_physical_point_nms_2pass_red_curve_001","geometry_generalized_receiver.jl")
    id === :rebecca_physical_gaussian && return joinpath(EXPERIMENTS,"rebecca_physical_basis_gaussian_sp_001","physical_basis_gaussian_sp.jl")
    id === :rebecca_physical_gaussian_speed002 && return joinpath(EXPERIMENTS,"rebecca_physical_basis_gaussian_sp_speed_002","physical_basis_gaussian_sp_speed.jl")
    id === :rebecca_droot && return joinpath(EXPERIMENTS,"rebecca_droot_single_sweep_approx_001","receiver_extension.jl")
    id === :rebecca_fast_moment && return joinpath(EXPERIMENTS,"rebecca_fast_moment_receiver_001","receiver_extension.jl")
    id === :rebecca_analytic_dense && return joinpath(SOURCE_ROOT,"dense_revision","experiments","jade_red12","bethe_cccp_receiver.jl")
    id === :rebecca_coordinate && return joinpath(SOURCE_ROOT,"coordinate_revision","experiments","jade_red12","bethe_cccp_receiver.jl")
    joinpath(EXPERIMENTS,"jade_red12","bethe_cccp_receiver.jl")
end

function prepare_variant!(variant_id, context;optimized=true)
    id=Symbol(variant_id)
    id in VARIANTS || throw(ArgumentError("unknown REBECCA variant: $id"))
    s=state(context)
    get!(s.guards,id) do
        GuardWorkspace()
    end
    loaded=get!(s.loaded,id) do
        if id in (:rebecca_fast_full,:rebecca_point_nms2pass,
                  :rebecca_physical_gaussian,:rebecca_physical_gaussian_speed002)
            f=full_module(context)
            module_value = id === :rebecca_fast_full ? f :
                id === :rebecca_point_nms2pass ? f.Curve :
                id === :rebecca_physical_gaussian ? f.Curve.PhysicalBasisGaussianSP : f.PB
        else
            module_value=get!(s.modules_by_source,source_path(id)) do
                container=Module(gensym(:RebeccaCompatible))
                Base.include(container,source_path(id))
                name=id === :rebecca_droot ? :DRootSingleSweepApproxReceiver :
                     id === :rebecca_fast_moment ? :RebeccaFastMomentReceiver : :BetheCCCPReceiver
                Base.invokelatest(getfield,container,name)
            end
        end
        Base.invokelatest(getfield,module_value,:RC) === context.core ||
            error("variant $id uses a different ReceiverCore")
        (module_value=module_value, source_sha256=bytes2hex(sha256(read(source_path(id)))))
    end
    optimized && id in (:rebecca_fast_full,:rebecca_point_nms2pass) &&
        _prepare_rebecca_speed!(full_module(context),context.plan)
    loaded
end

"""Original full-C receiver boundary with a reusable waveform guard.

The original validation, plan lock, before/after scrubbing, decode kernel,
observer call, and scrub audit are retained. A prepared compact Tanner graph,
exact clipped NMS loops and sparse channel workspaces replace repeated work.
The private waveform guard buffer is zeroed after every call.
"""
function optimized_full(f,plan,waveform,noise,guard; time_limit=5.0,observer=nothing)
    isfinite(time_limit) && time_limit>0 || throw(ArgumentError("positive finite time limit required"))
    _prepare_rebecca_speed!(f,plan)
    Base.invokelatest(_optimized_full_current,f,plan,waveform,noise,guard;time_limit,observer)
end

function _optimized_full_current(f,plan,waveform,noise,guard;time_limit=5.0,observer=nothing)
    isfinite(time_limit) && time_limit>0 || throw(ArgumentError("positive finite time limit required"))
    noise=f._validate_noise_power(noise)
    spec=f.Curve._registered_spec(plan.payload_length)
    f.Curve._validate_registered_geometry(plan.modem,plan.code,plan.layouts,plan.physical,spec)
    result=guarded_call!(guard,waveform) do
        lock(plan.call_lock)
        try
            f.P15._scrub_dynamic!(plan)
            outcome=f._decode_locked_rebecca_speed(plan,waveform,noise,time_limit,observer)
            observer===nothing || observer(:finished,(;result=outcome))
            outcome
        finally
            f.P15._scrub_dynamic!(plan)
            unlock(plan.call_lock)
        end
    end
    issues=f.dynamic_scrub_issues(plan)
    isempty(issues) || error("prepared plan retained dynamic frame state: "*join(issues,"; "))
    result
end

function optimized_point(curve,plan,waveform,guard;time_limit=5.0,observer=nothing,
                         backend=_prepare_rebecca_speed!(parentmodule(curve),plan))
    Base.invokelatest(_optimized_point_current,curve,plan,waveform,guard;time_limit,observer)
end

function _optimized_point_current(curve,plan,waveform,guard;time_limit=5.0,observer=nothing)
    spec=curve._registered_spec(plan.payload_length)
    curve._validate_registered_geometry(plan.modem,plan.code,plan.layouts,plan.physical,spec)
    outcome=guarded_call!(guard,waveform) do
        isfinite(time_limit) && time_limit>0 || throw(ArgumentError("positive finite time limit required"))
        lock(plan.call_lock)
        try
            curve.P15._scrub_dynamic!(plan)
            result=curve.P15._decode_locked_rebecca_speed(plan,waveform,time_limit,observer)
            observer===nothing || observer(:finished,(;result))
            result
        finally
            curve.P15._scrub_dynamic!(plan)
            unlock(plan.call_lock)
        end
    end
    issues=curve.dynamic_scrub_issues(plan)
    isempty(issues) || error("prepared plan retained dynamic frame state: "*join(issues,"; "))
    merge(outcome,(;trace=curve._campaign_trace(outcome.trace,spec)))
end

function gaussian_decode(module_value,context)
    # Same complete post-acquisition frontend as the archived physical receiver:
    # measured samples -> partial FFTs -> pilot normalization -> physical model.
    # A fresh solver workspace/message state is created by solve on every call.
    f=full_module(context);p=context.plan;waveform=context.waveform
    lock(p.call_lock)
    try
        f.P15._scrub_dynamic!(p)
        received=context.core._require_finite_waveform(context.core._complex_waveform(waveform))
        length(received)>=context.core._frame_sample_count(p.modem,p.fs) ||
            throw(ArgumentError("received waveform is shorter than configured frame"))
        f.P15._frame_observations!(p,received)
        f.P15._materialize_dynamic_problem!(p)
        result=module_value.solve(p.physical;payload_nbits=p.payload_length,
                                  options=module_value.Options(),deadline=time()+120.0)
        payload=f.P15._payload_from_bits(p,result.decoder_bits)
        merge(result,(;payload))
    finally
        f.P15._scrub_dynamic!(p)
        unlock(p.call_lock)
    end
end

function _decode(id,m,context,optimized,observer)
    p=context.plan;w=context.waveform
    if id===:rebecca_fast_full
        return optimized ? optimized_full(m,p,w,context.noise_power,state(context).guards[id];observer) :
            m.decode_prepared(p,w;noise_power=context.noise_power,observer)
    elseif id===:rebecca_point_nms2pass
        return optimized ? optimized_point(m,p,w,state(context).guards[id];observer,
                backend=_prepare_rebecca_speed!(full_module(context),p)) :
            m.decode_prepared(p,w;observer)
    elseif id in (:rebecca_physical_gaussian,:rebecca_physical_gaussian_speed002)
        return gaussian_decode(m,context)
    end
    hasproperty(context,:original_receiver) || throw(ArgumentError(
        "CCCP/D-root require original_receiver=fixture.context.receivers.jade; " *
        "the fast-full prepared modem narrows the CFO grid and must not replace it"))
    args=(context.original_receiver,w,p.payload_length,p.fc,p.fs)
    if id===:rebecca_cccp
        m.decode_rebecca(args...;observer)
    elseif id in (:rebecca_analytic_dense,:rebecca_analytic_structured)
        m.decode_rebecca_fast(args...;observer)
    elseif id===:rebecca_warmstart
        m.decode_rebecca_speed_s2(args...;observer)
    elseif id===:rebecca_coordinate
        # Archived wrapper fixes coordinate_inner_limit=2000, not the generic
        # decode_cccp default of 80. Use that actual frozen wrapper unchanged.
        m.decode_rebecca_fast(args...;observer)
    elseif id===:rebecca_anderson
        m.decode_rebecca_kkt_aa(args...;observer)
    elseif id===:rebecca_fast_lbfgs
        m.decode_rebecca_fast_lbfgs(args...;observer)
    elseif id===:rebecca_fast_moment
        m.decode_rebecca_fast_moment(args...;observer)
    elseif id===:rebecca_droot
        m.decode_droot_single_sweep_approx(args...;observer)
    elseif id===:bethe_cccp_penalized
        m.decode_cccp(args...;observer)
    else
        error("unreachable variant")
    end
end

getfield_or(value,name,default)=hasproperty(value,name) ? getproperty(value,name) : default

function decode_variant(variant_id,context;optimized=true)
    id=Symbol(variant_id)
    loaded=prepare_variant!(id,context;optimized)
    word_ref=Ref{Any}(nothing)
    initial_ns=Ref{UInt64}(0)
    solver_seconds=Ref{Union{Nothing,Float64}}(nothing)
    function observer(event,data)
        event===:initial && (initial_ns[]=time_ns())
        if event===:accepted && hasproperty(data,:hard)
            word_ref[]=data.hard.bits
        elseif event===:finished
            if initial_ns[]!=0
                solver_seconds[]=Float64(time_ns()-initial_ns[])/1e9
            end
            if hasproperty(data,:conditioned) && hasproperty(data,:state)
                c=data.conditioned
                bits=copy(c.fixed_bits)
                for (free_index,full_index) in enumerate(c.free_indices)
                    bits[full_index]=data.state.means[free_index]<0
                end
                word_ref[]=bits
            end
        end
        nothing
    end
    measured=@timed Base.invokelatest(_decode,id,loaded.module_value,context,optimized,observer)
    raw=measured.value
    trace=getfield_or(raw,:trace,(;))
    word=getfield_or(raw,:decoder_bits,word_ref[])
    payload=getfield_or(raw,:payload,nothing)
    iterations=getfield_or(trace,:accepted_outer,
        getfield_or(trace,:iterations,getfield_or(trace,:normalized_minsum_sweeps,0)))
    solve_seconds=getfield_or(trace,:solve_seconds,solver_seconds[])
    config=(variant=id,optimized=optimized,
        optimization=optimized && id===:rebecca_fast_full ?
            "checked compact Tanner incidence and exact NMS loops; sparse channel workspaces; reusable scrubbed waveform guard" :
            optimized && id===:rebecca_point_nms2pass ?
                "checked compact Tanner incidence and exact NMS loops; reusable scrubbed waveform guard" : "retained implementation",
        time_limit_seconds=id in (:rebecca_fast_full,:rebecca_point_nms2pass) ? 5.0 : 120.0,
        iteration_policy="retained original defaults; context.iterations does not override algorithm budgets",
        boundary="complete receiver post-acquisition boundary; shared immutable geometry preparation excluded",
        solver_metric=hasproperty(trace,:solve_seconds) ? "source trace solve_seconds" :
            "observer initial-to-finished iterative solver interval; excludes solver initialization",
        source_path=source_path(id))
    if optimized && id in (:rebecca_fast_full,:rebecca_point_nms2pass)
        backend=_prepare_rebecca_speed!(full_module(context),context.plan)
        config=merge(config,(;implementation_sources=copy(backend.source_inventory)))
    end
    (word=word,payload=payload,syndrome=getfield_or(raw,:syndrome,-1),
     known_bits_valid=getfield_or(raw,:known_bits_valid,false),
     numerical_status=getfield_or(raw,:status,:unknown),
     numerical_valid=getfield_or(raw,:numerical_valid,getfield_or(raw,:valid,false)),
     iterations_run=iterations,raw_result=raw,solve_seconds=solve_seconds,
     decode_seconds=measured.time,allocated_bytes=measured.bytes,gc_seconds=measured.gctime,
     source_sha256=loaded.source_sha256,effective_config=config)
end

end # module CompatibleRebecca
