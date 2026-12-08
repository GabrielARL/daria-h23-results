# R3-CAJODE-RED3-H1-BER-001

Approval `APP-RED3H1-BER-01` authorizes preparation and queued execution of
the Red 3, hydrophone 1 campaign after both Red-2/H3 receiver campaigns
complete. This is Red3/H1 attempt 001; it has its own source, result tree, and
immutable receipts.

## Registered experiment

- Receiver: the frozen CAJODE implementation pinned by the repository
  manifest and CAJODE submodule.
- Scientific path: Red 3, hydrophone 1 only.
- Pilot labels: 2.5%, 5%, 7.5%, 12%, and 15%.
- Grid: SNR `0:2:30` dB and frames 1:47, giving 752 cases per pilot and
  3,760 cases in total.
- Budget: at most 50 CAJODE updates per scientific case, with CRC,
  parity-check, and known-bit acceptance checks and no wall-clock cutoff.
- Seeds: payload `4 + 100000*capture + frame`; noise
  `4 + 10000000 + 100000*capture + 1000*hydrophone + frame`.
- Excluded gate: p075, Red 1/hydrophone 1, frame 2, 18 dB, with the full
  200-update limit. It is never substituted for a Red3/H1 scientific case.
- Concurrency: one Julia, BLAS, and FFTW thread; every Red-data stage holds
  `/tmp/jadejcade-r3-exclusive.lock` nonblockingly.

## Red-2/H3 continuation gate

No Red3/H1 Red-data stage may begin until recovery controller 004 records
`COMPLETE.toml`, both Red-2/H3 aggregate receipts are complete, all three
SHA-256 digests are registered in the runner, and the common Route-3 lock is
free. The expected paths are:

- Controller 004:
  `/home/gabiel/Documents/GitHub/JadeJcade-runs/supervisors/red2h3-after-red2h2-004/COMPLETE.toml`

- CAJODE:
  `/home/gabiel/Documents/GitHub/CAJODE_simulations-worktrees/r3-cajode-red2h3-ber-001-20261020/results/cajode-red2-h3-ber-001/completion.toml`
- JADE:
  `/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-jade-red2h3-ber-001/completion.toml`

The immutable controller receipt under `APP-RED2H3-BER-RECOVERY-01` and the
CAJODE and JADE attempt-001 receipts under `APP-RED2H3-BER-01` are registered
by deterministic source finalization after controller 004 completes. Preflight
remains a no-Red source and generated-layout check: it does not open any
predecessor receipt.

## Canonical historical Red3/H1 evidence

The canonical checkout is
`/home/gabiel/Documents/GitHub/JunaV2-publish-n1024r5-h1` at
`e3b2406a8f37543041f04b412051a0a6978167cf`. All five jobs are under
`20260911-thinkpad-n1024-red234-fixed-h1`, use source
`3069fb9af8749cd052601691eb7a3369a21c12e0`, Julia 1.12.6, and
`x86_64-linux-gnu`. The frozen report checkout contains only the Standard and
Partial-FFT rows selected from those complete four-receiver jobs.

