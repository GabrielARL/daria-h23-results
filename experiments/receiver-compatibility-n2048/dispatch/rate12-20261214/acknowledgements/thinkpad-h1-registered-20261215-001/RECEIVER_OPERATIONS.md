# ThinkPad N2048, rate-1/2 H1 DARIA

The target is the queued H1 DARIA population: 9,024 cases, using the published
s2-log receiver with 50 updates. IRIS stays queued and is not started by this
controller. The input producer has its own registration and runs separately.

## Before receiver registration

`run_prerequisites.py` executes the original all-pilot DARIA and geometry/IRIS
synthetic tests, one after the other. Their original Julia files are unchanged.
The pinned recipe is `prerequisite-recipe.json`; run its `check` action before
the explicit `run` action. Both actions require `--recipe` and the external
`--recipe-sha256` value. Only `run` performs the synthetic tests.

The recipe uses the fixed source closure, package, Julia executable and offline
environment. The controller owns `/tmp/jadejcade-r3-exclusive.lock`, and the
same open descriptor reaches GNU time and Julia. Julia verifies its device,
inode and parent ownership before loading a test. Test receipts, complete
synthetic states, logs and resource measurements remain under `prerequisites/`.

After the separate input generator and independent verifier finish, run:

```sh
python3.11 -B finalize_receiver_config.py --register
```

This freezes `receiver-config.json`, authenticates the two prerequisite
receipts and four input pins, and registers `control/run.toml` plus its source
snapshots. It does not start a receiver. It refuses an existing configuration
or registration. Preserve the printed configuration SHA-256 for every command.
The finalizer also requires the completed input-guard terminal and its SHA-bound
9,024-case payload/transmitted cross-check against the published H2 reference.
Their paths and hashes enter the final configuration; publish both proof files
alongside the independent input registration.

## Publish registration before receiving

Publish these exact bytes in a new H1 acknowledgement: `receiver-config.json`,
`control/run.toml`, `linux_controller.py`, `run_receiver.jl`, their tests,
`source-adapter-proof.json`, the prerequisite recipe and passed receipts, and
the independent input registration. Do not put signal objects, compressed or
uncompressed receiver states, or synthetic state arrays in ordinary Git.

After pushing and verifying remote main, create `control/source-publication.json`
using `source-publication.template.json`. Its `commit` must be present in the
dedicated publication checkout and an ancestor of `origin/main`. Its four Git
paths identify the published run, config, controller and wrapper. The controller
checks their actual Git blob bytes against the local registered hashes offline.

## Two real preflight cases, then production

```sh
python3.11 -B linux_controller.py preflight --config receiver-config.json --config-sha256 CONFIG_SHA256
python3.11 -B linux_controller.py campaign --config receiver-config.json --config-sha256 CONFIG_SHA256
```

Run each action under the approved systemd limits: one CPU, MemoryHigh 2800M,
MemoryMax 3500M, no swap, Restart=no. All Julia/BLAS/OMP/FFTW/MKL thread counts
are one. Preflight runs cases 1 and 2, requiring complete native/optimized raw
state equality and lossless saved-state readback before scoring. It returns
without starting production; inspect its RSS/state-byte receipt first.

Production retains those two cases and processes only the missing cases in
bounded chunks. Each case keeps its full initial state, final raw state and
word. Failed decodes remain in the error/bit totals. The retained-state budget
uses twice the largest measured state plus 1 MiB, with a separate 512 MiB
temporary-state allowance and at least 10 GiB free. Larger observed states
tighten the budget. A storage shortage produces a hold, not deletion or state
sampling. An explicit `resume` action may continue a clean storage/operator
hold; numerical failures require review and are never retried automatically.

Completed states, receipts and markers are authenticated before reuse. Within
one controller, unchanged inode/size/mtime/ctime signatures avoid rereading all
old state bytes on every chunk. A final full byte-level SHA-256 audit rereads
all retained states before `control/terminal.json` claims 9,024 completed cases.

## Adapter boundary

The frozen `receiver_worker.jl` is SHA-pinned and is not edited. The adapter
performs exactly three checked text replacements: Linux free-space measurement;
adding H1's external completion/provenance/reference pins to the input loader;
and two prospective-input provenance fields immediately after materialization.
The replacement is reversible back to the original worker bytes. Relative
includes are scoped to the frozen worker path and the prior Julia source-path
context is restored even on failure. Receiver equations, arrays, solver calls,
native equivalence, full-state persistence and scoring operations are unchanged.

These are newly registered receiver-independent H1 inputs. Their provenance is
not described as recovered historical N2048 waveforms. The case identities and
all five physical-array hashes are authenticated before the receiver uses them.
