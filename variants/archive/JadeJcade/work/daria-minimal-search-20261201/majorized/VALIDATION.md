# Implementation validation before measured replay

2026-12-01: 143/143 tests passed in pinned Julia 1.12.6 and the frozen replay
environment, one Julia/BLAS thread. The inherited normalized-anchor suite
contributes 63 checks; 80 additional checks cover retained operator identity,
dense positive-semidefinite majorization, surrogate/actual descent, fixed bits,
unchanged channel and parity state during the bit block, channel identity,
invalid curvature/denominator guards, diagnostic-only KKT, and two identical
three-update solves with complete trace flags. No performance gate was used
to choose the source or coefficients.

- Candidate SHA-256: `826ef45615941323aecf199fcb7c70711bdb494a66c0c4bcdb02b77bc0c26c3c`
- Test SHA-256: `35b6d000f0904c9963cc6cbb1cf8f85481907c7ee786ed157d2adb2453a9d850`
- Inherited suite SHA-256: `615224c467ec3cd41714855cb6f151cf87523212198c007d6db2a40263a84d26`
- Adapter SHA-256: `afb982566c93f000362b6d0bdde2ae9c62031ce0bf7807f3099e251e857cd687`
- Profile runner SHA-256: `d05235eff61d8d3d4c5d563053a0ebe6fc3bb4279c25001bd720002d85f0137a`
- Cases SHA-256: `8fa17194c5423e827858d726ebd7ad79f93003fb1c74dd4c612ca24955221469`

An initial test fixture clipped every bit to a stationary boundary, so it
could not demonstrate nonzero KKT after one valid majorized step. A dedicated
fractional, unit-variance fixture corrected this test assumption; candidate
source and replay configuration did not change. The final suite verifies
that a valid majorized step need not be a conditionally stationary bit solve.
