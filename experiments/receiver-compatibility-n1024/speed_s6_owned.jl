module DARIAOwnedSpeedS6

# Adapted from SparseArrays.jl src/solvers/cholmod.jl (Julia 1.12.6).
# MIT License
# Copyright (c) 2018-2024 SparseArrays.jl contributors:
# https://github.com/JuliaSparse/SparseArrays.jl/contributors
# Permission is hereby granted, free of charge, to any person obtaining a copy
# of this software and associated documentation files (the "Software"), to deal
# in the Software without restriction, including without limitation the rights
# to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
# copies of the Software, and to permit persons to whom the Software is
# furnished to do so, subject to the following conditions:
# The above copyright notice and this permission notice shall be included in
# all copies or substantial portions of the Software.
# THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
# IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
# FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
# AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
# LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
# OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
# SOFTWARE.

using LinearAlgebra, SparseArrays, SHA

const CH = SparseArrays.CHOLMOD
const VALUE_TYPES = Union{Float32,Float64,ComplexF32,ComplexF64}
_require_success(status)=iszero(status) ? error("CHOLMOD solve2 failed") : nothing

"""S6's CHOLMOD solve2 operation with owned, exception-safe native work handles.

Julia 1.12.6's three-argument CHOLMOD ldiv! passes temporary Ref(Y_Handle)
and Ref(E_Handle), then checks the unchanged null pointer variables. Native
workspaces returned through those references are lost. Keep the references,
and free their returned values in finally. The solution and RHS remain owned
by Julia; neither borrowed buffer nor the factor is freed here.

This helper deliberately accepts the contiguous vectors used by S6 only.
It does not replace LinearAlgebra.ldiv! or change any global library method.
"""
owned_ldiv!(x,factor,b)=_owned_ldiv!(x,factor,b,_require_success)

# The status checker is an internal injection point for testing cleanup after
# CHOLMOD has populated its native work handles, including an error path.
function _owned_ldiv!(x::Vector{T}, factor::CH.Factor{T,Ti}, b::Vector{T},
                     check_status::F) where {T<:VALUE_TYPES,Ti<:Union{Int32,Int64},F}
    x === b && throw(ArgumentError("output array must not alias input array"))
    size(factor,1)==length(b) || throw(DimensionMismatch("factor/RHS sizes differ"))
    size(factor,2)==length(x) || throw(DimensionMismatch("factor/solution sizes differ"))
    if !issuccess(factor)
        native=unsafe_load(pointer(factor))
        native.is_ll==1 ? throw(PosDefException(native.minor)) :
                         throw(ZeroPivotException(native.minor))
    end
    dense_x,dense_x_ptr=CH.wrap_dense_and_ptr(x)
    dense_b,_=CH.wrap_dense_and_ptr(b)
    borrowed_x=Ptr{CH.cholmod_dense}(dense_x_ptr)
    x_handle=Ref(borrowed_x)
    y_handle=Ref(Ptr{CH.cholmod_dense}(C_NULL))
    e_handle=Ref(Ptr{CH.cholmod_dense}(C_NULL))
    common=CH.getcommon(Ti)
    GC.@preserve x b factor dense_x dense_b x_handle y_handle e_handle common begin
        try
            status=if Ti===Int64
                CH.cholmod_l_solve2(CH.CHOLMOD_A,factor,Ref(dense_b),C_NULL,
                    x_handle,C_NULL,y_handle,e_handle,common)
            else
                CH.cholmod_solve2(CH.CHOLMOD_A,factor,Ref(dense_b),C_NULL,
                    x_handle,C_NULL,y_handle,e_handle,common)
            end
            x_handle[]==borrowed_x || error("CHOLMOD replaced the borrowed S6 solution buffer")
            check_status(status)
        finally
            # Release both independent native handles even if solve2 fails.
            for handle in (y_handle,e_handle)
                if handle[]!=C_NULL
                    if Ti===Int64
                        CH.cholmod_l_free_dense(handle,common)
                    else
                        CH.cholmod_free_dense(handle,common)
                    end
                end
            end
        end
    end
    x
end

"""Load a private S6 revision from the authenticated archive, changing one call.

Keep the archive immutable and avoid duplicating its complete implementation.
The adapter checks its SHA before entry; exact replacement counts guard against
source drift. Both the maintained helper and transformed source are reported.
"""
function transform_source(source::String)
    module_line="module JointCBZTemporalSpeedS6"
    old_call="ldiv!(evaluation.channel_solution, channel.factor, system.rhs)"
    count(module_line,source)==1 || error("S6 archive module declaration changed")
    count(old_call,source)==1 || error("S6 archive solve call changed")
    transformed=replace(source,module_line=>
        "module JointCBZTemporalSpeedS6Owned\nusing ..OwnedLinearSolve: owned_ldiv!")
    transformed=replace(transformed,old_call=>
        "owned_ldiv!(evaluation.channel_solution, channel.factor, system.rhs)")
    transformed
end

function load_solver(archive_path,s5)
    transformed=transform_source(read(archive_path,String))
    holder=Module(gensym(:OwnedS6Source))
    Core.eval(holder,:(const JointCBZTemporalSpeedS5=$s5))
    Core.eval(holder,:(const OwnedLinearSolve=$(@__MODULE__)))
    Base.include_string(holder,transformed,archive_path*".owned")
    solver=Base.invokelatest(getfield,holder,:JointCBZTemporalSpeedS6Owned)
    (;solver,transformed_sha256=bytes2hex(sha256(transformed)))
end

end
