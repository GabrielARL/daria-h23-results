# CTRL-OFDM-BP-CE-001-R2 result

Status: complete terminal anchor. The benefit gate failed, so this attempt does not authorize an SNR extension.

## Matched comparison

The experiment used all 47 Red-1, hydrophone-2 frames at a nominal 16 dB sample SNR. The finite random draws gave realized sample SNR values from 15.81670548283107 to 16.13174169565234 dB, with mean 16.000498414094206 dB. Each arm decoded the same 95,128 payload bits from the same corrected samples.

| Output | Payload errors | Payload BER | Exact frames | Strict frames | Decoder calls | Actual decoder iterations |
|---|---:|---:|---:|---:|---:|---:|
| Standard BP8 | 643 | 0.00675931 | 28 | 20 | 47 | 315 |
| Standard BP32 | 38 | 0.000399462 | 28 | 20 | 47 | 844 |
| Feedback, guarded | 638 | 0.00670675 | 33 | 29 | 121 | 860 |
| Feedback, terminal raw diagnostic | 56 | 0.000588681 | 34 | 29 | 121 | 860 |

The guarded feedback output reduced the BP8 error count by 5, or 0.78 percent, and recovered five additional exact payloads. It did not beat the matched-budget BP32 control: it had 600 more errors, although it recovered five more exact payloads. The frozen benefit gate therefore failed.

The terminal raw feedback state reduced the BP8 error count by 587, or 91.3 percent. It had 18 more errors than BP32 and six more exact payloads. This raw state is diagnostic rather than the reportable receiver output: it can improve payload truth without satisfying all parity checks, fixed known coordinates, and the cyclic redundancy check. The guarded rule selected a later round on 9 frames and otherwise returned exact round 0.

## Mechanism and integrity evidence

All 74 executed feedback updates changed both the target-excluded channel response and the resulting channel information. The rerun Standard arm reproduced every historical per-frame error count and exact-frame flag, including the historical aggregate of 643 errors and 28 exact frames.

The archived Windows waveform hashes are not byte-portable to Linux. The fresh arms nevertheless share exact within-run hashes, every payload hash matches, and every replayed reference power is within two binary64 units in the last place of the historical value. The strengthened post-run validator passed 10,958 checks with no error. It issued one provenance warning because the archived manifest uses the older `sample SNR` label; the measured setting is nominal sample SNR as qualified above. `SHA256SUMS` covers 258 archived evidence files.

The complete evidence package is `/home/gabiel/Documents/GitHub/JunaV2-runs/ofdm-bp-feedback-20261123/anchor-red1-h2-p05-s16-r2`.
