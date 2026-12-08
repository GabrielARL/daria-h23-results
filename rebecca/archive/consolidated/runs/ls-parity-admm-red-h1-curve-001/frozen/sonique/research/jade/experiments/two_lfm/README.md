# Two-LFM front end

This directory contains the two-LFM acquisition and replay helpers used by the
current Red-channel reports and tests.

- `frontend.jl` estimates timing, time scale and carrier offset from the two
  chirps.
- `run.jl` applies the front end to measured Red captures.
- `configs/` stores the waveform settings shared by the current reports.

The paper comparison uses Standard OFDM+FEC, Partial FFT+FEC, JADE and JADE-P.
The active two-LFM runner uses the canonical receiver identifiers `standard`,
`partial_fft` and `jade`. The separate Red12 runner accepts `jade_p` when a new
schema-v2 plan selects JADE-P; no current full plan is checked in.

`run.jl` normally evaluates Standard OFDM+FEC, Partial FFT+FEC and JADE.
For baseline-only fills, use `--receivers=standard,partial_fft` so the replay
computes only the two baseline rows. The historical baseline plans and their
support programs remain under `experiments/v7_baselines/`.
