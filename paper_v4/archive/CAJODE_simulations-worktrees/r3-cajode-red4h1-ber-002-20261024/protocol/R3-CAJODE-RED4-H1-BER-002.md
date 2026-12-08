# R3-CAJODE-RED4-H1-BER-002

Approval `APP-RED4H1-BER-01` authorizes preparation and queued execution of
the Red 4, hydrophone 1 campaign after both Red-3/H3 receiver campaigns
complete. This is Red4/H1 attempt 002; it has its own source, result tree, and
immutable receipts.

## Attempt-001 terminal boundary and recovery

Attempt `R3-CAJODE-RED4-H1-BER-001` terminally failed during source-only
preflight because its new worktree had not initialized `vendor/CAJODE`. It
opened no Red data, ran no input gate, anchor, scientific case, or receiver,
and produced no BER result. Its source commit is
`b08a6293e01091c0dfddd05ccaf33910dbdb374d`; its immutable preflight
stage-started and terminal-failure SHA-256 digests are, respectively,
`cf1d6781bfae7369ef1b152cbcfa73e689c9c0511c7354459016382dd0278cd9` and
`eb9b99a2cef2a62eb5f31e39f783f9082ea4de23806af7837dd074ee720ddfa3`.

Attempt 002 uses the same approved scientific configuration but a new source
and result identity. It authenticates the attempt-001 terminal boundary and
requires an initialized, clean CAJODE submodule before execution. The recovery
supervisor is `red4h1-after-red3h3-002`; no attempt-001 artifact is reused as
scientific output.

## Registered experiment

- Receiver: the frozen CAJODE implementation pinned by the repository
  manifest and CAJODE submodule.
- Scientific path: Red 4, hydrophone 1 only.
- Pilot labels: 2.5%, 5%, 7.5%, 12%, and 15%.
- Grid: SNR `0:2:30` dB and frames 1:47, giving 752 cases per pilot and
  3,760 cases in total.
- Budget: at most 50 CAJODE updates per scientific case, with CRC,
  parity-check, and known-bit acceptance checks and no wall-clock cutoff.
- Seeds: payload `4 + 100000*capture + frame`; noise
  `4 + 10000000 + 100000*capture + 1000*hydrophone + frame`.
- Excluded gate: p075, Red 1/hydrophone 1, frame 2, 18 dB, with the full
  200-update limit. It is never substituted for a Red4/H1 scientific case.
- Concurrency: one Julia, BLAS, and FFTW thread; every Red-data stage holds
  `/tmp/jadejcade-r3-exclusive.lock` nonblockingly.

## Red-3/H3 continuation gate

No Red4/H1 Red-data stage may begin until recovery controller 003 records
`COMPLETE.toml`, both Red-3/H3 aggregate receipts are complete, all three
SHA-256 digests are registered in the runner, and the common Route-3 lock is
free. The expected paths are:

- Controller 003:
  `/home/gabiel/Documents/GitHub/JadeJcade-runs/supervisors/red3h3-after-red3h2-003/COMPLETE.toml`

- CAJODE:
  `/home/gabiel/Documents/GitHub/CAJODE_simulations-worktrees/r3-cajode-red3h3-ber-001-20261022/results/cajode-red3-h3-ber-001/completion.toml`
- JADE:
  `/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-jade-red3h3-ber-001/completion.toml`

The immutable controller receipt under `APP-RED3H3-BER-RECOVERY-02` and the
CAJODE and JADE attempt-001 receipts under `APP-RED3H3-BER-01` are registered
by deterministic source finalization after controller 003 completes. Preflight
remains a no-Red source and generated-layout check: it does not open any
predecessor receipt.

## Canonical historical Red4/H1 evidence

The canonical checkout is
`/home/gabiel/Documents/GitHub/JunaV2-publish-n1024r5-h1` at
`e3b2406a8f37543041f04b412051a0a6978167cf`. All five jobs are under
`20260911-thinkpad-n1024-red234-fixed-h1`, use source
`3069fb9af8749cd052601691eb7a3369a21c12e0`, Julia 1.12.6, and
`x86_64-linux-gnu`. The frozen report checkout contains only the Standard and
Partial-FFT rows selected from those complete four-receiver jobs.

