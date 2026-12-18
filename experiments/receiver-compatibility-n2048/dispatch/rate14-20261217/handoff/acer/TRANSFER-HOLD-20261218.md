# Acer R14 H1 transfer hold

The authenticated H1 handoff metadata is published, but Acer cannot launch
until the physical subset is transferred to this host.

- Expected path: `C:\DARIA_R14_ACER_H1_HANDOFF_20261218_001\subset`
- Scope: N=2048, rate 1/4, hydrophone 1, global ranges 1505-3008,
  4513-6016 and 7521-9024 (4,512 cases)
- Objects: 9,870 deduplicated physical objects, 1,531,655,616 bytes
- Archive SHA-256: `D73DF77CA2C5B5C0ED56ED8E2F0B5A54255EEDDC9D4C74E0FF93EE8390988321`

After transfer, run the published Acer handoff verifier, then perform two real
preflight cases for DARIA and IRIS, record the memory/storage budget and host
ACK, and run DARIA before IRIS. Do not regenerate or reseed the subset and do
not launch before the physical objects are authenticated.
