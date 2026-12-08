module LagrangianSoftTests

using Test, Random, LinearAlgebra, JunaCore
const J = JunaCore.Juna
const M = JunaCore.Modulations

@testset "Soft-consistency Lagrangian API" begin
    @test isdefined(J, :_minsum_target_vjp)
    @test isdefined(J, :_receiver6_channel_llrs_vjp)
    @test isdefined(J, :_jade_soft_lagrangian_solve)
end

function toy_code(H::AbstractMatrix{Bool})
    n = size(H, 2)
    rows = [findall(@view H[check, :]) for check in axes(H, 1)]
    edges = [Tuple{Int,Int}[] for _ in 1:n]
    for check in eachindex(rows), (edge, variable) in enumerate(rows[check])
        push!(edges[variable], (check, edge))
    end
    J._Code(0, n, 1, "lagrangian-toy", 0, true, collect(1:n),
        falses(n, 0), Matrix{Bool}(H), rows, edges, collect(1:n))
end

function fixture(; cwz=false, inner_pilot_ratio=0.0)
    constructor = cwz ? JunaCore.JunaJointCWZ.Modulation :
                         JunaCore.JunaReceiver6.Modulation
    before_encoding = inner_pilot_ratio > 0
    m = constructor(; nc=64, np=16, bw=640/24000, bpc=2,
        ldpc_n=before_encoding ? 120 : 80,
        ldpc_k=before_encoding ? 30 : 20,
        ldpc_npc=3, ldpc_method=:frame_sparse,
        ldpc_scope=:block, frame_ofdm_symbols=0, frame_crc_bits=0,
        pilot_placement=before_encoding ? :before_encoding : :outer_comb,
        pilot_ratio=before_encoding ? 0.0 : 0.25,
        inner_pilot_ratio, partial_fft_parts=4, partial_fft_nbands=1,
        bp_iterations=5, receiver6_steps=2, receiver6_rounds=1,
        receiver6_cfo_candidates=(0.0,), receiver6_cfo_keep=1,
        receiver6_temperatures=(1.0,))
    code = J._code(m)
    layouts = [J._layout(m, 640.0)]
    bits = rand(Xoshiro(20261020), Bool, M.bitspersymbol(m))
    transmitted = M.modulate(m, bits, 24000.0, 640.0)
    observations = J._frame_observations(m, transmitted, 1)
    problem = cwz ? J._cwz_problem(m, code, layouts, observations) :
                     J._receiver6_problem(m, code, layouts, observations)
    problem = merge(problem, (; variances=[0.7]))
    (; m, code, layouts, bits, transmitted, observations, problem)
end

@testset "Finite min-sum target VJP" begin
    m = J.Modulation(inner_pilot_ratio=0.0, bp_iterations=3)
    code = toy_code(Bool[1 1 1 0; 0 1 1 1])
    physical = [1.3, -0.7, 0.2, -1.8]
    upstream = [0.4, -0.2, 0.7, 0.3]
    result = J._minsum_target_vjp(m, code, physical, upstream)
    @test result.differentiable
    @test result.certificate.max_abs == 0.0
    loss(v) = dot(upstream,
        J._minsum_auxiliary_target(J._minsum_auxiliary_trace(m, code, v)))
    for index in eachindex(physical)
        plus, minus = copy(physical), copy(physical)
        plus[index] += 1e-6
        minus[index] -= 1e-6
        finite = (loss(plus)-loss(minus))/2e-6
        @test finite ≈ result.gradient[index] atol=2e-8 rtol=2e-6
        plus_path = J._minsum_active_path(
            J._minsum_auxiliary_trace(m, code, plus), plus, trues(code.n))
        @test J._minsum_same_active_path(result.active_path, plus_path)
    end

    tied = J._minsum_target_vjp(m, toy_code(Bool[1 1 1]),
        fill(2.0, 3), ones(3))
    @test !tied.differentiable
    @test tied.reason === :contributing_minimum_tie
    saturated = J._minsum_target_vjp(m, toy_code(Bool[1 1 1]),
        fill(30.0, 3), ones(3))
    @test saturated.differentiable
    @test iszero(norm(saturated.gradient))

    stopping_code = toy_code(Bool[1 1 0; 0 1 1])
    first_input = [2.0, -2.0, -2.0]
    second_input = [2.0, 2.0, 2.0]
    first_trace = J._minsum_auxiliary_trace(m, stopping_code, first_input)
    second_trace = J._minsum_auxiliary_trace(m, stopping_code, second_input)
    first_path = J._minsum_active_path(first_trace, first_input, trues(3))
    second_path = J._minsum_active_path(second_trace, second_input, trues(3))
    @test first_trace.iterations != second_trace.iterations
    @test !J._minsum_same_active_path(first_path, second_path)
