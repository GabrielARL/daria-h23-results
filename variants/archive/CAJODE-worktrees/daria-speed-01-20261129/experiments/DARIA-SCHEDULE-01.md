# Experiment card: DARIA-SCHEDULE-01

attempt ID: `DARIA-SCHEDULE-01`

approval: Reopened by Gabriel on 2026-11-29 as the aggressive Fast-Full lesson
for DARIA. `DARIA-SPEED-01` remains the approved implementation composition.

classification: Solver-schedule experiment for the same DARIA Route-3
objective and state. It is not an implementation-only equivalence claim and is
not a new receiver or objective. Fast-Full is cadence precedent only: DARIA
retains parity-polytope copies and ADMM scaled duals rather than normalized
min-sum edge messages.

mechanism fingerprint: Full banded `C`, relaxed `b`, one check-local parity-
polytope copy `z` and persistent scaled dual `phi` per Tanner-graph edge,
unchanged pseudo-Huber expected-residual fit, channel regularizers and temporal
prior, binary penalty, and ADMM consensus. Initialize once; solve `C`, perform
`k1` robust-weighted majorized `b` steps followed by exact `(z, phi)` updates
with `C` frozen, solve `C` again, then perform `k2` identical code-side steps.
CRC, syndrome, and fixed-coordinate checks occur only after complete code-side
steps. No external decoder is permitted.

protocol fingerprint: Pair the candidate with the retained SPEED-S3 paper-fill
baseline, which uses the SPEED-S2 block implementation under the S3 10/50
update ceiling. For every pair, require matching payload, transmitted, replayed,
noise, received, and corrected SHA-256 identities. Preserve the total code-side
update budget: `k1=floor(K/2)` and `k2=K-k1`; therefore use `25+25` when `K=50`,
and `5+5` only for the separately registered low-SNR `K=10` policy. Use one
Julia, BLAS, FFTW, and OMP thread. Record bit errors, syndrome, CRC,
fixed-coordinate validity, receiver and strict acceptance, numerical
status/reason, attempted and completed code-side steps, termination reason,
channel-solve count, external-decoder calls, elapsed time, and all input hashes.

closest retained attempts:

- `R3-PARITY-ADMM-TEMPORAL-SPEED-S2-001`, whose frozen schedule performs
  `b -> C -> (z, phi)` once per update;
- `R3-PARITY-ADMM-TEMPORAL-SPEED-S3-001`, which changes only the 10/50 update
  ceiling and is not this schedule; and
- `FIX-FAST-FULLC-01`, the Route-2 two-channel-refresh cadence analogue with a
  different code-side mechanism.

only causal difference: Change the channel-refresh cadence from one exact
channel solve per code-side step to two scheduled exact channel solves: one
before the first code phase and one at its midpoint. Early strict acceptance in
the first phase may stop the solve before the midpoint refresh. The objective,
state, initialization, total registered number of code-side steps, mathematical
blocks, tolerances, and acceptance oracle remain unchanged. The S4 and S5
implementation substitutions were separately prevalidated against SPEED-S2 at
zero tolerance, so their block outputs do not add a scientific variable. There
is no final unregistered channel solve after the second code phase.

preregistered anchor: `n2048-p075`, Red capture 1, hydrophone 1, frame 2 at
18 dB. The retained SPEED-S3 paper-fill result has zero payload errors, zero
syndrome, strict acceptance, and first acceptance at update 36. Candidate
`K=50` uses `k1=k2=25` and is allowed to stop early only after a complete
code-side step.

canary gates:

1. All payload, transmitted, replayed, noise, received, and corrected hashes
   match the authenticated baseline packet.
2. Numerical status passes, known bits are valid, and external decoder, BP,
   and min-sum calls are zero.
3. Candidate bit errors and syndrome do not exceed the paired baseline; CRC,
   receiver acceptance, and strict acceptance do not regress.
4. At most two channel blocks run. Both run when the solve reaches its midpoint;
   one runs when strict acceptance stops the first phase; `k1+k2` never exceeds
   the registered code-side budget.

