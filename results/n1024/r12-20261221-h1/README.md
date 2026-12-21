# N=1024, rate 1/2: completed H1 receiver results

This package publishes all 9,024 completed H1 cases for DARIA s2-log and all
9,024 for IRIS-BP. It contains the original compact receipts and completion
markers, frozen text source/configuration snapshots, recomputed case records
and complete BER-versus-SNR points. It does not modify the receiver, tune a
parameter, or replace earlier rate-1/4 results.

Recomputed totals are 6,142,487 payload errors out of 38,989,696 payload bits
for DARIA and 8,262,298 out of the same denominator for IRIS. Both have zero
recorded false accepts. These totals summarize the full SNR sweep; the individual
complete SNR points are in `ber.csv`.

The population is three pilot configurations (`p025`, `p05`, `p15`), four Red
captures, SNR 0:2:30 dB, and 47 frames per capture/SNR/configuration. Each point
in `ber.csv` therefore contains 188 frames. The payload denominators per frame
are respectively 4,834, 4,574 and 3,554 bits; pilots and CRC bits are not payload
errors. `cases.csv` retains every case rather than averaging frame BERs.

## Original execution boundaries

| Evidence alias | Receiver | Original population indices | Source commit | Original run SHA-256 |
|---|---|---:|---|---|
| `daria-prefix` | DARIA s2-log | 1–188 | `6840bb2a8076d50f799940da3f5107b42b555b0c` | `38c603c3a94836f7446ac4a41357ab7dc42a937620de864ff5cc997a9b55b3f8` |
| `daria-tail` | DARIA s2-log | 189–9024 | `6840bb2a8076d50f799940da3f5107b42b555b0c` | `08bc1aa67dce9a29055a446bf1da819533b22e60e128cf2748e59ec6d6a7ffa7` |
| `iris` | IRIS-BP | 1–9024 | `4605e5f283b317c1ab4cb9000f0466257a290995` | `6e78d7fe3ab1f3e95413b99fc29a05ea55632fdfa6b289d2d97d53dd07ec8fd1` |

The first 188 DARIA cases were preserved, not rerun or relabelled as tail cases.
Both ranges retain their original run, source, receipt, marker and saved-state
bindings. The union covers each population index exactly once per receiver.

DARIA uses the fixed loss `2log1p(E/2)`, weight `2/(2+E)`, 50 updates and no
early stop on acceptance. IRIS uses the frozen legacy likelihood, eight BP
iterations per decoder call, at most four calls (three feedback updates),
and native strict early stopping. The verifier checks the recorded native
parameters and selected-round bounds. These execution times are not a paired
speed comparison.

## What was authenticated

`verify_results.py` verifies every receipt digest against both its completion
marker and original terminal summary, the distinct original run hashes,
source/configuration snapshot hashes, exact population coverage, numerical
status, schedules, strict acceptance, false accepts and recomputed error/bit
totals. It also verifies both DARIA original/tuned preflight reports and their
effective-configuration proofs, and all three IRIS native-gate reports.

For all 9,024 corresponding cases, the payload, transmitted, replayed, noise
and received array hashes agree between DARIA and IRIS. Capture/graph hashes,
coordinates, snapshot, seeds and powers also agree. Receiver-specific aggregate
input digests are not treated as a physical-array identity gate. This is a
hash-identity check of the recorded inputs, not regeneration of physical arrays.
All five physical array hashes, payload denominators, seeds and snapshot indices
also agree with the frozen 9,024-case canonical reference.

The publication audit freshly checked the presence and size of all 18,048
saved states. IRIS receipts additionally retain their original lossless-readback
attestations; its three native-gate state files were freshly byte-hashed locally.
The full population states were **not** freshly rehashed or deserialized during
this publication. `state-inventory.csv` clearly labels recorded state hashes.

## What remains local

No physical input arrays, receiver states, native-gate states or other binary
source objects are in `evidence.tar.gz`. The manifest lists excluded binary
source objects and their locally verified hashes and sizes, including parity
matrices, a historical reference archive and DARIA preflight states. Text
snapshots are included. Archived run manifests preserve the complete original
source inventory, including these explicit omissions.

The original run folders, full saved states, raw waveforms, binary source
objects and gate states remain local and must be retained. This compact result
publication is not a full saved-state backup and does not authorize their deletion.

## Reproduce the compact verification

Use Python 3.11 or later; no Julia, NumPy, decoder execution or extraction is
needed:

```sh
python3.11 verify_results.py verify .
python3.11 -m unittest -v test_verify_results.py
```

The first command reads the tar archive without extracting it, rechecks its
registered member hashes, rederives the totals and CSVs and checks the published
summary. The archive has no symlinks, absolute paths or unregistered members.
The full-state presence/size observation and gate-state fresh byte audit are
local publication-time checks, not claims a metadata-only clone can repeat.

For an exact local rebuild into a **new** output directory:

```sh
python3.11 verify_results.py build \
  --daria-prefix /home/gabiel/Documents/GitHub/JadeJcade-runs/daria-s2log-r12-h1-20261213-002 \
  --daria-tail /home/gabiel/Documents/GitHub/JadeJcade-runs/daria-s2log-r12-h1-after-iris-20261213-001/tail-189-9024 \
  --iris /home/gabiel/Documents/GitHub/JadeJcade-runs/iris-bp-r12-20261213-001/h1-execution002 \
  --output NEW_DIRECTORY
```

The builder refuses to overwrite an evidence archive and never changes the
original runs. `verification.json` records this publication's verified archive
and verifier hashes. `summary.json` and `ber.csv` contain the measured totals;
no new comparison or paper-performance claim is made here.
