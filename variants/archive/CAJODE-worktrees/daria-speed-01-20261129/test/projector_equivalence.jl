const Parity = JointParityADMM
const PROJECTOR_ATOL = 1e-12

"""Return the cut-search certificate for the most violated odd-set facet."""
function odd_set_certificate(values::AbstractVector{<:Real})
    degree = length(values)
    degree > 0 || throw(ArgumentError("an empty parity check has no certificate"))
    signs = fill(Int8(-1), degree)
    positive = 0
    closest = 1
    closest_distance = Inf
    @inbounds for bit in eachindex(values)
        clipped = clamp(Float64(values[bit]), 0.0, 1.0)
        signs[bit] = clipped > 0.5 ? Int8(1) : Int8(-1)
        positive += signs[bit] == 1
        distance = abs(clipped - 0.5)
        if distance < closest_distance
            closest = bit
            closest_distance = distance
        end
    end
    if iseven(positive)
        signs[closest] = -signs[closest]
        positive += signs[closest] == 1 ? 1 : -1
    end
    bound = positive - 1
    residual = -Float64(bound)
    @inbounds for bit in eachindex(values)
        residual += signs[bit] * Float64(values[bit])
    end
    (; signs, bound, residual)
end

@inline function selected_facet_residual(values, signs)
    positive = count(==(Int8(1)), signs)
    residual = -Float64(positive - 1)
    @inbounds for bit in eachindex(values, signs)
        residual += signs[bit] * values[bit]
    end
    residual
end

function normalized_projection_distance(input, output)
    scale = max(1.0, maximum(abs, input))
    total = 0.0
    @inbounds for bit in eachindex(input, output)
        difference = (input[bit] - output[bit]) / scale
        total += difference * difference
    end
    total
end

function deterministic_inputs(degree::Int)
    inputs = Vector{Vector{Float64}}()
    push!(inputs, zeros(degree))
    push!(inputs, fill(0.5, degree))
    push!(inputs, fill(prevfloat(0.5), degree))
    push!(inputs, fill(nextfloat(0.5), degree))

    even_word = zeros(degree)
    degree >= 2 && (even_word[1:2] .= 1.0)
    push!(inputs, even_word)

    # This is a normal, deliberately violated odd-parity corner.  It must use
    # the finite active-set path for every nontrivial check degree.
    regular_violation = fill(0.1, degree)
    regular_violation[1] = 0.9
    push!(inputs, regular_violation)

    push!(inputs, [isodd(bit) ? 0.75 : 0.25 for bit in 1:degree])
    push!(inputs, [(-1.0, 0.0, 0.5, 1.0, 2.0)[mod1(bit, 5)]
                   for bit in 1:degree])
    push!(inputs, [(-eps(0.5), eps(0.5), 1.0 - eps(0.5),
                    1.0 + eps(1.0))[mod1(bit, 4)] for bit in 1:degree])

    # Large finite magnitudes exercise the certified fail-closed path without
    # using values whose square overflows Float64.
    extreme = fill(-1.0e150, degree)
    extreme[1] = 1.0e150
    push!(inputs, extreme)
    push!(inputs, [isodd(bit) ? 1.0e12 : -1.0e12 for bit in 1:degree])
    inputs
end

function random_inputs(rng::AbstractRNG, degree::Int)
    inputs = Vector{Vector{Float64}}()
    for _ in 1:12
        push!(inputs, 2.5 .* randn(rng, degree) .+ 0.5)
    end
    for _ in 1:8
        # A discrete grid creates exact breakpoint ties deterministically.
        push!(inputs, Float64.(rand(rng, -8:12, degree)) ./ 4.0)
    end
    inputs
end

function diagnostic_path(diagnostic::NamedTuple)
    hasproperty(diagnostic, :violated) || error(
        "projector diagnostic must expose `violated`")
    !diagnostic.violated && return :feasible
    hasproperty(diagnostic, :bisection_steps) || error(
        "projector diagnostic must expose `bisection_steps`")
    diagnostic.bisection_steps == 0 ? :active_set : :fallback
end

