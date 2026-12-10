# The normalized candidate already owns a native S1 channel cache. Specialize
# just that candidate's channel method for the runner-owned problem type.
const NORMALIZED_INSTALLATIONS=IdDict{Module,Any}()
const NORMALIZED_SOURCE_SHA256="d002fbfaba61e469dd0a8098fcffaaa827f0284fc96677843e0f6b511660c28a"

function _replace_normalized_calls!(expression,backend)
    expression isa Expr || return expression
    if expression.head===:call
        expression.args[1]===:_daria_refactor_channel! &&
            (expression.args[1]=GlobalRef(backend,:_refactor_channel_factor!))
        expression.args[1]===:_daria_channel_vectors! &&
            (expression.args[1]=GlobalRef(backend,:_normalized_channel_vectors!))
    end
    for argument in expression.args
        _replace_normalized_calls!(argument,backend)
    end
    expression
end

function prepare_normalized_backend!(solver::Module)
    lock(INSTALL_LOCK) do
        get!(NORMALIZED_INSTALLATIONS,solver) do
            native_s1=solver.FrozenSpeed1
            native_s2=getfield(parentmodule(native_s1),:JointCBZTemporalSpeedS2)
            native_s2.S1===native_s1 || error("normalized candidate has a mixed native channel stack")
            backend=prepare_speed_backend!(native_s2)
            method=which(solver._coupled_channel_update_validated!,
                Tuple{NamedTuple,solver.State,solver.Config,Float64,solver.Workspace,Vector{Float64}})
            path=String(method.file)
            source=read(path,String)
            bytes2hex(sha256(source))==NORMALIZED_SOURCE_SHA256 ||
                error("normalized runner requires its pinned optimized candidate")
            start=findfirst("function _coupled_channel_update_validated!",source)
            start===nothing && error("normalized channel method not found")
            _,after=Meta.parse(source,first(start);greedy=true)
            selected=source[first(start):prevind(source,after)]
            old_factor="cholesky!(channel.factor, Hermitian(system.normal); check=true)"
            count(old_factor,selected)==1 || error("normalized factorization call changed")
            selected=replace(selected,old_factor=>
                "_daria_refactor_channel!(problem, channel.factor, system.normal)")
            first_block=findfirst("        system = FrozenSpeed1.cached_system(channel)",selected)
            last_block=findfirst("        blocks = FrozenTemporal.block_residuals(system, residual)",selected)
            first_block!==nothing && last_block!==nothing || error("normalized solve block changed")
            selected=selected[1:prevind(selected,first(first_block))]*
                "        system = FrozenSpeed1.cached_system(channel)\n"*
                "        solution, blocks = _daria_channel_vectors!(channel.factor, workspace, system, problem, cache)\n"*
                selected[nextind(selected,last(last_block)):end]
            expression=Meta.parse(selected)
            expression.head===:function || error("normalized channel function parse failed")
            signature=expression.args[1]
            signature.head===:call && signature.args[2]===:problem ||
                error("normalized channel signature changed")
            signature.args[2]=Expr(:(::),:problem,GlobalRef(backend,:WorkspaceProblem))
            _replace_normalized_calls!(expression,backend)
            transformed_sha256=bytes2hex(sha256(selected*"\nproblem::DariaRunnerWorkspace.WorkspaceProblem"))
            Core.eval(solver,expression)
            (;backend,transformed_sha256)
        end
    end
end
