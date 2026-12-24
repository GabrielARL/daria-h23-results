# BIIA consumer for the December 24 baseline shard

`tools/payload_shard_consumer.py` runs the published BIIA assignment through
Ubuntu WSL and Julia 1.12.6. It freezes a separate host registration and keeps
all parent numerical source files unchanged. The two receivers remain paired,
with one Julia worker and one thread. The original queue files and their
initial readiness flags remain sealed historical publication records.

The execution owner is `DESKTOP-BIIAJA2`: 4,509 inputs / 9,018 receiver
evaluations. Both the controller and `payload_shard_guard.jl` bind the exact
published assignment and case-plan SHA-256. A batch outside that shard is
rejected before the numerical worker is imported.

The Windows entry point holds `C:\DARIA_H23\results\.run.lock` throughout
execution. Under WSL the controller also holds the existing machine numerical
lock, preserving its inode and passing its descriptor to Julia. An absent
WSL lock is initialized once during host preparation. File and directory
durability operations remain the original Linux implementation.

Preparation verifies the extracted capsule, all four recordings, source
closures and configurations. It rebinds reference paths and records the new
controller and guard hashes separately from parent source provenance.

The pipeline runs the original native-versus-SPEED-01 gate for all fourteen
canonical witness cases in a separate diagnostics registration. It then
requires all six input hashes and all nine score fields for both receivers
to equal the published ThinkPad witnesses. These diagnostic cases are not
counted as newly completed production work.

After this gate, eight preflight cases from the BIIA assignment are saved
under the production registration and reused in the campaign. The largest
observed saved artifact size for each geometry supplies the original 1.5x
storage projection, plus per-case and fixed allowances. The full remainder
must fit while retaining 10 GiB free. Each later batch checks that projection
again. Failed or partial attempts remain held; there are no automatic retries.

The host uses local recordings, Julia, package source and Linux artifacts.
`JULIA_PKG_OFFLINE=true` is set throughout execution. No Git/network operation
is needed by the numerical pipeline. Repository publication is separate.

Local prepared output: `C:\payload-biiaja2-20261224`. Its `authorization.json`
records the user's instruction to fix preparation and launch this assigned
shard when all actual-host checks pass. The frozen adapter is executed from
this output, independent of later edits to the Git checkout.

To start the prepared pipeline through the Windows lock wrapper:

```powershell
python -B tools/payload_shard_consumer.py windows --wsl-action run --output /mnt/c/payload-biiaja2-20261224
```

Inspect `launcher.stderr.log`, `diagnostics/gate/worker.log`,
`cross-host-witness.json`, `preflight.json`, `current-disk-budget.json`,
`status.json` and `hold.json` under the local output. A hold must be reviewed
before further work; do not relaunch a failed numerical attempt automatically.

Validation includes the published queue tests, an actual Julia rejection of
the foreign diagnostic case list by the owner guard, and witness mutation
tests that reject altered input hashes and receiver scores. Passing static
tests does not itself imply that the numerical witness gate has passed.