function check_diagnostic_contract(diagnostic::NamedTuple, path::Symbol)
    for field in (:active_set_attempts, :active_set_breakpoints,
                  :active_set_fallbacks,
                  :alignment_residual_passes,
                  :grid_correction_residual_passes,
                  :tail_residual_passes)
        @test hasproperty(diagnostic, field)
    end
    @test diagnostic.alignment_residual_passes >= 0
    @test 0 <= diagnostic.grid_correction_residual_passes <= 32
    @test diagnostic.tail_residual_passes >= 0
    if path == :active_set
        @test diagnostic.active_set_attempts == 1
        @test diagnostic.active_set_fallbacks == 0
        @test diagnostic.bisection_steps == 0
        @test diagnostic.alignment_residual_passes >= 3
        @test diagnostic.tail_residual_passes == 0
        @test diagnostic.alignment_residual_passes +
              diagnostic.grid_correction_residual_passes +
              diagnostic.tail_residual_passes < 52
    elseif path == :fallback
        @test diagnostic.active_set_attempts == 1
        @test diagnostic.active_set_fallbacks == 1
        @test diagnostic.bisection_steps == 52
        @test diagnostic.tail_residual_passes == 0
    else
        @test diagnostic.active_set_attempts == 0
        @test diagnostic.active_set_breakpoints == 0
        @test diagnostic.active_set_fallbacks == 0
        @test diagnostic.bisection_steps == 0
        @test diagnostic.alignment_residual_passes == 0
        @test diagnostic.grid_correction_residual_passes == 0
        @test diagnostic.tail_residual_passes == 0
    end
end

function run_equivalence_case(input::Vector{Float64}, breakpoints, deltas;
                              label::String)
    degree = length(input)
    first_edge = 3
    last_edge = first_edge + degree - 1
    buffer_length = degree + 4

    candidate_input = fill(-321.25, buffer_length)
    oracle_input = copy(candidate_input)
    candidate_input[first_edge:last_edge] .= input
    oracle_input[first_edge:last_edge] .= input
    candidate_input_before = copy(candidate_input)
    oracle_input_before = copy(oracle_input)

    candidate_output = fill(123.5, buffer_length)
    oracle_output = copy(candidate_output)
    candidate_signs = fill(Int8(7), buffer_length)
    oracle_signs = copy(candidate_signs)

    candidate_diagnostic = Parity._project_even_segment!(
        candidate_output, candidate_input, candidate_signs,
        breakpoints, deltas, first_edge, last_edge)
    oracle_diagnostic = Parity._project_even_segment_bisection!(
        oracle_output, oracle_input, oracle_signs,
        first_edge, last_edge)

    @test candidate_diagnostic isa NamedTuple
    @test oracle_diagnostic isa NamedTuple
    @test hasproperty(candidate_diagnostic, :violated)
    @test hasproperty(oracle_diagnostic, :violated)
    @test candidate_diagnostic.violated == oracle_diagnostic.violated
    @test candidate_input == candidate_input_before
    @test oracle_input == oracle_input_before

    segment = first_edge:last_edge
    outside = [1:2; (last_edge + 1):buffer_length]
    @test candidate_output[outside] == fill(123.5, length(outside))
    @test oracle_output[outside] == fill(123.5, length(outside))
    @test candidate_signs[outside] == fill(Int8(7), length(outside))
    @test oracle_signs[outside] == fill(Int8(7), length(outside))

    candidate = candidate_output[segment]
    oracle = oracle_output[segment]
    signs = candidate_signs[segment]
    @test signs == oracle_signs[segment]
    @test all(isfinite, candidate)
    @test all(value -> -PROJECTOR_ATOL <= value <= 1.0 + PROJECTOR_ATOL,
              candidate)
    # The aligned-node plus frozen-order tail claims exact emulation of the
    # retained oracle, not merely mathematical equivalence within tolerance.
    @test isequal(candidate, oracle)
    @test maximum(abs, candidate - oracle; init=0.0) <= PROJECTOR_ATOL

    path = diagnostic_path(candidate_diagnostic)
    check_diagnostic_contract(candidate_diagnostic, path)
    certificate = odd_set_certificate(candidate)
    kkt_tolerance = 128eps(Float64) * max(1.0, degree)
    # A certified active-set result must satisfy the mathematical KKT gate.
    # A fail-closed result instead must reproduce the frozen 52-step oracle;
    # at huge magnitudes that oracle's absolute resolution can exceed this
    # bound, which is the reason the candidate rejected its active-set result.
    if path != :fallback
        @test certificate.residual <= kkt_tolerance
    end
    if path == :active_set
        degree == 1 || @test isodd(count(==(Int8(1)), signs))
        @test abs(selected_facet_residual(candidate, signs)) <= kkt_tolerance
    end

    candidate_distance = normalized_projection_distance(input, candidate)
    oracle_distance = normalized_projection_distance(input, oracle)
    @test candidate_distance <= oracle_distance + PROJECTOR_ATOL

    (; label, degree, candidate_diagnostic, oracle_diagnostic, path)
