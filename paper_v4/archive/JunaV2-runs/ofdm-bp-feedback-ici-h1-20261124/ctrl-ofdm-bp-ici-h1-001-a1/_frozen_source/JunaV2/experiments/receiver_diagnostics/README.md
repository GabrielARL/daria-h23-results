# Receiver diagnostic helpers

This directory now keeps only the portable helper code used by the registered
JunaTest diagnostics.

- `pfft.jl` checks the Partial FFT front end against independent ridge and
  held-out pilot calculations.
- `tracking.jl` checks CP timing, fractional CFO and time-scale diagnostics on
  synthetic frames.

Historical measured-result packages were retired during the public receiver
cleanup. Current measured comparisons live in `paper/n1024v7/`,
`paper/n2048v7/`, and `experiments/v7_baselines/`.
