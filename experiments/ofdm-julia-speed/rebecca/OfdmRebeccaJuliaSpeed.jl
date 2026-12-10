module OfdmRebeccaJuliaSpeed

using SHA
import JadeJcade

export load_native, install!, prepare!, decode_prepared, source_record

const REPOSITORY_ROOT=normpath(joinpath(@__DIR__,"..","..",".."))
const SOURCE_ROOT=joinpath(REPOSITORY_ROOT,"experiments","receiver-compatibility-n1024","sources","rebecca")
const NATIVE_SOURCE=joinpath(SOURCE_ROOT,"runtime","experiments","fix_fast_fullc_01","fullc_nms_2pass.jl")
const NATIVE_SHA256="037f55eb0d5b610a768730beeb2d1241c036a6e3898a432f160f6aa784baa990"
const SINGLE_CARRIER=joinpath(REPOSITORY_ROOT,"experiments","single-carrier")
const CAJODE_SOURCE=joinpath(SINGLE_CARRIER,"vendor","daria","runtime","src","CAJODE.jl")

file_hash(path)=bytes2hex(sha256(read(path)))

function _walk(transform,node)
    node isa Expr || return node
    transform(Expr(node.head,(_walk(transform,arg) for arg in node.args)...))
end

function _contains_string(node,value)
    node==value && return true
    node isa Expr && return any(arg->_contains_string(arg,value),node.args)
    false
end

function _include_basis_loader(holder,source)
    replacements=Ref(0)
    function latest_guard(node)
        if node.head===:call && node.args[1]===:isdefined
            replacements[]+=1
            return Expr(:call,GlobalRef(Base,:invokelatest),:isdefined,node.args[2:end]...)
        end
        node
    end
    Base.include(expression->_walk(latest_guard,expression),holder,source)
    replacements[]==1 || error("expected one campaign basis world-age guard")
    nothing
end

function _include_curve(holder,source)
    replacements=Ref(0)
    function basis_loader(node)
        if node.head===:call && node.args[1]===:include &&
                _contains_string(node,"campaign_local_basis_loader.jl")
            replacements[]+=1
            path=joinpath(dirname(source),"campaign_local_basis_loader.jl")
            return :($(GlobalRef(@__MODULE__,:_include_basis_loader))(@__MODULE__,$path))
        end
        node
    end
    Base.include(expression->_walk(basis_loader,expression),holder,source)
    replacements[]==1 || error("expected one campaign basis include")
    nothing
end

"""Load pinned REBECCA with include resolution and a current-world loader guard.

The compatibility cache contains exact Git blobs. Its original relative
CAJODE include targets a consolidation directory absent from that cache;
the vendored, hash-verified facade supplies those same numerical sources.
Its campaign basis loader also checks a just-defined module in the latest
world, as required by Julia 1.12. No numerical expression is rewritten.
"""
function load_native(;source=NATIVE_SOURCE,cajode_source=CAJODE_SOURCE)
    file_hash(source)==NATIVE_SHA256 || error("pinned REBECCA source hash changed")
    holder=Module(gensym(:PinnedOfdmRebecca))
    replacements=Ref(0);curve_replacements=Ref(0)
    function resolve_include(node)
        if node.head===:call && node.args[1]===:include &&
                _contains_string(node,"CAJODE.jl")
            replacements[]+=1
            return Expr(:call,:include,abspath(cajode_source))
        elseif node.head===:call && node.args[1]===:include &&
                _contains_string(node,"geometry_generalized_receiver.jl")
            curve_replacements[]+=1
            path=joinpath(dirname(dirname(source)),"rebecca_physical_point_nms_2pass_red_curve_001",
                "geometry_generalized_receiver.jl")
            return :($(GlobalRef(@__MODULE__,:_include_curve))(@__MODULE__,$path))
        end
        node
    end
    Base.include(expression->_walk(resolve_include,expression),holder,source)
    replacements[]==1 || error("expected exactly one CAJODE include")
    curve_replacements[]==1 || error("expected exactly one registered-geometry include")
    target=Base.invokelatest(getfield,holder,:FixFastFullC01)
    Base.invokelatest(getfield,target,:RC)===JadeJcade.ReceiverCore || error("mixed ReceiverCore type universes")
    target
end

struct Context
    target::Module
    kernels::Module
    channel::Union{Nothing,Module}
    geometries::IdDict{Any,Any}
    source::String
end

