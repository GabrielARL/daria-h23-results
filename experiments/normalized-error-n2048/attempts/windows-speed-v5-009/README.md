# Native Windows DARIA: eight concurrent cases

Published snapshot `20261210T065343Z`: H1 **2,256/9,024**, H2 **0/9,024**, H3 **0/9,024**.
This is a separate native Windows attempt. The repository's active-attempt pointer is unchanged.

The Julia process runs eight independent cases with isolated decoder plans and serial inner kernels.
All 188 smoke cases passed, and their decoded bits, payloads, posterior values and channels exactly
match the previous Windows profile. The 72 benchmark comparisons also matched exactly; tested batch
throughput improved about 2x. Measured utilization varies during compilation, input preparation, I/O and GC.

The [source manifest](manifest.json) maps canonical files to their original runtime/workspace locations.
The [partial H1 results](results/h1/partial/) contain verified case metrics and exact text receipts.
These are incomplete results and must not be combined with other attempts.
The campaign is paused with all 2,256 completed cases preserved.
The separate [v6 frontend campaign](../windows-speed-v6-010/) subsequently completed all 27,072 H1-H3 cases. Raw recordings, Julia/Python executables,
depots and receiver-state binaries are intentionally outside this source/results export.

Restore `runtime_files` under the existing offline bundle and `workspace_files` under its parent workspace
to reproduce the deployed layout. The launcher does not download missing dependencies.
Validation evidence is under [validation/](validation/). The CPU report records an earlier observed sample,
not a promise of continuous 100% utilization or a live status feed.
