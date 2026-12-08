# R3-CAJODE-RED2-H2-BER-003

Approval `APP-RED2H2-BER-RESTART-01` authorizes a fresh full retry of the
Red 2, hydrophone 2 campaign. Attempt 003 has its own source, result tree, and
immutable receipts. It authenticates attempt 002 but does not import, copy, or
resume any of attempt 002's partial scientific output.

## Registered experiment

- Receiver: the frozen CAJODE implementation pinned by the repository
  manifest and CAJODE submodule.
- Scientific path: Red 2, hydrophone 2 only.
- Pilot labels: 2.5%, 5%, 7.5%, 12%, and 15%.
- Grid: SNR `0:2:30` dB and frames 1:47, giving 752 cases per pilot and
  3,760 cases in total.
- Budget: at most 50 CAJODE updates per scientific case, with CRC,
  parity-check, and known-bit acceptance checks and no wall-clock cutoff.
- Seeds: payload `4 + 100000*capture + frame`; noise
  `4 + 10000000 + 100000*capture + 1000*hydrophone + frame`.
- Excluded gate: p075, Red 1/hydrophone 1, frame 2, 18 dB, with the full
  200-update limit. It is never substituted for a Red2/H2 scientific case.
- Concurrency: one Julia, BLAS, and FFTW thread; every Red-data stage holds
  `/tmp/jadejcade-r3-exclusive.lock` nonblockingly.

## Failed-predecessor boundaries

Attempt 001 terminated during its no-Red generated preflight before a measured
input gate, anchor, or scientific case began. Its preflight created lock and
stage-receipt files inside a result root that was not ignored, so the subsequent
execution-checkout cleanliness check observed those harness files as uncommitted
changes. Attempt 002 repaired that harness boundary and began the approved
campaign with the scientific configuration registered above.

Attempt 003 continues to authenticate the frozen attempt-001 checkout and
five-file terminal result tree:

- Checkout: `/home/gabiel/Documents/GitHub/CAJODE_simulations-worktrees/r3-cajode-red2h2-ber-001-20261019`
- Commit: `42b2b11f6d5c10e178f879b3e315ceff9056a33c`
- Runner SHA-256: `81ed54d0e7705c098aec066dd4593f1304763350a3d5cbccb54bf34d148791ae`
- Result-tree SHA-256: `5b0aef50e7d8f8903004ad7400e92a39028499ccc77b48c5c58bc4eae0365477`
- Stage-started SHA-256: `d7c5841570e56a306b56483a9e54e269d72126ca995f16ef8887e260231a0881`
- Terminal-failure SHA-256: `2d7671a845f07f54db0ef87cd838afe4bfe2196999382b778c2f95a6ad784c4b`

The terminal receipt records `rerun_authorized = false`; attempt 001 remains
immutable and is never resumed or repaired in place.

Attempt 002 passed preflight, the five-pilot Linux input gate, and the excluded
anchor. It completed 2,421 of 3,760 cases: all 752 cases for p025, p05, and
p075, followed by 165 p12 cases. The host then shut down while
`p12-snr06-red2-h2-f25` had a started receipt but no completion receipt. The
supervisor recorded signal exit 130. This interruption is not classified as a
receiver failure, but attempt 002 cannot be resumed under the fail-closed
once-only case rules.

Attempt 003 authenticates the following immutable attempt-002 evidence before
its no-Red generated preflight can complete:

- Checkout: `/home/gabiel/Documents/GitHub/CAJODE_simulations-worktrees/r3-cajode-red2h2-ber-002-20261020`
- Commit: `cc10ce614c45b4d0549d752fe8a6c4ed82ab2d7d`
- Runner SHA-256: `830a61bc9d940ef20514374587a54e6cd5881766f5f4cb45da77635c5c678fb4`
- Partial result-tree file count: 4,867
- Partial result-tree SHA-256: `9aadae557ac7bbc8ba4755c9dd4902927813d8b7e5e36cccde886993ae1de6fb`
- Supervisor terminal receipt SHA-256: `dd338cb239a435713b052d6157f37d54a76cd997b85ec11d9e8bf37bd300e801`
- Orphan started-receipt SHA-256: `ed30dcc7cba7008cca577ec5a3c5a7fcda1e5fb3c740ba8a271e9a72eff369bf`

Attempt 002 remains immutable. Attempt 003 begins again at preflight and, after
the required gates, computes all 3,760 scientific cases in its own empty result
root. The receiver, channel, seeds, pilot layouts, SNR grid, 47-frame
denominator, and 50-update scientific limit are unchanged.

## Red-2/H1 continuation gate

No Red2/H2 Red-data stage may begin until both Red-2/H1 aggregate receipts are
complete, their SHA-256 digests are registered in the runner, and the common
Route-3 lock is free. The expected paths are:

- CAJODE:
  `/home/gabiel/Documents/GitHub/CAJODE_simulations-worktrees/r3-cajode-red2h1-ber-001-20261019/results/cajode-red2-h1-ber-001/completion.toml`
- JADE:
  `/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-jade-red2h1-ber-001/completion.toml`

The frozen expected receipt digests are:

- CAJODE: `9f0af2ccbb46aebd9206af9492b53a8687a60f9ab48d17b0c2a6fd7a902a4d9f`
- JADE: `4304b73455143ea4792bc585cab61186bc9e29357ffba7b958d32c99ef6989a6`

Preflight remains a no-Red source and generated-layout check: it does not
authenticate or open either predecessor receipt. Every measured stage
authenticates both completed receipts before opening Red data.

## Canonical historical Red2/H2 evidence

