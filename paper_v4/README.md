# DARIA v4: implementation and result archive

This package preserves the implementation and archived results used by the
main experimental comparison in DARIA v4. Its verification command checks
the original source hashes and reconstructs every reported table entry.
The three BER figures can be regenerated from these records without the
raw Red recordings.

The paper uses N=1024, five OFDM symbols per frame, code rate 1/4, four Red
recordings, three hydrophones, three pilot ratios, SNR 0:2:30 dB and 47
frames per condition. The original DARIA receiver uses the transformed
expected error with `robust_scale=0.926`, including symbol variance. The
later normalized-error campaigns in `../results/` and the N=2048 work in
`../code/n2048/` have separate configurations and results.

## Verify and reproduce

Python 3.10 or later, standard library only:

```sh
python3 -B paper_v4/reproduce.py --check
python3 -B -m unittest discover -s paper_v4 -p 'test_*.py' -v
```

The first command authenticates the entire release and all 79 sources pinned
by the paper, then reconstructs 2,880 receiver/condition rows with 47 frames
each. It checks the saved comparison points, sample-identity counts, summary
table, provenance and LaTeX table exactly.

To regenerate the CSV/JSON tables, LaTeX table and three PDF figures, install
Matplotlib in your chosen Python environment and select a new output folder:

```sh
python3 -B paper_v4/reproduce.py --output /tmp/daria-v4-rebuilt
```

The output directory must not already exist. Generation leaves the archived
reference files unchanged. Figure appearance can depend on the Matplotlib
version and fonts; the stored integer counts and table contents are checked
exactly. Archived figures are under [`reference/figures/`](reference/figures/).

To materialize original files, including compressed CSVs, in their recorded
directory layout beneath a new root:

```sh
python3 -B paper_v4/reproduce.py --unpack /tmp/daria-v4-archive
```

`reproduce.py` supplies package-local authenticated file reads to the original
[`build_results.py`](reference/build_results.py), whose bytes are unchanged.
Historical absolute paths remain in provenance records. The portability test
rejects any attempt to read those original workstation paths.

## What is included

| Component | Contents |
| --- | --- |
| DARIA | Original CAJODE-named facade and numerical source, the authenticated 167-file transitive source archive, recorded Sonique runtime source, campaign runners, configurations and completion records. |
| IRIS-BP and Standard OFDM+FEC | Frozen source and environment records for H1, H2 and H3, plus BP8/BP32 control and IRIS-BP frame records from those campaigns. |
| Partial FFT+FEC | The 36 historical V7 result files, their original campaign manifests recovered from Git history, and the source bytes identified by those manifests. Distinct platform snapshots retain their original hashes. |
| Paper outputs | Comparison points, sample-identity counts, summary/provenance files, LaTeX table and three BER figure PDFs. |
| Integrity | `SOURCE_INDEX.json` maps original names to stored files and hashes; `SHA256SUMS` covers the release. Larger CSV/JSON artifacts use lossless gzip compression. |

Entry points:

- [DARIA facade](archive/joint/code/provenance/cajode_37bec/src/CAJODE.jl)
  and [numerical core](archive/joint/code/provenance/cajode_37bec/src/current_routemap/joint_cbz_temporal_speed_s1.jl).
- [Recorded DARIA settings](archive/joint/code/provenance/cajode_37bec/campaign/config/p0_slide_09.toml).
- [IRIS-BP implementation, H1 snapshot](archive/JunaV2-runs/ofdm-bp-feedback-ici-h1-20261124/ctrl-ofdm-bp-ici-h1-001-a1/_frozen_source/JunaV2/JunaCore/src/juna/ofdm_bp_feedback_ici.jl).
- [Historical Partial FFT source versions](archive/baseline_sources/).
- [Source index and manuscript identity](SOURCE_INDEX.json).
- [Verified manuscript snapshots](MANUSCRIPT_SNAPSHOTS.json), including the
  concurrent revision with unchanged result artifacts.
- [Summary counts](reference/data/summary.csv) and
  [comparison provenance](reference/data/provenance.json).

## Results and comparison conditions

Each hydrophone contributes 9,024 frames and 15,978,496 payload bits per
receiver across the plotted grid.

| Hydrophone | DARIA payload errors | IRIS-BP payload errors | DARIA exact payloads | IRIS-BP exact payloads |
| --- | ---: | ---: | ---: | ---: |
| H1 | 857,567 | 2,469,407 | 4,770 | 3,640 |
| H2 | 546,477 | 1,813,301 | 5,607 | 4,454 |
| H3 | 417,467 | 1,472,830 | 6,572 | 5,538 |

DARIA has lower BER than IRIS-BP in 461 of 576 conditions. Their received
samples agree in every frame. Corrected-sample hashes can differ because
the complete receivers include their own processing and stopping rules.
The Standard BP8/BP32 controls come from the IRIS campaigns and use the same
received samples. The historical Partial FFT curves use the same received
samples on H1 and different received samples on H2/H3; the latter curves
retain the paper's asterisk and are excluded from the paired summary.

The historical IRIS campaign records preserve their failed development gate
and `paper_claim_authorized=false` fields. These describe the original
development decision. The later manuscript decision includes the measured
comparison with its explicit sample-identity conditions. Historical records
have not been rewritten to change their original outcomes.

## Fresh receiver replay

This release verifies the saved experiment records and reproduces the paper's
tables and figures. Fresh receiver execution additionally requires the four
external Red recordings, Julia and the recorded package environments.
Archive files record capture hashes, configurations, seeds and Julia versions.
Historical launchers also validate original worktree identities and paths;
they are preserved as execution records and require local setup before a
new replay. The verification command does not rerun receiver optimization.

The raw recordings, Julia binaries and package depots are excluded. Read
[`PUBLICATION.md`](PUBLICATION.md) for PUB-01 and retained license notices,
and [`VALIDATION.md`](VALIDATION.md) for the checks performed for this export.