function source_record(context::Context)
    Dict("receiver_source"=>relpath(context.source,REPOSITORY_ROOT),
        "receiver_sha256"=>file_hash(context.source),
        "overlay_sha256"=>file_hash(@__FILE__),
        "compact_graph_source"=>"experiments/single-carrier/src/iris_bp_speed.jl",
        "compact_graph_sha256"=>file_hash(joinpath(SINGLE_CARRIER,"src","iris_bp_speed.jl")),
        "message_kernel_source"=>"experiments/single-carrier/src/rebecca_julia_speed.jl",
        "message_kernel_sha256"=>file_hash(joinpath(SINGLE_CARRIER,"src","rebecca_julia_speed.jl")),
        "shared_channel_overlay"=>context.channel!==nothing)
end

"""Prepare read-only incidence once; no waveform-derived state is cached."""
function prepare!(context::Context,plan)
    get!(context.geometries,plan) do
        parity_plan=Base.invokelatest(context.target.JC.prepare,plan.code.check_vars,plan.code.n)
        # The original variable-edge order determines floating reductions.
        expected=[[parity_plan.parity.offsets[check]+edge-1 for
            (check,edge) in incident] for incident in plan.code.var_edges]
        expected==parity_plan.variable_edges || error("native variable-edge order differs")
        graph=Base.invokelatest(context.kernels.IrisBPGraph,parity_plan)
        (;parity_plan,graph)
    end
end

function _prepared_geometry(context::Context,plan)
    haskey(context.geometries,plan) || throw(ArgumentError(
        "call prepare!(context,plan) before decoding"))
    context.geometries[plan]
end

function _wrap_problem(context::Context,raw)
    context.channel===nothing && return raw
    Base.invokelatest(context.channel.wrap_problem,raw)
end

function _observer_native(context::Context,problem)
    context.channel===nothing ? problem : getfield(problem,:raw)
end

function _function_name(expression)
    expression isa Expr && expression.head===:function || return nothing
    signature=expression.args[1]
    signature isa Expr && signature.head===:call || return nothing
    signature.args[1]
end

function _find_function(expression,name)
    _function_name(expression)===name && return expression
    expression isa Expr || return nothing
    for arg in expression.args
        found=_find_function(arg,name)
        found===nothing || return found
    end
    nothing
end

function _dotted_call(head,module_name,function_name)
    head isa Expr && head.head===:. && head.args[1]===module_name &&
        head.args[2] isa QuoteNode && head.args[2].value===function_name
end

function _arguments_without_keywords(call)
    [arg for arg in call.args[2:end] if !(arg isa Expr && arg.head===:parameters)]
end

