module OFDMBPFeedbackConformanceTests

using Test
using Random
using JunaCore

const J = JunaCore.Juna
const M = JunaCore.Modulations
const FC = 24_000.0
const FS = 640.0

function conformance_modem(; likelihood=:legacy)
  J.Modulation(; mode=:standard, nc=64, np=16, bw=FS/24_000, bpc=2,
    ldpc_n=240, ldpc_k=60, ldpc_npc=3, ldpc_method=:frame_sparse,
    ldpc_seed=75_301, ldpc_scope=:frame, frame_ofdm_symbols=2,
    frame_duration_s=.25, frame_crc_bits=16, pilot_placement=:before_encoding,
    pilot_ratio=0.0, inner_pilot_ratio=.4, partial_fft_parts=4,
    partial_fft_nbands=1, baseline_likelihood=likelihood, bp_iterations=8)
end

conformance_payload(m) =
  Bool[isodd(count_ones(31i + 7)) for i in 1:M.bitspersymbol(m)]

function conformance_fixture(; likelihood=:legacy, distorted=true)
  m = conformance_modem(; likelihood)
  bits = conformance_payload(m)
  transmitted = collect(M.modulate(m, bits, FC, FS))
  received = copy(transmitted)
  if distorted
    received .*= .83cis(.31)
    @views received[4:end] .+= .17cis(-.47) .* transmitted[1:end-3]
    received .+= .035 .* randn(Xoshiro(76_302), ComplexF64, length(received))
  end
  code = J._code(m)
  layouts = J._frame_layouts(m, FS)
  observations = J._frame_observations(m, received, length(layouts))
  (; m, bits, received, code, layouts, observations)
end

function continuation_fixture()
  m = J.StandardModulation(bp_iterations=8)
  code = J._code(m)
  payload = Bool[isodd(count_ones(17i + 5)) for i in 1:M.bitspersymbol(m)]
  message = J._build_message(m, code, payload)
  codeword = J._encode(code, message)
  metrics = Float64[bit ? 6.0 : -6.0 for bit in codeword]
  for i in 1:32
    metrics[i] = codeword[i] ? -40.0 : 40.0
  end
  (; m, code, metrics)
end

