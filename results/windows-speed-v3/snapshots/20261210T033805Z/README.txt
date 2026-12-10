DARIA N=2048 Windows partial snapshot 20261210T033805Z

11124 of 27,072 cases verified; H1: 9024/9,024; H2: 2100/9,024; H3: 0/9,024.
This snapshot fixes membership before verification; run status is recorded in summary.json.
Only atomically complete cases whose complete artifact sets passed SHA256 validation are included.
frames.csv contains per-case metrics; coverage.csv includes all 576 planned cells.
observed_ber uses only recorded cases and must not be described as a complete-population BER.
case-records.jsonl.gz preserves exact UTF-8 input/result/completion records and binary hashes.
Receiver-state binaries, Red recordings, runtime executables and depots remain local.
Run python verify_snapshot.py to authenticate this export and its metric totals.
This can recheck the exported text; original binary verification requires the local run.
Source and original/optimized benchmark evidence are under source/. Source is provenance,
not a standalone runtime bundle; the complete offline runner remains on the host.
Older runs are not pooled, and this directory is separate from automated-publisher results/n2048.
