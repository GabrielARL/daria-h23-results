# EV anchor execution 001: stopped before measurement

On 2026-12-01 the frozen profile runner stopped while loading the frozen
reconstruction worker. Julia reported a world-age MethodError for
`source_lock_entries` called directly after `Base.include` in `main`.
No case was reconstructed, no receiver solve ran, and no scientific result
was produced. The run directory retains `anchor.log` and `anchor-time.txt`.

The candidate source and its preregistered scientific gate are unchanged.
The repair is a latest-world dispatch barrier, already used by the successful
beta-only anchor harness. A separate execution directory will preserve this
failed launch rather than overwrite it.
