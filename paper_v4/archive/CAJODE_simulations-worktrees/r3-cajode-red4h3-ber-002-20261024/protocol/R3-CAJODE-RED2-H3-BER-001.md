# R3-CAJODE-RED2-H3-BER-001

Approval `APP-RED2H3-BER-01` authorizes preparation and queued execution of
the Red 2, hydrophone 3 campaign after both Red-2/H2 receiver campaigns
complete. This is Red2/H3 attempt 001; it has its own source, result tree, and
immutable receipts.

## Registered experiment

- Receiver: the frozen CAJODE implementation pinned by the repository
  manifest and CAJODE submodule.
- Scientific path: Red 2, hydrophone 3 only.
- Pilot labels: 2.5%, 5%, 7.5%, 12%, and 15%.
- Grid: SNR `0:2:30` dB and frames 1:47, giving 752 cases per pilot and
  3,760 cases in total.
- Budget: at most 50 CAJODE updates per scientific case, with CRC,
  parity-check, and known-bit acceptance checks and no wall-clock cutoff.
- Seeds: payload `4 + 100000*capture + frame`; noise
  `4 + 10000000 + 100000*capture + 1000*hydrophone + frame`.
- Excluded gate: p075, Red 1/hydrophone 1, frame 2, 18 dB, with the full
  200-update limit. It is never substituted for a Red2/H3 scientific case.
- Concurrency: one Julia, BLAS, and FFTW thread; every Red-data stage holds
  `/tmp/jadejcade-r3-exclusive.lock` nonblockingly.

## Red-2/H2 continuation gate

No Red2/H3 Red-data stage may begin until both Red-2/H2 aggregate receipts are
complete, their SHA-256 digests are registered in the runner, and the common
Route-3 lock is free. The expected paths are:

- CAJODE:
  `/home/gabiel/Documents/GitHub/CAJODE_simulations-worktrees/r3-cajode-red2h2-ber-003-20261020/results/cajode-red2-h2-ber-003/completion.toml`
- JADE:
  `/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-jade-red2h2-ber-001/completion.toml`

The immutable completion digests from CAJODE attempt 003 under `APP-RED2H2-BER-RESTART-01` and JADE attempt 001 under `APP-RED2H2-BER-01`
are registered by deterministic source finalization after the authenticated H2
successor completion snapshot becomes available. Preflight remains a no-Red
source and generated-layout check: it does not open either predecessor receipt.

## Canonical historical Red2/H3 evidence

The canonical checkout is
`/home/gabiel/Documents/GitHub/JunaV2-publish-n1024r5-h1` at
`e3b2406a8f37543041f04b412051a0a6978167cf`. All five jobs are under
`20260911-desktop-biiaja2-n1024-red234-fixed-h3`, use source
`2722a7586b4020596cf5661e7f23476036a6b628`, Julia 1.12.6, and
`x86_64-w64-mingw32`. The frozen report checkout contains only the Standard
and Partial-FFT rows selected from those complete four-receiver jobs.

| Pilot | Manifest | Config | Frames | Completion | Frozen Standard rows |
| --- | --- | --- | --- | --- | --- |
| p025 | `5ce996c50aecab84535f5235680ee9c90f9f32f994398333e265d8f246f557c7` | `d8cfafc81d4dd6fbfd835d3649ad4c42a632794eebf6b2e304aea99884205f51` | `ebcffcfbf0b4a22b22a6c4ff47d41f35b29ec807af1afa2aff7458357cf16e37` | `3392b8b3b4b0e5e6346248d6f34485d304b3671db08c5daf33e2e48ca08f5c84` | `f8adc795d3522a5a41961db85354ef6acf03ecbeb0b3affe7ce98a47b18062aa` |
| p05 | `b7cc8aa13ad3c7d13918246c32206e01b93461a45e825967974b945f03989c43` | `7ff269a658430ceb78870f864df0d48f73a6788907ea90b2043919905b2f0952` | `25b10b8e1f34b3ac565b986c1383deb1ca62152e7fa79d446f6eb281cf065797` | `5a9ef0b7e68c3388add7259b15c2aacad3da0c1c5a322eee39816d1accc3ca52` | `6904ebff8f56741077800192a5072047cfc3c15b5668301413ae4bfbdcda1f97` |
| p075 | `63c8f8bc69e684d0a5180055658221598ffedd0cd6fdd865bef938a69531bc78` | `4454ca56da8d35df045de481248bb8b411aa1bc6a2797b6f6f66296654f47b23` | `fc681349ec21c14a3995fd18631a43a851b1c4a57b33a8067aa8fa49b9b57385` | `602fc83249c4aed9565acfe7a9590497c5643abd5f3b8cbe60970d35eb9b45f4` | `44fc16bf4c15550ed4883bfeabe6dfdbab3b8d909af63a7d879438de5cde6c3c` |
| p12 | `c09856e9213a6af6102168abce205e3555bf6cca1dd6a539941aaab35540f3f6` | `632ce788a327061d75a8136f4a83608d928b532a4354e2a53cdb99f9936aa799` | `d0dd1a312da1a923702662270560c627a0f2f2afec52c4badf9f061dd25b7365` | `5c56d47a0bce9e578411b6e8d955586aaa0a12117c3a0bcbe400270da1b041c8` | `45de1836c5dd8d2849a24d8e9960c7464c296f743517d688fabf70c9114c07da` |
| p15 | `176985423b96b70f88949be26e5239e77ccc15b0c4a157b1da10528b8ec6dcf4` | `63949b0e022b4b6f88fec460406fed4d2ae0a5f1a79b99d25abb901bd8043933` | `5401e6d61069558cde1e31255f960f8b8e355279e4939576243ec86bc72b7df5` | `9d9db902ef05130101e52f05b7e018002f283d07afb58d2fe7deeda582a145e8` | `82096086783f64b98dd9f388294f66a7b8ab95c881e3a9dfd03315385dd5416c` |

The Red 2 capture has 191,566,442 bytes and SHA-256
`0e42027cd51137e0c4519c7a9c109568ab513a5eece1abfc60b0073fe605f6eb`.

## Registered Linux Red2/H3 canaries

The five frame-1, 0-dB input records are pinned from authenticated Linux runs
dated 2026-10-09. Only their payload, physical-waveform, noise, received,
corrected, snapshot, reference-power, and acquisition fields are reused; none
of their historical receiver decisions or BER values enter this campaign.
Their registered canary-set SHA-256 is
`c1afbfa6aa6cab6edafc8aeeb6fa03aa18931708d8f006b51eef23c573bc8ff1`.
After the H2 gate opens, `run-input-gate` must independently reconstruct and
match all five records before the anchor or a scientific shard may run.

For every scientific case, the runner checks the payload, seeds, snapshot,
capture, configuration, and acquisition schedule against the corresponding
historical Standard row. Historical Windows floating-waveform hashes remain
audit fields rather than byte-equality gates. Exact Linux waveform and
`corrected_sha256` equality is required at the five registered canary points.

## Required execution order and stop rules

1. After both H2 digests are registered, `preflight` authenticates clean
   source, canonical jobs, frozen Standard rows, module stack, and five
   generated pilot layouts without opening a Red capture or authenticating
   predecessor receipts.
2. `run-input-gate` authenticates both
   H2 completions, acquires the Route-3 lock, and recomputes the five Red2/H3
   canaries without a decoder or CAJODE solve.
3. `run-anchor` reproduces the excluded 200-update Red 1/hydrophone 1 gate.
4. `run-all` executes the five Red2/H3 shards at the 50-update limit and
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
