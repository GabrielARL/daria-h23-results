using Test
using SHA

include(joinpath(@__DIR__, "speed01_acquisition.jl"))
const S = Speed01Acquisition

module UnpinnedNativeForSourceTest
acquire(received,g)=received
end

# Intentionally no FFT, QR, acquisition, decoder, source mutation, or physical
# fixture execution: these checks are safe while the numerical worker runs.
@testset "SPEED-01 source and pure contracts" begin
    @test S.ORIGINAL_FRONTEND_SHA256 == "8759b78cfdd6f8c60b0afb5d3c36eaaf6902fadf661f01dc82988787f0070a49"
    @test length(S.ORIGINAL_FRONTEND_SHA256) == 64
    @test all(isxdigit, S.ORIGINAL_FRONTEND_SHA256)
    @test S.SOURCE_DELTA.cached_front_templates
    @test !S.SOURCE_DELTA.unused_coarse_tail_correlation
    @test S.SOURCE_DELTA.fixed_shared_observations
    @test S.SOURCE_DELTA.cost_only_metadata
    @test !S.SOURCE_DELTA.objective_memoization
    @test !S.SOURCE_DELTA.selected_correction_reuse
    @test !S.SOURCE_DELTA.changed_search
    @test !S.SOURCE_DELTA.changed_pivoted_qr
    @test isempty(S._API_CACHE)
    @test isempty(S._TEMPLATE_CACHE)
    @test isempty(S._TEMPLATE_ORDER)
    @test S.TEMPLATE_CACHE_MAX_ENTRIES == 2
    @test_throws ErrorException S.verify_native(Module(:MissingAcquisitionForSourceTest))
    @test_throws ErrorException S.verify_native(UnpinnedNativeForSourceTest)
    @test_throws ErrorException S._native_api(UnpinnedNativeForSourceTest)
    @test isempty(S._API_CACHE)

    g=(;fs=9600.0,chirp_samples=480,bandwidth=0.8,
        guard_samples=480,payload_samples=7680,packet_samples=9600,
        payload_start=960,tail_start=9120)
    key=S._geometry_cache_key(g,16384)
    @test key === (9600.0,480,480,7680,9600,960,9120,0.8,16384)
    @test S._geometry_cache_key(merge(g,(;guard_samples=0)),16384) !== key
    @test S._geometry_cache_key(merge(g,(;payload_samples=1)),16384) !== key
    @test S._geometry_cache_key(merge(g,(;packet_samples=9601)),16384) !== key
    @test S._geometry_cache_key(merge(g,(;payload_start=961)),16384) !== key
    @test S._geometry_cache_key(merge(g,(;tail_start=9121)),16384) !== key
    @test S._geometry_cache_key(g,32768) !== key
    @test S._geometry_cache_key(merge(g,(;fs=19200.0)),16384) !== key
    @test S._geometry_cache_key(merge(g,(;chirp_samples=960)),16384) !== key
    @test S._geometry_cache_key(merge(g,(;bandwidth=0.7)),16384) !== key

    key2=S._geometry_cache_key(g,32768)
    key3=S._geometry_cache_key(g,65536)
    bank1=S._FrontTemplate[]
    bank2=S._FrontTemplate[]
    bank3=S._FrontTemplate[]
    lock(S._TEMPLATE_LOCK) do
        @test S._store_front_templates!(key,bank1) === bank1
        @test S._store_front_templates!(key2,bank2) === bank2
        @test length(S._TEMPLATE_CACHE) == 2
        @test S._TEMPLATE_ORDER == [key,key2]
        @test_throws ErrorException S._store_front_templates!(key,bank1)
        @test S._store_front_templates!(key3,bank3) === bank3
        @test length(S._TEMPLATE_CACHE) == 2
        @test !haskey(S._TEMPLATE_CACHE,key)
        @test S._TEMPLATE_CACHE[key2] === bank2
        @test S._TEMPLATE_CACHE[key3] === bank3
        @test S._TEMPLATE_ORDER == [key2,key3]
        empty!(S._TEMPLATE_CACHE)
        empty!(S._TEMPLATE_ORDER)
    end
    @test isempty(S._TEMPLATE_CACHE)
    @test isempty(S._TEMPLATE_ORDER)

    rx=ComplexF64[1+2im,-3+4im,5-6im,7+8im]
    windows=[0:1,2:3]
    fixed=S._shared_observations(rx,windows)
    @test isequal(fixed.observations,[rx[1:2],rx[3:4]])
    @test isequal(fixed.energies,[sum(abs2,rx[1:2]),sum(abs2,rx[3:4])])
    @test fixed.observations[1] !== rx
    @test fixed.observations[2] !== rx
    @test fixed.observations[1] !== fixed.observations[2]
    @test rx == ComplexF64[1+2im,-3+4im,5-6im,7+8im]
    @test windows == [0:1,2:3]

    path=joinpath(@__DIR__,"speed01_acquisition.jl")
    source=read(path,String)
    parsed=Meta.parseall(source)
    @test parsed isa Expr
    @test !occursin(r"@fastmath\b",source)
    @test !occursin(r"\bmuladd\(",source)
    @test occursin("coefficients=qr(basis,ColumnNorm())\\observation",source)
    @test occursin("residual=sum(abs2,observation-basis*coefficients)",source)
    @test occursin("refined=refine(objective,seed;steps=[0.5,0.5],iterations=240,tolerance=1e-8)",source)
    @test occursin("iterations=90,tolerance=1e-4",source)
    @test occursin("iterations=260,tolerance=1e-8",source)
    @test occursin("for template in _front_templates(api,g,nfft)",source)
    @test occursin("template = ComplexF64[chirp(g, q, 1)",source)
    @test !occursin("for direction in (1,-1)",source)
    @test occursin("output=acquired ? correct(rx,g,x)",source)
    @test occursin("applicable(pilot_guard,context)",source)
    @test occursin("sort!(coarse;by=objective)",source)
    @test occursin("sort!(candidates;by=objective)",source)
    @test occursin("max(objective(z),64eps(Float64))",source)
    @test occursin("original_pulse_scores=original_parameters===nothing ? nothing : scores(rx,g,original_parameters)",source)
    @test !occursin("set_num_threads",source)
end

# An optional pinned frontend path enables additional read-only source checks.
# It is deliberately parsed as text rather than included or executed.
if !isempty(ARGS)
    @testset "SPEED-01 pinned reference structure" begin
        @test length(ARGS) == 1
        reference=read(only(ARGS),String)
        @test bytes2hex(sha256(codeunits(reference))) == S.ORIGINAL_FRONTEND_SHA256
        @test occursin("for direction in (1,-1)",reference)
        @test occursin("push!(candidates,[Float64(peaks[1]),drift])",reference)
        @test !occursin("peaks[2]",reference)
        @test occursin("observation=rx[indices .+ 1]",reference)
        @test occursin("energy=sum(abs2,observation)",reference)
        @test occursin("objective=z->arrival_fit(rx,g,z,windows;fc).cost",reference)
        diagnostic_block(text)=split(split(text,"    diagnostic=(;acquired";limit=2)[2],
            "\n    (;waveform=output,diagnostics=diagnostic)";limit=2)[1]
        @test diagnostic_block(read(joinpath(@__DIR__,"speed01_acquisition.jl"),String)) == diagnostic_block(reference)
    end
end