| Pilot | Manifest | Config | Frames | Completion | Frozen Standard rows |
| --- | --- | --- | --- | --- | --- |
| p025 | `059b911ea25a5fd6b765ff73e8c18d14a8f40f26f3be78da3397ef30f2906c35` | `6f1d9c3579c17c377a8372cc6f58c1509765fe49fb95d020fc3f6cf7eb66a3da` | `d74ff252b840938d64c6c4ca775c0efd024bd193edfcd5bc22c6ad85169f7026` | `79172e1c8dca09a688c900082dd344be3cbf5d6c0d8efe030195edaf96b823b2` | `8fce1a16c19259140442707611fe0968c66032fcc4cf79c525e6a9df6d51d580` |
| p05 | `05c74fc5293d6b1e101721b75cdfa5e17e91084627d20289b094649d95471662` | `d1478b68d08fb2468b8b748a9dedf092bb9b5ac629d9a83840eb03c604666bba` | `e2b919bf856a711b027191b65db8255059147fc1ea95dd1bcb0b3d2a971402d6` | `584a2ffa0727c7adf56bd2e8cb8eac83ea8fcfc8270e3916092e5fec3be3b19b` | `3449445746dc2c8c3e1ae23cfb46a5dd7b2c89473953f0da9048fbbf317ae9a5` |
| p075 | `d8bf43d4dad669040af3782df87150a35aee71e34ca084f2ef5b49dec348b6d7` | `84d6bcc588e11153213a0a0b27b178117d332e5a2375a22c3b52d65b0d073952` | `bdb77fa58ad4dc63bee0fcc3d304a31f39a66bc8166b159c885789067b267e56` | `571cf4d42c1407e74dfbaf8a47602df7a084d7c345a44a6650b6f4ea8590b647` | `01b6bcfd4c12b9b7f2e96f9d46f8dc6e8e5b6b6c7ac74f206acf6ca531b796cd` |
| p12 | `49392757d86df004af1b75daa7f15a5fb291d1ae69bbaf5d5dac60b594a18313` | `911e9880d5f99083e39dc055327e4e62417e8fcf9b8184ed5c8486dacb5ae90e` | `5a93330868aa4fe6b23c972872dba31ea16cbb51712e29a251a8522bb660986b` | `fa3f06c95e37040e4ed2c06833e28afc4ea71c46cf3c3071b33d16eea3bb0c4d` | `64fd23f773cdea3b4215b53497e45a498cdb3653717833646fe71d9fc26debd2` |
| p15 | `76d9a0071b119b66cfb49596c5fc5be1849a1f27f64e9d15cad7eaffac914bd1` | `c4620bce5a9a5913d5e7ca32e1f88c9eebfed9343a87af7a7eb118f44973e976` | `91b9a363e9601df2b24480d3e3969936adacb2174de7d33b850121ac6a811172` | `38278968aed698de72c834af1d085a7926a2bf7cef594d7f8adf17173c7ccdd4` | `d6aec7c0225712502885000a7c692953d12bb7dc42c7e862cbc831c8816710c0` |

The Red 4 capture has 191,566,442 bytes and SHA-256
`115ac3d1ae8b067858192f32a3fcfd073ee0220b3e2d0f5a6dc1dc7460bd27aa`.

## Registered Linux Red4/H1 canaries

The five frame-1, 0-dB input records are pinned from authenticated Linux runs
dated 2026-10-09. Only their payload, physical-waveform, noise, received,
corrected, snapshot, reference-power, and acquisition fields are reused; none
of their historical receiver decisions or BER values enter this campaign.
Their registered canary-set SHA-256 is
`795f4243ec5d7aa6fd72ffa176b7461b77e7cea91c74ecd50746b7446b33e04a`.
After the controller-003 gate opens, `run-input-gate` must independently reconstruct and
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
   controller 003 and both H3 completions, acquires the Route-3 lock, and
   recomputes the five Red4/H1
   canaries without a decoder or CAJODE solve.
3. `run-anchor` reproduces the excluded 200-update Red 1/hydrophone 1 gate.
4. `run-all` executes the five Red4/H1 shards at the 50-update limit and
   aggregates only after all 3,760 immutable completions exist.

A started-only case, terminal harness failure, failed gate, failed anchor, or
integrity difference terminates attempt 002. No failed stage or case may be
deleted, patched, or rerun under this attempt ID.

## Claim boundary

A complete aggregate may report CAJODE information BER from the receiver's
returned hard decisions, the fraction of the 47 attempts at each SNR for which
the returned information bits equal the transmitted information bits, strict
acceptance counts, coverage, and runtime. This single capture/hydrophone result
does not by itself establish receiver superiority, causal gain, population
performance, speed, or complexity.
