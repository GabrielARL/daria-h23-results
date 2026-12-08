module MinSumAuxiliaryTests
using Test, Random, JunaCore
const J = JunaCore.Juna

function toy_code(H::AbstractMatrix{Bool})
    n = size(H, 2)
    rows = [findall(@view H[c, :]) for c in axes(H, 1)]
    edges = [Tuple{Int,Int}[] for _ in 1:n]
    for c in eachindex(rows), (a, i) in enumerate(rows[c])
        push!(edges[i], (c, a))
    end
    J._Code(0, n, 1, "auxiliary-toy-$(size(H, 1))-$(n)", 0, true, collect(1:n),
            falses(n, 0), Matrix{Bool}(H), rows, edges, collect(1:n))
end

@testset "Min-sum auxiliary equations are available" begin
    @test isdefined(J, :_minsum_auxiliary_trace)
    @test isdefined(J, :_minsum_auxiliary_residuals)
    @test isdefined(J, :_minsum_auxiliary_target)
end

@testset "Auxiliary trace matches deployed finite sweeps" begin
    m = J.Modulation(inner_pilot_ratio=0.0, bp_iterations=4)
    for H in (Bool[1 1 1], Bool[1 1 0; 0 1 1], Bool[1 0; 0 1])
        code = toy_code(H)
        for input in (zeros(code.n), fill(2.0, code.n),
                      randn(Xoshiro(20261002 + code.n), code.n))
            trace = J._minsum_auxiliary_trace(m, code, input)
            reference = J._bp_decode(m, code, -input)
            scratch = J._bp_scratch(m, code)
            @test trace.applied == scratch.lch
            @test trace.posterior == scratch.lpost
            @test trace.posterior == -reference.lpost_metric
            @test trace.extrinsic == trace.posterior - trace.applied
            @test trace.syndrome == reference.syndrome
            @test trace.iterations == reference.iterations
            @test trace.valid == reference.valid
            @test trace.q_after[end] == scratch.q
            @test trace.r_after[end] == scratch.r
            @test J._minsum_auxiliary_residuals(code, trace).max_abs == 0.0
            @test J._minsum_auxiliary_target(trace) ==
                  tanh.(clamp.(trace.applied .+ 0.5 .* trace.extrinsic,
                               -20.0, 20.0) ./ 2)
        end
    end
end

@testset "Finite-sweep stopping uses the first zero syndrome" begin
    m = J.Modulation(inner_pilot_ratio=0.0, bp_iterations=4)
    code = toy_code(Bool[1 1 0; 0 1 1])
    input = [2.0, -2.0, -2.0]
    trace = J._minsum_auxiliary_trace(m, code, input)
    reference = J._bp_decode(m, code, -input)
    @test trace.iterations == reference.iterations == 2
    @test trace.syndrome_by_sweep == [1, 0]
    @test trace.q_before[2] == trace.q_after[1]
    @test J._minsum_auxiliary_residuals(code, trace).max_abs == 0.0
    @test J._minsum_auxiliary_residuals(m, code, input, trace).max_abs == 0.0

    premature_posterior = copy(trace.posterior_by_sweep[1])
    premature = merge(trace, (;
        q_before=trace.q_before[1:1], r_after=trace.r_after[1:1],
        q_after=trace.q_after[1:1],
        posterior_by_sweep=trace.posterior_by_sweep[1:1],
        bits_by_sweep=trace.bits_by_sweep[1:1],
        syndrome_by_sweep=trace.syndrome_by_sweep[1:1],
        posterior=premature_posterior,
        extrinsic=premature_posterior-trace.applied,
        iterations=1, syndrome=1, valid=false))
    @test J._minsum_auxiliary_residuals(code, premature).max_abs == Inf
    @test J._minsum_auxiliary_residuals(code,
        merge(trace, (; syndrome_by_sweep=[0, 0]))).max_abs == Inf

    capped = deepcopy(m)
    capped.bp_iterations = 1
    capped_trace = J._minsum_auxiliary_trace(capped, code, input)
    @test capped_trace.iterations == 1
    @test capped_trace.syndrome == 1
    @test !capped_trace.valid
    @test J._minsum_auxiliary_residuals(capped, code, input, capped_trace).max_abs == 0.0
    @test J._minsum_auxiliary_residuals(m, code, input, capped_trace).max_abs == Inf
end

@testset "Known coded pilots and clipping match JADE" begin
    m = JunaCore.JunaReceiver6.Modulation(ldpc_k=30, ldpc_n=120,
        ldpc_method=:frame_sparse, inner_pilot_ratio=.25, bp_iterations=5)
    code = J._code(m)
    input = 100 .* randn(Xoshiro(20261003), code.n)
    trace = J._minsum_auxiliary_trace(m, code, input)
    reference = J._receiver6_decoder_pass(m, code, input)
    @test trace.applied == reference.applied
    @test trace.posterior == reference.posterior
    @test trace.extrinsic == reference.extrinsic
    @test trace.iterations == reference.bp.iterations
    @test J._minsum_auxiliary_residuals(code, trace).max_abs == 0.0
    @test J._minsum_auxiliary_residuals(m, code, input, trace).max_abs == 0.0
    @test all(abs.(trace.applied) .<= 20)

    # The recurrence can be valid for a different input; the input-level
    # certificate must reject it, including a missing coded-pilot clamp.
    without_pilots = deepcopy(m)
    without_pilots.inner_pilot_ratio = 0.0
    unclamped = J._minsum_auxiliary_trace(without_pilots, code, input)
    @test J._minsum_auxiliary_residuals(code, unclamped).max_abs == 0.0
    unclamped_residual = J._minsum_auxiliary_residuals(m, code, input, unclamped)
    @test unclamped_residual.input > 0.0
    @test unclamped_residual.max_abs == unclamped_residual.input
    @test J._minsum_auxiliary_residuals(m, code, input,
        merge(trace, (; limit=trace.limit+1))).max_abs == Inf
end

@testset "Perturbed messages fail the constraint certificate" begin
    m = J.Modulation(inner_pilot_ratio=0.0, bp_iterations=2)
    code = toy_code(Bool[1 1 1])
    trace = J._minsum_auxiliary_trace(m, code, [1.0, -0.5, 0.25])
    @test J._minsum_auxiliary_residuals(code, trace).max_abs == 0.0
    trace.r_after[1][1][1] += 0.125
    @test J._minsum_auxiliary_residuals(code, trace).max_abs >= 0.125
    @test_throws DimensionMismatch J._minsum_auxiliary_trace(m, code, [1.0])
    @test_throws ArgumentError J._minsum_auxiliary_trace(m, code, [NaN, 0.0, 0.0])
    @test_throws ArgumentError J._minsum_auxiliary_target(trace; temperature=0.0)
    @test_throws ArgumentError J._minsum_auxiliary_target(trace; damping=1.1)
end

end # module
