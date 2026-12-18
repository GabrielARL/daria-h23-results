# Authenticated N2048 rate-1/4 H1 handoff for Acer

This is the compact, authenticated handoff for Acer's H1 receiver run. It is
derived from saved bytes on `DESKTOP-BIIAJA2`; no inputs were regenerated and
no receiver solve or launch was performed.

- Geometry: `N=2048`, rate `1/4`, hydrophone `1`, 9,024 canonical cases.
- Acer shard: 4,512 cases, preserving global IDs `[1505,3008]`,
  `[4513,6016]`, and `[7521,9024]`.
- Physical subset: 9,870 unique objects, 1,531,655,616 bytes.
- Source commit: `2f3805e2bf37c10dc6e90864086f3b2689e0bd83`.
- Source inventory: `8c632b97daf46b0bd381333088d3754e132b2c3e8dc426f0e94c55f6a47623e8`.
- Runtime revision: `d6f9d89390480658a077822fb8cd6b2b34f8322c`.
- Graph SHA-256: `49e4096f9b26e40f9510a9f72c3fa1c988c457f8001c28765cbc6f9f33672997`.
- Completion SHA-256: `4f91da83ff723bf18e2681fc344e6c9dd3ba567235392f0fe37fdc75a36b5aa6`.
- Provenance SHA-256: `13ddb82ece56115ded41ad53bf37339ef96f63e698846390501324c107ef6a74`.
- Reference SHA-256: `dd9c0cb71f8f9a3da5be86603700f4dd13662887a909a587fdd7286dbe0882d3`.
- Preparation SHA-256: `7f08e7c6cbc48e2b0989e7b688b7529d267f69459cc7f779664e2cba89daa97f`.
- Verification SHA-256: `5f39e784b33f08f6f33a2feb7e8fd719a7f9c05e09fb3132e57a3828808f235a`.

`acer-verification.json` records a passing intake-only verification. The
compressed archive contains all 9,024 receipts and the pinned source snapshot;
it intentionally excludes physical arrays. The physical Acer subset remains
at `C:\DARIA_R14_ACER_H1_HANDOFF_20261218_001\subset` and must be transferred
to Acer out-of-band. Its `objects/` directory is the exact 1.53-GB union for
the three assigned ranges.

After transfer, Acer should run `handoff/acer/verify_handoff.py`, perform two
real preflight cases per receiver, record the resource budget and host ACK,
then launch DARIA followed by IRIS. This Git record does not authorize or
start a remote launch.

Archive SHA-256: `D73DF77CA2C5B5C0ED56ED8E2F0B5A54255EEDDC9D4C74E0FF93EE8390988321`.
