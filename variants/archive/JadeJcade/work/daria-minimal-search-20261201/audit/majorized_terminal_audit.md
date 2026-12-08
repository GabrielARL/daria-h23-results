# Majorized anchor terminal artifact audit

Date: 2026-12-01

Attempt: `R3-LS-EV-SCALED-ANCHOR-MAJOR-RED-H1-001`

Execution root:
`/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-ls-ev-scaled-anchor-major-red-h1-001/execution-001/anchor`

Scope: independent read-only inspection of the completed execution. No
receiver was rerun and no candidate, harness, result, or campaign artifact was
changed.

## Audit conclusion

The execution is an intact, deterministic **full-50-update scientific
rejection**. Both repeats completed and certified every registered bit and
channel block. They returned exactly the same continuous state, hard word,
payload, and scientific update trace, but both ended with 7 payload errors,
syndrome weight 188, and invalid CRC. The authenticated old-DARIA row has 1
payload error and syndrome weight 0. The recorded `complete_rejected` status,
`screen_eligible=false`, and no campaign authorization are therefore correct.

This endpoint is not a partial numerical result. In particular, it differs
from the earlier EV anchor, which stopped after 29 complete updates and a
failed 30th bit-block attempt. Here the trace records 50 attempted, 50
completed, and 50 numerically passed updates in each repeat. The terminal
channel, posterior, word, syndrome, and error count all belong to the same
complete update-50 state.

## Integrity and identity

All declared hashes matched the current files:

| Hash map | Entries | Mismatches |
|---|---:|---:|
| Top-level completion | 18 | 0 |
| Case receipt | 16 | 0 |
| Repeat 1 completion | 6 | 0 |
| Repeat 2 completion | 6 | 0 |

The receipt SHA-256 is
`3c3d33673e3a80085079c7ac1e91108311d25a6f2438e2de85312f371e827b02`
and matches the top-level completion record. The current source files match
the manifest:

| Source | SHA-256 |
|---|---|
| Candidate | `826ef45615941323aecf199fcb7c70711bdb494a66c0c4bcdb02b77bc0c26c3c` |
| Adapter | `afb982566c93f000362b6d0bdde2ae9c62031ce0bf7807f3099e251e857cd687` |
| Cases | `8fa17194c5423e827858d726ebd7ad79f93003fb1c74dd4c612ca24955221469` |
| Runner | `d05235eff61d8d3d4c5d563053a0ebe6fc3bb4279c25001bd720002d85f0137a` |

The retained old-DARIA `frames.csv` matches its recorded SHA-256
`6799d4f8fe124d922640c908fccf5bebda2e1626feb8a6948bacce4549068850`.
The canonical case-row hash independently reproduces
`30838ce83dac6d2f11c2d6acc0bdcef1a2d729bfc39ad5d278315273d0350dd5`.
The candidate input and old row agree exactly on the payload, transmitted,
replayed, noise, received, corrected, and capture hashes.

## Complete numerical protocol

For each repeat, all 50 updates satisfy:

- `completed=true` and `numerical_status=:passed`;
- exactly one simultaneous Gershgorin-majorized bit update, with zero cyclic
  sweeps;
- surrogate descent, actual-under-surrogate majorization, and actual bit
  objective descent;
- exact-channel stationarity and channel-objective nonincrease;
- a completed parity projection and persistent-dual update;
- finite stored objectives, residuals, consensus diagnostics, and terminal
  state.

The largest signed certificate margins after subtracting their allowed
tolerances were strictly negative in both repeats:

```text
surrogate-after minus before       -25.795788279734527
actual-after minus surrogate        -3.358945099472608e-7
actual-after minus before          -30.633814448796304
```

Projected bit KKT is diagnostic only, as preregistered. Exactly 1 of 50
updates met `1e-8`; the remaining 49 still completed because every trace has
`conditional_bit_minimization=false` and `bit_kkt_gate=false`. Final projected
residuals range from `2.020605904817785e-14` to `0.8825239863626643`; update
50 ends at `0.6490031549637283`. This is expected operator behavior, not a
hidden numerical failure.

No decoder, BP, min-sum, derivative-decoder, or fallback path was called.

## Exact repeat determinism

After deserialization, the repeats are exactly equal in:

- all 50 scientific update records;
- the full posterior vector and terminal channel array;
- payload and hard-word bit vectors;
- initialization identity and selected acquisition candidate;
- final status, syndrome, fixed-bit validity, and CRC.

The posterior and terminal-channel files are also byte-identical, with hashes
`0f1923863744fa50d08d3632a66dc973c1e1709a12aa5d4102d4127396bbd916`
and
`0a13e098ba7da8a62b72e6d89efda434d7f93023cb5826d448ff7edbfee79ea4`.
The serialized payload, hard-word, and whole-trace files have repeat-specific
artifact hashes even though their deserialized scientific contents are equal;
the whole trace legitimately contains different timing and allocation fields.

## Scientific result and claim boundary

```text
                         Candidate repeats       Authenticated old DARIA
complete updates         50, 50                  50
payload errors           7, 7                    1
syndrome weight          188, 188                0
CRC valid                false, false            false
known bits valid         true, true              true
```

The warmed solver time was `0.942844689 s`; the warmed outer allocation was
`53,157,936` bytes. Resource checks passed, but they do not override the
accuracy rejection.

This run establishes that the majorized operator removes the previous
finite-sweep/KKT stoppage and produces a reproducible full endpoint. It does
not recover old-DARIA accuracy on the authenticated anchor and does not
authorize a screen or campaign. Any successor remains subject to a separate
preregistered causal change.