end

@testset "SPEED-S4 parity projector equivalence" begin
    @test isdefined(Parity, :_project_even_segment!)
    @test isdefined(Parity, :_project_even_segment_bisection!)

    rng = MersenneTwister(0xd4a1a5eed)
    active_by_degree = zeros(Int, 30)
    path_counts = Dict(:active_set => 0, :fallback => 0, :feasible => 0)
    active_alignment_residual_passes = 0
    active_grid_correction_residual_passes = 0
    active_tail_residual_passes = 0
    extreme_fallbacks = 0
    frozen_fallbacks = 0

    for degree in 1:30
        cases = vcat(deterministic_inputs(degree), random_inputs(rng, degree))
        # Reuse one maximum-degree workspace across all cases to exercise the
        # same stale-scratch conditions as the production solve path.
        breakpoints = fill(NaN, 60)
        deltas = fill(Int8(99), 60)
        @testset "degree $degree" begin
            for (case_index, input) in enumerate(cases)
                @testset "case $case_index" begin
                    result = run_equivalence_case(input, breakpoints, deltas;
                        label="degree=$degree case=$case_index")
                    path_counts[result.path] += 1
                    diagnostic = result.candidate_diagnostic
                    result.path == :fallback && (frozen_fallbacks += 1)
                    if result.path == :active_set
                        (active_by_degree[degree] += 1)
                        active_alignment_residual_passes +=
                            result.candidate_diagnostic.alignment_residual_passes
                        active_grid_correction_residual_passes +=
                            result.candidate_diagnostic.grid_correction_residual_passes
                        active_tail_residual_passes +=
                            result.candidate_diagnostic.tail_residual_passes
                    end
                    if maximum(abs, input) >= 1e12 &&
                       result.candidate_diagnostic.violated
                        @test result.path == :fallback
                        @test result.candidate_diagnostic.bisection_steps == 52
                        extreme_fallbacks += 1
                    end
                end
            end
        end
    end

    # Degree one is the singleton {0}; every nontrivial degree must demonstrate
    # that the candidate is not merely routing all cases through the old oracle.
    @test all(>(0), active_by_degree[2:30])
    @test path_counts[:active_set] > 0
    @test active_grid_correction_residual_passes <=
        32 * path_counts[:active_set]
    @test active_tail_residual_passes == 0
    @test active_alignment_residual_passes >= 3 * path_counts[:active_set]
    @test active_alignment_residual_passes +
          active_grid_correction_residual_passes +
          active_tail_residual_passes <
        52 * path_counts[:active_set]
    @test extreme_fallbacks > 0
    @test frozen_fallbacks == path_counts[:fallback]
    @info "SPEED-S4 projector path counts" active_set_cases=path_counts[:active_set] fallback_cases=path_counts[:fallback] feasible_cases=path_counts[:feasible] active_by_degree active_alignment_residual_passes active_grid_correction_residual_passes active_tail_residual_passes extreme_fallbacks frozen_fallbacks
end

@testset "SPEED-S4 projector workspace contract" begin
    input = [0.9, 0.1, 0.1, 0.1]
    output = zeros(4)
    signs = zeros(Int8, 4)
    @test_throws DimensionMismatch Parity._project_even_segment!(
        output, input, signs, zeros(7), zeros(Int8, 8), 1, 4)
    @test_throws DimensionMismatch Parity._project_even_segment!(
        output, input, signs, zeros(8), zeros(Int8, 7), 1, 4)

    public_output = fill(NaN, 4)
    public_signs = zeros(Int8, 4)
    @test Parity.project_even!(public_output, input, public_signs) ===
        public_output
    oracle_output = zeros(4)
    oracle_signs = zeros(Int8, 4)
    Parity._project_even_segment_bisection!(
        oracle_output, input, oracle_signs, 1, 4)
    @test public_signs == oracle_signs
    @test isequal(public_output, oracle_output)
    @test maximum(abs, public_output - oracle_output; init=0.0) <=
        PROJECTOR_ATOL
