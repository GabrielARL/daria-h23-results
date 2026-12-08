# R3-CAJODE-RED3-H2-BER-001

Approval `APP-RED3H2-BER-01` authorizes preparation and queued execution of
the Red 3, hydrophone 2 campaign after both Red3/H1 receiver campaigns
complete. This is Red3/H2 attempt 001; it has its own source, result tree, and
immutable receipts.

## Registered experiment

- Receiver: the frozen CAJODE implementation pinned by the repository
  manifest and CAJODE submodule.
- Scientific path: Red 3, hydrophone 2 only.
- Pilot labels: 2.5%, 5%, 7.5%, 12%, and 15%.
- Grid: SNR `0:2:30` dB and frames 1:47, giving 752 cases per pilot and
  3,760 cases in total.
- Budget: at most 50 CAJODE updates per scientific case, with CRC,
  parity-check, and known-bit acceptance checks and no wall-clock cutoff.
- Seeds: payload `4 + 100000*capture + frame`; noise
  `4 + 10000000 + 100000*capture + 1000*hydrophone + frame`.
- Excluded gate: p075, Red 1/hydrophone 1, frame 2, 18 dB, with the full
  200-update limit. It is never substituted for a Red3/H2 scientific case.
- Concurrency: one Julia, BLAS, and FFTW thread; every Red-data stage holds
  `/tmp/jadejcade-r3-exclusive.lock` nonblockingly.

## Red3/H1 continuation gate

No Red3/H2 Red-data stage may begin until the Red3/H1 successor controller records
`COMPLETE.toml`, both Red3/H1 aggregate receipts are complete, all three
SHA-256 digests are registered in the runner, and the common Route-3 lock is
free. The expected paths are:

- Red3/H1 successor controller:
  `/home/gabiel/Documents/GitHub/JadeJcade-runs/supervisors/red3h1-after-red2h3-003/COMPLETE.toml`

- CAJODE:
  `/home/gabiel/Documents/GitHub/CAJODE_simulations-worktrees/r3-cajode-red3h1-ber-001-20261022/results/cajode-red3-h1-ber-001/completion.toml`
- JADE:
  `/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-jade-red3h1-ber-001/completion.toml`

The immutable recovery-controller receipt under
`APP-RED3H1-BER-RECOVERY-01` and the CAJODE and JADE attempt-001 receipts under
the scientific approval `APP-RED3H1-BER-01` are registered by deterministic
source finalization after the Red3/H1 controller completes. Preflight
remains a no-Red source and generated-layout check: it does not open any
predecessor receipt.

## Canonical historical Red3/H2 evidence

The canonical checkout is
`/home/gabiel/Documents/GitHub/JunaV2-publish-n1024r5-h1` at
`e3b2406a8f37543041f04b412051a0a6978167cf`. All five jobs are under
`20260911-desktop-18to2oc-n1024-red234-fixed-h2`, use source
`3069fb9af8749cd052601691eb7a3369a21c12e0`, Julia 1.12.6, and
`x86_64-w64-mingw32`. The frozen report checkout contains only the Standard and
Partial-FFT rows selected from those complete four-receiver jobs.

| Pilot | Manifest | Config | Frames | Completion | Frozen Standard rows |
| --- | --- | --- | --- | --- | --- |
| p025 | `9b87ba39d20e45d012b04114f77e4bf665eed26fd96e4a80baadf0e10b2ae0d6` | `d8cfafc81d4dd6fbfd835d3649ad4c42a632794eebf6b2e304aea99884205f51` | `5483e3f69dd05bd1bffe94d7166a6596e53501806ff522269cb381827c347e61` | `c89ffe62dd59a1959b38fd9b6c1da4e80ba777a301290b83c33b2907b0d2001b` | `2b7a106b470b3492d2c63eb223f41714946bb9ca1bb2d79c6593f52e952b2b2e` |
| p05 | `2b4de1cfd3f4ccb3f6f130d5dc48cc24144ff344d1c6ca24b5ed28ffac49f00b` | `7ff269a658430ceb78870f864df0d48f73a6788907ea90b2043919905b2f0952` | `d525ac8784e3c229af524f4eecff1a0816058ac2e84dff9b45a2f83b3de1c859` | `647c7951935f4eb9d10ee9972544280e94f19238c5611d3f1dd3ab6d7c943d9a` | `c3d25ea3573fdb74bd9c9e24a86f2a51e943e8153732c925220ac35a48804fd4` |
| p075 | `9eb63c19655b80f8d298e8e58139afcf4d7e79fb8ab9d5bfac4bdaba84b258f9` | `4454ca56da8d35df045de481248bb8b411aa1bc6a2797b6f6f66296654f47b23` | `b9f7038c07b8e4217cf7ec5ea9183955ba55f8d4236302489e74ce6f2c03acac` | `53fbb54a627fd054aa0081486261f5b42e335cdf93ecb1b7f9e274359497eab6` | `65740eaa7ba77d3d6a8220a0a6e946ccb14ab86a975eba6985907e3835b6268a` |
| p12 | `5615fa424c0a26cb8fe0d1e06ac3c2ebdccb4322c2e183ec859d759d8f9f8fc7` | `632ce788a327061d75a8136f4a83608d928b532a4354e2a53cdb99f9936aa799` | `753eae00bb2c22edb679077ca1490e087885965f84ac3a0910ef897d55220f7f` | `9adf67388233fcca61cfef580dd598ea8d339c222acb69406f94992851e3d16e` | `c64b4e84be6c22f0b6cdab8f084788df10067208925e9039a0bb97ac7bf67d16` |
| p15 | `6f67784010c1c9204280afca4ad2b62f0bfbd4763007c76151c363cfdcc3c2da` | `63949b0e022b4b6f88fec460406fed4d2ae0a5f1a79b99d25abb901bd8043933` | `9073284277fc3e4717ebaf2a60eddb252bfa75dda9b2f843ca4e70a6827b7162` | `a40110251b002dfe02afae21ee4de1fe45dce318c03521e80e29ee8385d9a3d8` | `9610e276a6f23955fe2a9024cf624e50705d5760a90bb331dee505aaf3f4496e` |

The Red 3 capture has 191,566,442 bytes and SHA-256
`e3e4e53e96ec361e3df492616ae3f024727f039b5e5b1405dd709c8265798179`.

## Registered Linux Red3/H2 canaries

The five frame-1, 0-dB input records are pinned from authenticated Linux runs
dated 2026-10-09. Only their payload, physical-waveform, noise, received,
corrected, snapshot, reference-power, and acquisition fields are reused; none
of their historical receiver decisions or BER values enter this campaign.
Their registered canary-set SHA-256 is
`6573ccdba358805c342abf2b75a86e5e5455e753ba5da37409869ec2e6abf093`.
After the Red3/H1 successor controller gate opens, `run-input-gate` must independently reconstruct and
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
   the Red3/H1 controller and both H1 completions, acquires the Route-3 lock, and
   recomputes the five Red3/H2
   canaries without a decoder or CAJODE solve.
3. `run-anchor` reproduces the excluded 200-update Red 1/hydrophone 1 gate.
4. `run-all` executes the five Red3/H2 shards at the 50-update limit and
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
