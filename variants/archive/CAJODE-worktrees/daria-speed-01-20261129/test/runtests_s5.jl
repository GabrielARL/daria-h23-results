using Test
using SparseArrays

include(joinpath(@__DIR__, "..", "src", "current_routemap",
    "joint_cbz_temporal_speed_s5.jl"))

const S5 = JointCBZTemporalSpeedS5
const S2 = S5.S2

function oracle_csc(rows, columns, values, nrows, ncols)
    matrix = sparse(rows, columns, values, nrows, ncols)
    dropzeros!(matrix)
    matrix
end

function exact_csc(left, right)
    size(left) == size(right) &&
        isequal(left.colptr, right.colptr) &&
        isequal(left.rowval, right.rowval) &&
        isequal(left.nzval, right.nzval)
end

function synthetic_problem(; fixed=falses(6))
    nbits = 6
    N = 3
    fixed_bits = BitVector([false, true, false, true, false, true])
    local_problem = (;
        active=collect(1:N),
        fixed_symbols=zeros(ComplexF64, N),
        data_idx=collect(1:N),
        bit_indices=[1 3 5; 2 4 6],
        inner_mask=falses(nbits),
        inner_bits=falses(nbits),
        neighbor_idx=[1 2 3; 2 3 1],
        symbol_slots=collect(1:N),
        smooth_edges=Tuple{Int,Int}[])
    C0 = ComplexF64[
        0.8+0.2im  -0.3+0.7im  0.5-0.1im;
        0.1-0.4im   0.6+0.3im -0.2+0.9im
    ]
    C0 = reshape(C0, 2, N, 1)
    y = reshape(ComplexF64[0.2-0.1im, -0.7+0.4im, 0.5+0.6im], N, 1)
    checks = [[1, 2, 3, 4], [3, 4, 5, 6]]
    problem = (; y, C0, nbits, variances=[1.3], locals=[local_problem],
        fixed=BitVector(fixed), fixed_bits, code=(; check_vars=checks))
    b = Float64[0.1, 0.7, 0.4, 0.2, 0.9, 0.3]
    @inbounds for bit in eachindex(b)
        problem.fixed[bit] && (b[bit] = Float64(problem.fixed_bits[bit]))
    end
    x = 1.0 .- 2.0 .* b
    plan = S5.JC.prepare(checks, nbits)
    parity = S5.Parity.initialize(
        plan.parity, x, problem.fixed, problem.fixed_bits)
    state = S5.JC.State(copy(C0), b, x, parity, 0)
    problem, state
end

function compare_workspace!(problem, state, weights, cache2, cache5, config)
    workspace2 = S2.bit_workspace!(cache2, problem, state, weights; config)
    workspace5 = S5.bit_workspace!(cache5, problem, state, weights; config)
    @test exact_csc(workspace5.K, workspace2.K)
    @test isequal(workspace5.Kx, workspace2.Kx)
    @test isequal(workspace5.q, workspace2.q)
    @test isequal(workspace5.variance_concavity,
        workspace2.variance_concavity)
    @test isequal(cache5.base.gradient_x, cache2.gradient_x)
    major2 = S2.majorizer!(cache2, workspace2.K,
        workspace2.variance_concavity, problem.fixed)
    major5 = S5.majorizer!(cache5.base, workspace5.K,
        workspace5.variance_concavity, problem.fixed)
    @test isequal(major5, major2)
    nothing
end

