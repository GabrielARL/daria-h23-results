# Robust pilot-temporal screen diagnostic: Phase-A audit

Date: 2026-12-01  
Case: `p025-snr12-red1-h1-f42`  
Phase-A attempt: `DARIA-ROBUST-PILOT-TEMPORAL-SCREEN-CACHE-001`

## Verdict

Execution 002 is `complete_valid`. The truth-bearing cache is suitable as the
read-only input to the registered Phase-B diagnostic. Phase A authenticated
the closed screen artifacts and reconstructed the failed case before it wrote
the durable pretruth record. It accessed and re-encoded the payload only after
that record had been published read-only. It did not load the candidate source,
call a receiver solve, or execute an outer update. The cache explicitly records
`receiver_input_authorized=false`.

Execution 001 stopped before writing `pretruth_manifest.toml` because its audit
code compared two different graph encodings. It compared the byte hash of the
parity-check matrix with the registered comma-separated check-index hash. The
execution-002 source corrected the label and preserves both identities
separately. No scientific output from execution 001 is used.

## Immutable artifact chain

- Frozen Phase-A source:
  `build_screen_cache_execution002.jl`, SHA-256
  `e6d878b45ba59d9115c139600720dd4ff62f8205b61ed3bcfbfcea70891771dd`.
- Frozen experiment card:
  `EXPERIMENT_CARD_execution002.md`, SHA-256
  `98f2611d89b18393d8b044a5fde15f3e3564c8fc63199b9538d3b92e7521ef6c`.
- Completion: SHA-256
  `cf53550d6d4cca2be0f8bf4dbfca3f3c25be632c096f25516893ec04d0d1510f`.
- Pretruth manifest: SHA-256
  `d5878a1ec14061dcc5554889f00b6ff6ca2e820189d08252e9fba5eddbbc1a90`.
- Truth cache: SHA-256
  `b439d191376b06a3ec3c0ee726991e49ca126e5dcfdcdb685082ee09f1c8891c`.

All three Phase-A outputs have mode `0444`. The completion record points to the
same pretruth and cache paths and hashes. A separate read-only audit rehashed
every source recorded inside the cache, including the candidate, adapter,
frozen CAJODE facade, three historical objective sources, experiment card,
Phase-A source, and closed terminal result.

The reconstructed corrected waveform hash is
`7c3b71b0e3a00c1faccb938ac3e08de3a17845fe2def57c8c051c551ad7c7ece`,
exactly matching the registered input identity. The cache also reproduces the
registered check-index graph hash and separately retains the parity-matrix byte
hash.

## Truth boundary and cached state

The pretruth manifest records 50 completed numerical updates, 100 robust-weight
refreshes, no accepted iteration, no external decoder call, syndrome eight,
valid fixed bits, and a valid CRC. It deliberately marks the independently
computed payload-error count unavailable at that stage. After the immutable
pretruth publication, the cache verifies zero payload errors, a zero-syndrome
re-encoded truth word, and agreement with the authenticated old-DARIA
strict-success word.

The cache contains the received-data problem arrays, `C0`, variances, scales,
fixed coordinates, every local neighborhood and smooth-edge record, all five
layouts, the exact `check_vars` graph, the terminal relaxed vector/channel/hard
vector, the re-encoded truth objects, and the 50 stored scalar trajectory rows.
It contains no per-update bit, replica, or dual snapshots, and does not claim
that those histories are recoverable.

The pretruth `problem_layout_received_digest_sha256` covers the major arrays
listed in its descriptor table, but it is not a byte-complete digest of every
field later copied into the cache. The complete serialized cache hash above is
the identity of the whole cached object.

## Cache-only terminal topology

The returned hard vector differs from the re-encoded truth at exactly eight
codeword coordinates:

`3011, 3687, 3867, 4207, 4217, 4983, 6211, 7175`.

The actual inverse-permutation mapping classifies all eight as redundancy
coordinates; none is a payload, CRC, or known inner-pilot coordinate. The eight
unsatisfied checks are

`461, 1137, 1317, 1657, 1667, 2433, 3661, 4625`.

For this endpoint each differing coordinate is incident to one of these eight
unsatisfied checks, giving a one-to-one mismatch/check incidence. The full role
counts are 7,650 redundancy coordinates, 2,284 payload coordinates, 16 CRC
coordinates, and 250 inner-pilot coordinates.

This topology explains how the payload and CRC can both be correct while the
full hard vector remains parity-infeasible. It does not identify why the
alternating receiver stopped at this endpoint or show that a frequency term
would repair it. Those causal questions remain confined to the registered
Phase-B fixed-state and conditional-profile diagnostics.
