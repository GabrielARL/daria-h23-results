# Internal implementation of the existing optimized=true fast-full path.
# Frozen numerical sources and their original methods are never overwritten.
include("daria_speed_backend.jl")

const REBECCA_FULL_SHA256="037f55eb0d5b610a768730beeb2d1241c036a6e3898a432f160f6aa784baa990"
const REBECCA_POINT_SHA256="cb148380211d1d8e90a77a9d7be33e8343d7661d292ce3d661529b34fe0c97cc"
const REBECCA_SPEED_BACKENDS=IdDict{Module,Any}()
const REBECCA_SPEED_LOCK=ReentrantLock()

struct RebeccaSpeedBackend
    target::Module
    kernels::Module
    channel::Module
    geometries::IdDict{Any,Any}
    lock::ReentrantLock
    source_inventory::Dict{String,String}
end

function _rebecca_speed_source_inventory()
    inventory=DariaSpeedBackend.source_inventory()
    for name in ("rebecca_adapter.jl","rebecca_speed_backend.jl",
                 "rebecca_speed_graph.jl","rebecca_speed_messages.jl")
        inventory["experiments/receiver-compatibility-n1024/"*name]=
            bytes2hex(sha256(read(joinpath(@__DIR__,name))))
    end
    inventory
end

function _rebecca_walk(transform,node)
    node isa Expr || return node
    transform(Expr(node.head,(_rebecca_walk(transform,arg) for arg in node.args)...))
end

function _rebecca_function_name(expression)
    expression isa Expr && expression.head===:function || return nothing
    signature=expression.args[1]
    signature isa Expr && signature.head===:call || return nothing
    signature.args[1]
end

function _rebecca_find_function(expression,name)
    _rebecca_function_name(expression)===name && return expression
    expression isa Expr || return nothing
    for arg in expression.args
        found=_rebecca_find_function(arg,name)
        found===nothing || return found
    end
    nothing
end

function _rebecca_dotted_call(head,module_name,function_name)
    head isa Expr && head.head===:. && head.args[1]===module_name &&
        head.args[2] isa QuoteNode && head.args[2].value===function_name
end

_rebecca_arguments(call)=[arg for arg in call.args[2:end]
    if !(arg isa Expr && arg.head===:parameters)]

function _rebecca_wrap_problem(backend::RebeccaSpeedBackend,raw)
    Base.invokelatest(backend.channel.wrap_problem,raw)
end

_rebecca_observer_native(problem)=getfield(problem,:raw)

function _rebecca_prepared_geometry(backend::RebeccaSpeedBackend,plan)
    lock(backend.lock) do
        haskey(backend.geometries,plan) || error("REBECCA static incidence was not prepared")
        backend.geometries[plan]
    end
end