@testset "SPEED-S5 ordered CSC refill" begin
    rows = [2, 2, 2, 1, 3, 3, 4, 5]
    columns = [3, 3, 3, 1, 2, 2, 5, 4]
    first_values = [1e16, -1e16, 1.0, -0.0, 2.0, -2.0, 4.0,
        nextfloat(0.0)]
    refill_values = [1e16, 1.0, -1e16, 3.0, 2.0, -1.0, 0.0,
        nextfloat(0.0)]
    plan = S5.BitCSCPlan(5, 5)
    first_matrix = S5._build_csc!(
        plan, rows, columns, first_values)
    @test exact_csc(first_matrix,
        oracle_csc(rows, columns, first_values, 5, 5))
    @test first_matrix[2, 3] == 1.0
    @test iszero(first_matrix[1, 1])
    @test iszero(first_matrix[3, 2])
    matrix_identity = first_matrix
    colptr_identity = first_matrix.colptr
    rowval_identity = first_matrix.rowval
    nzval_identity = first_matrix.nzval

    refill_matrix = S5._refill_csc!(
        plan, rows, columns, refill_values)
    @test refill_matrix === matrix_identity
    @test refill_matrix.colptr === colptr_identity
    @test refill_matrix.rowval === rowval_identity
    @test refill_matrix.nzval === nzval_identity
    @test exact_csc(refill_matrix,
        oracle_csc(rows, columns, refill_values, 5, 5))
    @test iszero(refill_matrix[2, 3])
    @test refill_matrix[1, 1] == 3.0
    @test refill_matrix[3, 2] == 1.0
    @test iszero(refill_matrix[4, 5])
    @test refill_matrix[5, 4] == nextfloat(0.0)
    @test plan.pattern_builds == 1
    @test plan.numeric_refills == 1
    @test plan.compactions == 2
    @test plan.topology_checks == 2
    @test plan.poison_events == 0
    @test plan.fallbacks == 0

    # Warm both resize directions before checking that refill needs no scratch.
    S5._refill_csc!(plan, rows, columns, first_values)
    S5._refill_csc!(plan, rows, columns, refill_values)
    allocated = @allocated S5._refill_csc!(
        plan, rows, columns, first_values)
    @test allocated == 0
end

@testset "SPEED-S5 signed zeros and empty columns" begin
    rows = [1, 2, 2]
    columns = [1, 4, 4]
    values = [-0.0, -0.0, -0.0]
    plan = S5.BitCSCPlan(4, 5)
    matrix = S5._build_csc!(plan, rows, columns, values)
    full = sparse(rows, columns, values, 4, 5)
    @test isequal(plan.full_values, full.nzval)
    @test signbit(plan.full_values[1])
    @test signbit(plan.full_values[2])
    @test nnz(matrix) == 0
    @test matrix.colptr == ones(Int, 6)
    refill = [2.0, 1.0, -1.0]
    S5._refill_csc!(plan, rows, columns, refill)
    @test exact_csc(plan.K, oracle_csc(rows, columns, refill, 4, 5))
    @test plan.K.colptr == [1, 2, 2, 2, 2, 2]
end

@testset "SPEED-S5 stable zero-pattern fast refill" begin
    # Contributions to (1,1) are deliberately noncontiguous.  Its global
    # LAST is the fifth triplet, not the end of its first local run.
    rows = [1, 2, 1, 3, 1, 4]
    columns = [1, 2, 1, 3, 1, 4]
    first_values = [1e16, 2.0, -1e16, 0.0, 1.0, 4.0]
    stable_values = [2e16, 3.0, -2e16, -0.0, 2.0, 5.0]
    alternate_stable = [3e16, 4.0, -3e16, 0.0, 3.0, 6.0]
    changed_values = [1e16, 3.0, -1e16, 7.0, 0.0, 0.0]
    plan = S5.BitCSCPlan(4, 4)
    matrix = S5._build_csc!(
        plan, rows, columns, first_values)
    @test plan.last_contribution == BitVector([false, true, false, true,
        true, true])
    @test plan.compactions == 1
    @test plan.stable_fast_refills == 0
    @test plan.zero_pattern_rebuilds == 0
    colptr = matrix.colptr
    rowval = matrix.rowval
    nzval = matrix.nzval

    S5._refill_csc!(plan, rows, columns, stable_values)
    @test exact_csc(plan.K,
        oracle_csc(rows, columns, stable_values, 4, 4))
    @test plan.K.colptr === colptr
    @test plan.K.rowval === rowval
    @test plan.K.nzval === nzval
    @test plan.compactions == 1
    @test plan.stable_fast_refills == 1
    @test plan.zero_pattern_rebuilds == 0

    S5._refill_csc!(plan, rows, columns, alternate_stable)
    allocated = @allocated S5._refill_csc!(
        plan, rows, columns, stable_values)
    @test allocated == 0
    @test plan.compactions == 1
    @test plan.stable_fast_refills == 3
    @test plan.zero_pattern_rebuilds == 0

    S5._refill_csc!(plan, rows, columns, changed_values)
    @test exact_csc(plan.K,
        oracle_csc(rows, columns, changed_values, 4, 4))
    @test plan.compactions == 2
    @test plan.stable_fast_refills == 3
    @test plan.zero_pattern_rebuilds == 1
    @test plan.full_to_compact[1] == 0
    @test plan.full_to_compact[3] > 0
    @test plan.full_to_compact[4] == 0
