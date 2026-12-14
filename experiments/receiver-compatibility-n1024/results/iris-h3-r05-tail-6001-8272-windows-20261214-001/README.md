# IRIS H3 rate 1/2: tail complete through case 8272

N=1024. The separate 6001–8272 assignment completed all 2,272 cases with exit code 0. The earlier 1–6000 execution remains unchanged. After completion, the native controller reauthenticated all 8,272 lossless state/receipt/marker triples, both source closures, completion records, summary hashes and receipt-derived totals under exclusive locks.

The two preflight states are unchanged. Both p05 and p15 native full raw/BP exact-equivalence gates passed. Every case records verified lossless readback before payload scoring; legacy likelihood, native strict stopping and at most four BP calls of eight iterations were preserved. All rejected outcomes remain in the denominator.

| Scope | Cases | Payload errors | Payload bits | Strict successes | False accepts |
|---|---:|---:|---:|---:|---:|
| Preserved 1–6000 | 6000 | 5470012 | 28226080 | 9 | 0 |
| Tail 6001–8272 | 2272 | 980322 | 8091008 | 738 | 0 |
| Combined available prefix | 8272 | 6450334 | 36317088 | 747 | 0 |

These ranges contain different pilot/capture/SNR mixtures; their aggregate error counts are not a matched performance comparison. Per-case CSVs and original tail receipts are included.

Full compressed states (17,949,316,639 bytes across both runs) remain locally preserved; the audits contain every state SHA-256, byte count, receipt hash and marker hash. This publication includes all 2,272 original tail receipts and completion markers, both native summaries, completion proofs, registration and verification helpers.

Coverage is 8,272/9,024, not a complete population. Cases 8273–9024 remain pending independent p15/Red4 reference records and a separate canonical input delivery. The user confirmed no archive is known. No expected hashes were synthesized and no receiver job was created for the missing 752 cases.
