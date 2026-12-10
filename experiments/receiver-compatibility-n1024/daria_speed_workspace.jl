using LinearAlgebra, SparseArrays, Statistics

# Methods below specialize this adapter-owned type. The observation map is
# forwarded unchanged; none of the single-carrier causal-FIR geometry is used.
include("daria_speed_bit_pattern.jl")

struct WorkspaceProblem{P<:NamedTuple}
    raw::P
    symbols::Vector{Vector{ComplexF64}}
    energy::Vector{Float64}
    active::BitVector
    temporal_pairs::Vector{Vector{Tuple{Int,Int}}}
    channel_solution::Vector{ComplexF64}
    channel_residual::Vector{ComplexF64}
    bit_pattern::Base.RefValue{Union{Nothing,BitPatternCache}}
    channel_numeric::Base.RefValue{Any}
    daria_weights::Vector{Float64}
end

@inline function Base.getproperty(problem::WorkspaceProblem,name::Symbol)
    if name===:raw || name===:symbols || name===:energy || name===:active ||
       name===:temporal_pairs || name===:channel_solution || name===:channel_residual ||
       name===:bit_pattern || name===:channel_numeric || name===:daria_weights
        return getfield(problem,name)
    end
    getproperty(getfield(problem,:raw),name)
end
Base.propertynames(problem::WorkspaceProblem,private::Bool=false)=
    (fieldnames(typeof(problem))...,propertynames(getfield(problem,:raw),private)...)

function wrap_problem(raw::NamedTuple)
    symbols=[similar(local_problem.fixed_symbols) for local_problem in raw.locals]
    WorkspaceProblem(raw,symbols,zeros(Float64,JR.rows_count(raw)),JR.active_rows(raw),
        [JT.coupled_indices(raw,s) for s in 1:JT.pair_count(raw)],
        ComplexF64[],ComplexF64[],Ref{Union{Nothing,BitPatternCache}}(nothing),
        Ref{Any}(nothing),Float64[])
end

include("daria_speed_objectives.jl")
include("daria_speed_channel_numeric.jl")
include("daria_speed_channel_assembly.jl")
include("daria_speed_channel_build.jl")
include("daria_speed_channel.jl")
include("daria_speed_paper_channel.jl")
include("daria_speed_bits.jl")
include("daria_speed_bit_update.jl")
include("daria_speed_steps.jl")

# A fresh wrapper and all mutable numerical scratch belong to each solve.
function solve(raw::NamedTuple,initial_C,initial_b;kwargs...)
    S2.solve(wrap_problem(raw),initial_C,initial_b;kwargs...)
end
