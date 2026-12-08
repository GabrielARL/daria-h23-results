# R3-CAJODE-RED4-H2-BER-001

Approval `APP-RED4H2-BER-01` authorizes preparation and queued execution of
the Red 4, hydrophone 2 campaign after both Red4/H1 receiver campaigns
complete. This is Red4/H2 attempt 001; it has its own source, result tree, and
immutable receipts.

## Registered experiment

- Receiver: the frozen CAJODE implementation pinned by the repository
  manifest and CAJODE submodule.
- Scientific path: Red 4, hydrophone 2 only.
- Pilot labels: 2.5%, 5%, 7.5%, 12%, and 15%.
- Grid: SNR `0:2:30` dB and frames 1:47, giving 752 cases per pilot and
  3,760 cases in total.
- Budget: at most 50 CAJODE updates per scientific case, with CRC,
  parity-check, and known-bit acceptance checks and no wall-clock cutoff.
- Seeds: payload `4 + 100000*capture + frame`; noise
  `4 + 10000000 + 100000*capture + 1000*hydrophone + frame`.
- Excluded gate: p075, Red 1/hydrophone 1, frame 2, 18 dB, with the full
  200-update limit. It is never substituted for a Red4/H2 scientific case.
- Concurrency: one Julia, BLAS, and FFTW thread; every Red-data stage holds
  `/tmp/jadejcade-r3-exclusive.lock` nonblockingly.

## Red4/H1 continuation gate

No Red4/H2 Red-data stage may begin until the Red4/H1 successor controller records
`COMPLETE.toml`, both Red4/H1 aggregate receipts are complete, all three
SHA-256 digests are registered in the runner, and the common Route-3 lock is
free. The expected paths are:

- Red4/H1 successor controller:
  `/home/gabiel/Documents/GitHub/JadeJcade-runs/supervisors/red4h1-after-red3h3-002/COMPLETE.toml`

- CAJODE:
  `/home/gabiel/Documents/GitHub/CAJODE_simulations-worktrees/r3-cajode-red4h1-ber-002-20261024/results/cajode-red4-h1-ber-002/completion.toml`
- JADE:
  `/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-jade-red4h1-ber-001/completion.toml`

The immutable controller receipt, CAJODE attempt-002 receipt, and JADE
attempt-001 receipt under `APP-RED4H1-BER-01` are registered by deterministic
source finalization after the Red4/H1 controller completes. Preflight
remains a no-Red source and generated-layout check: it does not open any
predecessor receipt.

## Canonical historical Red4/H2 evidence

The canonical checkout is
`/home/gabiel/Documents/GitHub/JunaV2-publish-n1024r5-h1` at
`e3b2406a8f37543041f04b412051a0a6978167cf`. All five jobs are under
`20260911-desktop-18to2oc-n1024-red234-fixed-h2`, use source
`3069fb9af8749cd052601691eb7a3369a21c12e0`, Julia 1.12.6, and
`x86_64-w64-mingw32`. The frozen report checkout contains only the Standard and
Partial-FFT rows selected from those complete four-receiver jobs.

| Pilot | Manifest | Config | Frames | Completion | Frozen Standard rows |
| --- | --- | --- | --- | --- | --- |
| p025 | `f04cdc892f43e6b06a467d192f37e1ccfa0c84b9e33c23d6b634e8c5a449765a` | `d8cfafc81d4dd6fbfd835d3649ad4c42a632794eebf6b2e304aea99884205f51` | `e0963af7cb6d359df542095bff3589f0c017e9337dc041fef501cdcd6b6f968c` | `d0e87f5a0444eef7b634d8f8af34a183e8c77a8f006491c1b275a6c4bbb0b916` | `cc3d1d55cf7ac985344a41e1dca31a8d1a9b6f7c7b9bcccaeca4eb455fc7c23d` |
| p05 | `f3b2fdd929ca8525844113b05662e16376e10c63209958af54ecba193403d629` | `7ff269a658430ceb78870f864df0d48f73a6788907ea90b2043919905b2f0952` | `00f4ca9f58eeefd48264996bfbaa5a1641733c4fd13f5badd9e47e1bbc530221` | `2bc898f5781f524071e35dd635ee13ddaf98faedc3fa81eb1d25d56391af62be` | `793ba3a5cd92ac093d15f62faca2fbed3b64894d8af1ab5af2aa734cd16c8a12` |
| p075 | `cdb638e78cce4f7792c53b1f4647cadfcc4f6e180898d15fbe231a3977ae4e8a` | `4454ca56da8d35df045de481248bb8b411aa1bc6a2797b6f6f66296654f47b23` | `40fdd6faebdafd8246201a79452de73b9629435bd238f42a3f3e9254bcfac47b` | `165ade1330a9eb26a317774653812b27b2705286fa238e8b0e0f3d1380869334` | `a16328f5059cc9ad5bb30625c029d4981117f60fff9c7c988da1c6fda7d94680` |
| p12 | `df219d15f50709e2e7e5418acdf462c150344d05916c490e27fad62f41de3ea8` | `632ce788a327061d75a8136f4a83608d928b532a4354e2a53cdb99f9936aa799` | `91e296d55b2ba427eb837a2cb54d3b8dfd4c52aa6aa21bb91ee7c4871295bc81` | `d256da9ebeea7bc7e9cc15cc94d45b6d8870b363583426ae6624329f91e6b6dc` | `14d56e6d161685eaeb4bf2965bc2e9a189578eae0abccd926208712ae311db85` |
| p15 | `6954ceafd0962b6a205db44d83c5b45ec036a687b6cf0bc5d0a6bec569162e7a` | `63949b0e022b4b6f88fec460406fed4d2ae0a5f1a79b99d25abb901bd8043933` | `2fbad99dcfd8893250c383e688100e411708dfe6b2077704d7e689cc0984134f` | `37a7de03f892f1182f5e774a4da22a2579abc68cdb24a6159631871260cfec67` | `96e91fc1021c503b26e31b45fb01dd455c92eee458e2a32eb5535577b5fa387b` |

The Red 4 capture has 191,566,442 bytes and SHA-256
`115ac3d1ae8b067858192f32a3fcfd073ee0220b3e2d0f5a6dc1dc7460bd27aa`.

## Registered Linux Red4/H2 canaries

The five frame-1, 0-dB input records are pinned from authenticated Linux runs
dated 2026-10-09. Only their payload, physical-waveform, noise, received,
corrected, snapshot, reference-power, and acquisition fields are reused; none
of their historical receiver decisions or BER values enter this campaign.
Their registered canary-set SHA-256 is
`86c9054ee9fc5385607c75671d3ee12563cb9a125c2895e2011a2db4a0105b40`.
After the Red4/H1 successor controller gate opens, `run-input-gate` must independently reconstruct and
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
   the Red4/H1 controller and both H1 completions, acquires the Route-3 lock, and
   recomputes the five Red4/H2
   canaries without a decoder or CAJODE solve.
3. `run-anchor` reproduces the excluded 200-update Red 1/hydrophone 1 gate.
4. `run-all` executes the five Red4/H2 shards at the 50-update limit and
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
