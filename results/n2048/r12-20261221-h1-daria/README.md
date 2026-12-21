# N=2048, rate 1/2, H1: completed DARIA s2-log results

This package publishes all 9,024 completed DARIA cases: three pilot settings,
four Red captures, 16 SNR points (0:2:30 dB), and 47 frames per cell. Every
completed decode contributes its payload bits and errors, including decodes
that fail strict acceptance. It contains 6,465,420 payload errors in 46,816,512
payload bits. IRIS results are not included.

`results.csv` contains the 192 capture/pilot/SNR cells. `pooled-results.csv`
combines the four captures into 48 pilot/SNR cells, using summed errors divided
by summed payload bits. `cases.csv` retains individual scores, input hashes,
timings, and receipt/state bindings.

## Input population and implementation evidence

These are the reviewed, newly registered Linux/H1 inputs. They are not claimed
to reproduce historical archived waveforms. The original additional cross-host
transmitter-check failure and its reviewed admission evidence are preserved in
the archive. Input identity means agreement with this run's pinned input
manifest; it does not establish identity with a different experiment.

The scientific source is `1d5abcf759b5430f0bd65b0c09a4b2d918403ad5` and the
scientific run SHA-256 is
`b08997e14b5e58bda32bff07583bd3c1c668a81290489114fc7ba9e9ad4a0369`.
All receipts use 50 DARIA updates. The original synthetic native/optimized
full-state tests cover all three pilot settings. The registered physical-input
preflight compares the first two cases with the native implementation. This is
not a claim that every production case was decoded twice.

## What is verified and what is retained locally

The publication audit freshly checks all 9,024 receipt/marker pairs, schedules,
input-metadata identities, payload denominators, and compressed saved-state
hashes. It also checks all 622 registered source records against the original
files and frozen snapshots. The original decoder receipts attest that each
state was persisted and read back losslessly before payload scoring. The
publication audit does not deserialize or rescore those states and does not
rehash physical waveform arrays.

`evidence.tar.gz` contains receipts, completion markers, attempt records,
complete input metadata, source snapshots, configuration, gate receipts,
terminal/checkpoint evidence, and the reviewed failure record. It excludes
physical arrays and raw saved states, including native-gate state files.
Those unique artifacts remain local: this compact publication is **not a full
state/input backup and does not authorize deleting campaign folders**.

## Reproduce the compact verification

With Python 3.11 or newer, from this directory:

```sh
python3.11 package_results.py verify
python3.11 -m unittest -v test_package_results.py
```

Verification reads the archive without extracting it, checks its complete
inventory, and independently reconstructs the aggregate CSVs. A fresh source
audit can be generated only into a new package destination with the retained
original run and continuation roots:

```sh
python3.11 package_results.py build \
  --run-root /path/to/daria-s2log-n2048-r12-h1-20261215-001 \
  --resume-root /path/to/daria-s2log-n2048-r12-h1-resume-20261217-003 \
  --package-dir /path/to/new-package-directory
```

Copy the three publication tool/document files into the new destination first.
The builder refuses to overwrite an existing publication manifest. It invokes
no receiver and never changes the original experiment files.
