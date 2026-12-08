module JunaCore

include(joinpath(@__DIR__, "Modulations.jl"))
include(joinpath(@__DIR__, "LDPC.jl"))
include(joinpath(@__DIR__, "FixedPathChannel.jl"))
include(joinpath(@__DIR__, "Juna.jl"))

module JunaStandard
  # Paper baseline: one-tap pilot-interpolated equalization + FEC, no refinement.
  export Modulation
  const Modulation = getfield(parentmodule(@__MODULE__), :Juna).StandardModulation
end

module StandardOFDM
  export Modulation
  const Modulation = getfield(parentmodule(@__MODULE__), :Juna).StandardModulation
end

module JunaPartialFFT
  # Paper baseline: pilot-trained per-band partial-FFT combining + FEC (the
  # pure partial column of demodulate_methods, no standard fallback, no
  # refinement).
  export Modulation
  const Modulation = getfield(parentmodule(@__MODULE__), :Juna).PartialFFTModulation
end

module PartialFFT
  export Modulation
  const Modulation = getfield(parentmodule(@__MODULE__), :Juna)._CanonicalPartialFFTModulation
end

module JunaReceiver6
  export Modulation
  const Modulation = getfield(parentmodule(@__MODULE__), :Juna).Receiver6Modulation
end

module JunaReceiver7
  export Modulation
  const Modulation = getfield(parentmodule(@__MODULE__), :Juna).Receiver7Modulation
end

module Receiver7
  export Modulation
  const Modulation = getfield(parentmodule(@__MODULE__), :Juna).Receiver7Modulation
end

module JunaJointCWZ
  export Modulation
  const Modulation = getfield(parentmodule(@__MODULE__), :Juna).JointCWZModulation
end

module JADE
  export Modulation
  const Modulation = getfield(parentmodule(@__MODULE__), :Juna).JADEModulation
end

module JADEP
  export Modulation
  const Modulation = getfield(parentmodule(@__MODULE__), :Juna).JADEPModulation
end

const JADEModulation = Juna.JADEModulation
const JADEPModulation = Juna.JADEPModulation
const legacy_receiver_trace = Juna.legacy_receiver_trace

end # module JunaCore
