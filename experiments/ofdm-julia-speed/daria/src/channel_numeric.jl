# Keep CHOLMOD's converted CSC graph with the decode-owned numerical scratch.
# The public Julia conversion copies zero-based column/row indices every time;
# a channel cache freezes that graph, so later factorizations need only values.
mutable struct ChannelSolveStorage
    y::Base.RefValue{Ptr{SparseArrays.CHOLMOD.cholmod_dense_struct}}
    e::Base.RefValue{Ptr{SparseArrays.CHOLMOD.cholmod_dense_struct}}
end

function _release_channel_solve_storage!(storage::ChannelSolveStorage)
    for handle in (storage.y, storage.e)
        if handle[] != C_NULL
            SparseArrays.CHOLMOD.free!(handle[])
            handle[] = C_NULL
        end
    end
    nothing
end

function ChannelSolveStorage()
    pointer_type = Ptr{SparseArrays.CHOLMOD.cholmod_dense_struct}
    storage = ChannelSolveStorage(Ref(pointer_type(C_NULL)), Ref(pointer_type(C_NULL)))
    finalizer(_release_channel_solve_storage!, storage)
    storage
end

struct ChannelNumericStorage
    normal::SparseMatrixCSC{ComplexF64,Int}
    matrix::SparseArrays.CHOLMOD.Sparse{ComplexF64,Int}
    diagonal_pointers::Vector{Int}
    solve::ChannelSolveStorage
end

function ChannelNumericStorage(normal::SparseMatrixCSC{ComplexF64,Int})
    matrix = SparseArrays.CHOLMOD.Sparse(Hermitian(normal))
    diagonal_pointers = Vector{Int}(undef, size(normal, 2))
    rows = rowvals(normal)
    @inbounds for column in axes(normal, 2)
        first = normal.colptr[column]
        last = normal.colptr[column + 1] - 1
        pointer = searchsortedfirst(rows, column, first, last, Base.Order.Forward)
        pointer <= last && rows[pointer] == column || error(
            "channel normal matrix has no diagonal entry")
        diagonal_pointers[column] = pointer
    end
    ChannelNumericStorage(normal, matrix, diagonal_pointers, ChannelSolveStorage())
end

# Use the same CHOLMOD_A solve2 operation as Julia's ldiv!, retaining its two
# optional work buffers until this decode's numeric storage is released.
function _channel_ldiv!(solution::Vector{ComplexF64},
                         factor::SparseArrays.CHOLMOD.Factor{ComplexF64,Int},
                         rhs::Vector{ComplexF64}, storage::ChannelNumericStorage)
    solution === rhs && throw(ArgumentError("output array must not be aliased with input array"))
    size(factor, 1) == length(rhs) && size(factor, 2) == length(solution) ||
        throw(DimensionMismatch("channel factor, solution and RHS must have equal dimensions"))
    if !issuccess(factor)
        native = unsafe_load(pointer(factor))
        native.is_ll == 1 ? throw(PosDefException(native.minor)) :
            throw(ZeroPivotException(native.minor))
    end
    dense_solution, solution_pointer = SparseArrays.CHOLMOD.wrap_dense_and_ptr(solution)
    dense_rhs, _ = SparseArrays.CHOLMOD.wrap_dense_and_ptr(rhs)
    output = Ref(Ptr{SparseArrays.CHOLMOD.cholmod_dense_struct}(solution_pointer))
    work = storage.solve
    status = GC.@preserve solution dense_solution rhs dense_rhs factor storage work begin
        @static if Int === Int64
            SparseArrays.CHOLMOD.cholmod_l_solve2(SparseArrays.CHOLMOD.CHOLMOD_A,
                factor, Ref(dense_rhs), C_NULL, output, C_NULL, work.y, work.e,
                SparseArrays.CHOLMOD.getcommon(Int))
        else
            SparseArrays.CHOLMOD.cholmod_solve2(SparseArrays.CHOLMOD.CHOLMOD_A,
                factor, Ref(dense_rhs), C_NULL, output, C_NULL, work.y, work.e,
                SparseArrays.CHOLMOD.getcommon(Int))
        end
    end
    @assert !iszero(status)
    solution
end

function _refresh_channel_numeric!(storage::ChannelNumericStorage)
    values = nonzeros(storage.normal)
    # The CHOLMOD input matrix owns its C allocation. Preserving the storage
    # owner keeps that allocation and the source vector alive for both writes.
    GC.@preserve storage values begin
        numeric = Ptr{ComplexF64}(unsafe_load(pointer(storage.matrix)).x)
        unsafe_copyto!(numeric, pointer(values), nnz(storage.normal))
        # Match CHOLMOD.Sparse(Hermitian(normal)): its complex conversion makes
        # each diagonal exactly real, including a positive-zero imaginary part.
        @inbounds for pointer in storage.diagonal_pointers
            unsafe_store!(numeric, ComplexF64(real(values[pointer])), pointer)
        end
    end
    storage.matrix
end

function _initial_channel_factor!(problem::WorkspaceProblem,
                                   normal::SparseMatrixCSC{ComplexF64,Int})
    storage = ChannelNumericStorage(normal)
    problem.channel_numeric[] = storage
    cholesky(storage.matrix; check=true)
end

function _refactor_channel_factor!(problem::WorkspaceProblem, factor,
                                    normal::SparseMatrixCSC{ComplexF64,Int})
    storage = problem.channel_numeric[]
    if !(storage isa ChannelNumericStorage) || storage.normal !== normal
        storage = ChannelNumericStorage(normal)
        problem.channel_numeric[] = storage
    end
    _refactor_channel_factor!(storage, factor)
end

function _refactor_channel_factor!(storage::ChannelNumericStorage, factor)
    _refresh_channel_numeric!(storage)
    cholesky!(factor, storage.matrix; check=true)
end
