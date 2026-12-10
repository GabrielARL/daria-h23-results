# Paper DARIA retains its native fresh symbolic/numeric factorization each update.
# Only the unchanged CSC conversion graph and contiguous solve buffers are reused.
function _paper_channel_storage!(problem::WorkspaceProblem,normal::SparseMatrixCSC{ComplexF64,Int})
    storage=problem.channel_numeric[]
    if storage isa ChannelNumericStorage && size(storage.normal)==size(normal) &&
       storage.normal.colptr==normal.colptr && rowvals(storage.normal)==rowvals(normal)
        storage.normal=normal
        _refresh_channel_numeric!(storage)
    else
        storage=ChannelNumericStorage(normal)
        problem.channel_numeric[]=storage
    end
    storage
end

function JT.coupled_system(problem::WorkspaceProblem, state::JC.State, w::AbstractVector{<:Real};
                        config::JT.TemporalConfig)
    JT._validate_prior(problem, config.prior)
    S = length(problem.locals)
    systems = [JR.assemble_channel_system(problem, state, w, s, problem.locals[s];
                                          config=config.robust) for s in 1:S]
    offsets = zeros(Int, S + 1)
    for s in 1:S
        offsets[s + 1] = offsets[s] + systems[s].variable_count
    end
    variable_count = offsets[end]
    rows = Int[]
    columns = Int[]
    values = ComplexF64[]
    triplet_count = sum(nnz(system.normal) for system in systems) +
        4 * sum(config.prior.precision[s] > 0 ? length(JT.coupled_indices(problem,s)) : 0 for s in 1:S-1)
    sizehint!(rows,triplet_count); sizehint!(columns,triplet_count); sizehint!(values,triplet_count)
    rhs = zeros(ComplexF64, variable_count)
    global_indices = Int[]
    sizehint!(global_indices,variable_count)
    local_of = zeros(Int, length(problem.C0))
    for s in 1:S
        system = systems[s]
        system.variable_count == 0 && continue
        r, c, v = findnz(system.normal)
        append!(rows, r .+ offsets[s])
        append!(columns, c .+ offsets[s])
        append!(values, v)
        rhs[offsets[s]+1:offsets[s + 1]] .= system.rhs
        for (local_id, global_index) in enumerate(system.global_indices)
            push!(global_indices, global_index)
            local_of[global_index] = offsets[s] + local_id
        end
    end
    coupled_entries = 0
    for s in 1:S-1
        p = config.prior.precision[s]
        p > 0 || continue
        a = config.prior.gain[s]
        for (i, j) in JT.coupled_indices(problem, s)
            row_i = (1 <= i <= length(local_of) ? local_of[i] : 0)
            row_j = (1 <= j <= length(local_of) ? local_of[j] : 0)
            row_i > 0 && row_j > 0 || error("a coupled coefficient is not a solved variable")
            JC._add_entry!(rows, columns, values, row_i, row_i, p * abs2(a))
            JC._add_entry!(rows, columns, values, row_j, row_j, p)
            JC._add_entry!(rows, columns, values, row_i, row_j, -p * conj(a))
            JC._add_entry!(rows, columns, values, row_j, row_i, -p * a)
            coupled_entries += 1
        end
    end
    normal = sparse(rows, columns, values, variable_count, variable_count)
    (; normal, rhs, global_indices, variable_count, offsets,
       symbol_counts=[system.variable_count for system in systems], coupled_entries)
end

function JT.channel_update!(problem::WorkspaceProblem, state::JC.State, w::AbstractVector{<:Real};
                         config::JT.TemporalConfig, kkt_tolerance::Real=1e-10,
                         force_coupled::Bool=false)
    isfinite(kkt_tolerance) && kkt_tolerance >= 0 || throw(ArgumentError(
        "channel KKT tolerance must be finite and nonnegative"))
    length(w) == JR.rows_count(problem) || throw(DimensionMismatch("weights differ from the observations"))
    if !JT.active_prior(config.prior) && !force_coupled
        update = JR.channel_update!(problem.raw, state, w; config=config.robust, kkt_tolerance)
        return merge(update, (; coupled=false))
    end
    system = JT.coupled_system(problem, state, w; config)
    system.variable_count == 0 && return (; solved_variables=0, maximum_absolute_kkt=0.0,
        maximum_relative_kkt=0.0, kkt_tolerance=Float64(kkt_tolerance),
        stationarity_passed=true, symbol_kkt=NamedTuple[],
        solver=:sparse_cholesky_weighted_normal_equations_coupled,
        conditional_exact=true, coupled=true)
    storage = _paper_channel_storage!(problem,system.normal)
    factor = cholesky(storage.matrix; check=true)
    _finish_paper_channel_update!(factor,storage,problem,state,system,kkt_tolerance)
end

# Restore the concrete factor type before vector arithmetic and scattering.
function _finish_paper_channel_update!(factor::F,storage::ChannelNumericStorage,
        problem::WorkspaceProblem,state::JC.State,system,kkt_tolerance) where {F}
    solution=problem.channel_solution
    resize!(solution,system.variable_count)
    _channel_ldiv!(solution,factor,system.rhs,storage)
    residual=problem.channel_residual
    resize!(residual,system.variable_count)
    mul!(residual,Hermitian(system.normal),solution)
    @inbounds for i in eachindex(residual)
        residual[i]-=system.rhs[i]
    end
    blocks=JT.block_residuals(system,residual)
    @inbounds for (local_id,global_index) in enumerate(system.global_indices)
        state.C[global_index]=solution[local_id]
    end
    (; solved_variables=system.variable_count,
       maximum_absolute_kkt=blocks.maximum_absolute_kkt,
       maximum_relative_kkt=blocks.maximum_relative_kkt,
       system_relative_kkt=blocks.system_relative_kkt,
       kkt_tolerance=Float64(kkt_tolerance),
       stationarity_passed=blocks.maximum_relative_kkt <= kkt_tolerance,
       symbol_kkt=blocks.symbol_kkt,
       solver=:sparse_cholesky_weighted_normal_equations_coupled,
       conditional_exact=true, coupled=true, coupled_entries=system.coupled_entries)
end
