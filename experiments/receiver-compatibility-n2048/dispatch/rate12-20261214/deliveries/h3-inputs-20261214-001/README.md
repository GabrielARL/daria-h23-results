# H3 N2048 physical inputs verified; full archive preparation in progress

All 9,024 H3 N=2048 rate-1/2 input cases are complete and independently verified.
Producer host: DESKTOP-BIIAJA2. Intended receiver host: Acer (DESKTOP-S3CP09N).
Producer commit: ad12bd4755d6763c92c44b21a553c709327f320d.
Frozen runtime: d6f9d89390480658a077822fb8cd6b2b34f8322c.

Generation and initial verification took 447.156 seconds. The 19,740 unique
physical objects total 3,067,180,224 bytes (2.86 GiB). All six sample cases
repeated exactly, for all five physical arrays. The population and tamper tests
passed without skips; their evidence is under the H2 host's h3-inputs-launched-001
acknowledgement. No acquisition or receiver solves were performed.

The full local bundle is `C:\DARIA_N2048_H3_INPUTS`. The full archive is currently
being prepared for a separate GitHub release. A delivery receipt will record
its actual download links and checksums after upload. The small registration
archive in this directory contains receipts and source snapshots, not physical
signal objects. `registration.json` records the state at registration time.

Externally registered pins:

- completion_sha256: `b665df23dfd8b5841047eefb4e48e917f18b39ff4d67e1770b38091857bf3788`
- provenance_sha256: `01d5a7c633e41900bb04068c3861ee0940aec226118626e56f7e673b25bfc4d2`
- reference_sha256: `592bd6d191f4e29d0aed91cc722a1d989821fab5698f7b2aa3aea87eac0f38ff`
- verification_sha256: `40009ae1413c3f9385cca84978ac11e5d48912cf465ca67bb40e4daced7f71c0`

Acer must verify the extracted physical bundle against these Git-registered pins.
Both DARIA and IRIS must consume these same saved received arrays. Input readiness
is separate from receiver readiness: the authenticated consumer, bounded offline
controller, source/host/output registration and two real receiver preflight cases
with full-state readback and measured RSS/storage remain required. Run DARIA
first, then IRIS after successful completion. Keep the frozen cost functions and
update schedules unchanged. This is a new input registration, not evidence of
matching an absent archived N2048 reference. H2 inputs and existing N1024 holds
are unchanged.
