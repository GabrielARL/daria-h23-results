# Publication validation

Snapshot assembled and checked on 2026-12-08 from `JunaV2-runs` and
`bp-gd-runs`. This publication preserves existing artifacts; it launches no
receiver experiments.

| Check | Verified outcome |
| --- | --- |
| Full archive | 2,255,614 path entries; 693,690 distinct file contents; every content hash and byte count checked |
| Storage | 2,564,802,953 compressed object bytes in 79 packs; 12 path-index files; every published file is smaller than 50 MiB |
| Primary result catalog | 743 JunaV2 frame tables and 10 BP–GD table files; the latter contain eight distinct byte sequences |
| Recorded artifact hashes | 2,401 checks passed: 2,028 JunaV2 and 373 BP–GD |
| Source/dependency index | 447 references verified, zero unresolved; three historical Windows executables excluded |
| Native extraction comparison | All 395 BP–GD files extracted and compared byte-for-byte with the original run directory |
| Unit tests | 20 passed: plots 4, earlier variants 4, REBECCA 6, additional archive 6 |
| Existing paper package | 2,169 release files, 2,150 original artifacts, 2,880 receiver/cell rows and 79 source references authenticated |
| Existing REBECCA package | 4,056 release files and saved aggregates/source references verified |
| Existing variant archive | 4,022 original files authenticated |
| Existing plot tables | All 3,648 condition rows reproduced exactly |

The full path count includes source snapshots, repeated imports, diagnostic
records and filtered members of historical archives. It is a file inventory,
not a count of independent experiments. Completed, partial, failed and repaired
attempts retain their original identities. The JunaV2 catalog records the
available N, code-rate, receiver and hydrophone fields for each primary table.

## Coverage boundaries

The three excluded executables are historical Windows builds of `make-gen`,
`make-ldpc` and `print-pchk`; their C sources are present. All eleven BP–GD
source/configuration hashes missing from the native run directory were
recovered, together with a separately pinned analysis script. The historical
DARIA SPEED-S3 revision and four receipt-pinned LDPC helper dependencies were
also recovered exactly.

The older DARIA variant export still documents eight unrecovered historical
diagnostic or experiment-card revisions in its
[source index](../variants/SOURCE_INDEX.json). Those are outside the new
447-reference verification count.

One old JunaV2 manifest in `v7-baseline-n2048-rate05-h1-20260917` is malformed;
its original bytes are preserved, and later repair attempts remain separate.
Raw recordings, receiver-state binaries, Julia runtimes, caches and manuscript
build artifacts are outside this export. The [exclusion index](data/exclusions.csv.gz)
records the filtering decisions and hashes of expanded containers.

## Repeat the checks

From the repository root:

```sh
python3 -B run_archive/verify_release.py
python3 -B run_archive/archive.py
python3 -B run_archive/catalogue.py
python3 -B -m unittest discover -s run_archive -p 'test_*.py' -v
python3 -B variants/verify_release.py
python3 -B paper_v4/reproduce.py --check
python3 -B rebecca/reproduce.py --check
python3 -B variants/archive.py
python3 -B plots/build_plots.py --check
```

The archive seal authenticates the complete published file set. The archive
reader checks original file bytes, and the catalog checker compares result
tables and source copies with recorded hashes. The original native run folders
are needed only to repeat the separate extraction-to-native comparison.
