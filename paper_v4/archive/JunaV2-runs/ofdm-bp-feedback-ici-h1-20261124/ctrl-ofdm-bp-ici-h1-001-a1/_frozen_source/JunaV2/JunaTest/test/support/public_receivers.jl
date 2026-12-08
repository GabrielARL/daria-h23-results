# Shared descriptors for cross-cutting public-boundary tests.
#
# Stage-specific suites should keep their purpose-built fixtures. Tests that
# claim to cover every public receiver must iterate this catalog so a new mode
# cannot silently join only some of the interface harness.

const PUBLIC_RECEIVER_DESCRIPTORS = (
    (name = "Standard OFDM", key = :standard, mode = :standard,
     profile = :standard, factory = JunaCore.Juna.StandardModulation,
     supports_bpsk = true, supports_lfm = true, supports_shifted_band = true,
     supports_synthetic_uwa = true),
    (name = "Partial-FFT", key = :pfft, mode = :pfft,
     profile = :pfft, factory = JunaCore.Juna.PartialFFTModulation,
     supports_bpsk = true, supports_lfm = true, supports_shifted_band = true,
     supports_synthetic_uwa = true),
    (name = "joint_CZ_Receiver", key = :receiver6, mode = :receiver6,
     profile = :receiver6, factory = JunaCore.Juna.Receiver6Modulation,
     supports_bpsk = false, supports_lfm = true, supports_shifted_band = true,
     supports_synthetic_uwa = true),
    (name = "Receiver 7", key = :receiver7, mode = :receiver7,
     profile = :receiver7, factory = JunaCore.Juna.Receiver7Modulation,
     supports_bpsk = false, supports_lfm = true, supports_shifted_band = true,
     supports_synthetic_uwa = true),
    (name = "joint CWZ", key = :joint_cwz, mode = :joint_cwz,
     profile = :joint_cwz, factory = JunaCore.Juna.JointCWZModulation,
     supports_bpsk = false, supports_lfm = true, supports_shifted_band = true,
     supports_synthetic_uwa = true),
)

public_receiver_descriptors() = PUBLIC_RECEIVER_DESCRIPTORS
public_receiver(descriptor; kwargs...) = descriptor.factory(; kwargs...)

function assert_public_receiver_catalog()
    runtime_modes = JunaCore.Juna._PUBLIC_RECEIVER_MODES
    descriptor_modes = Tuple(descriptor.mode for descriptor in
                                public_receiver_descriptors())

    @test length(unique(descriptor_modes)) == length(descriptor_modes)
    @test descriptor_modes == runtime_modes
    for descriptor in public_receiver_descriptors()
        receiver = public_receiver(descriptor)
        @test receiver.mode === descriptor.mode
        @test JunaCore.Juna.receiver_profile(receiver) === descriptor.profile
        @test (Int(receiver.bpc) == 1 && descriptor.supports_bpsk) ||
              Int(receiver.bpc) == 2
    end
end
