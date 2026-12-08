module OFDMBPFeedbackTests

using Test
using Random
using SHA
using JunaCore

const J = JunaCore.Juna
const M = JunaCore.Modulations
const FC = 24_000.0
const FS = 640.0

function modem(; likelihood=:legacy)
  J.Modulation(; mode=:standard, nc=64, np=16, bw=FS/24_000, bpc=2,
    ldpc_n=240, ldpc_k=60, ldpc_npc=3, ldpc_method=:frame_sparse,
    ldpc_seed=75_301, ldpc_scope=:frame, frame_ofdm_symbols=2,
    frame_duration_s=.25, frame_crc_bits=16, pilot_placement=:before_encoding,
    pilot_ratio=0.0, inner_pilot_ratio=.4, partial_fft_parts=4,
    partial_fft_nbands=1, baseline_likelihood=likelihood, bp_iterations=8)
end

payload(m) = Bool[isodd(count_ones(31i + 7)) for i in 1:M.bitspersymbol(m)]
array_sha256(values) = bytes2hex(sha256(reinterpret(UInt8, vec(values))))

function fixture(; likelihood=:legacy, distorted=true)
  m = modem(; likelihood)
  bits = payload(m)
  transmitted = collect(M.modulate(m, bits, FC, FS))
  received = copy(transmitted)
  if distorted
    direct = .83cis(.31)
    delayed = .17cis(-.47)
    received .*= direct
    @views received[4:end] .+= delayed .* transmitted[1:end-3]
    received .+= .035 .* randn(Xoshiro(75_302), ComplexF64, length(received))
  end
  code = J._code(m)
  layouts = J._frame_layouts(m, FS)
  observations = J._frame_observations(m, received, length(layouts))
  (; m, bits, transmitted, received, code, layouts, observations)
end

