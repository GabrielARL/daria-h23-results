# Keep the frozen source bytes intact. Julia 1.12 needs a latest-world lookup
# immediately after the campaign loader defines its physical-basis module.
const RUNTIME_LOADER_PINS = Dict(
    "rebecca_red_curve_001/run_worker.jl" => "f338e8ec2b078878157050fbec02d1bb945b82469d79bf1219d777fb68ed9920",
    "fix_fast_fullc_01/fullc_nms_2pass.jl" => "037f55eb0d5b610a768730beeb2d1241c036a6e3898a432f160f6aa784baa990",
    "rebecca_physical_point_nms_2pass_red_curve_001/geometry_generalized_receiver.jl" => "edfb38d3027a679a3d3a056fce1b2411cda3ae09dceb1b14179485f8ac9f7128",
    "rebecca_physical_point_nms_2pass_red_curve_001/campaign_local_basis_loader.jl" => "a113c12c6384985921ca260385068cc6174926679b999c10fcbe5edfd4f80c3e")

function walk_runtime_expression(transform, node)
    node isa Expr || return node
    transform(Expr(node.head, (walk_runtime_expression(transform,arg) for arg in node.args)...))
end

contains_runtime_string(node, value) = node == value ||
    (node isa Expr && any(arg -> contains_runtime_string(arg,value),node.args))

function include_runtime_basis!(holder, source)
    replacements=Ref(0)
    function latest_guard(node)
        if node.head===:call && node.args[1]===:isdefined
            replacements[]+=1
            return Expr(:call,GlobalRef(Base,:invokelatest),:isdefined,node.args[2:end]...)
        end
        node
    end
    Base.include(node -> walk_runtime_expression(latest_guard,node),holder,source)
    replacements[]==1 || error("expected one frozen campaign basis world-age guard")
end

function include_runtime_curve!(holder, source)
    replacements=Ref(0)
    function local_loader(node)
        if node.head===:call && node.args[1]===:include &&
                contains_runtime_string(node,"campaign_local_basis_loader.jl")
            replacements[]+=1
            path=joinpath(dirname(source),"campaign_local_basis_loader.jl")
            return :($(GlobalRef(@__MODULE__,:include_runtime_basis!))(@__MODULE__,$path))
        end
        node
    end
    Base.include(node -> walk_runtime_expression(local_loader,node),holder,source)
    replacements[]==1 || error("expected one frozen campaign basis include")
end

function include_runtime_receiver!(holder, source)
    replacements=Ref(0)
    function local_curve(node)
        if node.head===:call && node.args[1]===:include &&
                contains_runtime_string(node,"geometry_generalized_receiver.jl")
            replacements[]+=1
            path=joinpath(dirname(dirname(source)),
                "rebecca_physical_point_nms_2pass_red_curve_001","geometry_generalized_receiver.jl")
            return :($(GlobalRef(@__MODULE__,:include_runtime_curve!))(@__MODULE__,$path))
        end
        node
    end
    Base.include(node -> walk_runtime_expression(local_curve,node),holder,source)
    replacements[]==1 || error("expected one frozen registered-geometry include")
end

function load_compatible_modules(generic, runtime, decoder)
    for (relative,expected) in RUNTIME_LOADER_PINS
        path=joinpath(runtime,"experiments",relative)
        sha_file(path)==expected || error("frozen runtime loader source changed: $relative")
    end
    decoder["source_file"]=="experiments/fix_fast_fullc_01/fullc_nms_2pass.jl" ||
        error("unregistered compatible runtime receiver")
    # Same replay environment and entrypoint resolution as the pinned generic
    # worker; only the receiver's nested include uses the current-world guard.
    replay=Module(:RebeccaRedCurveReplay)
    Core.eval(replay,:(include(path::AbstractString)=Base.include(@__MODULE__,path)))
    withenv((key=>value for (key,value) in generic.CORAL_ENV)...) do
        Base.include(replay,joinpath(runtime,"experiments","jade_red12","run_paper_graph.jl"))
    end
    container=Module(:RebeccaRedCurveDecoder)
    include_runtime_receiver!(container,joinpath(runtime,decoder["source_file"]))
    entrypoints=Base.invokelatest(generic.resolve_decoder_entrypoints,container,decoder)
    prepare_symbol=Symbol(decoder["prepare_symbol"])
    scrub_symbol=Symbol(decoder["scrub_symbol"])
    Base.invokelatest(isdefined,entrypoints.candidate,prepare_symbol) || error("receiver preparation entrypoint is absent")
    Base.invokelatest(isdefined,entrypoints.candidate,scrub_symbol) || error("receiver scrub-audit entrypoint is absent")
    (; replay,entrypoints...,
       prepare=Base.invokelatest(getfield,entrypoints.candidate,prepare_symbol),
       scrub=Base.invokelatest(getfield,entrypoints.candidate,scrub_symbol))
end
