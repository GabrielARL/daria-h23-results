# Validation: DARIA-SIMP-NORMALIZED-ERROR-001

Validated on 2026-12-02 before execution.

## Scientific configuration

- Candidate source SHA-256: `9930455301136f8bd4f6f9125698248f07bb909daaed2b89281ee086629821d2`.
- Retained coefficients: `lambda=4`, `beta=0.8`,
  `expected_variance_weight=1`, `rho=3`, `temporal_weight=1`,
  `frequency_weight=0.2`, and `noise_subtraction=1`.
- The `delta` key is absent from both staged and full-campaign commands. The
  pinned source therefore uses its `Inf` default, so pseudo-Huber fitting is
  inactive and every active observation weight is one.
- The only intended scientific change from the full-objective baseline is the
  replacement of finite-delta pseudo-Huber fitting by normalized expected
  squared prediction error.

## Executed checks

- `test_plain_normalized_error.jl`: exit 0; 978 assertions passed across 46
  test sets. The dedicated final test contributed 20/20 passing assertions.
  It independently reconstructed the first term, checked the retained
  coefficients, verified unit observation weights, ran three complete solver
  updates, and verified the quadratic-fit trace and nested certificates.
- `bash -n run_plain_normalized_error_after_baseline.sh`: passed.
- `python3.11 -m py_compile` for all four Python helpers: passed.
- `systemd-analyze --user verify` for the service and path units: passed.
- Regeneration of the frozen ablation cases produced SHA-256
  `a6c4680a08c7b0b0695c4e27b6f7007586493c1b18fb06cacca1e88218d32d64`,
  matching the preregistered value.
- The pinned runner and adapter hashes matched
  `35b225f457459c7abe7446e0f66ef06796499b6e76af8d9c496bd7a798c9acec`
  and `ef68aab2e83366269c2cdf51211b1f09def65c066ba3354d421ef3fa1bc7525e`.
- Two independent static reviews confirmed the staged and full-campaign
  configuration, delta omission, source identity, gate logic, and absence of
  an active Route-3 lock holder before launch.

The full-objective baseline was separately reauthenticated at 9,024/9,024
cases and 48/48 chunks with no invalid case or receipt. Its terminal
`complete_failed` state records one scientific per-cell gate miss; it is not an
execution or integrity failure. The simplification experiment uses its
preregistered aggregate error gate instead.
