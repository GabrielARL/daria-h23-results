# R3-CAJODE-RED3-H3-BER-001

Approval `APP-RED3H3-BER-01` authorizes preparation and queued execution of
the Red 3, hydrophone 3 campaign after the Red-3/H2 successor controller and both receiver campaigns
complete. This is Red3/H3 attempt 001; it has its own source, result tree, and
immutable receipts.

## Registered experiment

- Receiver: the frozen CAJODE implementation pinned by the repository
  manifest and CAJODE submodule.
- Scientific path: Red 3, hydrophone 3 only.
- Pilot labels: 2.5%, 5%, 7.5%, 12%, and 15%.
- Grid: SNR `0:2:30` dB and frames 1:47, giving 752 cases per pilot and
  3,760 cases in total.
- Budget: at most 50 CAJODE updates per scientific case, with CRC,
  parity-check, and known-bit acceptance checks and no wall-clock cutoff.
- Seeds: payload `4 + 100000*capture + frame`; noise
  `4 + 10000000 + 100000*capture + 1000*hydrophone + frame`.
- Excluded gate: p075, Red 1/hydrophone 1, frame 2, 18 dB, with the full
  200-update limit. It is never substituted for a Red3/H3 scientific case.
- Concurrency: one Julia, BLAS, and FFTW thread; every Red-data stage holds
  `/tmp/jadejcade-r3-exclusive.lock` nonblockingly.

## Red-3/H2 continuation gate

No Red3/H3 Red-data stage may begin until the Red-3/H2 successor controller and
both receiver aggregate receipts are complete, all three SHA-256 digests are
registered in the runner, and the common Route-3 lock is free. The expected
paths are:

- Controller:
  `/home/gabiel/Documents/GitHub/JadeJcade-runs/supervisors/red3h2-after-red3h1-005/COMPLETE.toml`

- CAJODE:
  `/home/gabiel/Documents/GitHub/CAJODE_simulations-worktrees/r3-cajode-red3h2-ber-001-20261022/results/cajode-red3-h2-ber-001/completion.toml`
- JADE:
  `/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-jade-red3h2-ber-001/completion.toml`

The immutable completion digests from CAJODE and JADE attempt 001 under
`APP-RED3H2-BER-01`, plus the H2 recovery-controller completion digest under
`APP-RED3H2-BER-RECOVERY-02`, remain
`UNREGISTERED` in the prepared source. They are registered by deterministic
source finalization only after the authenticated H2 completion snapshot becomes
available. Preflight remains fail-closed until that finalization.

## Canonical historical Red3/H3 evidence

The canonical checkout is
`/home/gabiel/Documents/GitHub/JunaV2-publish-n1024r5-h1` at
`e3b2406a8f37543041f04b412051a0a6978167cf`. All five jobs are under
`20260911-desktop-biiaja2-n1024-red234-fixed-h3`, use source
`2722a7586b4020596cf5661e7f23476036a6b628`, Julia 1.12.6, and
`x86_64-w64-mingw32`. The frozen report checkout contains only the Standard
and Partial-FFT rows selected from those complete four-receiver jobs.

