# Experiment card: DARIA-TERMINAL-C-ELISION-01

attempt ID: `DARIA-TERMINAL-C-ELISION-01`

approval: Requested by Gabriel on 2026-11-29 as an algorithm-level DARIA
speed optimization that must retain the existing BER result. This is a new
attempt after the terminal rejection of `DARIA-CHANNEL-PCG-01`.

classification: Route-3 terminal-work-elision experiment for the unchanged
DARIA objective, feasible set, bit block, exact parity-polytope consensus,
channel solver, tolerances, and acceptance predicate. It is not a new receiver,
objective, long frozen-channel schedule, or reader-visible name.

mechanism fingerprint: Shared relaxed bit probabilities, one exact even-
parity-polytope copy and one persistent scaled dual per Tanner-graph edge,
pseudo-Huber expected-residual fit, full banded channel state, frequency and
pilot regularization, adjacent-symbol temporal prior, binary-valuedness term,
and ADMM consensus. Initialization, precision, robust-weight refreshes, update
ceilings, and strict syndrome/fixed-coordinate/CRC acceptance are inherited
from `DARIA-SPEED-02`.

protocol fingerprint: Use the isolated uncommitted
`codex/daria-speed-01-20261129` worktree at base
`dd474aa88f500ece98c0092eb171a8e06134fbec`. Run Julia 1.12.6 with one Julia,
BLAS, FFTW, OMP, and OpenBLAS thread. All measured inputs and the authenticated
752-case comparison population are those registered by paper-fill plan
`b04ad077ff9b2fef28571ff7ead81ccda48668a47d96b2403c6d8ced7ce3752d`.

closest retained attempts:

- `DARIA-SPEED-02`, the exact heap-workspace baseline and direct channel
  solver retained by this attempt;
- `DARIA-SCHEDULE-01`, which skipped future channel blocks during long
  fixed-channel phases and was rejected by its paired BER gate; and
- `DARIA-CHANNEL-PCG-01`, which retained every channel block but failed to
  replace any direct factorization on its registered anchor.

anti-duplicate audit: Searches of the route ledger, CAJODE source/worktrees,
and retained run traces found no DARIA attempt that checks the existing strict
word immediately after the bit block and elides only the same accepted
iteration's terminal channel block. This is not `DARIA-SCHEDULE-01`: no later
bit update can observe a stale channel, because execution terminates at the
elided block.

blocking observation and proof boundary: The retained update is
`b -> C -> (z, phi)`, followed by hard-word, syndrome, fixed-coordinate, and
CRC checks. The hard word reads only `b`. The channel block writes only `C`
and channel-cache state. The parity-consensus block reads `x`, parity state,
and fixed bits but does not read `C` or write `b`. Therefore, after a
numerically valid bit block, the strict word certificate already equals the
certificate that would be observed after that update's channel and consensus
blocks.

only causal difference: When early stopping is enabled, check the unchanged
strict syndrome/fixed-coordinate/CRC predicate immediately after a successful
bit block. If it is false, or if early stopping is disabled, execute the
unchanged channel and consensus blocks and retained post-update behavior. If
it is true, execute the unchanged consensus block and increment the completed-
update count, but skip that iteration's channel assembly, numeric
factorization, solve, residual check, and channel-objective evaluation; then
terminate. The accepted hard word, bit state, local parity copies, scaled
duals, acceptance iteration, and completed-update count must equal
`DARIA-SPEED-02`. The final channel state and final channel stationarity are
intentionally not claimed equal or available on an elided terminal update.

prediction: The retained 752-case trace audit contains 27,378 channel blocks
and 432 strict accepted terminations. The candidate should elide exactly one
terminal channel block in each accepted case, retaining 26,946 blocks and
removing 432 factorizations/solves (1.577909270217%). The 320 budget-exhausted
cases and the 100 cases where CRC or code validity does not jointly pass must
not elide a block. Wall-time improvement is expected to be modest; it must be
measured rather than inferred.

stage-1 focused and paired gates:

1. Bounds-checked focused tests prove that an accepted bit-block word skips a
   deliberately poisoned/throwing channel path, still runs exact consensus,
   and matches the reference terminal word, `b`, `x`, parity copies, scaled
   duals, hard-word history, acceptance iteration, and update count.