end

@testset "Production CZ likelihood VJP" begin
    f = fixture()
    rng = Xoshiro(20261021)
    state = (C=f.problem.C0+0.04randn(rng, ComplexF64, size(f.problem.C0)),
             x=0.25randn(rng, f.code.n))
    cotangent = randn(rng, f.code.n)
    result = J._receiver6_channel_llrs_vjp(f.problem, state, cotangent)
    @test result.differentiable
    loss(s) = dot(cotangent, J._receiver6_channel_llrs(f.problem, s))
    free_bits = findall(.!f.problem.fixed)
    for bit in free_bits[[1, 17, 61, end]]
        plus, minus = copy(state.x), copy(state.x)
        plus[bit] += 1e-6
        minus[bit] -= 1e-6
        finite = (loss((C=state.C, x=plus))-loss((C=state.C, x=minus)))/2e-6
        @test finite ≈ result.gradient.x[bit] atol=5e-8 rtol=2e-5
    end
    for carrier in (2, 17, 48), band in 1:3, direction in (1, im)
        plus, minus = copy(state.C), copy(state.C)
        plus[band, carrier, 1] += 1e-6direction
        minus[band, carrier, 1] -= 1e-6direction
        finite = (loss((C=plus, x=state.x))-loss((C=minus, x=state.x)))/2e-6
        expected = 2real(conj(result.gradient.C[band, carrier, 1])*direction)
        @test finite ≈ expected atol=5e-8 rtol=2e-5
    end
end

@testset "Production CWZ likelihood VJP" begin
    f = fixture(; cwz=true)
    rng = Xoshiro(20261022)
    theta = 0.12randn(rng, 4, 1)
    theta[1, :] .= 0.0
    state = (C=f.problem.C0+0.04randn(rng, ComplexF64, size(f.problem.C0)),
             x=0.2randn(rng, f.code.n), theta)
    cotangent = randn(rng, f.code.n)
    result = J._receiver6_channel_llrs_vjp(f.problem, state, cotangent)
    @test result.differentiable
    loss(s) = dot(cotangent, J._cwz_channel_llrs(f.problem, s))
    for part in 2:4
        plus, minus = copy(theta), copy(theta)
        plus[part, 1] += 1e-6
        minus[part, 1] -= 1e-6
        finite = (loss(merge(state, (; theta=plus)))-
                  loss(merge(state, (; theta=minus))))/2e-6
        @test finite ≈ result.gradient.theta[part, 1] atol=5e-8 rtol=2e-5
    end
    @test all(iszero, result.gradient.theta[1, :])
end

@testset "Complete augmented objective derivatives" begin
    for cwz in (false, true)
        f = fixture(; cwz)
        rng = Xoshiro(cwz ? 20261024 : 20261023)
        x = 0.18randn(rng, f.code.n)
        C = f.problem.C0+0.03randn(rng, ComplexF64, size(f.problem.C0))
        state = if cwz
            theta = 0.08randn(rng, 4, 1); theta[1, :] .= 0.0
            (; C, x, theta)
        else
            (; C, x)
        end
        lambda = 0.04randn(rng, f.code.n)
        evaluation = J._jade_soft_lagrangian_evaluate(f.problem, state, lambda;
            rho=0.7, damping=0.5, temperature=1.0,
            nondiff_tolerance=1e-12)
        @test evaluation.differentiable
        free = .!f.problem.fixed
        @test evaluation.terms.consistency_linear ≈
            dot(lambda[free], evaluation.consistency[free])
        @test evaluation.terms.consistency_quadratic ≈
            0.7/2*sum(abs2, evaluation.consistency[free])
        objective(s) = J._jade_soft_lagrangian_evaluate(
            f.problem, s, lambda; rho=0.7, damping=0.5,
            temperature=1.0, nondiff_tolerance=1e-12).loss
        free_bits = findall(.!f.problem.fixed)
        for bit in free_bits[[3, 41, 79]]
            plus, minus = copy(x), copy(x)
            plus[bit] += 2e-7
            minus[bit] -= 2e-7
            finite = (objective(merge(state, (; x=plus)))-
                      objective(merge(state, (; x=minus))))/4e-7
            @test finite ≈ evaluation.gradient.x[bit] atol=3e-6 rtol=8e-5
        end
        for direction in (1, im)
            plus, minus = copy(C), copy(C)
            plus[2, 17, 1] += 2e-7direction
            minus[2, 17, 1] -= 2e-7direction
            finite = (objective(merge(state, (; C=plus)))-
                      objective(merge(state, (; C=minus))))/4e-7
            expected = 2real(conj(evaluation.gradient.C[2, 17, 1])*direction)
            @test finite ≈ expected atol=3e-6 rtol=8e-5
        end
        if cwz
            plus, minus = copy(state.theta), copy(state.theta)
            plus[3, 1] += 2e-7
            minus[3, 1] -= 2e-7
            finite = (objective(merge(state, (; theta=plus)))-
                      objective(merge(state, (; theta=minus))))/4e-7
            @test finite ≈ evaluation.gradient.theta[3, 1] atol=3e-6 rtol=8e-5
        end
    end
