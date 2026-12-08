# Full-campaign result (execution 002)

Written 2026-12-02 after the controller's terminal aggregation. Attempt
`R3-PILOT-TEMPORAL-ROBUST-FREQUENCY-INACTIVE-NOISE-MAJOR-RED-H1-001`, source
`9930455301136f8bd4f6f9125698248f07bb909daaed2b89281ee086629821d2`.

## Outcome

The campaign finished at 16:38:12 +08 with terminal state `complete_failed`.
All 9,024 cases and 48 chunks are authenticated, every case returned
`decoded_usable`, and the aggregator reports no invalid, missing, ineligible
or identity-failing case. The registered full gate fails on one cell.

| Registered rule | Candidate | Old DARIA | Result |
|---|---|---|---|
| All cases authenticated and eligible | 9,024 of 9,024 | | pass |
| Total payload errors not above the old DARIA | 838,840 | 857,567 | pass |
| Strict successes not below the old DARIA | 4,156 | 4,070 | pass |
| The 56 zero-error cells stay zero | 56 of 56 | | pass |
| Every cell `100*candidate <= 105*old` | 191 of 192 | | **fail** |

The failing cell is 15 percent pilots, Red 2, 4 dB: 77 payload errors against
72, limit 75. Fifteen of its 47 frames differ from the old DARIA by one or two
bits each, ten upward and five downward.

Diagnostics that are not gates: payload BER 0.05250 against 0.05367 over
15,978,496 bits; fewer errors than the old DARIA in 109 cells, more in 18,
equal in 65; 113 frames gained strict success and 27 lost it.

## Verdict under the card

A failed accuracy gate is a primary failure. The candidate is closed under
this ID: no rerun, extra update, estimator variant, coefficient change or
relaxed gate. The per-cell rule is not reinterpreted here. Whether a different
acceptance rule should apply to this receiver is Gabriel's decision and would
be a new registration.

## Execution history

One campaign root, one frozen source and harness throughout
(`campaign-exec-002`, manifest
`20df88f112ee488910c67303e5e517c29fe5741073b0ea02ae4477b359b6401c`). The run
was interrupted and resumed with the controller's own `resume`; cases already
on disk were re-authenticated, not recomputed.

- 2026-12-01 19:35:20 launched.
- 2026-12-02 06:31 to 08:26 the laptop was suspended (lid closed). The case in
  progress finished normally (solver time 8.6 s on the monotonic clock).
- 09:15:03 `systemd-oomd` killed the VS Code scope, which contained the
  controller and its worker, in chunk `ordinal-5641-5828`.
- 09:53:40 resumed by another session as a user service.
- 14:08:01 stopped at Gabriel's instruction ("pause campaign"), state
  `stopped_resumable`, 7,708 cases authenticated.
- 14:15:46 resumed by the other session; finished 16:38:12.

## Independent check

The totals, the strict-success counts, the 56 zero cells and the single
failing cell were recomputed from the 9,024 `result.toml` files and the four
old-DARIA `frames.csv` files with a separate script. They agree with
`aggregation/final/summary.json` and `cells.csv`.

Aggregation SHA-256:

```text
summary.json     18815da6b507dc0bd4bc97c6201f313912c95bfa68841447263af042ea352822
cells.csv        00b311a94b857f06d4885a6afd806e7a12939173174019cec833aba457a50430
frames.csv       b87608d1c5d933a4936b7ef68160c02085b652f8856711943c8d1bd65e7ed800
diagnostics.json 5dd199a0e2f2994546b7ce6372dc619b29f39436c1401fa0fbf4ddcdc604dba3
completion.json  3b47e38de49805f2804f4a265b2a95b8b21430eac50de9109427d3a7e4b7e00d
```