@testset "Specification-conforming Standard OFDM decoder feedback" begin
  @testset "round zero remains exact Standard" begin
    for likelihood in (:legacy, :pilot_variance)
      f = conformance_fixture(; likelihood)
      reference = deepcopy(f.m)
      reference.code = nothing
      reference.layout = nothing
      reference.bp_scratch = nothing
      code = J._code(reference)
      layouts = J._frame_layouts(reference, FS)
      expected = J._frame_baseline_candidate(reference, code, layouts,
        f.observations, :standard; record_trace=false, payload_nbits=length(f.bits))
      parameters = J._ofdm_bp_feedback_conformance_parameters(
        ; feedback_updates=0, data_weight_caps=())
      actual = J._ofdm_bp_feedback_conformance_candidate(f.m, f.code,
        f.layouts, f.observations; payload_nbits=length(f.bits), parameters)
      @test actual.round0_lpost_metric == expected.lpost_metric
      @test actual.selected_lpost_metric == expected.lpost_metric
      @test actual.decoder_calls == 1
      @test 1 <= actual.decoder_iterations <= 8
    end
  end

  @testset "persistent eight-sweep chunks equal one 32-sweep decode" begin
    f = continuation_fixture()
    first = J._bp_decode(f.m, f.code, f.metrics)
    scratch = J._bp_scratch(f.m, f.code)
    scratch_id = objectid(scratch)
    q_ids = objectid.(scratch.q)
    r_ids = objectid.(scratch.r)
    continued = [J._bp_decode_continue(f.m, f.code, f.metrics) for _ in 1:3]
    @test (first.iterations, continued[1].iterations, continued[2].iterations,
      continued[3].iterations) == (8, 8, 8, 8)
    chunk_lpost = copy(last(continued).lpost_metric)
    chunk_q = deepcopy(scratch.q)
    chunk_r = deepcopy(scratch.r)
    chunk_lch = copy(scratch.lch)

    reference = deepcopy(f.m)
    reference.bp_scratch = nothing
    reference.bp_iterations = 32
    full = J._bp_decode(reference, f.code, f.metrics)
    reference_scratch = J._bp_scratch(reference, f.code)
    @test full.iterations == 32
    @test last(continued).syndrome == full.syndrome == 119
    @test chunk_lpost == full.lpost_metric
    @test chunk_q == reference_scratch.q
    @test chunk_r == reference_scratch.r
    @test chunk_lch == reference_scratch.lch
    @test objectid(J._bp_scratch(f.m, f.code)) == scratch_id
    @test objectid.(scratch.q) == q_ids
    @test objectid.(scratch.r) == r_ids
  end

  @testset "channel rebase retains check messages and injects each LLR change" begin
    f = continuation_fixture()
    J._bp_decode(f.m, f.code, f.metrics)
    scratch = J._bp_scratch(f.m, f.code)
    old_lch = copy(scratch.lch)
    old_q = deepcopy(scratch.q)
    old_r = deepcopy(scratch.r)
    changed = copy(f.metrics)
    changed[40:55] .+= 0.75
    J._bp_rebase_channel!(f.m, f.code, changed)
    @test scratch.r == old_r
    for variable in eachindex(scratch.lch)
      delta = scratch.lch[variable] - old_lch[variable]
      for (check, local_index) in f.code.var_edges[variable]
        @test scratch.q[check][local_index] == old_q[check][local_index] + delta
      end
    end
    known = findall(abs.(old_lch) .== 20.0)
    @test !isempty(known)
    @test scratch.lch[known] == old_lch[known]
  end

  @testset "a new cold decode resets retained state" begin
    f = continuation_fixture()
    J._bp_decode(f.m, f.code, f.metrics)
    J._bp_decode_continue(f.m, f.code, f.metrics)
    reset = J._bp_decode(f.m, f.code, f.metrics)
    reference = deepcopy(f.m)
    reference.bp_scratch = nothing
    cold = J._bp_decode(reference, f.code, f.metrics)
    @test reset == cold
    @test J._bp_scratch(f.m, f.code).q == J._bp_scratch(reference, f.code).q
    @test J._bp_scratch(f.m, f.code).r == J._bp_scratch(reference, f.code).r
  end

  @testset "anchor information permits bounded low-pilot data updates" begin
    f = conformance_fixture()
    layout = first(f.layouts)
    received = J._sum_branches(first(f.observations))
    h0 = J._ofdm_bp_feedback_response(layout, received)
    posterior = fill(8.0, f.code.n)
    soft = only(J._ofdm_bp_feedback_soft_symbols(f.m, [layout], posterior))
    result = J._ofdm_bp_feedback_conformance_response_update(layout, received,
      h0, h0, soft; likelihood=:legacy, noise_scale=.1, data_weight_cap=.25,
      smoothing_radius=1, anchor_weight=1.0, channel_damping=1.0)
    @test result.useful_data > 0
    @test result.maximum_data_ratio <= .25 + 2eps()
    @test result.change > 0
  end

  @testset "residual energy and soft-symbol uncertainty update the scale" begin
    f = conformance_fixture()
    layout = first(f.layouts)
    received = J._sum_branches(first(f.observations))
    response = J._ofdm_bp_feedback_response(layout, received)
    posterior = fill(12.0, f.code.n)
    soft = only(J._ofdm_bp_feedback_soft_symbols(f.m, [layout], posterior))
    base = J._ofdm_bp_feedback_conformance_scale(layout, received, response,
      soft; likelihood=:legacy)
    uncertain = (; mean=copy(soft.mean), uncertainty=copy(soft.uncertainty),
      source=copy(soft.source), pilot=copy(soft.pilot))
    data = setdiff(layout.coded_idx, layout.pilot_idx)
    uncertain.uncertainty[data] .= 1.0
    larger = J._ofdm_bp_feedback_conformance_scale(layout, received, response,
      uncertain; likelihood=:legacy)
    @test larger > base
    @test base >= J._BETA_FLOOR
  end

  @testset "selection uses strict acceptance then minimum syndrome weight" begin
    records = [(; strict=false, syndrome=12), (; strict=false, syndrome=7),
      (; strict=false, syndrome=7), (; strict=false, syndrome=9)]
    @test J._ofdm_bp_feedback_conformance_selected_index(records) == 2
    strict = [(; strict=false, syndrome=2), (; strict=true, syndrome=0),
      (; strict=true, syndrome=0)]
    @test J._ofdm_bp_feedback_conformance_selected_index(strict) == 2
    @test J._ofdm_bp_feedback_conformance_selected_index(records[1:1]) == 1
  end

  @testset "complete candidate preserves the decoder budget" begin
    f = conformance_fixture()
    observations = [randn(Xoshiro(76_330+s), ComplexF64,
      f.m.partial_fft_parts, Int(f.m.nc)) for s in eachindex(f.layouts)]
    result = J._ofdm_bp_feedback_conformance_candidate(f.m, f.code, f.layouts,
      observations; payload_nbits=length(f.bits))
    @test 1 <= result.decoder_calls <= 4
    @test result.decoder_iterations <= 32
    @test all(1 <= round.iterations <= 8 for round in result.rounds)
    @test all(round.maximum_data_ratio <= round.data_weight_cap + 2eps()
      for round in result.rounds)
    @test result.selected_round == result.rounds[
      J._ofdm_bp_feedback_conformance_selected_index(result.rounds)].round
    @test all(all(isfinite, round.likelihood_scales) for round in result.rounds)
  end
end

end
