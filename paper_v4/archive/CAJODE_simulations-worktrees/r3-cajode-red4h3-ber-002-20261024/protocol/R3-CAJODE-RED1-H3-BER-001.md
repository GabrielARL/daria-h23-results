# R3-CAJODE-RED1-H3-BER-001

Approval `APP-RED1H3-BER-01` is the user's instruction to start the Red 1,
hydrophone 3 campaign automatically after the hydrophone-2 campaigns finish.
This is H3 attempt 001; it does not inherit any failed-H2 attempt as a
scientific predecessor.

## Registered experiment

- Receiver: the frozen CAJODE implementation pinned by the repository
  manifest and CAJODE submodule.
- Scientific path: Red 1, hydrophone 3 only.
- Pilot labels: 2.5%, 5%, 7.5%, 12%, and 15%.
- Grid: SNR `0:2:30` dB and frames 1:47, giving 752 cases per pilot and
  3,760 cases in total.
- Budget: at most 50 CAJODE updates per scientific case, with CRC,
  parity-check, and known-bit acceptance checks and no wall-clock cutoff.
- Seeds: payload `4 + 100000*capture + frame`; noise
  `4 + 10000000 + 100000*capture + 1000*hydrophone + frame`.
- Excluded gate: p075, Red 1/hydrophone 1, frame 2, 18 dB, with the full
  200-update limit. It is never substituted for the H3 scientific case.
- Concurrency: one Julia, BLAS, and FFTW thread; every Red-data stage holds
  `/tmp/jadejcade-r3-exclusive.lock` nonblockingly.

## H2 continuation gate

No H3 Red-data stage may begin until both H2 aggregate receipts are complete
and the common Route-3 lock is free. The completed CAJODE H2 receipt has
SHA-256
`3147688fc7c60936839393ced41950c66a163f57147ad300b3128bf6d5bb1baf`.
The completed JADE H2 receipt has SHA-256
`2bab18f7d394cdebad875976d8994e82bd09c2f3654ba55a03c22118772b3249`.
It covers all 3,760 authenticated cases and passed an independent validation
before the H3 canary observation was enabled.

The H2 failed-attempt trees are not H3 dependencies. H3 retains only the
generic frozen receiver/source identities, the completed H2 sequencing gate,
and the H3-specific historical input evidence below.

## Historical H3 evidence and platform bridge

The canonical checkout is
`/home/gabiel/Documents/GitHub/JunaV2-publish-n1024r5-h1` at
`e3b2406a8f37543041f04b412051a0a6978167cf`. The p025, p05, and p075 jobs
are under `20260910-desktop-biiaja2-h3`; p12 and p15 are under
`20260911-desktop-18to2oc-n1024-p12-p15-h3`. The runner authenticates every
manifest, configuration, 3,008-row frame table, complete receipt, source
commit, and the 752 Standard rows used as per-case identity records.

