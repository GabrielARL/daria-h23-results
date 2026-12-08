# Additional checkout files

We preserve the implementation and experiment records from
`JunaV2-publish-n1024r5-h1` at commit
`e3b2406a8f37543041f04b412051a0a6978167cf`.
The [source record](JunaV2-publish-n1024r5-h1/SOURCE.json) identifies the clean
checkout and the existing archive on which this export depends.

We retain files already present in [the run archive](../run_archive/README.md)
by their SHA-256 hashes. The [added files](JunaV2-publish-n1024r5-h1/added/)
supply missing experiment records, original figures, execution scripts and
checksum lists. We preserve all original bytes, including Windows line endings.

## Contents

| Original directory | Included material |
| --- | --- |
| `JunaCore/` | Receiver implementation, dependencies and original notices |
| `JunaTest/`, `JunaCoreExplorer/` | Tests and source browser |
| `experiments/n1024r5/` | Configuration, runner, saved results and completion records |
| Other `experiments/` directories | Earlier implementations, comparisons, diagnostic results and saved figures |
| `paper/` data and figures | Supporting tables and figures; the N1024R5 result report is also retained |
| ZIP packages | Included members under `.contents/`, with the same file restrictions |

The [file index](JunaV2-publish-n1024r5-h1/FILES.csv) records every tracked path
and every examined ZIP member. Each entry identifies its hash, byte count,
storage location or exclusion reason. ZIP packages themselves, raw recordings,
receiver-state binaries, caches, manuscripts and reference papers are excluded.
The original result labels and failed or partial attempts remain unchanged.

## N1024R5 coverage in this checkout

This historical snapshot contains 41 of the campaign's 60 planned jobs.
Each completed job contains five receivers, 47 frames at each of 11
signal-to-noise ratios, with N=1024 and code rate 1/4.

| Hydrophone | Completed jobs | Aggregate rows | Frame/receiver rows |
| --- | ---: | ---: | ---: |
| H1 | 13 | 715 | 33,605 |
| H2 | 18 | 990 | 46,530 |
| H3 | 10 | 550 | 25,850 |

These counts describe this checkout at its recorded commit. Later campaign
results remain in their own archives. We keep historical copies separate
when calculating coverage and make no new receiver-performance comparison.

## Verify and restore

Run these commands from the repository root using Python 3.10 or later:

```sh
python3 -B checkout_archive/snapshot.py
python3 -B -m unittest discover -s checkout_archive -p 'test_*.py' -v
python3 -B checkout_archive/snapshot.py --list --prefix JunaCore/
python3 -B checkout_archive/snapshot.py --extract /tmp/junav2-checkout-restored
```

Choose a new extraction directory. Restoration verifies every file against
its recorded byte count and SHA-256 before writing, and refuses to overwrite
an existing destination. Archived Git control files are stored with an
`.original` suffix and regain their original names only in the restored copy.

The verifier also checks all 41 N1024R5 completion records against their
aggregate, frame and manifest hashes, and checks the recorded row counts.
These are checks of saved files; no receiver experiment is rerun.
The [validation record](VALIDATION.json) reports the file checks, restoration
checks and archive tests.
Fresh execution requires the original environments, external recordings,
machine-local path adjustments and executable permissions for helper programs.

The original copyright and license notices remain in the restored source.
This package assigns no new license. The source repository's recorded
redistribution restrictions continue to apply. This check-in is prepared
locally; public publication is a separate decision.