end

@testset "Opt-in solver controls and certificates" begin
    f = fixture()
    rng = Xoshiro(20261025)
    initial = (C=f.problem.C0+0.03randn(rng, ComplexF64, size(f.problem.C0)),
               x=0.12randn(rng, f.code.n))
    legacy = J._receiver6_solve(f.problem, initial)
    control = J._jade_soft_lagrangian_solve(f.problem, initial;
        rho=0.0, outer_steps=2, inner_steps=2)
    @test control.status === :legacy_delegated
    @test control.state == legacy.state
    @test control.trace.recurrence.max_abs == 0.0
    @test control.trace.decoder_valid == (control.trace.decoder_syndrome == 0)
    @test control.valid ==
        (control.trace.decoder_valid && control.trace.known_bits_valid)
    @test control.z === nothing || control.z == control.decoder_bits
    @test length(control.decoder_bits) == f.code.n
    @test_throws ArgumentError J._jade_soft_lagrangian_solve(f.problem, initial;
        rho=0.0, outer_steps=1, inner_steps=1, damping=1.1)
    @test_throws ArgumentError J._jade_soft_lagrangian_solve(f.problem, initial;
        rho=0.0, outer_steps=1, inner_steps=1, temperature=0.0)
    @test_throws ArgumentError J._jade_soft_lagrangian_solve(f.problem, initial;
        rho=0.0, outer_steps=1, inner_steps=1, nondiff_tolerance=-1.0)

    coupled = J._jade_soft_lagrangian_solve(f.problem, initial;
        rho=0.3, outer_steps=1, inner_steps=1,
        nondiff_tolerance=1e-12)
    @test coupled.trace.recurrence.max_abs == 0.0
    @test coupled.trace.unnormalized_terminal_terms
    @test coupled.trace.dual_updates <= 1
    @test coupled.valid == (coupled.z !== nothing)
    @test coupled.state != control.state
    @test coupled.status in (:outer_steps_completed, :agreement_satisfied,
        :outer_step_completed, :no_descent, :inner_line_search_stalled,
        :nondifferentiable)
    @test !coupled.trace.converged
    @test coupled.trace.inner_stalls >= 0
    @test coupled.trace.inner_stationary_events >= 0
    @test coupled.trace.decoder_valid == (coupled.trace.decoder_syndrome == 0)
    @test coupled.valid ==
        (coupled.trace.decoder_valid && coupled.trace.known_bits_valid)
    @test coupled.z === nothing || coupled.z == coupled.decoder_bits
    @test length(coupled.decoder_bits) == f.code.n

    # A gradient belongs to the current smooth branch.  A trial on another
    # differentiable branch remains admissible when its recomputed objective
    # is lower; otherwise the solver could never change decoder decisions.
    current = (; loss=2.0, differentiable=true, active_path=:first)
    changed = (; loss=1.0, differentiable=true, active_path=:second)
    @test current.active_path != changed.active_path
    @test J._jade_soft_trial_acceptable(current, changed)

    stalled = J._jade_soft_lagrangian_solve(f.problem, initial;
        rho=0.3, outer_steps=2, inner_steps=2, initial_step=1e12,
        max_backtracks=0, nondiff_tolerance=1e-12)
    @test stalled.status === :inner_line_search_stalled
    @test stalled.trace.inner_stalls == 1
    @test stalled.trace.status_reason === :line_search_stalled