function _install_rebecca_speed(target::Module)
    source=source_path(:rebecca_fast_full)
    bytes2hex(sha256(read(source)))==REBECCA_FULL_SHA256 ||
        error("REBECCA speed kernels require the pinned fast-full source")
    native=Base.invokelatest(getfield,target,:_decode_locked)
    method=Base.invokelatest(which,native,Tuple{Any,Any,Float64,Real,Any})
    native_source=String(method.file)
    isfile(native_source) && bytes2hex(sha256(read(native_source)))==REBECCA_FULL_SHA256 ||
        error("loaded REBECCA fast-full implementation differs from the pinned source")
    Base.invokelatest(isdefined,target,:_decode_locked_rebecca_speed) &&
        error("REBECCA speed methods were already installed outside this adapter")
    kernels=Module(gensym(:RebeccaSpeedKernels))
    for (name,value) in ((:RC,Base.invokelatest(getfield,target,:RC)),
                         (:PE,Base.invokelatest(getfield,target,:PersistentEdge)),
                         (:JC,Base.invokelatest(getfield,target,:JC)),
                         (:NMS_ALPHA,Base.invokelatest(getfield,target,:NMS_ALPHA)))
        Core.eval(kernels,Expr(:const,Expr(:(=),name,QuoteNode(value))))
    end
    Base.include(kernels,joinpath(@__DIR__,"rebecca_speed_graph.jl"))
    Base.include(kernels,joinpath(@__DIR__,"rebecca_speed_messages.jl"))
    solver=Base.invokelatest(getfield,target,:S2)
    channel=DariaSpeedBackend.prepare_speed_backend!(solver)
    backend=RebeccaSpeedBackend(target,kernels,channel,IdDict{Any,Any}(),ReentrantLock(),
        _rebecca_speed_source_inventory())
    parsed=Meta.parseall(read(source,String);filename=source)
    record=deepcopy(_rebecca_find_function(parsed,:_record_sweep!))
    decode=deepcopy(_rebecca_find_function(parsed,:_decode_locked))
    record isa Expr && decode isa Expr || error("pinned REBECCA orchestration definitions absent")
    record.args[1].args[1]=:_record_sweep_rebecca_speed!
    push!(record.args[1].args,:rebecca_geometry)
    counts=Dict(:sweep=>0,:initialize=>0,:rebase=>0,:record=>0,:problem=>0,:observer_native=>0)
    function replace_record(node)
        if node.head===:call && _rebecca_dotted_call(node.args[1],:PersistentEdge,:message_sweep!)
            counts[:sweep]+=1
            return Expr(:call,GlobalRef(kernels,:_rebecca_message_sweep!),
                _rebecca_arguments(node)...,
                :(rebecca_geometry.parity_plan),:(rebecca_geometry.graph))
        end
        node
    end
    record.args[2]=_rebecca_walk(replace_record,record.args[2])
    decode.args[1].args[1]=:_decode_locked_rebecca_speed
    function replace_decode(node)
        node.head===:call || return node
        if _rebecca_dotted_call(node.args[1],:PersistentEdge,:_initialize_messages_applied)
            counts[:initialize]+=1
            return Expr(:call,GlobalRef(kernels,:_rebecca_initialize_messages),node.args[2:end]...,
                :(rebecca_geometry.parity_plan),:(rebecca_geometry.graph))
        elseif _rebecca_dotted_call(node.args[1],:PersistentEdge,:_rebase_applied_messages!)
            counts[:rebase]+=1
            return Expr(:call,GlobalRef(kernels,:_rebecca_rebase_messages!),
                _rebecca_arguments(node)...,
                :(rebecca_geometry.parity_plan),:(rebecca_geometry.graph))
        elseif node.args[1]===:_record_sweep!
            counts[:record]+=1
            return Expr(:call,:_record_sweep_rebecca_speed!,node.args[2:end]...,:rebecca_geometry)
        elseif node.args[1]===:_native_problem
            counts[:problem]+=1
            return Expr(:call,GlobalRef(@__MODULE__,:_rebecca_wrap_problem),QuoteNode(backend),node)
        elseif node.args[1]===:observer
            node.args[2] in (QuoteNode(:problem_materialized),QuoteNode(:solved)) ||
                error("unexpected pinned REBECCA inner observer event")
            fields=Ref(0)
            function native_field(field)
                if field.head===:kw && field.args==[:native,:problem]
                    fields[]+=1
                    return Expr(:kw,:native,Expr(:call,
                        GlobalRef(@__MODULE__,:_rebecca_observer_native),:problem))
                end
                field
            end
            node=_rebecca_walk(native_field,node)
            fields[]==1 || error("expected one native field per REBECCA observer event")
            counts[:observer_native]+=1
            return node
        end
        node
    end
    decode.args[2]=_rebecca_walk(replace_decode,decode.args[2])
    pushfirst!(decode.args[2].args,:(rebecca_geometry=$(GlobalRef(@__MODULE__,:_rebecca_prepared_geometry))($(QuoteNode(backend)),plan)))
    counts==Dict(:sweep=>1,:initialize=>1,:rebase=>1,:record=>2,:problem=>1,:observer_native=>2) ||
        error("pinned REBECCA orchestration call sites changed: $counts")
    Core.eval(target,record)
    Core.eval(target,decode)
    _install_rebecca_point_speed!(backend)
    backend