expansion gate: Only if the anchor passes, run the 0 dB negative and 30 dB
early-accept controls, then the separately labeled 752-case
`n2048-p05-red1-h1` paired curve. At every SNR, aggregate candidate bit errors
must not exceed baseline and strict-accepted frames must not decrease. Zero
numerical failures and complete identity/hash agreement are mandatory.

artifact rule: Never overwrite the retained 45,120-case paper inputs/results,
the 16,544 authenticated cases in paper-fill attempt 005, or any prior run.
Every candidate run must refuse an existing output directory and write to a
new `daria-schedule-01` attempt. Until the full paired gate passes, label the
candidate BER separately and do not replace or reinterpret existing DARIA BER.

stop rule: Stop immediately after any anchor or per-SNR expansion regression.
Preserve the failed candidate evidence, retain all existing BER results
unchanged, and do not launch further cases or promote the schedule.

## Executed result

The focused schedule suite passed 25 of 25 checks under bounds checking. It
locks the `25+25` and `5+5` splits, rejects a mismatched total budget, verifies
the `C/code/C/code` event order and two completed channel blocks at budget
exhaustion, and verifies that early strict acceptance stops before the midpoint
with one completed channel block. Test SHA-256 is
`bf9cb06d3b4a138ba69050634718d94106e1ef8ac78c4eb987deea5a79d70926`.

The authenticated three-case canary passed. The 18 dB anchor retained zero
payload errors, zero syndrome, and strict acceptance while reducing completed
channel blocks from 36 to 2. The 30 dB early-accept control retained zero
payload errors and strict acceptance and stopped before the midpoint refresh,
so it ran one channel block. The 0 dB control changed 660 payload errors to 659
with the same failed strict-acceptance outcome.

The paired curve was then expanded into a fresh output directory. The monitor
stopped it after the preregistered per-SNR BER gate failed. The durable partial
artifact contains 155 of 752 paired cases: complete 47-frame groups at 0, 2,
and 4 dB, followed by 14 frames at 6 dB. Complete-group results are:

| SNR | retained SPEED-S3 errors | candidate errors | difference | strict accepted |
|---:|---:|---:|---:|---:|
| 0 dB | 29,741 | 29,710 | -31 | 0 to 0 |
| 2 dB | 21,832 | 21,842 | +10 | 0 to 0 |
| 4 dB | 6,362 | 7,479 | +1,117 | 0 to 0 |

The 2 dB group is already a gate failure; the 4 dB group independently confirms
that freezing `C` for long code-side phases does not retain this DARIA BER
curve. The incomplete 6 dB subset is preserved as diagnostic evidence only and
is not a per-SNR gate result. `DARIA-SCHEDULE-01` is therefore rejected for
promotion. It must not replace or reinterpret the retained DARIA BER results.

In the stored trace schema, `channel_blocks_run` counts completed channel
blocks. The successful-early-stop reason `all_scheduled_blocks_passed` means
that every block actually executed before acceptance passed; it does not imply
that the unneeded midpoint channel block ran.

Evidence:

- canary: `/home/gabiel/Documents/GitHub/JadeJcade-runs/daria-schedule-01/canary-001`;
- stopped paired expansion: `/home/gabiel/Documents/GitHub/JadeJcade-runs/daria-schedule-01/n2048-p05-red1-h1/attempt-002`;
- retained paired baseline: `/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-cajode-paper-fill-001/attempt-005/jobs/n2048-p05-red1-h1`.

Pinned SHA-256 values:

- candidate source: `5c59f67116579498d5a558bd88d414a71d98ab2ef166d33bc5d2fa5c0ab99971`;
- canary `evidence.json`: `6737fdd07fd5e820e39cc5c10508c0c82aaa1982474e40e1d5d800a6555a15ec`;
- canary `completion.json`: `603b67fc52eb17ef848d073f539e616078d34fd709ac2a2f3a333cbb2b30273e`;
- stopped expansion `failure.json`: `93c6d7fe5800036796e0573363758618486873c2f40ff9ca274457f059de2646`;
- stopped expansion `completion.json`: `de9dd58a0f35e7b5bafb7bc1aa7f8365ad29a161bb938b71e52592731a96dd98`.