"""Add a separate optimized entry point; all frozen methods remain callable.

The source hash fixes the orchestration. The derived functions only substitute
the initialization, sweep and rebase kernels, and optionally wrap the native
problem for the shared sparse-channel overlay. The original budgets, checks,
front end, history, selection and result construction are retained verbatim.
"""
function install!(target::Module;channel_overlay=nothing,source=NATIVE_SOURCE)
    file_hash(source)==NATIVE_SHA256 || error("pinned REBECCA source hash changed")
    isdefined(target,:_decode_locked_julia) && throw(ArgumentError(
        "install this overlay once per native receiver module"))
    kernels=Module(gensym(:OfdmRebeccaMessageKernels))
    for (name,value) in ((:RC,target.RC),(:PE,target.PersistentEdge),
                         (:JC,target.JC),(:NMS_ALPHA,target.NMS_ALPHA))
        Core.eval(kernels,Expr(:const,Expr(:(=),name,QuoteNode(value))))
    end
    Base.include(kernels,joinpath(SINGLE_CARRIER,"src","iris_bp_speed.jl"))
    Base.include(kernels,joinpath(SINGLE_CARRIER,"src","rebecca_julia_speed.jl"))
    context=Context(target,kernels,channel_overlay,IdDict{Any,Any}(),source)
    parsed=Meta.parseall(read(source,String);filename=source)
    record=deepcopy(_find_function(parsed,:_record_sweep!))
    decode=deepcopy(_find_function(parsed,:_decode_locked))
    record isa Expr && decode isa Expr || error("pinned orchestration definitions absent")
    record.args[1].args[1]=:_record_sweep_julia!
    push!(record.args[1].args,:julia_geometry)
    counts=Dict(:sweep=>0,:initialize=>0,:rebase=>0,:record=>0,:problem=>0,
        :observer_native=>0)
    function replace_record(node)
        if node.head===:call && _dotted_call(node.args[1],:PersistentEdge,:message_sweep!)
            counts[:sweep]+=1
            arguments=_arguments_without_keywords(node)
            return Expr(:call,GlobalRef(kernels,:_rebecca_message_sweep!),arguments...,
                :(julia_geometry.parity_plan),:(julia_geometry.graph))
        end
        node
    end
    record.args[2]=_walk(replace_record,record.args[2])
    decode.args[1].args[1]=:_decode_locked_julia
    function replace_decode(node)
        node.head===:call || return node
        if _dotted_call(node.args[1],:PersistentEdge,:_initialize_messages_applied)
            counts[:initialize]+=1
            return Expr(:call,GlobalRef(kernels,:_rebecca_initialize_messages),node.args[2:end]...,
                :(julia_geometry.parity_plan),:(julia_geometry.graph))
        elseif _dotted_call(node.args[1],:PersistentEdge,:_rebase_applied_messages!)
            counts[:rebase]+=1
            arguments=_arguments_without_keywords(node)
            return Expr(:call,GlobalRef(kernels,:_rebecca_rebase_messages!),arguments...,
                :(julia_geometry.parity_plan),:(julia_geometry.graph))
        elseif node.args[1]===:_record_sweep!
            counts[:record]+=1
            return Expr(:call,:_record_sweep_julia!,node.args[2:end]...,:julia_geometry)
        elseif node.args[1]===:_native_problem
            counts[:problem]+=1
            return Expr(:call,GlobalRef(@__MODULE__,:_wrap_problem),QuoteNode(context),node)
        elseif node.args[1]===:observer
            node.args[2] in (QuoteNode(:problem_materialized),QuoteNode(:solved)) ||
                error("unexpected pinned inner observer event")
            fields=Ref(0)
            function native_field(field)
                if field.head===:kw && field.args==[:native,:problem]
                    fields[]+=1
                    return Expr(:kw,:native,Expr(:call,
                        GlobalRef(@__MODULE__,:_observer_native),QuoteNode(context),:problem))
                end
                field
            end
            node=_walk(native_field,node)
            fields[]==1 || error("expected one native field per pinned observer event")
            counts[:observer_native]+=1
            return node
        end
        node
    end
    decode.args[2]=_walk(replace_decode,decode.args[2])
    pushfirst!(decode.args[2].args,:(julia_geometry=$(GlobalRef(@__MODULE__,:_prepared_geometry))($(QuoteNode(context)),plan)))
    counts==Dict(:sweep=>1,:initialize=>1,:rebase=>1,:record=>2,:problem=>1,
        :observer_native=>2) ||
        error("pinned orchestration call sites changed: $counts")
    Core.eval(target,record)
    Core.eval(target,decode)
    context
end

"""Original complete prepared-frame boundary with the optimized inner entry.

Keep validation, input-copy checking, locking, dynamic-state scrubbing and
observer behavior. The original native `target.decode_prepared` remains the
reference and is never overwritten.
"""
function decode_prepared(context::Context,plan,waveform;
                         noise_power::Real,time_limit::Real=5.0,observer=nothing)
    # Installation creates private methods at runtime. Cross that world-age
    # boundary once before entering the concrete prepared receiver stack.
    Base.invokelatest(_decode_prepared_current,context,plan,waveform;
        noise_power,time_limit,observer)
end

function _decode_prepared_current(context::Context,plan,waveform;
                         noise_power::Real,time_limit::Real=5.0,observer=nothing)
    target=context.target
    isfinite(time_limit) && time_limit>0 || throw(ArgumentError("positive finite time limit required"))
    noise=target._validate_noise_power(noise_power)
    spec=target.Curve._registered_spec(plan.payload_length)
    target.Curve._validate_registered_geometry(plan.modem,plan.code,plan.layouts,plan.physical,spec)
    before=copy(waveform)
    lock(plan.call_lock)
    outcome=nothing
    try
        target.P15._scrub_dynamic!(plan)
        outcome=target._decode_locked_julia(plan,waveform,noise,time_limit,observer)
        observer===nothing || observer(:finished,(;result=outcome))
    finally
        target.P15._scrub_dynamic!(plan)
        unlock(plan.call_lock)
    end
    waveform==before || error("receiver modified the supplied waveform")
    issues=target.dynamic_scrub_issues(plan)
    isempty(issues) || error("prepared plan retained dynamic frame state: "*join(issues,"; "))
    outcome
end

end