The canonical checkout is
`/home/gabiel/Documents/GitHub/JunaV2-publish-n1024r5-h1` at
`e3b2406a8f37543041f04b412051a0a6978167cf`. All five jobs are under
`20260911-desktop-18to2oc-n1024-red234-fixed-h2`, use source
`3069fb9af8749cd052601691eb7a3369a21c12e0`, Julia 1.12.6, and
`x86_64-w64-mingw32`. The frozen report checkout contains only the Standard
and Partial-FFT rows selected from those complete four-receiver jobs.

| Pilot | Manifest | Config | Frames | Completion | Frozen Standard rows |
| --- | --- | --- | --- | --- | --- |
| p025 | `737265c6fcf0ab7f49d9197063d9eba4facc541383a1bb9ef8ca788f0c97087f` | `d8cfafc81d4dd6fbfd835d3649ad4c42a632794eebf6b2e304aea99884205f51` | `b14dbdf453d68333f14925da6ac242637f399e58180e2ddca16be50f19d35fe6` | `29e01d4cc7abd7229d7856ad20e12ce89cb63c4a8234723181dc2776a8e045d7` | `832756c50e7e5c48867ad064f980e4e3f0cae8695f2cb9c4ab0b08853c639dc5` |
| p05 | `79be5fa4dfe82faefef72cc87332572c050e28c73693e6e4b21f1edb79a539b2` | `7ff269a658430ceb78870f864df0d48f73a6788907ea90b2043919905b2f0952` | `350ee2c51c780cba9fdbe8ccfbf811197bbbd449e1a7b693a0a4b436537ae057` | `c784c468a7b8ab4c876c6626bbcdc62958db618e8d2a4e33164c7b1274abca36` | `ff85e9da200a9c458d359de1ad5535b3263e6f18d6bc286f841ddb878d6a4761` |
| p075 | `c585539994bf6cd1014745e1b8dc286f0a43f876bebe481799897b792c29acd0` | `4454ca56da8d35df045de481248bb8b411aa1bc6a2797b6f6f66296654f47b23` | `1ed4da104c55a32f7200bde0186e17ab83e309f5bd34bf3e330ae1fa546b8e98` | `0c7bd432cb420cdf41868b4214c3cb44bd89b41112b11c8a2a6c346803965118` | `23d76502b7ab2bec372034f6ed05f3360eb8e64023a30318813f3a7a0f32954d` |
| p12 | `9bf2848d5f2bac7500c2b2329db9bf8d3cf317b3570251dfcf8287500dd16e3b` | `632ce788a327061d75a8136f4a83608d928b532a4354e2a53cdb99f9936aa799` | `69b35c24d45b1b3aedcf70bf4c92c2b17fbc0d58e9c7408f3a629f1dd55da40e` | `29877b9d2eca34832b8f3161aef95592f1933169d4b31e10ea872532acd526ce` | `2db60d2d3859ca5ca9fe9b73924384f575127a1111f7e5417522d11fdc6f48e1` |
| p15 | `4b1719f5f1dc55b48986cf3f8c6fb792c14e415f87a736eff498caa6e9886399` | `63949b0e022b4b6f88fec460406fed4d2ae0a5f1a79b99d25abb901bd8043933` | `4c9980e674aba5c16cb7d47264ab11fe5cdf4098d3df908d228b9e6e64366a4e` | `9855d156d29f2e15f05cf21cdc01c848921634486387a98dbdc55ec09ee1e205` | `fba720242bbcaefc228d22b9b149fca2d2699535ca3c5a352ffbfd8db9064f59` |

The Red 2 capture has 191,566,442 bytes and SHA-256
`0e42027cd51137e0c4519c7a9c109568ab513a5eece1abfc60b0073fe605f6eb`.

## Registered Linux Red2/H2 canaries

The five frame-1, 0-dB input records are pinned from authenticated Linux runs
dated 2026-10-09. Only their payload, physical-waveform, noise, received,
corrected, snapshot, reference-power, and acquisition fields are reused; none
of their historical receiver decisions or BER values enter this campaign.
Their registered canary-set SHA-256 is
`7be27ee310d846f4b940d4ff7403c7e35b5241b4cf26824e9e017520b70a7644`.
After the H1 gate opens, `run-input-gate` must independently reconstruct and
match all five records before the anchor or a scientific shard may run.

For every scientific case, the runner checks the payload, seeds, snapshot,
capture, configuration, and acquisition schedule against the corresponding
historical Standard row. Historical Windows floating-waveform hashes remain
audit fields rather than byte-equality gates. Exact Linux waveform and
`corrected_sha256` equality is required at the five registered canary points.

## Required execution order and stop rules

1. After both H1 digests are registered, `preflight` authenticates the frozen
   attempt-001 failure tree, the interrupted attempt-002 result tree and
   supervisor receipt, clean source, canonical jobs, frozen Standard rows,
   module stack, and five generated pilot layouts. It does not open a Red
   capture or authenticate the H1 completion receipts.
2. `run-input-gate` authenticates both
   H1 completions, acquires the Route-3 lock, and recomputes the five Red2/H2
   canaries without a decoder or CAJODE solve.
3. `run-anchor` reproduces the excluded 200-update Red 1/hydrophone 1 gate.
4. `run-all` executes the five Red2/H2 shards at the 50-update limit and
   aggregates only after all 3,760 immutable completions exist.

A started-only case, terminal harness failure, failed gate, failed anchor, or
integrity difference terminates attempt 003. No failed stage or case may be
deleted, patched, or rerun under this attempt ID.

## Claim boundary

A complete aggregate may report CAJODE information BER from the receiver's
returned hard decisions, the fraction of the 47 attempts at each SNR for which
the returned information bits equal the transmitted information bits, strict
acceptance counts, coverage, and runtime. This single capture/hydrophone result
does not by itself establish receiver superiority, causal gain, population
performance, speed, or complexity.
