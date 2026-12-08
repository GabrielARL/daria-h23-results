# R3-CAJODE-RED4-H3-BER-001

Approval `APP-RED4H3-BER-01` authorizes preparation and queued execution of
the Red 4, hydrophone 3 campaign after the Red-4/H2 successor controller and both receiver campaigns
complete. This is Red4/H3 attempt 001; it has its own source, result tree, and
immutable receipts.

## Registered experiment

- Receiver: the frozen CAJODE implementation pinned by the repository
  manifest and CAJODE submodule.
- Scientific path: Red 4, hydrophone 3 only.
- Pilot labels: 2.5%, 5%, 7.5%, 12%, and 15%.
- Grid: SNR `0:2:30` dB and frames 1:47, giving 752 cases per pilot and
  3,760 cases in total.
- Budget: at most 50 CAJODE updates per scientific case, with CRC,
  parity-check, and known-bit acceptance checks and no wall-clock cutoff.
- Seeds: payload `4 + 100000*capture + frame`; noise
  `4 + 10000000 + 100000*capture + 1000*hydrophone + frame`.
- Excluded gate: p075, Red 1/hydrophone 1, frame 2, 18 dB, with the full
  200-update limit. It is never substituted for a Red4/H3 scientific case.
- Concurrency: one Julia, BLAS, and FFTW thread; every Red-data stage holds
  `/tmp/jadejcade-r3-exclusive.lock` nonblockingly.

## Red-4/H2 continuation gate

No Red4/H3 Red-data stage may begin until the Red-4/H2 successor controller and
both receiver aggregate receipts are complete, all three SHA-256 digests are
registered in the runner, and the common Route-3 lock is free. The expected
paths are:

- Controller:
  `/home/gabiel/Documents/GitHub/JadeJcade-runs/supervisors/red4h2-after-red4h1-002/COMPLETE.toml`

- CAJODE:
  `/home/gabiel/Documents/GitHub/CAJODE_simulations-worktrees/r3-cajode-red4h2-ber-001-20261024/results/cajode-red4-h2-ber-001/completion.toml`
- JADE:
  `/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-jade-red4h2-ber-001/completion.toml`

The immutable completion digests from CAJODE and JADE attempt 001 under
`APP-RED4H2-BER-01`; the H2 successor-controller completion digest under
`APP-RED4H2-BER-RECOVERY-01` is source-registered by deterministic finalization from the
authenticated H2 completion snapshot. Preflight remains fail-closed if any
receipt or registered digest changes.

## Canonical historical Red4/H3 evidence

The canonical checkout is
`/home/gabiel/Documents/GitHub/JunaV2-publish-n1024r5-h1` at
`e3b2406a8f37543041f04b412051a0a6978167cf`. All five jobs are under
`20260911-desktop-biiaja2-n1024-red234-fixed-h3`, use source
`2722a7586b4020596cf5661e7f23476036a6b628`, Julia 1.12.6, and
`x86_64-w64-mingw32`. The frozen report checkout contains only the Standard
and Partial-FFT rows selected from those complete four-receiver jobs.

| Pilot | Manifest | Config | Frames | Completion | Frozen Standard rows |
| --- | --- | --- | --- | --- | --- |
| p025 | `9c7f998f55304c41a8470df0a55893e3657e6876d0550dda8e2105f7a2aac83f` | `d8cfafc81d4dd6fbfd835d3649ad4c42a632794eebf6b2e304aea99884205f51` | `1b01918be46b5acfffb8a427cbfdb5818e8226ac5fcc999cdd6bcc6db5f16641` | `32fa33dd7fbf04425cebf69ffd0196ba8e1db35f2f101406125f8d745cae97ba` | `1202a4c81f56eb6f776ab781cc97c694b5955b478dd0d72cfd9d875981617cf6` |
| p05 | `766d79a9d8a9615dc2ef0b90cb3c5b364484741fb0d66bf05e8cd4f67e547643` | `7ff269a658430ceb78870f864df0d48f73a6788907ea90b2043919905b2f0952` | `56bfef234a8740a00f28027f6ace21776a98e033c4e4f9ced501d4a6a73224c8` | `a6db741347515729d5419e10a588ba95b6e49ae16bb7625f22c0e2fc0d107ba4` | `0dacf9297fb14a1f73e0813b7543670f22a1baf82b5d25acca1091fbb3503148` |
| p075 | `b5dce0bc50a0f7ee1b7b1c51a424e325979376bb07bf7543e0c8a1af0d993fd7` | `4454ca56da8d35df045de481248bb8b411aa1bc6a2797b6f6f66296654f47b23` | `9fcad7f124dfc6c12267b5bc10d3b79f2d8ba9420175bda60feb7e4af8c9edd0` | `5bbb1c90e5420f95a9ff8507f239d75ed98d35bc3e132b5182826cb75fd34736` | `844efb825e0c4d1424f4b559518ced7c2bdf0004fe12824eb7bafd0779ec6a82` |
| p12 | `653f33861e0162df7ab3dbda621226db83b61de700df338788349a8381406220` | `632ce788a327061d75a8136f4a83608d928b532a4354e2a53cdb99f9936aa799` | `3d4ff81f7ddc44610d85b844ec4e376c636f6d89ff5e439e6f80320bc0eedf10` | `25e948b2e49553f3b81cdfa73cb40515ae9a4fdab3f6f67076c3ea86bc472adc` | `ab2774947d89a3ecc48d67eb959b2d605693271726f88f2bdd824497a90df38d` |
| p15 | `971d366465e7f2d87b7119052794eb79b96e4bd2dce2deaa46d05853f00d3cfb` | `63949b0e022b4b6f88fec460406fed4d2ae0a5f1a79b99d25abb901bd8043933` | `9d455b2a7e1f3332f702db6f349aa6ef1974363ad97eea7440a1b04af76595e0` | `9f06d0f5b8c6b5d4b520ea6122d46bc46e22e654d0f87c2005fd4a4abd4591e0` | `dfd4e691f91c40287774ec626ce763b992524030a53f7c70f579c691f9f46d44` |

The Red 4 capture has 191,566,442 bytes and SHA-256
`115ac3d1ae8b067858192f32a3fcfd073ee0220b3e2d0f5a6dc1dc7460bd27aa`.

## Registered Linux Red4/H3 canaries

The five frame-1, 0-dB input records are pinned from authenticated Linux runs
dated 2026-10-09. Only their payload, physical-waveform, noise, received,
corrected, snapshot, reference-power, and acquisition fields are reused; none
of their historical receiver decisions or BER values enter this campaign.
Their registered canary-set SHA-256 is
`80b69778b6aa7fd8a443a0f477634c955410ac2df7e4b6e98e860f7472b3f8f4`.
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
   completions, acquires the Route-3 lock, and recomputes the five Red4/H3
   canaries without a decoder or CAJODE solve.
3. `run-anchor` reproduces the excluded 200-update Red 1/hydrophone 1 gate.
4. `run-all` executes the five Red4/H3 shards at the 50-update limit and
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
