# Variant and plot release validation

Snapshot prepared on 2026-12-08 from the existing paper release and local
DARIA development archives. No receiver campaign was launched. Existing
`paper_v4`, `code` and `results` files were left unchanged.

## Archive checks

- 4,022 additional original files, 55,290,540 bytes before compression,
  indexed with original paths, SHA-256 values and byte counts.
- 31 source/experiment directory groups; additional receipt-referenced
  dependencies are indexed individually.
- 224 distinct receipt-pinned source/configuration revisions recovered with
  their exact hashes.
- Eight unrecovered historical revisions listed in `INVENTORY.md`: six
  experiment-card versions and two versions of a development diagnostic
  script. Current files and original receipts are preserved. The complete
  plotted populations' pinned candidate code is present.
- No raw `.mat`/audio files, binary receiver state, package depots, runtime
  executables or private Git metadata were added. A credential-pattern scan
  of the text archive found no GitHub tokens or private-key headers.

`archive.py` validates the original uncompressed bytes. Historical receipts
also name excluded binary artifacts; those binaries were not reauthenticated
for this export. `verify_release.py` checks the full exported file set and
release hashes, including index files, authored documentation and figures.

## Result and figure checks

- The unchanged paper checker authenticated 2,169 release files and 2,150
  original artifacts, including the 79 pinned paper sources. Its 2,880
  receiver/condition rows reproduce exactly.
- Main plots contain 3,648 condition rows: the paper receivers, three complete
  normalized-error populations and the later full-objective H1 population.
  Every candidate has 9,024 unique eligible cases on the exact configured
  grid. Archived DARIA errors agree in every condition.
- Later full-objective H1: 838,840 errors. Normalized-error H1/H2/H3:
  847,118 / 529,869 / 402,605 errors. Each population has 15,978,496 payload bits.
- Historical supplemental plots contain 32 complete curves, 752 frames per
  curve. Each original frame CSV matches its completion-record hash; each
  SNR contains exactly frames 1–47. Attempts remain separate.
- The N=2048 partial table was recomputed against the published frame rows:
  415 returned cases, 406 scored, nine ineligible. Missing SNR/pilot results
  remain blank. Source digests and unavailable H2/H3 paths are recorded in
  `plots/data/provenance.json`; changing that snapshot requires regeneration.
- Four plotting tests, four archive tests and the four existing paper tests
  passed. Tests cover weighted denominators, complete populations,
  exact-payload versus acceptance counts, explicit partial coverage,
  compression, content tampering, receipt hashes and path escape.
- Nine figure sets were generated as PNG and vector PDF using Matplotlib
  3.10.9. Representative overview, pilot, historical and partial-coverage
  plots were inspected visually. Figure/table regeneration uses a new output
  directory and leaves references unchanged.

## Historical CSV line endings

The existing publisher committed H2/H3 `frames.csv` and `cells.csv` with LF
line endings, while their completion records hash the original CRLF bytes.
Verification first checks the stored bytes; for CSV only, it also permits
restoring CRLF when the result matches the recorded SHA-256 exactly. No
numeric field is altered. Original publication files are preserved.

## Documentation and terminology

The README begins with the result overview and maps each variant to its code,
configuration, data and coverage. The variant guide separates objective
changes from numerical implementations and execution schedules. Existing
receiver names and archive identifiers are retained.

Terminology corpus manifest:
`255f4aece68bd073d16381e9832403ca826ac536d91e5984516e2e4478ac5b6f`.
The corpus reports four PDFs unavailable to text search. New plot wording
was checked against:

- “bit error rate”: `01_underwater_acoustic_communications/02_channel_data_and_replay/Reusing_recorded_sea-trial_data_for_UWA_modem_development__Yang_2019.pdf`, p. 6.
- “hydrophone”: `01_underwater_acoustic_communications/01_overviews_and_channel_properties/How_UWA_propagation_changes_cyclostationary_signal_features__Socheleau_2023.pdf`, p. 9.

DARIA and IRIS-BP are existing project names, not literature-derived names.
No new receiver name or acronym expansion was introduced. Historical quoted
source/configuration identifiers remain verbatim. The changed prose passed
the ambiguous-input-wording audit.

## Commands

```sh
python3 -B variants/archive.py
python3 -B variants/verify_release.py
python3 -B plots/build_plots.py --check
python3 -B -m unittest discover -s variants -p 'test_*.py' -v
python3 -B -m unittest discover -s plots -p 'test_*.py' -v
python3 -B paper_v4/reproduce.py --check
python3 -B -m unittest discover -s paper_v4 -p 'test_*.py' -v
```
