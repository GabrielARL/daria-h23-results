# Paired Standard-OFDM feedback anchor.

`CTRL-OFDM-BP-CE-001-R2` sends byte-identical replayed samples to three arms.
They are Standard BP8, Standard BP32, and Standard OFDM+FEC with decoder
feedback. The feedback arm permits three channel updates and eight BP
iterations per decoder call.

This runner is frozen to Red 1, hydrophone 2, N=1024, rate 1/4, 5 percent pilots,
all 47 frame positions, and a nominal 16 dB sample SNR. The nominal ratio uses
the replayed-signal sample power and the target added-AWGN sample power. Each
finite random noise draw is scaled to this target without normalizing its
realized power. Across the 47 frames, the realized sample SNR ranges from
15.81670548283107 to 16.13174169565234 dB, with mean 16.000498414094206 dB. It
is not Eb/N0.
`noise_sha256` hashes those scaled noise samples, not the normalized random draw.

Resolve `Project.toml` outside the repository against this worktree's
`JunaCore`. Use Julia 1.12.6 with one thread.

Run these commands.

```bash
mkdir -p /absolute/ofdm-bp-feedback-environment
cp experiments/ofdm_bp_feedback/Project.toml \
  /absolute/ofdm-bp-feedback-environment/Project.toml
julia --startup-file=no --project=/absolute/ofdm-bp-feedback-environment \
  -e 'using Pkg; Pkg.develop(path=abspath("JunaCore")); Pkg.instantiate()'

JULIA_NUM_THREADS=1 julia --startup-file=no --threads=1 \
  --project=/absolute/ofdm-bp-feedback-environment \
  experiments/ofdm_bp_feedback/run.jl \
  experiments/two_lfm/configs/n1024-p05.toml \
  /absolute/red-data /absolute/external-output 1 2 \
  --frames=1:47 --snrs=16 \
  --receivers=standard,standard_bp32,ofdm_bp_feedback \
  --baseline-frames=/absolute/authenticated-n1024-p05-red1-h2-frames.csv
```

The three fresh arms share one payload, replay, scaled-noise, received, and
corrected-sample context, and their six recorded hashes must agree exactly.
The replayed reference power must also remain within two binary64 units in the
last place of the historical value on every frame.
Historical Windows waveform hashes and the historical Standard result of 643
payload-bit errors and 28 exact frames are retained as cross-platform
diagnostics. They are not comparison arms or pass gates. `paired.csv` retains
guarded, terminal-raw, and round-zero payload
diagnostics, decoder budgets, syndrome, decoder validity, fixed-known-coordinate
validity, CRC validity, and strict acceptance. Large per-bit round arrays are
replaced in JSON traces by their shape, element type, and SHA-256 digest.

`comparison.json` contains a frozen benefit gate. The guarded output must have
fewer total errors than both controls, at least as many exact frames as both,
and at least one strictly accepted later round. Gate failure is a valid terminal
scientific result, not a package-validation failure. Validation separately
requires at least one measured update with positive channel and LLR changes, so
the feedback mechanism must actually execute.

Do not rerun the nominal 16 dB anchor in a later SNR extension. If this anchor
passes its benefit gate, a separate extension runner must import the
authenticated anchor rows and run only the remaining 15 nominal SNR values. No
extension is launched by this runner.