end

@testset "SPEED-S4 sorted and frozen routes" begin
    breakpoints = fill(NaN, 8)
    deltas = fill(Int8(99), 8)

    regular = run_equivalence_case([0.9, 0.1], breakpoints, deltas;
        label="sorted active-set projection")
    @test regular.path == :active_set
    @test regular.candidate_diagnostic.active_set_fallbacks == 0

    sorted = run_equivalence_case([4.0, -2.0], breakpoints, deltas;
        label="sorted breakpoint sweep")
    @test sorted.path == :active_set
    @test sorted.candidate_diagnostic.active_set_breakpoints > 0
    @test sorted.candidate_diagnostic.active_set_fallbacks == 0

    # The large-magnitude construction defeats the numerical certificates and
    # must pass through the sorted sweep to the exact frozen-oracle fallback.
    frozen = run_equivalence_case([1.0e150, -1.0e150],
        breakpoints, deltas; label="sorted sweep to frozen oracle")
    @test frozen.path == :fallback
    @test frozen.candidate_diagnostic.active_set_breakpoints > 0
    @test frozen.candidate_diagnostic.active_set_fallbacks == 1
    @test frozen.candidate_diagnostic.bisection_steps == 52
end

function consumed_projection!(output, input, signs, breakpoints, deltas)
    diagnostic = Parity._project_even_segment!(output, input, signs,
        breakpoints, deltas, 1, length(input))
    diagnostic.bisection_steps + diagnostic.active_set_breakpoints +
        diagnostic.grid_correction_residual_passes
end

function projector_allocated_bytes(input::Vector{Float64})
    degree = length(input)
    output = zeros(degree)
    signs = zeros(Int8, degree)
    breakpoints = zeros(2degree)
    deltas = zeros(Int8, 2degree)
    consumed_projection!(output, input, signs, breakpoints, deltas)
    @allocated consumed_projection!(
        output, input, signs, breakpoints, deltas)
end

@testset "SPEED-S4 projector hot routes allocate no bytes" begin
    @test projector_allocated_bytes([0.9, 0.1]) == 0
    @test projector_allocated_bytes([4.0, -2.0]) == 0
    @test projector_allocated_bytes([1.0e150, -1.0e150]) == 0
end

@testset "SPEED-S4 accumulated residual-pass counters" begin
    degree = 6
    q = fill(0.1, degree)
    q[1] = 0.9
    x = 1.0 .- 2.0 .* q
    plan = Parity.prepare([collect(1:degree)], degree)
    state = Parity.initialize(plan, x)

    @test state.projection_calls == 1
    @test state.active_set_projections == 1
    @test state.active_set_fallbacks == 0
    @test state.bisection_steps == 0
    @test state.alignment_residual_passes >= 3
    @test 0 <= state.grid_correction_residual_passes <= 32
    @test state.tail_residual_passes == 0

    initial_alignment_passes = state.alignment_residual_passes
    initial_correction_passes = state.grid_correction_residual_passes
    Parity.consensus_update!(plan, state, x; rho=1.0)
    @test state.projection_calls == 2
    @test state.active_set_projections == 2
    @test state.active_set_fallbacks == 0
    @test state.bisection_steps == 0
    @test state.alignment_residual_passes == 2 * initial_alignment_passes
    @test state.grid_correction_residual_passes ==
        2 * initial_correction_passes
    @test state.tail_residual_passes == 0
end

@testset "SPEED-S4 projector rejects nonfinite inputs" begin
    for invalid in (NaN, Inf, -Inf)
        input = [0.1, invalid, 0.9]
        candidate_output = zeros(3)
        oracle_output = zeros(3)
        candidate_signs = zeros(Int8, 3)
        oracle_signs = zeros(Int8, 3)
        @test_throws ArgumentError Parity._project_even_segment!(
            candidate_output, input, candidate_signs, 1, 3)
        @test_throws ArgumentError Parity._project_even_segment_bisection!(
            oracle_output, input, oracle_signs, 1, 3)
    end
end

