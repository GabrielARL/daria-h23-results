# Frozen H2/H3 Windows execution protocol

This protocol was written before any case was produced by this Windows
package. It transfers the already frozen normalized-error DARIA receiver to a
new operating system and four-process schedule. It is a platform/execution
replication, not a new receiver or a coefficient search.

## Identities

- H2: `DARIA-SIMP-NORMALIZED-ERROR-RED-H2-WIN4-001`
- H3: `DARIA-SIMP-NORMALIZED-ERROR-RED-H3-WIN4-001`
- candidate SHA-256:
  `9930455301136f8bd4f6f9125698248f07bb909daaed2b89281ee086629821d2`
- route: belief/parity-polytope joint optimization with a jointly estimated
  banded approximation of the channel matrix and soft bits

## Frozen scientific settings

The candidate omits `delta`, selecting the source default `Inf` and the plain
normalized expected squared-error data fit. The settings are `lambda=4`,
`rho=3`, `beta=0.8`, expected-variance weight `1`, coefficient `1` for the
pilot-derived term across consecutive OFDM symbols, coefficient `0.2` on
differences between neighboring channel coefficients, and noise subtraction `1`. Each case requests 50
outer updates, bit KKT tolerance `1e-8`, at most 50 bit sweeps per update, and
channel KKT tolerance `1e-10`. There is no fallback output, rescue decoder,
post-observation retuning, or CRC-based BER filtering.

## Population and execution

Each hydrophone uses N=1024, code rate 1/4, pilot ratios 2.5%, 5%, and 15%,
Red recordings 1--4, SNR 0:2:30 dB, and frames 1--47: 9,024 cases and 192
cells. H2 runs before H3, but an integrity-clean H2 performance miss does not
stop H3.

Exactly four independent Julia processes run disjoint 188-case chunks. Every
process uses one Julia, BLAS, FFTW, and OpenMP thread. The case order, seeds,
initialization, receiver state, objective, and update schedule are unchanged.
An exclusive package lock prevents concurrent launchers from writing the same
chunks. Cross-operating-system timing is not a scientific comparison.

Before each full population, a deterministic repeated anchor and five-case
screen check source, configuration, exact input identity, fixed pilot bits,
finite output, and the frozen schedule. Their BER is diagnostic and cannot
stop the full population.

## Formal comparison and gate

The paired comparator is retained old DARIA. Every case must match on
configuration, pilot, recording, hydrophone, SNR, frame, snapshot, payload
seed, noise seed, payload length, and capture/payload/transmitted/replayed/
noise/received/corrected SHA-256 values.

The provisional aggregate gate is

`100 * candidate payload errors <= 105 * old-DARIA payload errors`.

The integer limits are 573,800 errors for H2 and 438,340 for H3. Passing also
requires 9,024 atomic, identity-matched, payload-bearing scored cases, 192
complete cells, and zero missing, invalid, ineligible, or identity-failing
cases. Per-cell errors, CRC, syndrome, and strict successes are diagnostics.

Historical Standard OFDM and Partial FFT H2/H3 results are excluded from the
formal gate because their transmitted, replayed, received, and corrected
sample hashes differ from this population.

The terminal aggregate is reusable only while its campaign-manifest hash and
the ordered digest of all 9,024 atomic completion receipts still match the
current campaign. A repaired or replaced case therefore forces aggregation to
be recomputed.
