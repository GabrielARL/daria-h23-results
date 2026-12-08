# DARIA minimal-change search

Authorized on 2026-12-01: continue finding a working form; when a candidate
passes the checks, run the whole campaign. The target campaign is the linked
N=1024, rate-1/4, H1 population: p025/p05/p15, Red 1--4, SNR 0:2:30 dB,
frames 1--47, 9,024 cases. The original paper and completed runs are inputs.

The first measured candidate, current LS plus beta=0.8, improved the exact
p05/s30/Red1/H1/frame23 anchor from 56 errors and syndrome 1185 to 22 errors
and syndrome 587. It failed its registered gate and remains closed.

Each successor gets a separate ID, source hash, causal hypothesis and finite
gate. Failed cases are retained; the next mechanism is tested under a new ID.
No adjacent coefficient sweep or increased budget follows a failed gate.
Existing successful old DARIA is the performance reference; a complete
restoration may be reproduced for diagnosis but is not a simplified discovery.

A working candidate must first pass the authenticated two-repeat anchor, then
a separate cross-capture screen with all three pilot ratios. Passing the screen
authorizes a fresh complete campaign under the user's instruction. A completed
campaign determines whether the candidate actually matches the old BER curves;
the screen alone does not establish that claim.

Full-campaign comparison uses every returned payload, without selecting by
CRC or parity validity. Require all 9,024 authenticated cases, aggregate payload
errors no greater than old DARIA, and strict packet successes no fewer than
old DARIA. For each of the 192 pilot/capture/SNR cells require
100*candidate_errors <= 105*old_errors; an old zero-error cell must stay zero.
If the full comparison fails, preserve it as a failed transfer and return to
the measured mechanism diagnosis before proposing a new candidate.

## R3-LS-BETA-EV-PARITY-ADMM-RED-H1-001

- Mechanism fingerprint: current Route-3 C,b,z,u, exact local parity-polytope
  projections and persistent scaled duals, beta=0.8, rho=3, current cyclic
  coordinate bit minimization and exact per-row channel minimization.
- Closest attempt: R3-LS-BETA-PARITY-ADMM-RED-H1-001, rejected.
- Only causal difference: add expected-symbol variance with historical weight
  one to the weighted squared residual. Keep the unscaled full-array channel
  anchor 4||C-C0||^2 and all other numerical settings.
- Blocking observation: the beta candidate retains fractional bits; signal fit
  at the mean soft symbol does not charge uncertainty in that symbol. The new
  term is sum_s,k,r |C_rks|^2 V(x_neighbor(b))/v_s, with
  V(x)=1-|x|^2 for data QPSK and zero for fixed symbols.
- Predicted change: reduce the advantage of fractional symbols and their
  compensating channel estimates, improve integrality and hard-word parity.
- Protocol: the identical authenticated p05/s30/Red1/H1/frame23 case, two
  fresh-state repeats, 50 updates, 50 bit sweeps per block, bit projected-KKT
  tolerance 1e-8, channel relative-KKT tolerance 1e-10, rho=3, beta=0.8,
  lambda=4, hard channel-LLR initialization, one thread, Route-3 lock.
- Correctness gate: independent finite differences and dense row solves,
  finite state, block descent and KKT checks, fixed bits, zero external decoder
  or fallback calls, exact deterministic repeats, durable output before
  truth scoring, hashes checked before and after.
- Performance gate: at most one payload error and zero syndrome in each
  repeat; warmed solve below 60 seconds and allocation below 6 GiB.
- Stop rule: close this candidate immediately on a primary failure; retain
  all outputs and record the terminal result before another causal hypothesis.
  User's continuation instruction authorizes separate successor experiments.

Classification: a causal Route-3 objective ablation. It differs from the old
quadratic receiver's scaled active-coefficient anchor and frequency smoothness,
and from the old robust-temporal receiver's loss and temporal prior.
