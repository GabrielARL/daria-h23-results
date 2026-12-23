# Frozen source and canonical input witnesses

This capsule supplies source/configuration bytes and compact, authenticated scalar witnesses for the three-host queue. It is not a portable campaign runner, host-readiness proof, or authorization to launch.

`source_capsule.zip` contains all 460 source files registered by `payload-pilot-fill-20261223-002`, without editing the original controller, worker, gate, project, package, or configuration. Its native-reference registration requires 449 source files: 435 share identical parent files and 14 additional original files are included under `reference_source/`. `source_capsule_manifest.json` maps every original absolute path to an archive-relative path and records each file's byte count and SHA-256. Original absolute paths are provenance, not paths expected to exist on another machine.

The upstream commit `8a5c37ac8bdaf074098afed2b2981cd6ce61671f` describes reference-runtime ancestry only. The local frozen implementation is independently pinned by tree hash `e47a51cc1cc267c45a56615b30445861b2a0c5c2c0663395390b986420858243`; these files must not be described as an unmodified checkout of that upstream commit.

## What is included

- Exact parent registration, preparation, case plan and historical authorization; exact drained checkpoint copies supplied by the queue publisher.
- Exact accepted parent gate TOML/JSON reports, started/terminal records, 14-case list and compact gate log.
- Exact preflight proof, conservative disk-budget receipt, and preflight attempt case/start/finish records.
- For each of the 14 canonical preflight cases, original `input.toml`, `standard_ofdm.toml`, `partial_fft.toml` and `complete.toml`. Offline validation checks their source/coordinate/completion bindings and all 84 input-hash and 252 receiver-score equalities against the gate.
- Static LDPC sources/configuration and four explicitly pinned binary assets: three Linux ELF graph-generation tools (`make-gen`, `make-ldpc`, `print-pchk`) and their static `src/randfile` table. These are not recordings or receiver states. The ELF tools are not native Windows executables; their C sources, Makefile and original copyright files remain included.

No recording, waveform array, Julia serialized receiver state, Julia executable, or dependency-depot/JLL artifact is included. Four recording paths, byte counts and SHA-256 hashes are metadata only. Gate/preflight state hashes and their original durable-readback attestations are retained, but the excluded JLS bytes are not rechecked by this capsule verifier. No decoding, acquisition, rescoring, or numerical replay occurs during capsule construction or verification.

## Offline verification

From this queue folder, with Python 3.11 or later:

```sh
python3.11 -B prepare_source_capsule.py verify
```

This validates both manifests, every ZIP member, both registered source closures, configuration pins, gate/preflight and scalar-receipt links; extracts to a temporary directory under this folder and reads every member back; and verifies deterministic ZIP reconstruction. It does not need the original Linux paths, physical recordings, Julia, or a network connection. It never executes archived files.

The reproducible build command is a **publisher-only packaging command**, not a campaign command. It requires the authentic parent run and publisher's existing checkpoint evidence:

```sh
python3.11 -B prepare_source_capsule.py build --source-run /home/gabiel/Documents/GitHub/JadeJcade-runs/payload-pilot-fill-20261223-002
```

Existing generated artifacts must be identical; the builder refuses to overwrite a different archive or manifest. ZIP member timestamps and modes are fixed. File contents remain byte-identical to the registered originals.

## Before either remote host can run

A separately frozen shard-aware consumer must bind the exact published assignment, drained checkpoint, new host paths and host authorization. The original controller is full-plan Linux control: it cannot be launched unchanged for a Windows shard. Its original `/tmp` lock identity, `fcntl`, Linux `/proc` lock checks, absolute paths and durable-write assumptions must be replaced or rebound and tested on the actual host without bypassing existing machine-wide numerical locks.

Each host also needs Julia 1.12.6, compatible project/depot artifacts, separately authorized recordings matching the four registered hashes, and a verified LDPC/platform setup. Actual-host gates must prove native-versus-speed01 agreement and compare the six canonical input hashes and receiver scores with the included witnesses. A mismatch is a stop condition, not permission to weaken equality or silently generate replacement samples. Resource and disk preflight, owner acknowledgement, and an explicit future launch authorization remain required. Only one numerical worker/thread is permitted; retain the 10 GiB disk reserve and measured remaining-storage projection.

Both `historical_sample_identity_verified` and `archived_grid_sample_identity_verified` remain false. These current-runtime witnesses do not establish sample identity with archived Windows SERA/IRIS experiments. The copied parent's authorization applies only to that historical local run and cannot authorize remote execution or override this queue's false runnable/automatic-launch flags.
