# Package smoke gate: each reader-selectable receiver recovers a
# clean-channel payload bit-exactly using only the package closure. Mirrors
# the noiseless-loopback rule of the
# source repo's interface contract: payload-exact acceptance, alternating
# bit pattern so polarity/ordering bugs cannot hide.
#
# Provenance: migrated from sonique research/JunaCore @ d49fff0 (juna-dev).

using Test
using JunaCore

const Modulations = JunaCore.Modulations
const FC = 24_000.0
const FS = 24_000.0

@testset "phase-1 migration smoke: clean-channel roundtrip" begin
  for (name, provider) in (
      ("Standard", () -> JunaCore.JunaStandard.Modulation()),
      ("PartialFFT", () -> JunaCore.JunaPartialFFT.Modulation()),
      ("joint_CZ_Receiver", () -> JunaCore.JunaReceiver6.Modulation()),
      ("Receiver 7", () -> JunaCore.JunaReceiver7.Modulation()),
      ("joint CWZ", () -> JunaCore.JunaJointCWZ.Modulation()),
  )
    @testset "$name" begin
      m = provider()
      nbits = Modulations.bitspersymbol(m)
      @test nbits > 0
      bits = Vector{Bool}(isodd.(1:nbits))
      waveform = Modulations.modulate(m, bits, FC, FS)
      @test waveform isa Vector{ComplexF64}
      @test length(waveform) == Modulations.signallength(m, nbits, FC, FS)
      metrics, cfo = Modulations.demodulate(m, nbits, waveform, FC, FS)
      @test metrics isa Vector{Float64}
      @test length(metrics) == nbits
      @test all(isfinite, metrics)
      @test (metrics .> 0) == bits   # payload-exact recovery
      @test cfo isa Float64
    end
  end

  @test Modulations.refinement_objective(JunaCore.JunaStandard.Modulation()) === :none
  @test Modulations.refinement_objective(JunaCore.JunaPartialFFT.Modulation()) === :pilot_band_ls
end

@testset "shared framing and acquisition across public receivers" begin
  for (name, factory) in (("Standard", JunaCore.JunaStandard.Modulation),
                          ("PartialFFT", JunaCore.JunaPartialFFT.Modulation),
                          ("joint_CZ_Receiver", JunaCore.JunaReceiver6.Modulation),
                          ("Receiver 7", JunaCore.JunaReceiver7.Modulation),
                          ("joint CWZ", JunaCore.JunaJointCWZ.Modulation))
    for (config, options, fc, fs) in (
        ("QPSK", (;), FC, FS),
        ("BPSK", (; bpc=1, ldpc_k=170, ldpc_n=680), FC, FS),
        ("shifted band", (; bw=0.4, dc0=1), 25_000.0, 9_600.0),
        ("LFM", (; sync=true), FC, FS),
        ("Rpchan", (; sync=true, sync_profile=:rpchan,
                      compatibility_profile=:rpchan,
                      rpchan_doppler_ppm=200.0, rpchan_doppler_steps=5), FC, FS),
    )
      @testset "$name / $config" begin
        m = factory(; options...)
        if config == "BPSK" && m.mode in (:receiver6, :receiver7, :joint_cwz)
          @test !isvalid(m, fc, fs)
          continue
        end
        @test isvalid(m, fc, fs)
        # More than two blocks with a partial final block exercises padding
        # and exact payload extraction after synchronization and LDPC decoding.
        nbits = 2 * Modulations.bitspersymbol(m) + 13
        bits = Bool[isodd(count_ones(23i + 11)) for i in 1:nbits]
        waveform = Modulations.modulate(m, bits, fc, fs)
        @test length(waveform) == Modulations.signallength(m, nbits, fc, fs)
        metrics, cfo = Modulations.demodulate(m, nbits, waveform, fc, fs)
        @test length(metrics) == nbits
        @test (metrics .> 0) == bits
        @test isfinite(cfo)
        @test Modulations.framepayloadbits(m, fs) ==
              Modulations.frameblockcount(m, fs) * Modulations.bitspersymbol(m)
      end
    end
    m = factory()
    Modulations.init(m, 25_000.0, 9_600.0)
    @test m.mode === factory().mode
    @test isvalid(m, 25_000.0, 9_600.0)
    @test m.dc0 == 1
    @test m.bw == 0.4
  end
