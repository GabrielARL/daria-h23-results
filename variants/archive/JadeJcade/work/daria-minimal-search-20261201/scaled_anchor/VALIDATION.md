# Normalized-anchor implementation validation

Completed before the first received-data solve: 63/63 focused checks passed
using pinned Julia 1.12.6, one thread, and the exact frozen replay environment.

- Source SHA-256:
  `2ff71fbed2fdb41b92a6035029d9c533cdb5c88b6bbda4672e782ae8f22ec4e7`.
- Test SHA-256:
  `615224c467ec3cd41714855cb6f151cf87523212198c007d6db2a40263a84d26`.
- Coverage: literal per-symbol normalized full-array anchor; independent
  frozen Coordinate objective with anchor=4, smoothness=0, EV=1, beta=0.8;
  explicit padding contribution; bit finite differences; unequal-variance
  dense C solve; fixed symbols; padding reset; normalized ridge-row formula;
  block descent and KKT; reduction to original LS with EV=beta=0 and all
  variances equal to one.

The original EV source and test are unchanged. These checks validate the
implementation, not receiver performance. The registered two-repeat anchor
and fixed five-case screen remain required before a full campaign.
