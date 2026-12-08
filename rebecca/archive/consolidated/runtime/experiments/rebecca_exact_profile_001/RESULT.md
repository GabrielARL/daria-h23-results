# DIAG-REBECCA-ANALYTIC-WARMSTART-PROFILE-001 — terminal result

Status: terminal diagnostic. No campaign was launched and no second Red frame
was run.

The sole sampled full-frame call completed and passed the receiver's hard
certificate before summary postprocessing. The raw payload, trace, and profile
were made durable under
`results/profile_20261124T161528Z/profiled/`. Postprocessing then failed in
`aggregate_profile` because a local variable named `count` shadowed
`Base.count`. This happened before the transmitted payload was opened, so the
run is valid for execution profiling but deliberately has no payload-error or
BER claim.

The call used the authenticated `p05-snr10-red1-h1-f36` case with 2,024
payload bits, one Julia/BLAS/OMP thread, and CPU affinity 3. An unrelated
production worker was active and is disclosed as contention. The profiler
recorded 34,767 one-millisecond samples; the profiled wall time was 36.286 s,
so it is not substituted for the previously authenticated unprofiled speed
receipt.

## Cumulative samples

| Region | Samples | Share of all samples |
| --- | ---: | ---: |
| CCCP decode | 22,389 | 64.40% |
| convex-bound solve | 14,925 | 42.93% |
| solver `step!` | 12,100 | 34.80% |
| analytic Newton bound | 10,714 | 30.82% |
| PCG | 5,827 | 16.76% |
| exact block preconditioner | 2,088 | 6.01% |
| tiny-block LAPACK `potrs!` self time | 1,618 | 4.65% |
| Hessian product | 1,319 | 3.79% |
| analytic dual line search | 2,208 | 6.35% |
| analytic dual entry | 981 | 2.82% |
| Hessian build / max-line work | 445 | 1.28% |
| coordinate warm sweep | 271 | 0.78% |
| bit-quadratic rebuild | 279 | 0.80% |
| channel step | 85 | 0.24% |

The exact call retained the same 12 outer updates and work counts as the
authenticated unprofiled run: 146 analytic evaluations, 99 Newton iterations,
and 3,272 Hessian-vector products. The cumulative profiled outer times were
8.18, 11.30, 12.22, 13.96, 16.23, 18.69, 21.98, 25.10, 27.64, 30.17, 33.22,
and 36.29 seconds.

## Decision

PCG is an important exact component, but it is only 16.76% of the sampled
whole-frame execution. Coordinate warm starts and channel updates are not
bottlenecks. Even eliminating all sampled PCG time would leave this schedule
far above the two-second launch gate; therefore flat storage, allocation
removal, map-reduce changes, or a stronger local preconditioner cannot close
the remaining roughly eleven-fold authenticated gap by themselves. The exact
12-outer-update schedule, rather than the channel kernel, is the structural
limit that the next exact attempt must address.

