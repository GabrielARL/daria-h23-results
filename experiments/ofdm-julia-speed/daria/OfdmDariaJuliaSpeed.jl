module OfdmDariaJuliaSpeed

using SHA

export install!

const SOURCE_DIRECTORY=joinpath(@__DIR__,"src")
const INSTALLATIONS=IdDict{Module,Module}()
const INSTALL_LOCK=ReentrantLock()
const PINNED_SOURCE_SHA256=(
    coordinate="23115d0aef0ddb73a231e8428906f14c754e5790d04d1c1efcbd884b16d5ab84",
    robust="14fa3762e0f124d998b5a268ee069948aa9dc2835695b04a5e84ff522d7590a0",
    temporal="10b30829be4cc0673dfa3ac5a9ce98ab2ea863f545bed17658fd88547558bea8",
    channel="eae91e2f745e8b443a90774d00566898b078a59c84576aac1a431a860b147caa",
    solver="f936ab65bffb2e6ad70f0713fbb61a3be72db9715a8c8965e0bcf0ffabd33cdd")

function checked_sources(solver::Module)
    coordinate=solver.JC
    argument_types=Tuple{NamedTuple,coordinate.State,coordinate.Plan}
    selected=(coordinate=which(coordinate.objective,argument_types),
        robust=which(solver.JR.objective,argument_types),
        temporal=which(solver.JT.objective,argument_types),
        channel=which(solver.S1.channel_update!,
            Tuple{NamedTuple,coordinate.State,Vector{Float64},solver.S1.SolveCache}),
        solver=which(solver.step!,
            Tuple{NamedTuple,coordinate.State,coordinate.Plan,solver.SolveCache}))
    for name in keys(selected)
        path=String(selected[name].file)
        isfile(path) && bytes2hex(sha256(read(path)))==PINNED_SOURCE_SHA256[name] ||
            error("DARIA optimization requires the pinned $name source")
    end
    true
end

"""Install opt-in methods owned by a fresh wrapper type for one pinned SPEED-S2 stack.

The returned module provides wrap_problem(raw) and solve(raw, C0, b0; kwargs...).
Native NamedTuple calls and frozen numerical source files remain untouched.
"""
function install!(solver::Module)
    lock(INSTALL_LOCK) do
      get!(INSTALLATIONS,solver) do
        all(isdefined(solver,name) for name in (:S1,:JT,:JR,:JC,:Core,:SolveCache)) ||
            throw(ArgumentError("a compatible DARIA SPEED-S2 module is required"))
        checked_sources(solver)
        holder=Module(gensym(:OfdmDariaJuliaWorkspace))
        for (name,value) in ((:S2,solver),(:JT,solver.JT),(:JR,solver.JR),
                             (:JC,solver.JC),(:RC,solver.Core))
            Core.eval(holder,:(const $(name)=$value))
        end
        Core.eval(holder,:(include(path::AbstractString)=Base.include($holder,path)))
        Base.include(holder,joinpath(SOURCE_DIRECTORY,"overlay.jl"))
        holder
      end
    end
end

end
