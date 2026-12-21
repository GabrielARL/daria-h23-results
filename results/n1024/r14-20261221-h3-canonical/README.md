# Canonical H3 DARIA s2-log results: N = 1024, rate 1/4

This package publishes the canonical 9,024-case H3 result population. It joins
the ThinkPad canonical prefix, cases 1–6,000, with the exact previously published
tail, cases 6,001–9,024, from commit `cc8abd3`. The prefix contributes 5,991 new
solves and nine authenticated imports; the tail contributes 3,020 new solves
and four imports. Original case indices, receipt hashes, execution identities,
and import origins are retained.

The earlier Acer prefix is excluded. Its case identifiers covered the same
range, but cross-host physical sample identity did not match the canonical
reference. Identifier coverage alone is not sufficient to combine those results.

The fixed receiver uses `2log1p(E/2)` and 50 updates without early stopping.
Both ranges use source commit `4867be4e222543df385a754991873d30fcca891b`
and the same 530-entry frozen scientific source closure. Every admitted receipt
is checked against the canonical input reference, including the payload,
transmitted, replayed, noise and received-array hashes. The corrected-array,
capture, seed, snapshot and graph identities are also checked.

The complete population contains 192 conditions, each with 47 frames. The
recorded totals are 431,756 payload errors in 15,978,496 scored bits. These are
result metadata, not a new comparative performance or speed-ranking claim.

## What is backed up here

`metadata.tar.gz` contains both original registrations, terminal summaries,
receipts, completion markers, canonical reference CSV, imported original
receipts, frozen source/reference snapshots, the pinned published-tail manifest,
and the historical guarded-finalization review. `frames.csv` and `cells.csv`
provide the per-case scores and the complete 47-frame aggregates.

`case_bindings.json` records the multi-run and import mapping. The saved-state
evidence has two distinct dates. The guarded 13 December finalization freshly
hashed all 6,000 prefix states and pinned their SHA-256 map. The already
published tail separately attests full hashing of its 3,024 states. Together
those historical audits read 22,674,864,489 saved-state bytes. This package
retains those exact, hash-pinned attestations and recomputes the prefix SHA map
from the admitted receipts.

The 21 December publication audit checks that all 9,024 local states are still
present, inventories their sizes and modification metadata, and confirms that
the byte totals match the historical full readback. It does **not** claim a
new complete raw-state hash scan. An initial redundant scan passed at least
2,000 states before being stopped; its limited scope is recorded separately.
`saved_state_inventory.json` and `completion.json` preserve this distinction.

Raw physical arrays, Julia saved states, initial states and decoded-word binary
snapshots are deliberately omitted. Their original pinned references remain in
`omitted_raw_source_artifacts.json`. **Publishing this metadata is not a backup
of those raw artifacts and does not make their local campaign folders safe to
delete.** No receiver execution, state deserialization or payload rescoring is
performed by these tools.

## Verify after download

Use Python 3.11 or newer, from this directory:

```sh
python3.11 -B verify_package.py
python3.11 -B -m unittest -v test_verify_package.py
```

On the original machine, `python3.11 -B verify_package.py --check-local-states`
also repeats the presence/size/stat checks against every retained local state.
It does not read the raw state bytes again.

`SHA256.json` binds every top-level publication file. The verifier also checks
the immutable run/reference pins, full receipt/marker coverage and hashes,
scientific configuration, import lineage, exact published-tail membership,
canonical sample identity, payload denominators and terminal totals.

To repeat a fresh local raw-state audit, retain the original campaign roots
and build in a new empty publication directory containing the verifier and test
sources. The build deliberately refuses to overwrite a completed package:

```sh
python3.11 -B verify_package.py --build \
  --runs-root /absolute/path/to/daria-s2log-fullcurves-20261211-001 \
  --published-tail-manifest /absolute/path/to/published_tail_manifest.json
```

To reproduce the published historical-attestation mode, append
`--historical-state-attestation` with the original V5
`data/s2_log_h23_provenance.json` and `--published-tail-snapshot` with the
previously published tail's `snapshot.json`. Both are independently pinned by
the verifier and are retained inside `metadata.tar.gz`. This mode still requires
every local saved-state file to be present with its inventoried size and stat
metadata stable throughout the audit.

The independently pinned tail manifest is the file published at
`experiments/receiver-compatibility-n1024/results/s2-log-h3-tail-6001-9024-20261212-001/SHA256.json`
in `cc8abd3`; its SHA-256 is
`f49bbff13b45b78484dcf7ab84e6448dd51837befa47b326c0029f20cccf9993`.