| Pilot | Manifest | Config | Frames | Completion | Frozen Standard rows |
| --- | --- | --- | --- | --- | --- |
| p025 | `81e56101777e192100a09bcd45d1d8b46d4df4b2c4f67b4e4b28f843e4196ae6` | `6f1d9c3579c17c377a8372cc6f58c1509765fe49fb95d020fc3f6cf7eb66a3da` | `7588b4f26abc2e71c6b2b3ccca560a4f31807064208f39f6d5f264878b8df182` | `18822b9c5fc0d55528902bfbfd83aa4e7e1b891efa4a93d651f7f1681a3d7a75` | `bfee462ffed0beb4c66cbb66201d0881d8b98f78bd27c3c56ade7628dc6c3719` |
| p05 | `5fb743ffd1bab016a4f90c107a456638dcd0dbf0a6a53336bf9425aac81fff1b` | `d1478b68d08fb2468b8b748a9dedf092bb9b5ac629d9a83840eb03c604666bba` | `d898d3091d3441db4754a735a2e723d8804ebea68d28a8d10a8df7edc3591f8f` | `5ac551ff835a9a38060078c0846690c8b655dc47413361da4875896c5b17a998` | `5fec6bf5191dfd9e8f9090e5fb10c0dd69ae73c1eea70ed0e489846da9fa2425` |
| p075 | `209a583f43762f9094be2d93ad8a5911ed5cd7ae08edc0cc9f2b0631dfb2a422` | `84d6bcc588e11153213a0a0b27b178117d332e5a2375a22c3b52d65b0d073952` | `07dda3507591818e7868e53fdc6d79b5b485513bdc5c14b706b54ed5355e5403` | `2e00006e26970a1e60534c009da5a1e5cf2e3646c23c72618ab5a34a6f130891` | `af915befeba0ef96431a2253f3374b679c256469eba79f09e84cab29e10afc7a` |
| p12 | `c3d9cebcef08ea837a87fd656f603bf6ff90a6a96e96537e1c8f4af4d3f10e09` | `911e9880d5f99083e39dc055327e4e62417e8fcf9b8184ed5c8486dacb5ae90e` | `4a253fa9c7431c9f9733773b619fa9a29ee985211d9b3236968c857ad4212aab` | `06ad15e210ebc71c7eb7a3c8a18f7b1308403e136c03900ded624029a6f84dc0` | `e1dc19b122c976cdd1692c009028dc737a6a48bec075ee2fe7ce9029cc44706f` |
| p15 | `89cdb8ad45a7c3547d04378e2bb7d39739c766cda8eed5c1a7f7378c1bcbffd7` | `c4620bce5a9a5913d5e7ca32e1f88c9eebfed9343a87af7a7eb118f44973e976` | `3e5bda4d85a24c0c88f3ddfb1f37981e1d075f85f605d4565cd58af7747fde70` | `3b1c4f80c521348c7631dbbd14d7d8328afb35c928fd20c6c91ebbe835b6d376` | `6403a478e1e425182b52899494286f36900bd8b48028bf0fb909c3cc96a35d63` |

The Red 3 capture has 191,566,442 bytes and SHA-256
`e3e4e53e96ec361e3df492616ae3f024727f039b5e5b1405dd709c8265798179`.

## Registered Linux Red3/H1 canaries

The five frame-1, 0-dB input records are pinned from authenticated Linux runs
dated 2026-10-09. Only their payload, physical-waveform, noise, received,
corrected, snapshot, reference-power, and acquisition fields are reused; none
of their historical receiver decisions or BER values enter this campaign.
Their registered canary-set SHA-256 is
`c1afbfa6aa6cab6edafc8aeeb6fa03aa18931708d8f006b51eef23c573bc8ff1`.
After the controller-004 gate opens, `run-input-gate` must independently reconstruct and
match all five records before the anchor or a scientific shard may run.

For every scientific case, the runner checks the payload, seeds, snapshot,
capture, configuration, and acquisition schedule against the corresponding
historical Standard row. Historical floating-waveform hashes remain audit
fields rather than byte-equality gates. Exact Linux waveform and
`corrected_sha256` equality is required at the five registered canary points.

## Required execution order and stop rules

1. After all three predecessor digests are registered, `preflight` authenticates clean
   source, canonical jobs, frozen Standard rows, module stack, and five
   generated pilot layouts without opening a Red capture or authenticating
   predecessor receipts.
2. `run-input-gate` authenticates both
   controller 004 and both H3 completions, acquires the Route-3 lock, and
   recomputes the five Red3/H1
   canaries without a decoder or CAJODE solve.
3. `run-anchor` reproduces the excluded 200-update Red 1/hydrophone 1 gate.
4. `run-all` executes the five Red3/H1 shards at the 50-update limit and
   aggregates only after all 3,760 immutable completions exist.

A started-only case, terminal harness failure, failed gate, failed anchor, or
integrity difference terminates attempt 001. No failed stage or case may be
deleted, patched, or rerun under this attempt ID.

## Claim boundary

A complete aggregate may report CAJODE information BER from the receiver's
returned hard decisions, the fraction of the 47 attempts at each SNR for which
the returned information bits equal the transmitted information bits, strict
acceptance counts, coverage, and runtime. This single capture/hydrophone result
does not by itself establish receiver superiority, causal gain, population
performance, speed, or complexity.