| Pilot | Manifest | Config | Frames | Completion | Frozen Standard rows |
| --- | --- | --- | --- | --- | --- |
| p025 | `fbf31fe43c11ef94d692f88d8d61abf1e13df9a5b01977b2b8069158800e2202` | `d8cfafc81d4dd6fbfd835d3649ad4c42a632794eebf6b2e304aea99884205f51` | `56cc110bb970697873f2076ab53aeab87f4db92e529a923d201fe38a52450ba9` | `5868398fa83e5a5fa3b56314c180086e3120a1ad0c48507837a19339f3b17802` | `9e1c82a4c47847fc829396328eb006ed2a2072a7ad4732dd92e2eccf29181840` |
| p05 | `5216819337e7b68eed3430024f27bfe9e89970250aadfcfa9c726cc79e3323e0` | `7ff269a658430ceb78870f864df0d48f73a6788907ea90b2043919905b2f0952` | `82548d91b964565f46362582b130923ba74d5fb5039e35c61b53d080bf6c5a95` | `86182ba33bbc1d652d22eab7ae54c0520d69ab629dab6a6bda673e43a227f72c` | `01589c2da7e715c39084143ee1cbe505d2dfaa1aabe434ab468c1c464afc0e57` |
| p075 | `01e2d92e9b5241af8235df2a99737f1b237db27d681522e33e56af7ba58f267c` | `4454ca56da8d35df045de481248bb8b411aa1bc6a2797b6f6f66296654f47b23` | `d40765bada48f92718a2eda0b503ef35dfa3045a9f5800acb38dae4aff34d6fd` | `c0715fba5908f5b69544c7e49daab0ba584a9f5e91f94a859a0c46d743659112` | `41d66b03bf55102a4fb3aff2a196f50c10875c4eff08650430d7c293182fcaef` |
| p12 | `8efc3144d0ad43bf8020b767c8ec906cfd128e8881dfb10e23ba1a9439121a01` | `632ce788a327061d75a8136f4a83608d928b532a4354e2a53cdb99f9936aa799` | `a1536a4aaa451c5fb39234e366fa5c22e1d02bc470884e8dc1927fefcee188a2` | `17c77406ad9d2d80461885c55f3c54e4a654cd4854d36f893a5e0fe02c82a4a0` | `30ff4289aea88b756b96a0b1838b4abcd8ca2ea4d3b5c9aa8c8e5a3384c2309e` |
| p15 | `2ce4e798eeb4d249d4d1246e0a26489acc8fc7548193269d50af6b31aca86387` | `63949b0e022b4b6f88fec460406fed4d2ae0a5f1a79b99d25abb901bd8043933` | `6b2e428a661080e1c259c8c8bc9ee2a0dce7beaedacef10025d2717e5b88b76d` | `0d47e9903bc945b8f8668e6b73d1100531b0054ca777c4e8a17f300b0357dbad` | `311986d30e541de52d5c87ccf4518b137e58d1f300c5e5abd1ed0fa4b41918a2` |

The Red 3 capture has 191,566,442 bytes and SHA-256
`e3e4e53e96ec361e3df492616ae3f024727f039b5e5b1405dd709c8265798179`.

## Registered Linux Red3/H3 canaries

The five frame-1, 0-dB input records are pinned from authenticated Linux runs
dated 2026-10-09. Only their payload, physical-waveform, noise, received,
corrected, snapshot, reference-power, and acquisition fields are reused; none
of their historical receiver decisions or BER values enter this campaign.
Their registered canary-set SHA-256 is
`b3d79dba0f55027f6be9dd8cb186b98a811b5a09a4a487ffe5154b24723002b2`.
After the H2 gate opens, `run-input-gate` must independently reconstruct and
match all five records before the anchor or a scientific shard may run.

For every scientific case, the runner checks the payload, seeds, snapshot,
capture, configuration, and acquisition schedule against the corresponding
historical Standard row. Historical Windows floating-waveform hashes remain
audit fields rather than byte-equality gates. Exact Linux waveform and
`corrected_sha256` equality is required at the five registered canary points.

## Required execution order and stop rules

1. After all three H2 digests are registered, `preflight` authenticates clean
   source, canonical jobs, frozen Standard rows, module stack, and five
   generated pilot layouts without opening a Red capture or authenticating
   predecessor receipts.
2. `run-input-gate` authenticates the H2 controller and both receiver
   completions, acquires the Route-3 lock, and recomputes the five Red3/H3
   canaries without a decoder or CAJODE solve.
3. `run-anchor` reproduces the excluded 200-update Red 1/hydrophone 1 gate.
4. `run-all` executes the five Red3/H3 shards at the 50-update limit and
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
