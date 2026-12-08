using Test, LinearAlgebra, Random
include("bethe_cccp.jl")
include("../jade_red12/bethe_cccp_dual_diagnostic.jl")
const BC = BetheCCCP
const DD = BetheCCCPDualDiagnostic

function centered(lambda,base,diagonal,graph,reference)
    workspace = BC.DualWorkspace(graph;bit_diagonal=diagonal)
    gradient = zeros(length(lambda))
    value = BC.centered_dual_value_gradient!(gradient,lambda,base,graph,workspace,reference)
    (;value,gradient,workspace)
end

@testset "Centered dual is a fixed additive shift" begin
    rng = MersenneTwister(451)
    graph = BC.prepare_bethe_cccp([[1,2,3],[2,3,4]],4;parity_signs=[1,-1])
    for diagonal in (zeros(4),[0.2,0.0,2.0,20.0]), repetition in 1:8
        base,lambda = randn(rng,4),randn(rng,6)
        reference = ifelse.(rand(rng,Bool,4),Int8(1),Int8(-1))
        raw = BC.dual_value_gradient(lambda,base,graph;bit_diagonal=diagonal)
        result = centered(lambda,base,diagonal,graph,reference)
        @test isapprox(result.value,raw.value-dot(reference,base)+sum(diagonal)/2;atol=3e-14,rtol=1e-13)
        @test isapprox(result.gradient,raw.gradient;atol=3e-15,rtol=1e-13)
        @test result.workspace.means == raw.means
        @test result.workspace.log_plus == raw.log_probabilities[:,1]
        @test result.workspace.log_minus == raw.log_probabilities[:,2]
        for c in eachindex(graph.checks)
            range = graph.probability_offsets[c]:graph.probability_offsets[c+1]-1
            @test isapprox(result.workspace.probabilities[range],raw.check_probabilities[c];atol=3e-15,rtol=1e-13)
        end
        direction = randn(rng,6)
        epsilon = 2e-5
        upper = centered(lambda+epsilon*direction,base,diagonal,graph,reference)
        lower = centered(lambda-epsilon*direction,base,diagonal,graph,reference)
        @test isapprox((upper.value-lower.value)/(2epsilon),dot(result.gradient,direction);atol=2e-8,rtol=2e-7)
        hvp = BC.dual_hessian_product(lambda,base,direction,graph;bit_diagonal=diagonal)
        @test isapprox((upper.gradient-lower.gradient)/(2epsilon),hvp;atol=2e-8,rtol=2e-7)
    end
end

@testset "Reference is fixed and validated" begin
    graph = BC.prepare_bethe_cccp([[1,2,3]],3)
    reference = Int8[1,1,1]
    evaluator = BC.centered_dual_evaluator(graph,reference)
    workspace = BC.DualWorkspace(graph)
    base,lambda,gradient = [2.0,-1.0,0.3],[-0.5,0.2,1.0],zeros(3)
    value = evaluator(gradient,lambda,base,graph,workspace)
    reference[1] = -1
    @test evaluator(gradient,lambda,base,graph,workspace) == value
    @test_throws DimensionMismatch BC.centered_dual_evaluator(graph,[1,1])
    for bad in ([1,0,1],[1,NaN,1],[1,Inf,1],[1,2,1],[true,true,true])
        @test_throws ArgumentError BC.centered_dual_evaluator(graph,bad)
    end
    other = BC.prepare_bethe_cccp([[1,2,3]],3)
    @test_throws ArgumentError evaluator(gradient,lambda,base,other,workspace)
end

@testset "Saturated probabilities retain accurate dual differences" begin
    graph = BC.prepare_bethe_cccp([[1,2],[3,4]],4)
    reference = ones(Int8,4)
    base = [1e12,1e12,10.0,10.0]
    lambda = [-8.0,-8.0,-3.5,-3.5]
    diagonal = [0.0,2.0,0.5,3.0]
    before = centered(lambda,base,diagonal,graph,reference)
    raw_before = BC.dual_value_gradient(lambda,base,graph;bit_diagonal=diagonal)
    big_before = DD.big_dual(lambda,base,diagonal,graph)
    offset = -sum(BigFloat(reference[i])*BigFloat(base[i]) for i in eachindex(base))+sum(BigFloat.(diagonal))/2
    @test isapprox(before.value,Float64(big_before.value+offset);atol=2e-14,rtol=2e-13)
    @test maximum(abs,Float64.(big_before.gradient)-before.gradient) < 2e-15
    @test before.workspace.means[1] == before.workspace.means[2] == 1
    @test exp(before.workspace.log_minus[1]) == 0
    for amplitude in (0.1,0.01,1e-3,1e-5)
        trial = lambda+[0.0,0.0,amplitude,-amplitude]
        after = centered(trial,base,diagonal,graph,reference)
        big_after = DD.big_dual(trial,base,diagonal,graph)
        expected = Float64(big_after.value-big_before.value)
        @test isapprox(after.value-before.value,expected;atol=2e-15,rtol=2e-9)
        @test isapprox(after.gradient,Float64.(big_after.gradient);atol=2e-15,rtol=1e-8)
        raw_after = BC.dual_value_gradient(trial,base,graph;bit_diagonal=diagonal)
        @test abs(raw_after.value-raw_before.value-expected) > abs(after.value-before.value-expected)
    end
end

@testset "Default Newton evaluator remains exact" begin
    graph = BC.prepare_bethe_cccp([[1,2,3],[2,3,4]],4)
    base = [1.1,-0.8,0.5,2.0]
    initial = [0.1,-0.3,0.2,0.5,0.05,-0.2]
    diagonal = [0.2,0.3,0.4,0.1]
    lambda_default,lambda_explicit = copy(initial),copy(initial)
    workspace_default = BC.DualWorkspace(graph;bit_diagonal=diagonal)
    workspace_explicit = BC.DualWorkspace(graph;bit_diagonal=diagonal)
    options = (;max_inner=20,history=10,gradient_tol=1e-8,deadline=Inf)
    a = BC.newton_cg_bound!(lambda_default,base,graph,workspace_default;options...)
    b = BC.newton_cg_bound!(lambda_explicit,base,graph,workspace_explicit;
                           options...,dual_evaluator=BC.dual_value_gradient!)
    @test a == b
    @test lambda_default == lambda_explicit
    @test workspace_default.means == workspace_explicit.means
    @test workspace_default.probabilities == workspace_explicit.probabilities
    lambda_centered = copy(initial)
    workspace_centered = BC.DualWorkspace(graph;bit_diagonal=diagonal)
    evaluator = BC.centered_dual_evaluator(graph,ones(Int8,4))
    c = BC.newton_cg_bound!(lambda_centered,base,graph,workspace_centered;
                           options...,dual_evaluator=evaluator)
    @test c.status == :converged
    @test isapprox(workspace_centered.means,workspace_default.means;atol=2e-8,rtol=0)
end
