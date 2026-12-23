# H3 half-rate: recover the origin of the missing p05 report

The current N=2048, rate-1/2 H3 archive has all 9,024 cases for each receiver.
Its DARIA directory omits a `p05` native-equivalence report. The original
archive does contain that report: it belongs to the original run from which
the current registration declares 7,148 DARIA imports. Recovering that link
can avoid a receiver rerun, but it does not establish finalization by itself.

`gate_import_proposal.py` checks the two pinned public metadata archives and
proposes a case-by-case origin mapping. It never starts a receiver, reads a
full saved state, generates an input, changes an original result, or edits
the existing strict finalizer in `recovery-20261217-001`.

## What the metadata establishes

Every one of the 7,148 original DARIA receipts is present in the current
archive. The only parsed field changes are `source_commit` and `run_sha256`.
The saved-state hash and size, decoded-word hash, payload scores, acceptance
fields, numerical checks, configuration and full input identity are unchanged.
Both the old and current completion markers authenticate their own receipt.

All 3,008 `p05` cases, population indices 3,009–6,016, are among those imports.
Their payload, transmitted-waveform, replay, noise and received-sample hashes
agree individually with their original records. There are no new or unmapped
`p05` cases in the current metadata. All 1,876 cases outside the import mapping
belong to `p15`.

The original report names the registered physical case
`p05-snr00-red1-h3-f01`. That case's original receipt records the first-pilot
native gate. Its input identity binds the
physical input registration, code graph, configuration, capture, hydrophone,
SNR, frame, seeds and five physical hashes. The report names a registered
physical case, not the separate synthetic assertions. However, the report
does not itself contain an input or decoded-word hash. Acer must inspect its
saved gate to establish that direct contents-to-case link before acceptance.

The report remains bound to its **original** run and source:

| Evidence | SHA-256 or commit |
| --- | --- |
| Original metadata archive | `478b0e422bb83d5bdc96433a855b7c1cbde063b742ba523b46c5f0d40b1977b0` |
| Original DARIA run | `c9e91a315bb551ba7eaae06bc12f602a13d6b6671f604d4a36b2da9af89545fc` |
| Original source commit | `6bf9fef090bb9831b7eab712056aa713afc8e7fa` |
| Original p05 report | `1fba155d7f91b608f1fe68361ae91506536ba86bca6ea6638e5467363183d8f3` |
| Original p05 saved gate | `1bd1f18d24ff2077a7fefcc332764fecf1ab0070faf699605633a5034860234e` |
| Current registration | `75c008e772a1e054b1a60e9344c0ce326f669eb9ece4ee1dee00aba10524245d` |

The original source registration has 5,608 records; the current one has 629.
The 197 source paths shared by both registrations have identical recorded
hashes. This does not prove that the two entire source closures are identical.
The proposal retains each origin and each source registration separately.

## Reproduce the proposal without numerical work

Use Python 3.11 or newer and a publication checkout containing commit
`904efccc1837f2e32aa4b6a13ca6e101b906438c`. The command reads only the two
pinned metadata archives through Git. A partial clone may need to download
those two small metadata blobs; it does not request physical arrays or full
solver states.

```text
python3.11 -B -m unittest discover -s experiments/receiver-compatibility-n2048/dispatch/rate12-20261214/recovery-20261223-001 -p test_gate_import_proposal.py
python3.11 -B experiments/receiver-compatibility-n2048/dispatch/rate12-20261214/recovery-20261223-001/gate_import_proposal.py --repository .
```

Optionally add `--output-directory NEW_DIRECTORY` to save `proposal.json` and
`imports.json`. The directory must not exist. The latter records all 7,148
origin/current receipt and marker hashes, saved-state hashes and sizes,
decoded-word hashes, configuration pins and five physical hashes. Its
canonical JSON hash is recorded in `proposal.json`.

Any missing report, foreign run, missing import, scientific-field change,
changed physical hash or unregistered source produces an evidence hold.
The successful status is a **proposal**, not a completion proof.

## What Acer must still verify

Do not copy or relabel the old report as a current-run report. The existing
strict finalizer deliberately rejects that substitution. Origin-specific
acceptance must be reviewed explicitly before a new finalizer can use this
mapping. Its rule would be: use the old gate only for the exact original-run
imports authenticated here; never claim a new current-run `p05` equivalence
test or extend the old gate to newly executed cases.

On Acer, retain and hash the original report and its saved gate at:

```text
C:\Users\Admin\Documents\Codex\2026-12-08\do-x20\outputs\n2048-h3-receivers-20261215-001\daria\validation\p05.toml
C:\Users\Admin\Documents\Codex\2026-12-08\do-x20\outputs\n2048-h3-receivers-20261215-001\daria\validation\p05.jls.gz
```

The exact original report is also preserved in
`partial-20261215-005/partial-results.tar.gz`; that archive does not include
the saved gate binary. After hashing that binary, inspect it without running
a receiver. Its case ID, original run hash, input-object hash and the decoded
words from both saved native and optimized results must agree with the
original physical-case receipt. Preserve the native/optimized result and
BP-scratch equality checks. The proposal records the expected receipt
input-object and decoded-word hashes, but does not claim to have inspected
those saved objects remotely.

Verify the original source closure against its
registered immutable snapshots, including the original worker and receiver
code. Retain the original registration and run as the gate's provenance.

The original strict recovery's remaining checks are still required: the
current source closure and canonical registry; the other five native-gate
report/state pairs under their current bindings; and all 18,048 final case
states (42,224,506,524 compressed bytes). Preserve the previous startup
failure, control files, journals and import evidence. Run the saved-state
audit only when the Acer numerical lock is available and no Julia worker is
running; do not interrupt its active quarter-rate campaign merely to hash
these states.

This ThinkPad proposal does not inspect those remote bytes, replace lossless
readback evidence, produce final BER publication, or launch a campaign. If
the original saved gate or authenticated source evidence is unavailable,
keep an evidence hold and decide the smallest necessary rerun separately.
