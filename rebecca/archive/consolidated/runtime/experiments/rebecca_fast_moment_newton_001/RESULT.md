# Result: R3-REBECCA-FAST-MOMENT-NEWTON-KERNEL-001

## Outcome

The isolated candidate passed all 86 tests. The protocol-scale complete
kernel allocated zero bytes after warmup.

The ordinary scenario is a literal exact-dual evaluation, direct Hessian
assembly, and Newton-PCG direction. Median times over 11 post-warmup calls were:

| Kernel | PCG products | Median (ms) | Minimum (ms) | Allocated |
|---|---:|---:|---:|---:|
| Retained analytic, nested | 1 | 37.376528 | 35.846191 | 0 B |
| Retained analytic, flat/check-only | 1 | 36.262486 | 34.938379 | 0 B |
| Fast moments, flat Schwarz 8:1 | 1 | 8.820203 | 8.573645 | 0 B |

This is a 4.237604x median speedup over the retained nested kernel and a
4.111298x speedup over flat/check-only.

The explicitly synthetic late-Newton RHS stress case retained the same exact
Hessian but scaled the freshly evaluated gradient by `1e-4` to tighten PCG's
forcing rule:

| Kernel | PCG products | Median (ms) | Minimum (ms) | Allocated |
|---|---:|---:|---:|---:|
| Retained analytic, nested | 9 | 64.378220 | 61.641545 | 0 B |
| Retained analytic, flat/check-only | 9 | 58.234772 | 57.023457 | 0 B |
| Fast moments, flat Schwarz 8:1 | 4 | 10.007365 | 9.876838 | 0 B |

Here the median speedups were 6.433084x and 5.819191x, respectively. The
8:1 Schwarz preconditioner reduced Hessian products from 9 to 4 while meeting
the unchanged PCG residual criterion.

All 7,452 checks used the fast exact structured moment representation in this
synthetic benchmark. The separate tests exercised and matched the exact dense
zero-field fallback, centered and uncentered arithmetic, and nonzero bit
diagonals. The candidate and retained code matched the value, gradient,
materialized covariance blocks, shifted and unshifted Hessian products, and
the tightly solved Newton direction within the recorded numerical tolerances.

## Environment and evidence boundary

- Julia 1.12.6, one Julia/BLAS/OpenMP thread.
- Intel Core i3-4100M, 2 physical cores / 4 logical CPUs.
- Timing was pinned to logical CPU 3. An unrelated one-thread production Julia
  process was active on logical CPU 2, and desktop background activity was
  present; these numbers are kernel diagnostics, not isolated-machine claims.
- No Red data or receiver frame was read. No BER curve or campaign was
  launched.

Source hashes at measurement:

```text
c9767696f968875ae120d53da3f6eb72f0d644219f891a682bf91720c78a8850  bethe_cccp_fast_moment_newton.jl
893207590ae7ae4b2c99515bbbf6646e0f6875ee692a1fcd59d2ba45bcfad83f  test_bethe_cccp_fast_moment_newton.jl
2daf093b449413ea3abf34809884dad8ebcf9f3fa6667a317554e37ee43f38a2  benchmark_bethe_cccp_fast_moment_newton.jl
```

This result establishes a promising exact kernel optimization. It does not
establish the user gate of less than 2 seconds per authenticated Red frame or
less than 1 second per 1,000 payload bits; integration into the full solver and
an authenticated anchor timing remain required before launch.