end

@testset "Problem mode and initial-state validation" begin
    cz = fixture()
    cwz = fixture(; cwz=true)
    cz_initial = J._receiver6_initial_state(cz.problem, zeros(cz.code.n))
    cwz_initial = J._cwz_initial_state(cwz.problem, zeros(cwz.code.n))
    kwargs = (; rho=0.0, outer_steps=1, inner_steps=1)

    @test_throws ArgumentError J._jade_soft_lagrangian_solve(
        cwz.problem, cz_initial; kwargs...)
    @test_throws ArgumentError J._jade_soft_lagrangian_solve(
        cz.problem, merge(cz_initial, (; theta=zeros(4, 1))); kwargs...)
    @test_throws DimensionMismatch J._jade_soft_lagrangian_solve(
        cz.problem, merge(cz_initial, (; C=cz_initial.C[1:end-1, :, :])); kwargs...)
    @test_throws DimensionMismatch J._jade_soft_lagrangian_solve(
        cz.problem, merge(cz_initial, (; x=cz_initial.x[1:end-1])); kwargs...)
    @test_throws DimensionMismatch J._jade_soft_lagrangian_solve(
        cwz.problem, merge(cwz_initial, (; theta=zeros(3, 1))); kwargs...)

    bad_C = copy(cz_initial.C); bad_C[1] = NaN
    bad_x = copy(cz_initial.x); bad_x[1] = NaN
    bad_theta = copy(cwz_initial.theta); bad_theta[2, 1] = NaN
    @test_throws ArgumentError J._jade_soft_lagrangian_solve(
        cz.problem, merge(cz_initial, (; C=bad_C)); kwargs...)
    @test_throws ArgumentError J._jade_soft_lagrangian_solve(
        cz.problem, merge(cz_initial, (; x=bad_x)); kwargs...)
    @test_throws ArgumentError J._jade_soft_lagrangian_solve(
        cwz.problem, merge(cwz_initial, (; theta=bad_theta)); kwargs...)

    @test_throws ArgumentError J._jade_soft_lagrangian_evaluate(
        cwz.problem, cz_initial, zeros(cwz.code.n); rho=0.2)
end

@testset "Invalid decoder words remain inspectable" begin
    f = fixture(; inner_pilot_ratio=0.4)
    bits = copy(f.problem.fixed_bits)
    fixed_index = findfirst(f.problem.fixed)
    @test fixed_index !== nothing
    bits[fixed_index] = !f.problem.fixed_bits[fixed_index]
    fake = (; bits_by_sweep=[BitVector(bits)], valid=true, syndrome=0)
    decoded = J._jade_soft_decoder_result(f.problem, fake)
    @test decoded.decoder_valid
    @test !decoded.known_bits_valid
    @test !decoded.valid
    @test decoded.z === nothing
    @test decoded.decoder_bits == bits
end

@testset "Known coded pilots remain fixed" begin
    f = fixture(; inner_pilot_ratio=0.4)
    rng = Xoshiro(20261026)
    initial = (C=f.problem.C0+0.02randn(rng, ComplexF64, size(f.problem.C0)),
               x=0.1randn(rng, f.code.n))
    lambda = 0.03randn(rng, f.code.n)
    evaluation = J._jade_soft_lagrangian_evaluate(f.problem, initial, lambda;
        rho=0.2, nondiff_tolerance=1e-12)
    @test all(iszero, evaluation.consistency[f.problem.fixed])
    @test all(iszero, evaluation.gradient.x[f.problem.fixed])
    @test evaluation.decoder.applied[f.problem.fixed] ==
        J._pm.(f.problem.fixed_bits[f.problem.fixed]) .* 20
    solved = J._jade_soft_lagrangian_solve(f.problem, initial;
        rho=0.2, outer_steps=1, inner_steps=1,
        nondiff_tolerance=1e-12)
    @test solved.state.x[f.problem.fixed] ==
        J._pm.(f.problem.fixed_bits[f.problem.fixed])
    @test solved.trace.recurrence.max_abs == 0.0
end

end # module
