# Hard-QPSK conditional channel profile identity

Date: 2026-12-01

Scope: independent algebra and focused tests for the unchanged normalized
least-squares channel block. This is a post-output diagnostic under
`DARIA-MAJORIZED-ENDPOINT-DIAGNOSTIC-001`; it is not a receiver change or a
performance result.

## One-row derivation

For one active received row, let `x` contain the valid transmitted QPSK
symbols, `c` the corresponding channel coefficients, `c0` their pilot-channel
anchors, `y` the observation, `v>0` the symbol variance normalization, and
`lambda>0` the anchor coefficient. For a hard word, every entry of `x` has
unit modulus and the row objective is

```text
L(c;x) = (|c^T x-y|^2 + lambda ||c-c0||^2) / v.
```

Define

```text
e = y-c0^T x,
E = ||x||^2.
```

The normal equations give

```text
c*(x) = c0 + conj(x) e / (lambda+E).
```

At this solution,

```text
c*(x)^T x-y = -lambda e/(lambda+E),
c*(x)-c0    =  conj(x) e/(lambda+E).
```

Therefore

```text
min_c L(c;x)
  = [lambda^2 |e|^2 + lambda E |e|^2]
      / [v (lambda+E)^2]
  = lambda |c0^T x-y|^2 / [v (lambda+E)].
```

This uses ordinary transpose in `c^T x`, matching the candidate prediction;
the conjugation appears in the channel correction.

## Full hard-word objective

For a binary bit vector, the expected-QPSK-variance term and
`beta b_i(1-b_i)` are zero. The exact channel update resets stored padding to
`C0`, so padding adds zero anchor cost. Fixed pilot symbols are included in
`x` and also have unit modulus. The complete non-augmented profiled objective
is consequently

```text
J_profile(b) = sum_(s,k active)
  lambda |c0_(s,k)^T x_(s,k)(b)-y_(s,k)|^2
  / [v_s (lambda+E_(s,k))].
```

Every multiplier is determined by the symbol variance and row topology; it
does not depend on the candidate hard word. Thus exact rowwise channel fitting
does not introduce a new candidate-dependent hard-word ranking mechanism. It
reduces to a fixed-`C0` residual metric with fixed row weights.

If all rows have common energy `E`, then

```text
J_profile(b) = lambda/(lambda+E) * J_C0(b),
```

so its ranking is exactly the fixed-pilot-channel weighted-least-squares
ranking. Edge rows with fewer valid neighbors only introduce fixed
topology-dependent weights. A diagonal `C0` is not required for the algebra,
but it makes the physical interpretation especially direct: the profiled
hard-word score is a reweighted fixed-channel demodulation score.

This identity concerns conditional hard-word profiles. It does not say that
the soft-bit ADMM trajectory, parity replicas, dual state, or thresholded
endpoint are equivalent to a fixed-channel decoder.

## Focused test evidence

The standalone test
`test_hardword_profile_identity.jl` uses the exact frozen Coordinate facade
and the candidate source with SHA-256
`826ef45615941323aecf199fcb7c70711bdb494a66c0c4bcdb02b77bc0c26c3c`.
For two distinct deterministic hard words it independently constructs `c*`
and the profiled row score, then compares both against the candidate's exact
channel solve and objective.

The frozen Julia environment reports 31/31 passing checks. Coverage includes:

- two physical edge rows, with row energies two and three across the fixture;
- five stored padding coefficients, all reset exactly to `C0`;
- 67 fixed-pilot-symbol uses and 120 data-symbol uses;
- exact zero binary and expected-variance terms for both hard words;
- a direct equal-energy-group ranking identity;
- exact-channel KKT certificates for both words.

The fixture's measured active `C0` energy is

```text
diagonal     62.99999999999999
off-diagonal 0.0
```

so this concrete problem has the diagonal-anchor structure motivating the
diagnostic. The authenticated full endpoint must still be measured separately
by the registered post-output diagnostic before this structural observation
is applied to that case.
