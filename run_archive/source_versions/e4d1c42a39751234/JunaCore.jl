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

module JunaPartialFFT
  # Paper baseline: pilot-trained per-band partial-FFT combining + FEC (the
  # pure partial column of demodulate_methods, no standard fallback, no
  # refinement).
  export Modulation
  const Modulation = getfield(parentmodule(@__MODULE__), :Juna).PartialFFTModulation
end

module JunaReceiver3
  export Modulation
  const Modulation = getfield(parentmodule(@__MODULE__), :Juna).Receiver3Modulation
end

module JunaReceiver4
  export Modulation
  const Modulation = getfield(parentmodule(@__MODULE__), :Juna).Receiver4Modulation
end

module JunaReceiver5
  export Modulation
  const Modulation = getfield(parentmodule(@__MODULE__), :Juna).Receiver5Modulation
end

module JunaReceiver6
  export Modulation
  const Modulation = getfield(parentmodule(@__MODULE__), :Juna).Receiver6Modulation
end

module JunaReceiver7
  export Modulation
  const Modulation = getfield(parentmodule(@__MODULE__), :Juna).Receiver7Modulation
end

end # module JunaCore
