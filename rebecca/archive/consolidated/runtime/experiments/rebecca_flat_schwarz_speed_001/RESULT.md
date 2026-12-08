# Result

The fixed 8:1 bit-to-check flat Schwarz candidate reduced the representative
late-Newton PCG solve from nine to four exact Hessian products and from
`8.074847 ms` to `4.589810 ms` median time, a `1.759299x` paired speedup.

| Preconditioner | Products | Residual | Target | Median | Minimum | Allocated |
|---|---:|---:|---:|---:|---:|---:|
| Flat check-only | 9 | `2.053177305e-05` | `5.470033416e-05` | `8.074847 ms` | `8.020694 ms` | 0 B |
| Flat bit+check, 8:1 | 4 | `1.981566114e-05` | `5.470033416e-05` | `4.589810 ms` | `4.443446 ms` | 0 B |

Both solves satisfy the unchanged production PCG tolerance. Their directions
differ by `1.239536994e-02` relatively because both stop at the same inexact
Newton forcing threshold, not because the Hessian or objective changed.

The exactness suite passed 43/43 checks: exact global Hessian delegation,
exact check and bit local solves, symmetry and positive definiteness,
zero-field dense fallback, production PCG residual, and protocol-scale
allocation checks. The protocol-scale Hessian update, Hessian-vector product,
and preconditioner application each allocated zero bytes after warm-up.

Equal-weight additive Schwarz was only marginally faster in the same pinned
late-state run: seven products and `7.714091 ms` median versus `8.074847 ms`
for check-only. The follow-on authenticated anchor is therefore fixed at 8:1,
with no post-result weight tuning.

This result is a synthetic linear-solver diagnostic only. It does not satisfy
the user's frame-speed gate and does not authorize the apples-to-apples Red
campaign by itself.