end

function _install_rebecca_point_speed!(backend::RebeccaSpeedBackend)
    point=Base.invokelatest(getfield,backend.target,:P15)
    source=joinpath(EXPERIMENTS,"rebecca_physical_point_nms_2pass_p15_001",
        "physical_point_nms_2pass.jl")
    bytes2hex(sha256(read(source)))==REBECCA_POINT_SHA256 ||
        error("REBECCA speed kernels require the pinned point-NMS source")
    native=Base.invokelatest(getfield,point,:_decode_locked)
    plan_type=Base.invokelatest(getfield,point,:PreparedPlan)
    method=Base.invokelatest(which,native,Tuple{plan_type,Any,Any,Any})
    native_source=String(method.file)
    isfile(native_source) && bytes2hex(sha256(read(native_source)))==REBECCA_POINT_SHA256 ||
        error("loaded REBECCA point-NMS implementation differs from the pinned source")
    parsed=Meta.parseall(read(source,String);filename=source)
    decode=deepcopy(_rebecca_find_function(parsed,:_decode_locked))
    decode isa Expr || error("pinned point-NMS orchestration definition absent")
    decode.args[1].args[1]=:_decode_locked_rebecca_speed
    counts=Dict(:initialize=>0,:sweep=>0,:rebase=>0)
    function replace_decode(node)
        node.head===:call || return node
        if _rebecca_dotted_call(node.args[1],:PersistentEdge,:_initialize_messages_applied)
            counts[:initialize]+=1
            kernel=:_rebecca_initialize_messages
        elseif _rebecca_dotted_call(node.args[1],:PersistentEdge,:message_sweep!)
            counts[:sweep]+=1
            kernel=:_rebecca_message_sweep!
        elseif _rebecca_dotted_call(node.args[1],:PersistentEdge,:_rebase_applied_messages!)
            counts[:rebase]+=1
            kernel=:_rebecca_rebase_messages!
        else
            return node
        end
        Expr(:call,GlobalRef(backend.kernels,kernel),_rebecca_arguments(node)...,
            :(rebecca_geometry.parity_plan),:(rebecca_geometry.graph))
    end
    decode.args[2]=_rebecca_walk(replace_decode,decode.args[2])
    pushfirst!(decode.args[2].args,:(rebecca_geometry=$(GlobalRef(@__MODULE__,:_rebecca_prepared_geometry))($(QuoteNode(backend)),plan)))
    counts==Dict(:initialize=>1,:sweep=>2,:rebase=>1) ||
        error("pinned point-NMS call sites changed: $counts")
    Core.eval(point,decode)
    nothing
end

function _prepare_rebecca_speed!(target::Module,plan)
    backend=lock(REBECCA_SPEED_LOCK) do
        get!(REBECCA_SPEED_BACKENDS,target) do
            _install_rebecca_speed(target)
        end
    end
    lock(backend.lock) do
        get!(backend.geometries,plan) do
            jc=Base.invokelatest(getfield,target,:JC)
            parity_plan=Base.invokelatest(jc.prepare,plan.code.check_vars,plan.code.n)
            expected=[[parity_plan.parity.offsets[check]+edge-1 for
                (check,edge) in incident] for incident in plan.code.var_edges]
            expected==parity_plan.variable_edges || error("native REBECCA variable-edge order differs")
            graph_type=Base.invokelatest(getfield,backend.kernels,:RebeccaGraph)
            graph=Base.invokelatest(graph_type,parity_plan)
            (;parity_plan,graph)
        end
    end
    backend
end