end

@testset "SPEED-S5 fail-closed kernel invariants" begin
    for values in ([NaN], [Inf], [-Inf])
        plan = S5.BitCSCPlan(1, 1)
        @test_throws ErrorException S5._build_csc!(plan, [1], [1], values)
        @test plan.poisoned
        @test plan.poison_events == 1
        @test plan.fallbacks == 0
        @test_throws ErrorException S5._build_csc!(plan, [1], [1], [1.0])
        @test plan.poison_events == 1
    end

    overflow = S5.BitCSCPlan(1, 1)
    @test_throws ErrorException S5._build_csc!(overflow,
        [1, 1], [1, 1], [floatmax(Float64), floatmax(Float64)])
    @test overflow.poisoned
    @test overflow.poison_events == 1

    reordered = S5.BitCSCPlan(2, 2)
    S5._build_csc!(reordered, [1, 2], [1, 2], [1.0, 2.0])
    @test_throws ErrorException S5._refill_csc!(
        reordered, [2, 1], [2, 1], [2.0, 1.0])
    @test reordered.poisoned
    @test reordered.pattern_builds == 1
    @test reordered.numeric_refills == 0
    @test reordered.fallbacks == 0

    corrupted = S5.BitCSCPlan(2, 2)
    S5._build_csc!(corrupted, [1, 2], [1, 2], [1.0, 2.0])
    corrupted.full_rowval[1] = 2
    @test_throws ErrorException S5._refill_csc!(
        corrupted, [1, 2], [1, 2], [3.0, 4.0])
    @test corrupted.poisoned
    @test corrupted.poison_events == 1

    bad_mapping = S5.BitCSCPlan(2, 2)
    S5._build_csc!(bad_mapping, [1, 2], [1, 2], [1.0, 2.0])
    bad_mapping.triplet_to_full_slot[1] = 2
    @test_throws ErrorException S5._refill_csc!(
        bad_mapping, [1, 2], [1, 2], [3.0, 4.0])
    @test bad_mapping.poisoned
    @test bad_mapping.poison_events == 1
    @test bad_mapping.fallbacks == 0

    bad_order = S5.BitCSCPlan(1, 1)
    S5._build_csc!(bad_order, [1, 1], [1, 1], [1.0, 2.0])
    bad_order.first_contribution[1] = false
    @test_throws ErrorException S5._refill_csc!(
        bad_order, [1, 1], [1, 1], [3.0, 4.0])
    @test bad_order.poisoned
    @test bad_order.numeric_refills == 0

    explicit_audit = S5.BitCSCPlan(2, 2)
    S5._build_csc!(explicit_audit, [1, 2], [1, 2], [1.0, 2.0])
    explicit_audit.K.nzval[1] = 3.0
    @test_throws ErrorException S5._audit_csc!(explicit_audit)
    @test explicit_audit.poisoned
    @test explicit_audit.poison_events == 1
end

@testset "SPEED-S5 workspace is bitwise SPEED-S2" begin
    fixed = BitVector([false, true, false, false, false, true])
    problem, state = synthetic_problem(; fixed)
    weights = Float64[0.8, 0.5, 1.0]
    config = S5.JR.RobustConfig(
        S5.JC.Config(expected_variance_weight=1.0), Inf)
    cache2 = S2.BitWorkspaceCache(problem)
    cache5 = S5.BitWorkspaceCache(problem)

    compare_workspace!(problem, state, weights, cache2, cache5, config)
    matrix_identity = cache5.csc.K
    colptr_identity = matrix_identity.colptr
    rowval_identity = matrix_identity.rowval
    nzval_identity = matrix_identity.nzval

    # Changing x changes the residual gradient and q but not the bit-matrix
    # coefficients, so this deterministically exercises the trusted stable
    # zero-pattern path rather than relying on floating cancellation status.
    state.x .*= 0.5
    compare_workspace!(problem, state, weights, cache2, cache5, config)
    @test cache5.csc.K === matrix_identity
    @test cache5.csc.K.colptr === colptr_identity
    @test cache5.csc.K.rowval === rowval_identity
    @test cache5.csc.K.nzval === nzval_identity
    @test cache5.csc.compactions == 1
    @test cache5.csc.stable_fast_refills == 1
    @test cache5.csc.zero_pattern_rebuilds == 0

    fill!(state.C, 0.0 + 0.0im)
    compare_workspace!(problem, state, weights, cache2, cache5, config)
    @test cache5.csc.K === matrix_identity
    @test cache5.csc.K.colptr === colptr_identity
    @test cache5.csc.K.rowval === rowval_identity
    @test cache5.csc.K.nzval === nzval_identity

    state.C .= problem.C0
    state.C[1, 2, 1] = -0.25 + 0.125im
    state.x .= reverse(state.x)
    compare_workspace!(problem, state, reverse(weights), cache2, cache5, config)
    @test cache5.csc.pattern_builds == 1
    @test cache5.csc.numeric_refills == 3
    @test cache5.csc.compactions == 3
    @test cache5.csc.stable_fast_refills == 1
    @test cache5.csc.zero_pattern_rebuilds == 2
    @test cache5.csc.poison_events == 0
    @test cache5.csc.fallbacks == 0
    solve_cache = S5.SolveCache()
    solve_cache.bit = cache5
    counters = S5.workspace_record(solve_cache)
    @test counters.csc_stable_fast_refills == 1
    @test counters.csc_zero_pattern_rebuilds == 2
    @test counters.csc_compactions ==
        counters.csc_pattern_builds + counters.csc_zero_pattern_rebuilds
    @test counters.csc_numeric_refills ==
        counters.csc_stable_fast_refills + counters.csc_zero_pattern_rebuilds
