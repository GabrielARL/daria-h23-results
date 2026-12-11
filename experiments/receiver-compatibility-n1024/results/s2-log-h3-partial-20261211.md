# DARIA H3 partial results

Offline H3 hydrophone-3 receipt snapshot from the running campaign. This report records 297 completed cases out of 9,024 at the snapshot time; it is not a final BER result.

| Field | Value |
| --- | ---: |
| Completed cases in this snapshot | 297 |
| Campaign progress marker | 297 / 9,024 |
| Current case | p025-snr12-red1-h3-f16 |
| Total payload errors | 65118 |
| CRC-valid cases | 42 / 297 |
| Mean payload errors/case | 219.25 |
| Mean complete-decode time (s) | 1.005 |
| Snapshot updated (UTC) | 2026-12-11T13:29:57.293 |
| Source commit used locally | 4306aedf00411711f4ca651c4e34071bb1176308 |

## Per-SNR summary

| SNR (dB) | Cases | Payload errors | CRC-valid | Mean decode (s) |
| ---: | ---: | ---: | ---: | ---: |
| 0.0 | 47 | 29725 | 0 | 1.1473 |
| 2.0 | 47 | 20175 | 0 | 0.9415 |
| 4.0 | 47 | 10373 | 0 | 1.0285 |
| 6.0 | 47 | 3583 | 0 | 0.9141 |
| 8.0 | 47 | 992 | 7 | 0.9435 |
| 10.0 | 47 | 255 | 24 | 1.0481 |
| 12.0 | 15 | 15 | 11 | 1.0276 |

The large Julia state files and packaged source snapshot remain local and are intentionally excluded from this compact publication. The live campaign continues independently; a later completion report should supersede this snapshot.
