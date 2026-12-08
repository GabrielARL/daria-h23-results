# Two-LFM front end

This directory contains the two-LFM acquisition and replay helpers used by the
current Red-channel reports and tests.

- `frontend.jl` estimates timing, time scale and carrier offset from the two
  chirps.
- `run.jl` applies the front end to measured Red captures.
- `configs/` stores the waveform settings shared by the current reports.

The current public comparison uses Standard OFDM + FEC, Partial FFT + FEC and
`joint CZ`. Clean baseline rows for the V7 reports are stored in
`experiments/v7_baselines/`.

`run.jl` normally evaluates all retained receivers. For baseline-only fills, use
`--receivers=standard,partial_fft` so the replay computes only Standard OFDM +
FEC and Partial FFT + FEC rows.
