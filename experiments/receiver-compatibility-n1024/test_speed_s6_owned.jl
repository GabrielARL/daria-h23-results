# Small native-ownership regression. No campaign or recorded-waveform replay.
using Test, LinearAlgebra, SparseArrays, SHA, TOML
include("speed_s6_owned.jl")
const OwnedS6=DARIAOwnedSpeedS6
const CH=SparseArrays.CHOLMOD

function ownership_case(::Type{T},::Type{Ti}) where {T,Ti}
    matrix=T[5 1 0; 1 4 1; 0 1 3]
    if T<:Complex
        matrix[1,2]+=0.25im;matrix[2,1]-=0.25im
    end
    factor=cholesky(Hermitian(SparseMatrixCSC{T,Ti}(sparse(matrix))))
    b=T[1,-2,3];x=similar(b)
    expected=factor\b
    OwnedS6.owned_ldiv!(x,factor,b)
    @test isequal(x,expected)
    common=CH.getcommon(Ti)
    GC.@preserve factor b x expected common begin
        GC.gc(true);yield();GC.gc(true)
        memory_before=Int(common[].memory_inuse)
        blocks_before=Int(common[].malloc_count)
        for _ in 1:256
            OwnedS6.owned_ldiv!(x,factor,b)
        end
        @test isequal(x,expected)
        @test Int(common[].memory_inuse)==memory_before
        @test Int(common[].malloc_count)==blocks_before
        @test_throws ArgumentError OwnedS6.owned_ldiv!(b,factor,b)
        @test_throws DimensionMismatch OwnedS6.owned_ldiv!(T[0,0],factor,b)
        # Throw after solve2 has allocated/populated its work handles.
        @test_throws ErrorException OwnedS6._owned_ldiv!(x,factor,b,
            status->error("injected post-native-solve failure"))
        @test Int(common[].memory_inuse)==memory_before
        @test Int(common[].malloc_count)==blocks_before
        (;type=string(T),index_type=string(Ti),repetitions=256,
          bitwise_equal=true,native_bytes_growth=Int(common[].memory_inuse)-memory_before,
          native_blocks_growth=Int(common[].malloc_count)-blocks_before,
          post_native_exception_cleanup_passed=true)
    end
end

records=Any[]
@testset "owned CHOLMOD workspace lifetime" begin
    for T in (Float64,ComplexF64),Ti in (Int64,Int32)
        push!(records,ownership_case(T,Ti))
    end
end
archive=joinpath(@__DIR__,"sources","daria","speed_s6.jl")
helper=joinpath(@__DIR__,"speed_s6_owned.jl")
original=read(archive,String)
transformed=OwnedS6.transform_source(original)
@testset "single-call maintained source recipe" begin
    @test occursin("module JointCBZTemporalSpeedS6Owned",transformed)
    @test count("owned_ldiv!(evaluation.channel_solution, channel.factor, system.rhs)",transformed)==1
    @test_throws ErrorException OwnedS6.transform_source(original*original)
    @test read(archive,String)==original
end
manifest=Dict("schema_version"=>1,"implementation_revision"=>"s6_owned_cholmod_workspaces",
    "archive_source_sha256"=>bytes2hex(sha256(original)),
    "implementation_source_sha256"=>bytes2hex(open(sha256,helper)),
    "effective_source_sha256"=>bytes2hex(sha256(transformed)),
    "archive_source"=>"sources/daria/speed_s6.jl",
    "implementation_source"=>"speed_s6_owned.jl",
    "recipe"=>"Rename the private S6 module, import owned_ldiv!, replace exactly one channel ldiv! call; all numerical statements unchanged.")
open(joinpath(@__DIR__,"speed_s6_owned_manifest.toml"),"w") do io
    TOML.print(io,manifest;sorted=true)
end
mkpath(joinpath(@__DIR__,"local-results"))
open(joinpath(@__DIR__,"local-results","speed_s6_owned_native.toml"),"w") do io
    TOML.print(io,Dict("passed"=>true,"correctness_only"=>true,
        "julia_version"=>string(VERSION),"cases"=>[Dict(string(k)=>v for (k,v) in pairs(row)) for row in records],
        "source_hashes"=>manifest);sorted=true)
end
println("Owned S6 native lifetime checks passed; source manifest written.")
