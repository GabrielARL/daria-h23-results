module OFDMBPFeedbackICITests

using Test
using Random
using JunaCore

const J = JunaCore.Juna
const M = JunaCore.Modulations
const FC = 24_000.0
const FS = 640.0

function ici_modem(; likelihood=:pilot_variance)
  J.Modulation(; mode=:standard, nc=64, np=16, bw=FS / FC, bpc=2,
    ldpc_n=240, ldpc_k=60, ldpc_npc=3, ldpc_method=:frame_sparse,
    ldpc_seed=75_301, ldpc_scope=:frame, frame_ofdm_symbols=2,
    frame_duration_s=.25, frame_crc_bits=16, pilot_placement=:before_encoding,
    pilot_ratio=0.0, inner_pilot_ratio=.4, partial_fft_parts=4,
    partial_fft_nbands=1, baseline_likelihood=likelihood, bp_iterations=8)
end

ici_payload(m) = Bool[isodd(count_ones(31i + 7)) for i in 1:M.bitspersymbol(m)]

function ici_fixture(; likelihood=:pilot_variance, distorted=true)
  m = ici_modem(; likelihood)
  bits = ici_payload(m)
  transmitted = collect(M.modulate(m, bits, FC, FS))
  received = copy(transmitted)
  if distorted
    received .*= .83cis(.31)
    @views received[4:end] .+= .17cis(-.47) .* transmitted[1:end-3]
    received .+= .035 .* randn(Xoshiro(76_402), ComplexF64, length(received))
  end
  code = J._code(m)
  layouts = J._frame_layouts(m, FS)
  observations = J._frame_observations(m, received, length(layouts))
  (; m, bits, received, code, layouts, observations)
end

function ici_problem(f, symbol=1)
  layout = f.layouts[symbol]
  received = J._sum_branches(f.observations[symbol])
  h0 = J._ofdm_bp_feedback_response(layout, received)
  problem = J._ofdm_bp_feedback_ici_problem(layout, received, h0;
    likelihood=:pilot_variance, noise_scale=.7, ici_half_width=1)
  (; layout, received, h0, problem)
end

function replace_soft(soft; mean=soft.mean, uncertainty=soft.uncertainty,
                      source=soft.source, pilot=soft.pilot)
  (; mean=copy(mean), uncertainty=copy(uncertainty),
    source=copy(source), pilot=copy(pilot))
end