2. Nonaccepted, syndrome-valid/CRC-false, CRC-true/syndrome-invalid, and
   `early_stop_on_accepted=false` controls must execute every retained channel
   block and match `DARIA-SPEED-02` bitwise in the complete state and trace
   fields common to both implementations.
3. On registered `n2048-p05`, Red-1, hydrophone-1, frame-31, 30 dB, both arms
   must strictly accept the same word at update 19. The candidate must execute
   18 rather than 19 channel factorizations/solves, preserve exact code-side
   terminal state, and explicitly record one terminal channel elision with
   final channel stationarity unavailable.
4. After warm-up, use 11 balanced paired repetitions on that anchor. Candidate
   median elapsed time must be strictly below the reference median, candidate
   mean Julia allocation must not exceed the reference, and all repetitions
   must reproduce the registered scientific and work-count result.

stage-2 BER-retention gate: Only after Stage 1 passes, run authenticated paired
canaries at frame-1/0 dB and frame-1/18 dB (nonaccepted controls), frame-31/30
dB (acceptance at update 19), and frame-5/18 dB (acceptance at its update cap).
Then run one fresh candidate evaluation over all 752 retained
`n2048-p05-red1-h1` cases. Require every payload, transmitted, replayed, noise,
received, and corrected identity to match the immutable baseline. Per case,
payload-bit errors, strict acceptance, syndrome validity, fixed-coordinate
validity, completed updates, and termination class must match the retained
row exactly. Require zero numerical failures, zero external-decoder calls,
exactly 432 terminal channel elisions, exactly 26,946 channel blocks, and
exact equality of aggregate payload-bit errors and strict-success counts at
every SNR.

claim boundary: Passing the full gate establishes output/BER equivalence and a
measured terminal-work speed optimization on the registered population and
machine. It does not establish equality of final `C` in accepted cases,
stationarity of an elided final channel block, a new receiver, or a general
complexity reduction. Trace fields must state `terminal_channel_elided=true`
and `final_channel_stationarity_available=false` when the block is skipped.

retained-result boundary: Existing BER and paper artifacts are read-only. The
registered retained `frames.csv` SHA-256 is
`70836fa533321fa8a052b1350241f9b5daffc51789f94187b6d01c5ca45c8e22`;
its completion SHA-256 is
`7083ff69568b431d17b4529a0241147a492c56fd741e9383cd453d6098120370`.
Candidate output must use a fresh direct child of a separate attempt root.

stop rule: Stop after the first failed focused, paired speed, canary, identity,
per-case output, per-SNR BER, elision-count, or channel-count gate. Preserve
the diagnostic and retain `DARIA-SPEED-02`; do not broaden the precheck, skip
consensus, alter acceptance, or add another elision under this ID.

terminal result (2026-11-29): Rejected at the frozen Stage-1 elapsed-time
gate. The registered frame-31/30-dB anchor passed every scientific and work-
count check: both arms accepted the same zero-error word at update 19; the
candidate matched the reference word, hard-word history, `b`, `x`, parity
copies, scaled duals, numerical result, termination result, and completed-
update count exactly; and the candidate removed exactly one channel block,
numeric factorization, and linear solve (19 to 18). Mean Julia allocation fell
from 282,546,331 to 274,832,748 bytes, a ratio of 0.9726998. However, across
the preregistered 11 balanced paired repetitions, median receiver time changed
from 0.754902776 s to 0.757461610 s, a ratio of 1.0033896. The required strict
speedup therefore failed even though allocation and exactness passed.

terminal action: Stop this ID without canaries or a 752-case candidate curve;
retain `DARIA-SPEED-02` and the immutable BER result. Stage-1 completion is
`/home/gabiel/Documents/GitHub/JadeJcade-runs/daria-terminal-c-elision-01/stage-1/completion.toml`
with SHA-256
`29917c093387b29f8d7b44311376615cc93cdb9ef5f98b0d2e780d80c83e4d43`.
The retained `frames.csv` and completion hashes remain
`70836fa533321fa8a052b1350241f9b5daffc51789f94187b6d01c5ca45c8e22`
and `7083ff69568b431d17b4529a0241147a492c56fd741e9383cd453d6098120370`;
no existing BER artifact was overwritten.