@testset "Standard OFDM with BP channel-estimation feedback" begin
  @testset "round zero is exact Standard, including legacy likelihood" begin
    for likelihood in (:legacy, :pilot_variance)
      f = fixture(; likelihood)
      reference = deepcopy(f.m)
      reference.code = nothing
      reference.layout = nothing
      reference.bp_scratch = nothing
      reference_code = J._code(reference)
      reference_layouts = J._frame_layouts(reference, FS)
      expected_metrics = if likelihood === :legacy
        carriers = [J._sum_branches(parts) for parts in f.observations]
        equalized = [J._residual_pilot_equalize(reference, layout, copy(received))
          for (layout, received) in zip(reference_layouts, carriers)]
        first(J._frame_channel_metrics_from_equalized(reference, reference_code,
          reference_layouts, equalized))
      else
        J._baseline_likelihood_metrics(reference, reference_code, reference_layouts,
          f.observations, :standard).metrics
      end
      expected = J._frame_baseline_candidate(reference, reference_code,
        reference_layouts, f.observations, :standard;
        record_trace=false, payload_nbits=length(f.bits))
      parameters = J._ofdm_bp_feedback_parameters(; feedback_updates=0,
        data_weight_caps=())
      actual = J._ofdm_bp_feedback_candidate(f.m, f.code, f.layouts,
        f.observations; payload_nbits=length(f.bits), parameters)
      @test actual.likelihood === likelihood
      @test actual.round0_lpost_metric == expected.lpost_metric
      @test actual.raw_lpost_metric == expected.lpost_metric
      @test actual.guarded_lpost_metric == expected.lpost_metric
      @test actual.round0_metrics == expected_metrics
      @test only(actual.rounds).metrics == expected_metrics
      expected_applied = -copy(expected_metrics)
      J._apply_inner_clamps!(reference, reference_code, expected_applied)
      @test only(actual.rounds).applied == expected_applied
      @test actual.decoder_calls == 1
      @test actual.decoder_iterations <= 8
      @test actual.decoder_iteration_budget == 8
      @test all(isfinite, actual.round0_metrics)
      @test all(isfinite, actual.round0_lpost_metric)
    end
  end

  @testset "decoder handoff uses exact clamps and extrinsic sign" begin
    f = fixture()
    metrics = collect(range(-19.5, 19.5; length=f.code.n))
    pass = J._ofdm_bp_feedback_pass(f.m, f.code, metrics)
    expected = -metrics
    J._apply_inner_clamps!(f.m, f.code, expected)
    @test pass.applied == expected
    @test pass.posterior == -pass.bp.lpost_metric
    @test pass.extrinsic == pass.posterior - pass.applied
    @test maximum(abs, pass.posterior-pass.applied-pass.extrinsic) == 0
    known = findall(abs.(expected) .== 20)
    @test !isempty(known)
    @test all((expected[known] .< 0) .== (pass.applied[known] .< 0))
  end

  @testset "zero data cap preserves the pilot-only response" begin
    f = fixture()
    random_observations = [randn(Xoshiro(75_310+s), ComplexF64,
      f.m.partial_fft_parts, Int(f.m.nc)) for s in eachindex(f.layouts)]
    parameters = J._ofdm_bp_feedback_parameters(; feedback_updates=1,
      data_weight_caps=(0.0,))
    result = J._ofdm_bp_feedback_candidate(f.m, f.code, f.layouts,
      random_observations; payload_nbits=length(f.bits), parameters)
    @test !first(result.rounds).strict
    @test result.decoder_calls == 2
    @test result.raw_responses == result.round0_responses
    @test result.raw_metrics == result.round0_metrics
    @test result.raw_lpost_metric == result.round0_lpost_metric
    @test last(result.rounds).channel_change == 0
    @test last(result.rounds).llr_change == 0
  end

  @testset "the fitted response excludes its target tone" begin
    f = fixture()
    layout = first(f.layouts)
    received = J._sum_branches(first(f.observations))
    h0 = J._ofdm_bp_feedback_response(layout, received)
    a_priori = randn(Xoshiro(75_320), f.code.n)
    soft = only(J._ofdm_bp_feedback_soft_symbols(f.m, [layout], a_priori))
    target = first(setdiff(layout.coded_idx, layout.pilot_idx))
    common = (; likelihood=:legacy, noise_scale=.2, data_weight_cap=1.0,
      smoothing_radius=12, anchor_weight=.5, channel_damping=1.0)
    original = J._ofdm_bp_feedback_response_update(layout, received, h0, h0,
      soft; common...)
    changed_received = copy(received)
    changed_received[target] += 70 - 45im
    changed_mean = copy(soft.mean)
    changed_uncertainty = copy(soft.uncertainty)
    changed_mean[target] = -3 + 2im
    changed_uncertainty[target] = 0.0
    changed_soft = (; mean=changed_mean, uncertainty=changed_uncertainty,
      source=copy(soft.source), pilot=copy(soft.pilot))
    changed = J._ofdm_bp_feedback_response_update(layout, changed_received, h0, h0,
      changed_soft; common...)
    @test changed.response[target] == original.response[target]
    neighbors = [k for k in layout.coded_idx if k != target &&
      abs(layout.active_rank[k]-layout.active_rank[target]) <= common.smoothing_radius]
    @test any(changed.response[k] != original.response[k] for k in neighbors)
    @test original.maximum_data_ratio <= common.data_weight_cap + 2eps()
  end

  @testset "legacy response fitting is invariant to common carrier gain" begin
    f = fixture()
    layout = first(f.layouts)
    received = J._sum_branches(first(f.observations))
    h0 = J._ofdm_bp_feedback_response(layout, received)
    a_priori = 2randn(Xoshiro(75_325), f.code.n)
    soft = only(J._ofdm_bp_feedback_soft_symbols(f.m, [layout], a_priori))
    options = (; likelihood=:legacy, noise_scale=.07, data_weight_cap=.8,
      smoothing_radius=10, anchor_weight=.6, channel_damping=.7)
    reference = J._ofdm_bp_feedback_response_update(layout, received, h0, h0,
      soft; options...)
    gain = 3.7cis(.43)
    scaled = J._ofdm_bp_feedback_response_update(layout, gain .* received,
      gain .* h0, gain .* h0, soft; options...)
    @test scaled.response ≈ gain .* reference.response rtol=3e-13 atol=3e-13
    @test scaled.change ≈ abs(gain) * reference.change rtol=3e-13 atol=3e-13
    @test scaled.maximum_data_ratio ≈ reference.maximum_data_ratio rtol=3e-13 atol=3e-13
    @test scaled.useful_data == reference.useful_data
  end

  @testset "zero decoder extrinsic contributes no data rows" begin
    f = fixture()
    layout = first(f.layouts)
    received = J._sum_branches(first(f.observations))
    h0 = J._ofdm_bp_feedback_response(layout, received)
    soft = only(J._ofdm_bp_feedback_soft_symbols(f.m, [layout], zeros(f.code.n)))
    data = setdiff(layout.coded_idx, layout.pilot_idx)
    @test all(iszero, soft.mean[data])
    updated = J._ofdm_bp_feedback_response_update(layout, received, h0, h0, soft;
      likelihood=:legacy, noise_scale=.05, data_weight_cap=1.0,
      smoothing_radius=12, anchor_weight=.5, channel_damping=1.0)
    @test updated.useful_data == 0
    @test updated.maximum_data_ratio == 0
    @test updated.response ≈ h0 rtol=0 atol=2e-14
  end

  @testset "three zero caps preserve round zero through the full budget" begin
    f = fixture()
    random_observations = [randn(Xoshiro(75_327+s), ComplexF64,
      f.m.partial_fft_parts, Int(f.m.nc)) for s in eachindex(f.layouts)]
    parameters = J._ofdm_bp_feedback_parameters(; feedback_updates=3,
      data_weight_caps=(0.0, 0.0, 0.0))
    result = J._ofdm_bp_feedback_candidate(f.m, f.code, f.layouts,
      random_observations; payload_nbits=length(f.bits), parameters)
    @test !first(result.rounds).strict
    @test result.decoder_calls == 4
    @test all(round.metrics == result.round0_metrics for round in result.rounds)
    @test all(round.lpost_metric == result.round0_lpost_metric for round in result.rounds)
    @test all(round.channel_change == 0 && round.llr_change == 0
      for round in result.rounds)
    @test result.raw_responses == result.round0_responses
  end

  @testset "bounded cold decoder calls and receiver-only selection" begin
    f = fixture()
    random_observations = [randn(Xoshiro(75_330+s), ComplexF64,
      f.m.partial_fft_parts, Int(f.m.nc)) for s in eachindex(f.layouts)]
    result = J._ofdm_bp_feedback_candidate(f.m, f.code, f.layouts,
      random_observations; payload_nbits=length(f.bits))
    @test 1 <= result.decoder_calls <= 4
    @test result.decoder_iterations <= 32
    @test result.decoder_iteration_budget <= 32
    @test length(result.rounds) == result.decoder_calls
    @test all(1 <= round.iterations <= 8 for round in result.rounds)
    @test all(isfinite, result.raw_lpost_metric)
    @test all(isfinite, result.raw_metrics)
    @test all(all(isfinite, response) for response in result.raw_responses)
    @test all(round.extrinsic_identity_error == 0 for round in result.rounds)
    @test all(round.maximum_data_ratio <= round.data_weight_cap + 2eps()
      for round in result.rounds)

    records = [(; round=0, strict=false), (; round=1, strict=false),
      (; round=2, strict=true), (; round=3, strict=true)]
    @test J._ofdm_bp_feedback_selected_index(records) == 3
    @test J._ofdm_bp_feedback_selected_index(records[1:2]) == 1
    @test result.guarded_round == result.rounds[
      J._ofdm_bp_feedback_selected_index(result.rounds)].round
  end

  @testset "clean strict CRC stops without changing Standard" begin
    f = fixture(; distorted=false)
    result = J._ofdm_bp_feedback_candidate(f.m, f.code, f.layouts,
      f.observations; payload_nbits=length(f.bits))
    @test only(result.rounds).strict
    @test result.decoder_calls == 1
    @test result.guarded_round == 0
    @test result.guarded_reason === :round0_strict
    decoded = Vector{Float64}(undef, length(f.bits))
    J._write_payload_metrics!(decoded, 1, f.m, f.code,
      result.guarded_lpost_metric, length(f.bits))
    @test (decoded .> 0) == f.bits

    known_position = findfirst(p -> J._message_is_pilot(f.m, p, f.code.k), 1:f.code.k)
    known_bit = f.code.invperm[f.code.n-f.code.k+known_position]
    wrong_fixed = copy(result.guarded_lpost_metric)
    wrong_fixed[known_bit] = -wrong_fixed[known_bit]
    @test !J._ofdm_bp_feedback_known_bits_valid(f.m, f.code, wrong_fixed)

    payload_position = findfirst(p -> !J._message_is_pilot(f.m, p, f.code.k), 1:f.code.k)
    payload_bit = f.code.invperm[f.code.n-f.code.k+payload_position]
    wrong_crc = copy(result.guarded_lpost_metric)
    wrong_crc[payload_bit] = -wrong_crc[payload_bit]
    @test !J._ofdm_bp_feedback_crc(f.m, f.code, wrong_crc, length(f.bits))
  end

  @testset "parameter and scope gates" begin
    @test_throws ArgumentError J._ofdm_bp_feedback_parameters(; feedback_updates=4)
    @test_throws ArgumentError J._ofdm_bp_feedback_parameters(; bp_iterations=7)
    @test_throws ArgumentError J._ofdm_bp_feedback_parameters(; feedback_updates=2,
      data_weight_caps=(.1,))
    @test_throws ArgumentError J._ofdm_bp_feedback_parameters(; extrinsic_damping=1.1)
    @test_throws ArgumentError J._ofdm_bp_feedback_parameters(; channel_damping=NaN)
    @test_throws ArgumentError J._ofdm_bp_feedback_parameters(; smoothing_radius=0)
    @test_throws ArgumentError J._ofdm_bp_feedback_parameters(; anchor_weight=-1)
    @test_throws ArgumentError J._ofdm_bp_feedback_parameters(; data_weight_caps=(Inf,))
    f = fixture()
    wrong_mode = deepcopy(f.m); wrong_mode.mode = :pfft
    @test_throws ArgumentError J._ofdm_bp_feedback_candidate(wrong_mode, f.code,
      f.layouts, f.observations; payload_nbits=length(f.bits))
    no_crc = deepcopy(f.m); no_crc.frame_crc_bits = 0
    @test_throws ArgumentError J._ofdm_bp_feedback_candidate(no_crc, f.code,
      f.layouts, f.observations; payload_nbits=length(f.bits))
  end

  @testset "optimized path preserves frozen round fingerprints" begin
    expected = Dict(
      :legacy => [
        ("8d6adf954bc7479d90f72a6c57424e010219471012aaa10504fec45274bffcc8",
         "1b446ab536f2cb04643421d724a4249c8992bfb9f22cb35e5bb4760ef4a0efe7",
         "6f66aad613e71552800f7085c84c59b1519af0db9e9703201690bb31218084b8",
         "306ecaaf29ecf0f4828927ee61bfe128ceb0e3ece1efb95980f3adcff2cdb083",
         "2309cb8752b393be2273120c460a4688800895904365d3670325be691efd606d"),
        ("a3c74bc205351e68124208c05784da0014b6a345b535742c2cb293ae67689391",
         "093987a071297c7fab75363087f5c70457fd3bb73830853d328a82cea624d75d",
         "1f4755b550a1f26fcba6f195847f57dd434f84daca55b855d186d89d322f5e22",
         "ce3cda1a0b2170db47d202b7c6aacdf8c8360af9a6502455053a2cfe0e3c46e1",
         "8194bb06e7584bb1591570d0bb632e5d873faf21a97300594519bae52371358b"),
        ("3af88fb66f8922985738e584161a3ceb2eb85129fab576f8580b08e34ff7b2df",
         "963a33547dca99fc0d8ee3c8761c50a5d5a48ae5a460a8e9fcc87a40aab059d0",
         "91f4005baea587377ff57aa97a939222c64a7accf10d9281e353c09cfcf30233",
         "00883d54f2fb3ed3a1020af750959d0b350c651adf7e98633f1c35d4baa1f77d",
         "649693a94f0999dcf745b35b9fff8398d34b7a29f1ef82c08088fe4cdfccc5af"),
        ("e86e5f064cc8de30dae9ea7c020868013ee516e6b015179233ce3c69fc8fb4a6",
         "381f984b9aa15634c999c3763840ea174da901160352683a72ffdc53dd315baf",
         "be6b1dc56a36c498e04657f6fbd0d43d51f1b1c9e3ab865359e0865c43996616",
         "ce2baa43229f61550e43a07a3a05a1906e0e1285cd17113b637c8905c424b04e",
         "019673551a1c69b1d8c12a6c502babd675b83d3f2c90ccb2172b72be105605f9"),
      ],
      :pilot_variance => [
        ("18727c067a2defd13b3b13ff9c091d8c5d63e2398380848d9c852aab9459ad1c",
         "5f0cad49912263dcf9c32450cf75169f6ea0453512514e750dffca1893103be4",
         "b8b9aacd6d9a29cbc5cf984ce4110b1ad59cb39a047b19dac37cf48f5ec6afbb",
         "d66309b39916e6d779b842288425ad000371c6a8f48d1b87b360665093f142ca",
         "1560cabdab803f046577b69cb87dd57b16cdf2918be9ebdbc3709e26cb157dc5"),
        ("ec09b6e70ec6a2741a6f7049eb0e58662a477b63abeab6a5415bec8884f12ad4",
         "99ee95381bac6512957a7e0426c29d2b6f2f348c068c474ccee91d45968222a6",
         "5f2ac51e3c107109d107b946b33e171d110d289dbdb4f7492f54fbd23b729883",
         "71d4f451b8989914d8cd648ed5891cf2e8cea0d149f84d3303f50a446ded1277",
         "ee4466b0d8b16b7ff1a773399030a3629857f7bb2734c7a4b69014505d14d4a5"),
        ("da9e396e403bf891d84a045c3cbe487d448e6a8f12f45f671e32757806977191",
         "83bc4b9ca361e771371c5c5426281ff320945798c26d5f5824d970f40c208a59",
         "dca474ca977343f4c7b95a21b02df1eb07efc27e5d686a552a376417d047e565",
         "e52bb54f8d0ac6bd936e168218d1655cd3e3e7bae0ac52d7ad3f3f6acf85e278",
         "5be5024f280f5cfe0a73de85d0afd66f1ae059b136687db58cfa89cb379794a7"),
        ("898cbd150d7380c75871c1b4d0f146c80d6eb34fbbe2b34babfe568d3a5bcaee",
         "c474b7f21538c8900587c801eb0cf52d46fead8321e859b16994db523b14d250",
         "c63462c18f2d55e90487b58a2d5247fd53ee953db0669f2dd15f2e1a46ac4413",
         "2c8fb1c097dbd632874d9b35228f21d72269eeaeb5d2399cf4bb3d30def5e4c7",
         "fbbd5293972b18257c847d2bc0bd49925e6de9a82624a739d736d2b037e05b86"),
      ],
    )
    for likelihood in (:legacy, :pilot_variance)
      f = fixture(; likelihood)
      observations = [randn(Xoshiro(75_330+s), ComplexF64,
        f.m.partial_fft_parts, Int(f.m.nc)) for s in eachindex(f.layouts)]
      result = J._ofdm_bp_feedback_candidate(f.m, f.code, f.layouts,
        observations; payload_nbits=length(f.bits))
      actual = [(array_sha256(record.metrics), array_sha256(record.lpost_metric),
                 array_sha256(record.applied), array_sha256(record.posterior),
                 array_sha256(record.extrinsic)) for record in result.rounds]
      @test actual == expected[likelihood]
      @test result.decoder_calls == 4
      @test result.decoder_iterations == 32
      @test result.guarded_round == 0
    end
  end
end

end
