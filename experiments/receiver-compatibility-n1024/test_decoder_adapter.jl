using Test, Random, LinearAlgebra, TOML, SHA, Dates
const LOADED_ADAPTER_SHA256 = bytes2hex(sha256(read(joinpath(@__DIR__,"decoder_adapter.jl"))))
const LOADED_TEST_SHA256 = bytes2hex(sha256(read(@__FILE__)))
badsyntax(x) = x isa Expr && (x.head in (:error,:incomplete) || any(badsyntax,x.args))
for file in filter(f -> endswith(f,".jl"),readdir(@__DIR__;join=true))
    parsed=Meta.parseall(read(file,String);filename=file)
    badsyntax(parsed) && error("Julia source parse failed: $file")
end
println("COMMON_HARNESS_SOURCE_PARSE_PASS"); flush(stdout)
include("decoder_adapter.jl")
using .CompatibleDecoders
const CD = CompatibleDecoders

function archived_oracles()
    holder = Module(:ArchivedDecoderOracles)
    for filename in ("CheckLocalParityAWGN.jl", "factorial_solver.jl", "persistence_split_solver.jl",
                     "smooth_product_solver.jl", "smooth_exact_solver.jl", "smooth_metric_solver.jl",
                     "predictor_corrector_solver.jl", "parity_admm_decoder.jl")
        source = read(joinpath(CD.SOURCE_DIR, filename), String)
        if filename in ("factorial_solver.jl", "persistence_split_solver.jl")
            dependency = filename == "factorial_solver.jl" ? "CheckLocalParityAWGN" : "CheckLocalFactorialAWGN"
            start = findfirst("const BP_GD_ROOT", source).start
            stop = findfirst("using .$dependency", source).stop
            source = source[1:start-1] * "const $dependency = parentmodule(@__MODULE__).$dependency\nusing .$dependency" * source[stop+1:end]
        elseif filename == "predictor_corrector_solver.jl"
            start = findfirst("module ParityCoreSource", source).start
            stop = findfirst("\nend\n", source[start:end]).stop + start - 1
            source = source[1:start-1] * "const ParityCoreSource = parentmodule(@__MODULE__)\n" * source[stop+1:end]
        end
        Base.include_string(holder, source, joinpath(CD.SOURCE_DIR, filename))
    end
    holder
end

const ORIGINAL = archived_oracles()

function original_result(id, ctx)
    h = ORIGINAL
    if startswith(id, "factorial-") || startswith(id, "persistence-")
        plan = h.CheckLocalParityAWGN.prepare_plan(ctx.check_vars, length(ctx.llr))
        is_split = startswith(id, "persistence-")
        mod = is_split ? h.CheckLocalPersistenceSplitAWGN : h.CheckLocalFactorialAWGN
        arm = mod.arm_from_label(last(Base.split(id, '-')))
        schedule = CD.factorial_schedule(h, ctx, is_split || arm.binary_attraction)
        return mod.decode(plan, ctx.llr, schedule, arm).values
    elseif startswith(id, "smooth-")
        group = split(id, '-')[2]
        mod = group == "product" ? h.SmoothProductGBPEAWGN : group == "exact" ? h.SmoothExactGBPEAWGN : h.SmoothMetricGBPEAWGN
        plan = mod.prepare_plan(ctx.check_vars, length(ctx.llr))
        return mod.decode(plan, ctx.llr, mod.arm_from_label(last(split(id, '-')))).soft_output
    elseif id == "predictor-corrector"
        m = h.CheckLocalPredictorCorrectorAWGN
        plan = m.prepare_plan(ctx.check_vars, length(ctx.llr))
        s = m.PredictorCorrectorSchedule(CD.FROZEN_SCHEDULE["rho"], CD.FROZEN_SCHEDULE["gamma"]; tau=CD.FROZEN_SCHEDULE["tau"])
        return m.decode(plan, ctx.llr, s).b
    elseif id == "parity-admm"
        return h.ParityADMMDecoder.decode(ctx.check_vars, ctx.llr).relaxed
    end
    error(id)
end