@testset "Three-diagonal ICI control for persistent OFDM decoder feedback" begin
  @testset "K=0 delegates bit for bit to CE-002" begin
    f = ici_fixture()
    reference_m = deepcopy(f.m)
    reference_code = J._code(reference_m)
    reference_layouts = J._frame_layouts(reference_m, FS)
    expected = J._ofdm_bp_feedback_conformance_candidate(reference_m,
      reference_code, reference_layouts, f.observations;
      payload_nbits=length(f.bits))

    actual_m = deepcopy(f.m)
    actual_code = J._code(actual_m)
    actual_layouts = J._frame_layouts(actual_m, FS)
    parameters = J._ofdm_bp_feedback_ici_parameters(; ici_half_width=0)
    actual = J._ofdm_bp_feedback_ici_candidate(actual_m, actual_code,
      actual_layouts, f.observations; payload_nbits=length(f.bits), parameters)
    @test actual == expected
  end

  @testset "K=1 geometry has no inactive, DC, or wrapped neighbours" begin
    f = ici_fixture(; distorted=false)
    layout = first(f.layouts)
    N = Int(f.m.nc)
    geometry = J._ofdm_bp_feedback_ici_geometry(layout, N; ici_half_width=1)
    @test geometry.active == layout.active
    @test geometry.offsets == collect(-1:1)
    @test size(geometry.neighbor_idx) == (3, N)
    active = Set(layout.active)
    for target in layout.active, (row, offset) in enumerate(-1:1)
      source = target + offset
      expected = 1 <= source <= N && source in active ? source : 0
      @test geometry.neighbor_idx[row, target] == expected
    end
    @test all(k -> k == 0 || k in active, geometry.neighbor_idx)
    @test !(1 in geometry.neighbor_idx)
    @test geometry.neighbor_idx[1, 2] == 0
    @test geometry.neighbor_idx[3, N] == 0
  end

  @testset "expected-loss channel gradient matches centered differences" begin
    f = ici_fixture()
    p = ici_problem(f)
    posterior = collect(range(-2.0, 2.0; length=f.code.n))
    soft = only(J._ofdm_bp_feedback_soft_symbols(f.m, f.layouts[1:1], posterior))
    rng = Xoshiro(76_403)
    C = copy(p.problem.C0)
    C .+= .025 .* randn(rng, ComplexF64, size(C))
    result = J._ofdm_bp_feedback_ici_objective_gradient(p.problem, C, soft;
      data_weight_cap=.5, held_fold=2, folds=3,
      anchor_weight=4.0, smoothness_weight=.2)
    epsilon = 1e-5
    indices = findall(!iszero, p.problem.neighbor_idx)
    @test !isempty(indices)
    for index in indices[1:min(8, length(indices))], direction in (1.0, 1.0im)
      plus, minus = copy(C), copy(C)
      plus[index] += epsilon * direction
      minus[index] -= epsilon * direction
      fplus = J._ofdm_bp_feedback_ici_objective_gradient(p.problem, plus, soft;
        data_weight_cap=.5, held_fold=2, folds=3,
        anchor_weight=4.0, smoothness_weight=.2).loss
      fminus = J._ofdm_bp_feedback_ici_objective_gradient(p.problem, minus, soft;
        data_weight_cap=.5, held_fold=2, folds=3,
        anchor_weight=4.0, smoothness_weight=.2).loss
      finite = (fplus - fminus) / (2epsilon)
      analytical = 2real(conj(result.gradient[index]) * direction)
      @test finite ≈ analytical atol=2e-7 rtol=2e-5
    end
  end

  @testset "three held folds cover data and hide held soft information" begin
    f = ici_fixture()
    p = ici_problem(f)
    posterior = collect(range(-4.0, 4.0; length=f.code.n))
    soft = only(J._ofdm_bp_feedback_soft_symbols(f.m, f.layouts[1:1], posterior))
    data = setdiff(p.layout.coded_idx, p.layout.pilot_idx)
    assignments = [J._ofdm_bp_feedback_ici_fold(p.layout, k; folds=3) for k in data]
    @test Set(assignments) == Set(1:3)
    @test all(1 <= fold <= 3 for fold in assignments)
    for fold in 1:3
      held = data[assignments .== fold]
      @test !isempty(held)
      changed_mean = copy(soft.mean)
      changed_uncertainty = copy(soft.uncertainty)
      changed_mean[held] .= 19 .- 23im
      changed_uncertainty[held] .= .37
      changed = replace_soft(soft; mean=changed_mean,
        uncertainty=changed_uncertainty)
      a = J._ofdm_bp_feedback_ici_effective_soft(p.problem, soft;
        data_weight_cap=.5, held_fold=fold, folds=3)
      b = J._ofdm_bp_feedback_ici_effective_soft(p.problem, changed;
        data_weight_cap=.5, held_fold=fold, folds=3)
      @test a == b
      @test all(iszero, a.mean[held])
      @test all(==(1.0), a.uncertainty[held])
      @test all(a.source[held])
    end
  end

  @testset "zero off-diagonals reproduce one-tap channel metrics" begin
    for likelihood in (:legacy, :pilot_variance)
      f = ici_fixture(; likelihood)
      front = J._ofdm_bp_feedback_round0_frontend(f.m, f.code, f.layouts,
        f.observations)
      parameters = J._ofdm_bp_feedback_ici_parameters()
      problems = J._ofdm_bp_feedback_ici_problems(front, f.layouts, parameters)
      posterior = collect(range(-3.0, 3.0; length=f.code.n))
      soft = J._ofdm_bp_feedback_soft_symbols(f.m, f.layouts, posterior)
      responses = [[copy(problem.C0) for _ in 1:parameters.folds]
        for problem in problems]
      actual = J._ofdm_bp_feedback_ici_channel_metrics(f.m, f.code, problems,
        responses, soft; folds=parameters.folds)
      expected = J._ofdm_bp_feedback_metrics(f.m, f.code, f.layouts,
        front.carriers, front.responses, front.likelihood, front.scales)
      @test actual ≈ expected atol=2e-12 rtol=2e-12
    end
  end

  @testset "synthetic ICI cancellation restores the target signs" begin
    f = ici_fixture(; distorted=false)
    posterior = [isodd(count_ones(13i + 11)) ? -20.0 : 20.0
      for i in 1:f.code.n]
    soft = J._ofdm_bp_feedback_soft_symbols(f.m, f.layouts, posterior)
    problems = Any[]
    responses = Vector{Vector{Matrix{ComplexF64}}}()
    expected_bits = falses(f.code.n)
    assigned = falses(f.code.n)
    target_symbol = target_tone = target_bin = 0
    target_raw_metric = 0.0
    for symbol in eachindex(f.layouts)
      layout = f.layouts[symbol]
      N = Int(f.m.nc)
      h0 = zeros(ComplexF64, N)
      h0[layout.active] .= 0.7
      base = J._ofdm_bp_feedback_ici_problem(layout, zeros(ComplexF64, N), h0;
        likelihood=:pilot_variance, noise_scale=.2, ici_half_width=1)
      C = copy(base.C0)
      if target_symbol == 0
        pilot_set = Set(layout.pilot_idx)
        for (tone, k) in enumerate(layout.coded_idx)
          k in pilot_set && continue
          base.neighbor_idx[1, k] > 0 && base.neighbor_idx[3, k] > 0 || continue
          target_symbol, target_tone, target_bin = symbol, tone, k
          break
        end
      end
      if symbol == target_symbol
        mu = soft[symbol].mean[target_bin]
        for d in (1, 3)
          neighbor = base.neighbor_idx[d, target_bin]
          C[d, target_bin] = -1.2 * mu / soft[symbol].mean[neighbor]
        end
      end
      received = zeros(ComplexF64, N)
      for k in base.active, d in axes(C, 1)
        q = base.neighbor_idx[d, k]
        q == 0 && continue
        received[k] += C[d, k] * soft[symbol].mean[q]
      end
      if symbol == target_symbol
        target_raw_metric = -2sqrt(2.0) * real(
          conj(C[2, target_bin]) * received[target_bin]) / base.raw_variance[target_bin]
      end
      push!(problems, merge(base, (; received)))
      push!(responses, [copy(C) for _ in 1:3])
      for (tone, k) in enumerate(layout.coded_idx), coordinate in 1:2
        bit = layout.bit_indices[coordinate, tone]
        bit == 0 && continue
        component = coordinate == 1 ? real(soft[symbol].mean[k]) :
          imag(soft[symbol].mean[k])
        expected_bits[bit] = component < 0
        assigned[bit] = true
      end
    end
    @test target_symbol > 0
    @test all(assigned)
    target_bit = f.layouts[target_symbol].bit_indices[1, target_tone]
    @test (target_raw_metric > 0) != expected_bits[target_bit]
    metrics = J._ofdm_bp_feedback_ici_channel_metrics(f.m, f.code, problems,
      responses, soft; folds=3)
    @test (metrics[target_bit] > 0) == expected_bits[target_bit]
    @test (metrics .> 0) == expected_bits
  end

  @testset "target mean and uncertainty are excluded from its likelihood" begin
    f = ici_fixture()
    front = J._ofdm_bp_feedback_round0_frontend(f.m, f.code, f.layouts,
      f.observations)
    parameters = J._ofdm_bp_feedback_ici_parameters()
    problems = J._ofdm_bp_feedback_ici_problems(front, f.layouts, parameters)
    posterior = collect(range(-2.5, 2.5; length=f.code.n))
    soft = J._ofdm_bp_feedback_soft_symbols(f.m, f.layouts, posterior)
    responses = [[copy(problem.C0) for _ in 1:parameters.folds]
      for problem in problems]
    for (problem, fold_responses) in zip(problems, responses)
      for C in fold_responses, k in problem.active, d in axes(C, 1)
        problem.neighbor_idx[d, k] == 0 && continue
        d == 2 || (C[d, k] = .18 - .11im)
      end
    end
    symbol = 1
    layout = f.layouts[symbol]
    pilot_set = Set(layout.pilot_idx)
    tone = findfirst(k -> !(k in pilot_set), layout.coded_idx)
    target = layout.coded_idx[tone]
    before = J._ofdm_bp_feedback_ici_channel_metrics(f.m, f.code, problems,
      responses, soft; folds=parameters.folds)
    changed_mean = copy(soft[symbol].mean)
    changed_uncertainty = copy(soft[symbol].uncertainty)
    changed_mean[target] = -17 + 9im
    changed_uncertainty[target] = .91
    altered = copy(soft)
    altered[symbol] = replace_soft(soft[symbol]; mean=changed_mean,
      uncertainty=changed_uncertainty)
    after = J._ofdm_bp_feedback_ici_channel_metrics(f.m, f.code, problems,
      responses, altered; folds=parameters.folds)
    bits = filter(!iszero, vec(layout.bit_indices[:, tone]))
    @test !isempty(bits)
    @test after[bits] == before[bits]
  end

  @testset "complete K=1 candidate preserves round zero and decoder budget" begin
    f = ici_fixture()
    observations = [randn(Xoshiro(76_430 + s), ComplexF64,
      f.m.partial_fft_parts, Int(f.m.nc)) for s in eachindex(f.layouts)]
    reference = deepcopy(f.m)
    reference.code = nothing
    reference.layout = nothing
    reference.bp_scratch = nothing
    reference_code = J._code(reference)
    reference_layouts = J._frame_layouts(reference, FS)
    expected = J._frame_baseline_candidate(reference, reference_code,
      reference_layouts, observations, :standard; record_trace=false,
      payload_nbits=length(f.bits))
    result = J._ofdm_bp_feedback_ici_candidate(f.m, f.code, f.layouts,
      observations; payload_nbits=length(f.bits))
    @test result.round0_lpost_metric == expected.lpost_metric
    @test 1 <= result.decoder_calls <= 4
    @test result.decoder_iterations <= 32
    @test all(1 <= round.iterations <= 8 for round in result.rounds)
  end
end

end
