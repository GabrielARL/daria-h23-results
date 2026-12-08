# R3-CAJODE-RED2-H1-BER-001

Approval `APP-RED2H1-BER-01` authorizes preparation and queued execution of
the Red 2, hydrophone 1 campaign after both Red-1/H3 receiver campaigns
complete. This is Red2/H1 attempt 001; it has its own source, result tree, and
immutable receipts.

## Registered experiment

- Receiver: the frozen CAJODE implementation pinned by the repository
  manifest and CAJODE submodule.
- Scientific path: Red 2, hydrophone 1 only.
- Pilot labels: 2.5%, 5%, 7.5%, 12%, and 15%.
- Grid: SNR `0:2:30` dB and frames 1:47, giving 752 cases per pilot and
  3,760 cases in total.
- Budget: at most 50 CAJODE updates per scientific case, with CRC,
  parity-check, and known-bit acceptance checks and no wall-clock cutoff.
- Seeds: payload `4 + 100000*capture + frame`; noise
  `4 + 10000000 + 100000*capture + 1000*hydrophone + frame`.
- Excluded gate: p075, Red 1/hydrophone 1, frame 2, 18 dB, with the full
  200-update limit. It is never substituted for a Red2/H1 scientific case.
- Concurrency: one Julia, BLAS, and FFTW thread; every Red-data stage holds
  `/tmp/jadejcade-r3-exclusive.lock` nonblockingly.

## Red-1/H3 continuation gate

No Red2/H1 Red-data stage may begin until both Red-1/H3 aggregate receipts are
complete, their SHA-256 digests are registered in the runner, and the common
Route-3 lock is free. The expected paths are:

- CAJODE:
  `/home/gabiel/Documents/GitHub/CAJODE_simulations-worktrees/r3-cajode-red1h3-ber-001-20261019/results/cajode-red1-h3-ber-001/completion.toml`
- JADE:
  `/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-jade-red1h3-ber-001/completion.toml`

Both expected digest constants are frozen to the completed receipts:

- CAJODE: `e26964ea445df81914bb8a562d654f660da000be2a27ba0306f836ad317013e9`
- JADE: `a519da3915b54f27062eab32daca3a32247f7abdc285a7ce8239b5c28b82d09a`

Preflight is a no-Red source and generated-layout check: it does not
authenticate or open either predecessor receipt. Every measured stage
authenticates both receipts and fails closed if either is absent or changed.

## Canonical Linux Red2/H1 evidence

The canonical checkout is
`/home/gabiel/Documents/GitHub/JunaV2-publish-n1024r5-h1` at
`e3b2406a8f37543041f04b412051a0a6978167cf`. All five jobs are under
`20260911-thinkpad-n1024-red234-fixed-h1`, use source
`3069fb9af8749cd052601691eb7a3369a21c12e0`, Julia 1.12.6, and
`x86_64-linux-gnu`.

| Pilot | Manifest | Config | Frames | Completion | Frozen Standard rows |
| --- | --- | --- | --- | --- | --- |
| p025 | `212987e497238d772a3e246e83ea600f4ecd3107ecba9aa8a4a4a86a4e1ac111` | `6f1d9c3579c17c377a8372cc6f58c1509765fe49fb95d020fc3f6cf7eb66a3da` | `5478a2561e1dbfbe96f7fc831b98eb5f990dd8879261461dbd33152d60f48634` | `2c91bb79bc11c9f45891abf0fb075182a76e32526ee6f20ef1b9b42dbe8b1f5a` | `45597ef8656b05a2e5e23343e0d6ce28a474373eca078e2a302a1c6f348f62fd` |
| p05 | `fb61d33343c1db32026fa52b3b76f1e19444928e9c791a1fd6f500a7a4063b3a` | `d1478b68d08fb2468b8b748a9dedf092bb9b5ac629d9a83840eb03c604666bba` | `a4a0fdfa8f2efaee915c46377f1cf35c4deb0868710e0c7000e7345201f40709` | `89f6a19ceaa37985831092c992e43c366d8f800b94a4ce682c64e963e1c78c09` | `540078fce94080d605d929dc09d4369efcd3e454abf6d02ab79445f1a584a7c5` |
| p075 | `b1870d4ec49532f0fc8dbff898faa359ded69a84efbd72fb14e61fcc3d4dfd6d` | `84d6bcc588e11153213a0a0b27b178117d332e5a2375a22c3b52d65b0d073952` | `d2bbe45d2e1e2cad00c0a9fc2943a2cec0d83a9a6aa226dff23448073a84d249` | `190e38b1dfb00d8e24f4c445b4d1937e020e98c792687142205bf3bbcf0580c6` | `6642ee2399ddae8d8dd337f8fe7af591a10b8f7b6c01c92dc35e5ac3b9b22817` |
| p12 | `523f9d997bbe979cee47f5b97b27cb3b83daff24078ea57a88ce248a8daadfdc` | `911e9880d5f99083e39dc055327e4e62417e8fcf9b8184ed5c8486dacb5ae90e` | `5b5b54cd1bcde2e63702f396ef250a141dd8eeed417f0b4d37970d0d53b700eb` | `9a18c40bb267bd19a4df974314c0e89a600b96e6b107ace682e38d3c6b32ebf5` | `3ff848277590b31972c9e9061368f64d598cb11ed1cb0cefcca7828c502a4971` |
| p15 | `ad989f369139aa8274960892b35297b0deafb1f13938a8e23f567d857432e79e` | `c4620bce5a9a5913d5e7ca32e1f88c9eebfed9343a87af7a7eb118f44973e976` | `b289237802754b36e79399469d915d0a70952a5742e2a9549345b8e2c7c69e9b` | `48bef0ea76a9546e19c4bd260a432c0a633213b99d9d55011c88936aba134705` | `3bad36c53dd37aa853ea1a09a06df58937f8034dbf73e8065d536fccc0295832` |

The Red 2 capture has 191,566,442 bytes and SHA-256
`0e42027cd51137e0c4519c7a9c109568ab513a5eece1abfc60b0073fe605f6eb`.

## Registered Linux Red2/H1 canaries

The five frame-1, 0-dB records are pinned from the authenticated canonical
Linux Standard jobs. They are not claimed as a new observation by this
successor runner. Their canonical canary-set SHA-256 is
`11ebe53abd57b8ca2a2e66aa2ca2beefbc7e8b904fa08920d578d3f5362c9e63`.
After the H3 gate opens, `run-input-gate` must independently reconstruct and
match all five records before the anchor or a scientific shard may run.

For every scientific case, the runner checks the payload, seeds, snapshot,
reference power, transmitted waveform, replayed signal, added noise, received
signal, and acquisition outcome against the corresponding canonical Linux
Standard row. The signal identified by `corrected_sha256` must also match at
the five canary points; that hash equality is not generalized to the other
cases.

## Required execution order and stop rules

1. After both H3 digests are registered, `preflight` authenticates clean
   source, canonical jobs, frozen Standard rows, module stack, and five
   generated pilot layouts without opening a Red capture or authenticating
   predecessor receipts.
2. `run-input-gate` authenticates both
   H3 completions, acquires the Route-3 lock, and recomputes the five Red2/H1
   canaries without a decoder or CAJODE solve.
3. `run-anchor` reproduces the excluded 200-update Red 1/hydrophone 1 gate.
4. `run-all` executes the five Red2/H1 shards at the 50-update limit and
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