| Pilot | Source | Manifest | Config | Frames | Completion | Frozen H3 baseline |
| --- | --- | --- | --- | --- | --- | --- |
| p025 | `d48370cee7130ed0e4751d73d4bbc7048ddf5e86` | `87b33f4076113b53745ce63d99f64b01891d8799215421621c6e5a1ff206b8b4` | `d8cfafc81d4dd6fbfd835d3649ad4c42a632794eebf6b2e304aea99884205f51` | `82eb54dc7c6138274a6e642ca8508ed41a75ccfde4b231d51a58618cb20bda65` | `fd804b2b9c599f5bb0215213ba106c558b584b944e0a49b92b8a6c82d45844cd` | `2bef56fdf536bd65348401bc5887da3c8db5eca5cd8d80476d5ac334df891447` |
| p05 | `d48370cee7130ed0e4751d73d4bbc7048ddf5e86` | `5d76207333ba8ba761a625d362930cf666c34cf175eb37c97e9619990fde498f` | `7ff269a658430ceb78870f864df0d48f73a6788907ea90b2043919905b2f0952` | `fc8f5193e9c3f61bf8d7893e245037b4b6ee82672434527d4edd383fa8020606` | `8139c13a1ec1efe25b78343f6e61ceedaf244df71e86f3ecbc4dba24bf6c825d` | `49fa24c19218b7d3424b05d7055f14b6a2adf64e5bc8447e9c36e041a133d13a` |
| p075 | `d48370cee7130ed0e4751d73d4bbc7048ddf5e86` | `b47adfb5ed7722732af1ab8d50ee4e360ad8640ac115016b038202e1b09effbf` | `4454ca56da8d35df045de481248bb8b411aa1bc6a2797b6f6f66296654f47b23` | `af9cec3e6add56c93ce57c1928f80082ea03841754dffd6938a97d34464bf140` | `75cb9e3432f0a1001de2ef653d24611f31f5230fb825c38dccd10151a3b539bb` | `6cac5fd38541d6a3edbd5fe4fe709b94ae04134b7455cc23136c05579e94d38c` |
| p12 | `faffb15f2ba57aad22b110b20ca2e5d00ac2f104` | `33beed2e33db79bf9b04ccd98d81ee5e1d90133ca72ed68b9391040ad4ef8473` | `632ce788a327061d75a8136f4a83608d928b532a4354e2a53cdb99f9936aa799` | `0ab8956c6b45b41acfef219f5dd38276288a2df12f4d23d706f06ddd192d57e0` | `292632c4189c79c1fe68d68971b73ee84090f52a7f96c4ba6e4bd967b4d3daa0` | `d42026471c7c58b2bd051ae6eed36be985b22f0f9915e2c157a53a788c6c9748` |
| p15 | `faffb15f2ba57aad22b110b20ca2e5d00ac2f104` | `adc3d66cabd899f11ce9bccd9ee7a9cf6007a0ef4386348352f6bbbad22237d3` | `63949b0e022b4b6f88fec460406fed4d2ae0a5f1a79b99d25abb901bd8043933` | `176a3c332666b9e828827d3e367419d30c8effa1e1a220b64a0d595b18ed9024` | `ff3da3f871cde79b3284babc751e858235c5fa9c4c94a0e282546dd8a63b0d76` | `4028101f96f675574c466301c135aeecf961ba9973b10691b2befe304fd7bc71` |

Historical Windows waveform hashes remain immutable audit fields. They are
not required to equal Linux floating-point waveform hashes. Cross-platform
identity instead requires the exact payload, seeds, capture and snapshot,
LDPC code, shared waveform-configuration semantics, pilot layouts, and a
fresh Linux H3 canary for frame 1 at 0 dB for every pilot.

## Registered Linux H3 canaries

After both H2 completions authenticated and the Route-3 lock was released,
the clean observation source at
`86b35c1ac2fceed241dfbbd88135a12d2fc24218` reconstructed frame 1 at 0 dB
for all five H3 pilot configurations. The observation called neither a
decoder nor a CAJODE solve and wrote no campaign receipt. Its five exact
Linux records are frozen in `LINUX_H3_CANARIES`, and every production input
gate must recompute all five before the anchor or scientific shards run.

The registered canary-set SHA-256 is
`32c0b041ba6e0ba61ed7923ff5cbeb3bbd78cbc3a0c551ebfbd5165e6a379bbb`.

## Required execution order and stop rules

1. `preflight` authenticates the clean source, H3 canonical jobs, H3 baseline
   tables, frozen module stack, and five generated pilot layouts without
   opening Red samples.
2. `run-input-gate` acquires the Route-3 lock and recomputes the five frozen
   Linux H3 canaries without a decoder or CAJODE solve.
3. `run-anchor` reproduces the excluded 200-update Red 1/hydrophone 1 anchor.
4. `run-all` executes the five H3 shards at the 50-update limit and aggregates
   only after all 3,760 immutable completions exist.

A started-only case, terminal harness failure, failed gate, failed anchor, or
integrity difference terminates attempt 001. No failed stage or case may be
deleted, patched, or rerun under this attempt ID.

## Claim boundary

A complete aggregate may report CAJODE information BER conditional on a
returned hard word, exact-payload share across all 47 attempts per SNR cell,
and counts accepted only when the CRC, parity-check, and known-bit checks all
pass, together with coverage and runtime. This one capture/hydrophone result
does not alone establish receiver superiority, causal gain, population
performance, speed, or complexity.
