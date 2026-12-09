module EXP04MemoryOverlay

# EXP-04 memory implementation revision 1. The original receiver remains on
# disk, authenticated before these two method replacements are installed.
#
# Changes:
# 1. Stable in-place row sorting and duplicate combination replace sortperm
#    and two gathered copies. Equal-index additions retain their original order.
# 2. Sparse bit-system triplet vectors reserve capacity before the unchanged
#    fill loop. The original sparse constructor, zero removal and products run.
#
# No numerical expression, convergence rule, trace field or iteration budget
# changes. Acceptance requires complete trace equality against the frozen worker.

using SHA

export install!, OVERLAY_VERSION

const OVERLAY_VERSION = "exp04-memory-001"
const COORDINATE_SHA256 =
    "23115d0aef0ddb73a231e8428906f14c754e5790d04d1c1efcbd884b16d5ab84"
const ROBUST_SHA256 =
    "14fa3762e0f124d998b5a268ee069948aa9dc2835695b04a5e84ff522d7590a0"
const INSTALLED = Ref(false)

const COMBINE_SOURCE = raw"""
function _combine_bits!(bits::Vector{Int}, coefficients::Vector{ComplexF64})
    length(bits) == length(coefficients) ||
        throw(DimensionMismatch("row bit and coefficient counts differ"))
    n = length(bits)
    n <= 1 && return nothing
    # Strict comparison keeps equal indices in their original order, matching
    # the original sortperm. Move the corresponding coefficient with each bit.
    @inbounds for index in 2:n
        bit = bits[index]
        coefficient = coefficients[index]
        previous = index - 1
        while previous >= 1 && bits[previous] > bit
            bits[previous + 1] = bits[previous]
            coefficients[previous + 1] = coefficients[previous]
            previous -= 1
        end
        bits[previous + 1] = bit
        coefficients[previous + 1] = coefficient
    end
    # Compact in place, with the same first value and subsequent additions as
    # the original sorted-copy traversal. Keep zero-valued groups as before.
    write_index = 1
    @inbounds for read_index in 2:n
        bit = bits[read_index]
        coefficient = coefficients[read_index]
        if bits[write_index] == bit
            coefficients[write_index] += coefficient
        else
            write_index += 1
            bits[write_index] = bit
            coefficients[write_index] = coefficient
        end
    end
    resize!(bits, write_index)
    resize!(coefficients, write_index)
    nothing
end
"""

const TRIPLET_DECLARATIONS = """
    matrix_rows = Int[]
    matrix_columns = Int[]
    matrix_values = Float64[]
"""

const CAPACITY_INSERTION = """
    # Upper bound before duplicate combination; allocation capacity only.
    triplet_capacity = count(!, problem.fixed)
    for row_bit_indices in row_bits
        triplet_capacity += length(row_bit_indices)^2
    end
    sizehint!(matrix_rows, triplet_capacity)
    sizehint!(matrix_columns, triplet_capacity)
    sizehint!(matrix_values, triplet_capacity)
"""

sha_file(path) = bytes2hex(open(sha256, path))

function authenticated_source(path, expected_sha256)
    isfile(path) || error("overlay source file is missing: $path")
    sha_file(path) == expected_sha256 || error("overlay source digest differs: $path")
    read(path, String)
end

function function_source(source::String, name::String)
    marker = "function " * name * "("
    starts = findall(marker, source)
    length(starts) == 1 || error("expected one original definition of $name")
    start = first(only(starts))
    ending = findnext("\nend\n", source, start)
    ending === nothing && error("original $name has no top-level end")
    source[start:last(ending)]
end

function bit_workspace_source(original::String)
    body = function_source(original, "bit_workspace")
    length(findall(TRIPLET_DECLARATIONS, body)) == 1 ||
        error("original triplet declaration differs")
    replace(body, TRIPLET_DECLARATIONS =>
        TRIPLET_DECLARATIONS * CAPACITY_INSERTION; count=1)
end

"""Install two allocation-only replacements into the authenticated backend."""
function install!(backend)
    INSTALLED[] && error("EXP-04 memory overlay is already installed")
    C = backend.C
    JC, JR = C.JC, C.JR
    nameof(C) === :JointCBZTemporalSpeedS1 || error("unexpected channel backend")
    nameof(JC) === :JointCBZCoordinateADMM || error("unexpected coordinate backend")
    nameof(JR) === :JointCBZRobustADMM || error("unexpected robust backend")
    C.JC === C.RX.JC === C.JT.JC === JR.JC || error("coordinate modules differ")
    C.JR === C.RX.JR === C.JT.JR || error("robust modules differ")
    C.JT === C.RX.JT || error("temporal modules differ")
    combine_method = which(JC._combine_bits!, (Vector{Int}, Vector{ComplexF64}))
    workspace_method = which(JR.bit_workspace, (Any, JC.State, Vector{Float64}))
    combine_method.module === JC || error("combine method owner differs")
    workspace_method.module === JR || error("workspace method owner differs")
    coordinate_path = realpath(String(combine_method.file))
    robust_path = realpath(String(workspace_method.file))
    basename(coordinate_path) == "joint_cbz_coordinate_admm.jl" ||
        error("unexpected coordinate source file")
    basename(robust_path) == "joint_cbz_robust_admm.jl" ||
        error("unexpected robust source file")
    dirname(coordinate_path) == dirname(robust_path) ||
        error("overlay sources come from different frozen directories")
    coordinate = authenticated_source(coordinate_path, COORDINATE_SHA256)
    robust = authenticated_source(robust_path, ROBUST_SHA256)
    # Check both original bodies and parse both replacements before mutating
    # either module. include_string records this overlay as the method source.
    function_source(coordinate, "_combine_bits!")
    workspace = bit_workspace_source(robust)
    Meta.parse(COMBINE_SOURCE)
    Meta.parse(workspace)
    Base.include_string(JC, COMBINE_SOURCE, @__FILE__)
    Base.include_string(JR, workspace, @__FILE__)
    INSTALLED[] = true
    (; version=OVERLAY_VERSION, overlay_sha256=sha_file(@__FILE__),
       coordinate_sha256=COORDINATE_SHA256, robust_sha256=ROBUST_SHA256,
       changes=("stable_inplace_row_combination", "reserve_sparse_triplet_capacity"))
end

end # module
