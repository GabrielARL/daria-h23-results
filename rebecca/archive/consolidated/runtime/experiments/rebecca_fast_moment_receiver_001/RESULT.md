# Fast-moment REBECCA authenticated receiver gate

Terminal status: **clear speed-gate miss; do not launch the campaign**.

The new-files-only receiver extension kept the pure temperature-one,
zero-penalty REBECCA objective, exact parity beliefs, persistent edge
multipliers, one exact coordinate warm sweep per convex bound, analytical
channel update, and the original feasibility, descent, pattern-oracle, and hard
certificate checks. It replaced only the exact convex-bound implementation by
the fast-moment Hessian assembly and fixed 8:1 bit/check additive-Schwarz
Newton--PCG path.

On `p05-snr10-red1-h1-f36` (2,024 payload bits), the non-measured full-path
compilation warmup was followed by one measured call in the same pinned,
one-thread Julia process. The measured call took **7.923022775 s/frame** or
**3.914536944 s/1,000 payload bits**. Because this exceeded the registered
five-second early-stop threshold, the harness correctly stopped; no second or
third measured call and no campaign launch occurred. Consequently neither the
strict 2 s/frame gate nor the strict 1 s/1,000-bit median gate passed.

The retained candidate artifact passed the exact certificate with zero payload
errors, syndrome zero, valid fixed bits and CRC, 12 accepted outer updates,
maximum marginal residual `9.916281873412203e-8`, and no BP, min-sum, decoder
derivative, or fallback output. Every belief, channel, and joint objective move
was nonincreasing. The final objective was `4064.72161312916`; it differed from
the retained exact receiver by `9.960541774489684e-6`, within the registered
`0.00040657216230897015` tolerance, and the payloads were identical. The
retained receipt did not store a multiplier vector, so multiplier-to-multiplier
comparison is unavailable; the candidate's final multiplier SHA-256 is
`03a428eaa8ec1a75a8fbf18e86520391bf11bcfa046c949879146f28bef4f5dd`.

The candidate was 2.827783927 times faster than the retained 22.404596455 s
exact anchor, reducing Hessian products from 3,272 to 1,885. It nevertheless
used 110 inner Newton iterations and 321 analytic evaluations, versus 99 and
146 in the retained solver, and remains well above the launch threshold.

The original runner completed and durably serialized the warmup and sole
measured call, then hit a post-processing-only `only(payload_hashes)` bug. The
original `execution_failed` manifest and completion remain unchanged. The bug
was corrected to `first(payload_hashes)` for future use, but the receiver was
not rerun. `recover_terminal_receipt.jl` verified the frozen 39-file source
closure and all original artifact hashes, opened truth only after the durable
artifacts existed, and emitted the terminal clear-miss receipt.

Durable evidence:

- `results/anchor_20261124T163532Z/completion.toml`: retained original failure;
- `results/anchor_20261124T163532Z/terminal_result.toml`: scientific result;
- `results/anchor_20261124T163532Z/terminal_completion.toml`: recovery hashes;
- `results/anchor_20261124T163532Z/recovery_scoring.toml`: zero-error scoring;
- `results/anchor_20261124T163532Z/measured/call-01/`: raw timing, validated
  timing, payload, trace, and final multipliers.

Claim boundary: one authenticated Red anchor and one measured call only. This
is not BER evidence, a population-speed claim, or campaign launch authority.
