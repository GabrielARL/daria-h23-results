# Exploratory TwoLFM noise-transfer audit

Status: **post-hoc exploratory calculation; not preregistered; not a receiver
candidate or performance result**.

This calculation was requested only after the registered inactive-bin
estimator had reported (R=0.4196549499191603). It therefore cannot serve as
blind confirmation. It checks whether the frozen, receiver-observable TwoLFM
acquisition parameters provide a physical explanation for the downward bias.

The calculation propagates unit-variance proper complex white noise through
the exact retained 32-tap normalized-Lanczos interpolation coordinates,
TwoLFM's unit-modulus carrier derotation, CP removal, and the ordinary 1024
point FFT. The registered receiver trace selected zero residual CFO. It does
not fit a coefficient to the observed FFT energies and does not use payload
truth or the realized injected-noise vector.

Command, from the JadeJcade repository root:

```sh
python3.11 work/daria-minimal-search-20261201/frequency_pilot_temporal/diagnostics/exploratory_lanczos_transfer/calculate_noise_transfer.py
```

Artifacts:

- `calculate_noise_transfer.py`: SHA-256
  `f3d6e3e286bf005197c5541912300d476c555dc1e83f4656a27c10189cde220b`
- `output.txt`: SHA-256
  `7e0a18ce519b808d4e03e2f2f5dfa3168306fbf2a2dbbf4ee2c6da47b5f35c82`
- The command output was verified byte-for-byte against `output.txt` with
  `cmp`.

Pinned evidence:

- LFM trace SHA-256:
  `fde39d6e6628acbba8a7f1a5dd90bf383399fc05fb21796b60af3f1464040200`
- Receiver trace SHA-256:
  `06bfa3f10336322691b583591788dba6a7dde8aa2adbe0052d195f3267630491`
- `frontend.jl` SHA-256:
  `8759b78cfdd6f8c60b0afb5d3c36eaaf6902fadf661f01dc82988787f0070a49`
- `tracking.jl` SHA-256:
  `40423742c02400d924d77e0a3adde41e3899bfa362ed486a155028b3cb751a01`
- `common.jl` SHA-256:
  `a0de5b17af781f6f46102c93c15d07201baf355cd9666930d29b14af1b33df75`
- `joint_cz_projected_gradient.jl` SHA-256:
  `8349fec77101292ef19d88f085358672bab8002bf9a3ca2f022a7f79875578ab`
- `run_worker.jl` SHA-256:
  `5e631e5a58001c40673da3453eb5055764775e9ab43f6a1a3c384fde83c6e80c`

The expected normalized gains averaged across the five symbols are
(1.000079) at DC and (0.353042, 0.352604, 0.353912) at the three
Nyquist-region inactive bins. Their pooled expected gain is (0.5149095).
The observed (0.419655) is 0.67 noise-only standard deviations below that
post-hoc expectation for this 20-bin sample.