end

@testset "public receiver boundary" begin
  Juna = JunaCore.Juna
  @test Juna.Modulation().mode === :standard
  @test Juna._PUBLIC_RECEIVER_MODES == (:standard, :pfft, :receiver6, :receiver7, :joint_cwz)
  for facade in (:JunaLite, :JunaFullyCoupled, :JunaTurboMAP,
      :JunaProfiledGradient, :JunaProfiledCzFrame, :JunaCrcProfiledCzFrame,
      :JunaCrcConditionedJointCwzFrame, :JunaFrameWideLDPC, :JunaFrameRLS)
    @test !isdefined(JunaCore, facade)
  end
  for constructor in (:LiteModulation, :AdaptiveLiteModulation, :FullModulation,
      :CoupledModulation, :FullyCoupledModulation, :TurboMAPModulation,
      :GuardedPhysicalModulation, :GradientGuardedModulation,
      :ProfiledGradientModulation, :ProfiledCzFrameModulation,
      :CrcProfiledCzFrameModulation, :CrcTurboCwzFrameModulation,
      :CrcConditionedCwzFrameModulation, :CrcConditionedJointCwzFrameModulation,
      :FrameWideLDPCModulation, :FrameRLSModulation)
    @test !isdefined(Juna, constructor)
  end
  for mode in (:lite, :adaptive_lite, :full, :coupled, :fully_coupled,
      :turbo_map, :guarded_physical, :gradient_guarded, :profiled_gradient,
      :profiled_cz, :frame_wide_ldpc, :crc_profiled_cz_frame, :frame_rls,
      :robust, :unknown)
    m = Juna.Modulation(; mode)
    @test !isvalid(m, FC, FS)
    @test_throws ArgumentError Juna.receiver_profile(m)
    @test_throws ArgumentError Modulations.init(m, FC, FS)
    @test_throws ArgumentError Modulations.refinement_objective(m)
    @test_throws ArgumentError Modulations.modulate(m, [true], FC, FS)
    @test_throws ArgumentError Modulations.demodulate(m, 1, ComplexF64[], FC, FS)
    @test_throws ArgumentError Juna.demodulate_methods(m, 1, ComplexF64[], FC, FS)
  end
end

@testset "all receivers preserve the transmitter and public input validation" begin
  factories = (JunaCore.JunaStandard.Modulation,
               JunaCore.JunaPartialFFT.Modulation,
               JunaCore.JunaReceiver6.Modulation,
               JunaCore.JunaReceiver7.Modulation,
               JunaCore.JunaJointCWZ.Modulation)
  for options in ((;), (; bpc=1, ldpc_k=170, ldpc_n=680))
    reference = first(factories)(; options...)
    nbits = Modulations.bitspersymbol(reference) + 13
    bits = Bool[isodd(count_ones(23i + 11)) for i in 1:nbits]
    expected = Modulations.modulate(reference, bits, FC, FS)
    for factory in factories
      m = factory(; options...)
      if m.bpc == 1 && m.mode in (:receiver6, :receiver7, :joint_cwz)
        @test !isvalid(m, FC, FS)
        continue
      end
      @test Modulations.bitspersymbol(m) == Modulations.bitspersymbol(reference)
      @test Modulations.modulate(m, bits, FC, FS) == expected
      @test Modulations.signallength(m, nbits, FC, FS) == length(expected)
      @test_throws ArgumentError Modulations.demodulate(m, 0, expected, FC, FS)
      @test_throws ArgumentError Modulations.demodulate(m, nbits, expected[1:end-1], FC, FS)
      bad = copy(expected); bad[1] = NaN
      @test_throws ArgumentError Modulations.demodulate(m, nbits, bad, FC, FS)
      @test_throws ArgumentError Modulations.modulate(m, bits, FC+100, FS)
    end
  end
end
