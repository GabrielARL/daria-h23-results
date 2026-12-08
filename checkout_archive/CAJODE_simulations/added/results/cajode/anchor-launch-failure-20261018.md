# R3-CAJODE-P0-SLIDES-009-011-001 anchor launch failure

- UTC observed: 2026-10-18T04:39:24Z
- Registered command exit code: 1
- Execution identity: `e97bf026e93e32f89aa953565e3bca2061a2c4f0393830ef32a7cf8f7a77b976`
- Failure point: `make_shard_context`, before `mark_case_started`
- Case-started receipt: absent
- Case completion: absent
- Anchor completion: absent
- Measured packet reconstructed or scored: no
- Receiver invoked: no

The registered anchor command raised:

```text
UndefVarError: `load_paper_support` not defined in
Main.CAJODESlidesRunner.Backend.TEMPORALRXEVAL001Runner.TEMPORALRXRED4001Runner.TEMPORALRX001Runner.TEMPORAL001Runner.ROBUST001Runner.R3ParityADMMRed001Runner
The binding may be too new: running in world age 39105, while current world is 42431.
```

The exception occurred at `scripts/run_cajode.jl:647`, on the direct call
`R.load_paper_support(runtime_root())`. The runner had already performed its
static provenance check, including reading the registered capture files to
verify their hashes, but it had not constructed or scored a measured packet.
The frozen attempt is preserved and will not be patched or rerun.