end

@testset "SPEED-S5 problem topology poisons instead of rebuilding" begin
    config = S5.JR.RobustConfig(
        S5.JC.Config(expected_variance_weight=1.0), Inf)
    weights = Float64[0.8, 0.5, 1.0]

    problem, state = synthetic_problem()
    cache = S5.BitWorkspaceCache(problem)
    S5.bit_workspace!(cache, problem, state, weights; config)
    problem.fixed[1] = true
    @test_throws ErrorException S5.bit_workspace!(
        cache, problem, state, weights; config)
    @test cache.csc.poisoned
    @test cache.csc.pattern_builds == 1
    @test cache.csc.fallbacks == 0

    problem, state = synthetic_problem()
    cache = S5.BitWorkspaceCache(problem)
    S5.bit_workspace!(cache, problem, state, weights; config)
    problem.locals[1].bit_indices[1, 1] = 5
    @test_throws ErrorException S5.bit_workspace!(
        cache, problem, state, weights; config)
    @test cache.csc.poisoned
    @test cache.csc.poison_events == 1
    @test cache.csc.fallbacks == 0

    first_problem, first_state = synthetic_problem()
    second_problem, _ = synthetic_problem()
    cache = S5.BitWorkspaceCache(first_problem)
    @test_throws ErrorException S5.bit_workspace!(
        cache, second_problem, first_state, weights; config)
    @test cache.csc.poisoned
    @test cache.csc.pattern_builds == 0
    @test cache.csc.fallbacks == 0

    topology_mutations = [
        ("active order", problem -> reverse!(problem.locals[1].active)),
        ("neighbor mapping", problem -> begin
            mapping = problem.locals[1].neighbor_idx
            mapping[1, 1], mapping[1, 2] = mapping[1, 2], mapping[1, 1]
        end),
        ("symbol slots", problem -> begin
            slots = problem.locals[1].symbol_slots
            slots[1], slots[2] = slots[2], slots[1]
        end),
        ("bit indices", problem -> begin
            indices = problem.locals[1].bit_indices
            indices[1, 1], indices[1, 2] = indices[1, 2], indices[1, 1]
        end),
        ("data order", problem -> reverse!(problem.locals[1].data_idx)),
        ("inner mask", problem ->
            (problem.locals[1].inner_mask[1] = true)),
        ("inner bits", problem ->
            (problem.locals[1].inner_bits[1] = true)),
        ("symbol axes", problem ->
            resize!(problem.locals[1].fixed_symbols, 4)),
    ]
    for (label, mutate!) in topology_mutations
        @testset "$label swap poisons before trusted refill" begin
            problem, state = synthetic_problem()
            cache = S5.BitWorkspaceCache(problem)
            S5.bit_workspace!(cache, problem, state, weights; config)
            mutate!(problem)
            @test_throws ErrorException S5.bit_workspace!(
                cache, problem, state, weights; config)
            @test cache.csc.poisoned
            @test cache.csc.poison_events == 1
            @test cache.csc.numeric_refills == 0
            @test cache.csc.fallbacks == 0
        end
    end
end

