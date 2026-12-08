# Pilot-temporal candidate validation

Candidate `R3-LS-EV-PILOT-TEMPORAL-MAJOR-RED-H1-001` passed its independent
implementation suite on 2026-12-01. This is an implementation-correctness
result only; the authenticated anchor and performance gates are reported in
their run artifacts.

## Frozen identities

- Candidate source: `least_squares_pilot_temporal_parity_admm.jl`
  - SHA-256: `d4740617612e63c1cfcb6953058fbbb0ddd67624bec73d1d187c45667e6613c8`
- Immediate parent source: `../majorized/least_squares_majorized_parity_admm.jl`
  - SHA-256: `826ef45615941323aecf199fcb7c70711bdb494a66c0c4bcdb02b77bc0c26c3c`
- Independent test: `test_pilot_temporal.jl`
  - SHA-256: `09a774a0ac12ced20be5a5e0b24bfb585f03d95a0a090d67a33dab11aa14fb69`
- Captured-summary transcription: `test_pilot_temporal.captured_stdout.txt`
  - SHA-256: `9c95e5e88f5633c131d50692ed27bb94233c3776f5dd8d74d4d34e0a872babe0`
  - This file was copied verbatim from the two captured terminal-output chunks
    after the successful run; it is not direct process-redirection output.

## Command and result

```bash
JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 \
/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia \
  --project=/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/rebecca-fast-full-red-h1-curve-001-a3/frozen/environment \
  --startup-file=no --history-file=no \
  work/daria-minimal-search-20261201/pilot_temporal/test_pilot_temporal.jl
```

The process exited successfully with 226/226 checks passing. The tool-observed
wall time was 47.716 seconds. The count comprises the complete 143-check parent
suite plus 83 new checks:

- 1 zero-temporal default/regression check;
- 14 pilot-only prior-derivation checks;
- 16 independent dense coupled-channel checks;
- 4 complex finite-difference checks of the temporal term;
- 30 checks that the temporal term is constant in the unchanged bit block;
- 18 deterministic active-temporal solve checks.

## Audited boundary

Relative to the immediate parent, the active configuration adds only the
pilot-derived temporal channel term and its exact coupled channel solve.
`temporal_weight=1` is the registered setting; `temporal_weight=0` is accepted
only for parent regression. Arbitrary temporal strengths are rejected. The
candidate uses unit observation weights, infinite pseudo-Huber scale, zero
frequency smoothness, and no replay-noise metadata. The parent majorizer and
bit-update bodies remain unchanged.

The generic profile and campaign harnesses remain compatible: configuration
fields are discovered and verified dynamically, the added complex pilot gains
are stored only in Julia-serialized trace artifacts, and TOML receipts retain
scalar status, timing, configuration, and artifact hashes. The campaign CLI
and manifest must explicitly supply `temporal_weight=1`.