function tests()
    @test CD.verify_source_files()
    rng = MersenneTwister(61210)
    # Disjoint checks repeated three times make exact regular (3,6)/(3,4)
    # graphs with no stochastic generator or package/tool downloads.
    checks6 = [collect(start:start+5) for start in (1,7) for _ in 1:3]
    llr = 0.7 .* randn(rng, 12)
    ctx = (; llr, check_vars=checks6, fixed=falses(12), fixed_bits=falses(12))
    ids = filter(id -> !(id in ("terminal-nms8", "affine-hard", "affine-nms")), decoder_ids())
    @testset "exact archived equivalence with no fixed variables" begin
        for id in ids
            baseline = CD.decode_variant(id, ctx)
            original = Base.invokelatest(original_result, id, ctx)
            @test baseline.soft == original
            fast = CD.decode_variant(id, ctx; optimized=true)
            @test fast.word == baseline.word
            @test fast.soft ≈ baseline.soft atol=5e-12 rtol=5e-12
            @test fast.syndrome == baseline.syndrome
        end
    end
    @testset "common degree four and fixed pilots" begin
        checks4 = [collect(start:start+3) for start in (1,5,9) for _ in 1:3]
        mask = falses(12); mask[[1,3,6]] .= true
        bits = falses(12); bits[[1,6]] .= true
        common = (; llr, check_vars=checks4, fixed=mask, fixed_bits=bits)
        snapshot = deepcopy(common)
        for id in ids
            base = CD.decode_variant(id, common)
            fast = CD.decode_variant(id, common; optimized=true)
            @test base.word[mask] == bits[mask]
            @test fast.word == base.word
            @test fast.soft ≈ base.soft atol=5e-12 rtol=5e-12
            target = startswith(id, "smooth-") ? ifelse.(bits[mask], -1.0, 1.0) : Float64.(bits[mask])
            @test base.soft[mask] == target
            @test base.iterations >= 0 # ADMM may accept its valid initial word.
        end
        @test common == snapshot
        # Split trace captures every pre- and post-update shared state.
        prep = CD.prepare_variant!("persistence-Z0L1", common)
        Base.invokelatest() do
            h=prep.holder; h.CONSTRAINTS[]=(mask, bits)
            mod=h.CheckLocalPersistenceSplitAWGN
            raw=mod.decode_explicit(prep.plans.factorial,llr,CD.factorial_schedule(h,common,true),mod.arm_from_label("Z0L1");capture_trace=true)
            for step in raw.trace
                @test step.pre_bits[mask] == Float64.(bits[mask])
                @test step.post_bits[mask] == Float64.(bits[mask])
            end
        end
    end
    @testset "mixed degree extension agrees with independent components" begin
        left=(llr=llr[1:4],check_vars=[collect(1:4) for _ in 1:3],fixed=falses(4),fixed_bits=falses(4))
        right=(llr=llr[5:10],check_vars=[collect(1:6) for _ in 1:3],fixed=falses(6),fixed_bits=falses(6))
        mixed=(llr=llr[1:10],check_vars=vcat(left.check_vars,[collect(5:10) for _ in 1:3]),fixed=falses(10),fixed_bits=falses(10))
        for id in ids
            # ADMM's global early stopping depends on complete graph syndrome;
            # compare fixed-depth trajectories by disabling accepted-word stopping.
            opts=(iterations=20,early_stop_on_accepted=false)
            a=CD.decode_variant(id,merge(left,(decoder_options=opts,)))
            b=CD.decode_variant(id,merge(right,(decoder_options=opts,)))
            got=CD.decode_variant(id,merge(mixed,(decoder_options=opts,)))
            fast=CD.decode_variant(id,merge(mixed,(decoder_options=opts,));optimized=true)
            @test got.soft ≈ vcat(a.soft,b.soft) atol=5e-12 rtol=5e-12
            # ADMM's retained best feasible word is selected on global objective,
            # whereas its continuous trajectory is component-separable.
            id == "parity-admm" || @test got.word == vcat(a.word,b.word)
            @test fast.word == got.word
            @test fast.soft ≈ got.soft atol=5e-12 rtol=5e-12
        end
    end
    @testset "exact projection optimization" begin
        old=ORIGINAL.ParityADMMDecoder
        for d in (2,3,4,6,8), trial in 1:200
            input=4randn(rng,d); a=zeros(d); b=zeros(d); signs=zeros(Int8,d)
            Base.invokelatest(old.project_even!,a,input,signs)
            CD.parity_project_fast!(b,input,signs)
            @test b ≈ a atol=3e-14 rtol=3e-14
        end
        # Degenerate corners, tied closest coordinates and large finite values.
        for input in ([0.5,0.5,0.5,0.5], [1.0,0,0,0], [100.0,-100,20,-20], [0.0,0,0,0])
            a=zeros(4); b=zeros(4); signs=zeros(Int8,4)
            Base.invokelatest(old.project_even!,a,input,signs)
            CD.parity_project_fast!(b,input,signs)
            @test b ≈ a atol=3e-14 rtol=3e-14
        end
    end
    @testset "invalid input fails before decoding" begin
        @test_throws ArgumentError CD.validate_context(merge(ctx,(llr=fill(NaN,12),)))
        @test_throws DimensionMismatch CD.validate_context(merge(ctx,(fixed=falses(3),)))
        @test_throws ArgumentError CD.decode_variant("unknown",ctx)
    end
    @testset "graph cache observes in-place adjacency mutation" begin
        checks=[collect(start:start+3) for start in (1,5) for _ in 1:3]
        mutable_context=(llr=llr[1:8],check_vars=checks,fixed=falses(8),fixed_bits=falses(8),cache=Dict{Symbol,Any}())
        first_plan=CD.prepare_variant!("factorial-111",mutable_context;optimized=true)
        checks[1][4]=5
        changed_plan=CD.prepare_variant!("factorial-111",mutable_context;optimized=true)
        @test changed_plan.key != first_plan.key
        @test changed_plan.plans.factorial.edge_bits[4] == 5
        @test first_plan.plans.factorial.edge_bits[4] == 4
        checks[1][4]=4
        restored=CD.prepare_variant!("factorial-111",mutable_context;optimized=true)
        @test restored.key==first_plan.key
    end
    println("DECODER_COMPATIBILITY_TESTS_PASS variants=",length(ids)," scopes=degree6_oracle,degree4_fixed")
    open(joinpath(@__DIR__,"decoder_test_validation.toml"),"w") do io
        TOML.print(io,Dict("schema_version"=>1,"status"=>"pass",
            "created_utc"=>string(now(UTC)),"julia_version"=>string(VERSION),"correctness_only"=>true,
            "adapter_sha256"=>LOADED_ADAPTER_SHA256,"test_sha256"=>LOADED_TEST_SHA256,
            "variants"=>ids,"scopes"=>["archived_degree6_exact_equivalence",
                "degree4_fixed_each_update","mixed_degree_independent_components",
                "parity_projection_random_and_degenerate_cases"]); sorted=true)
    end
end

Base.invokelatest(tests)
