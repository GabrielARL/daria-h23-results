# Native Windows DARIA: faster reconstruction

Validated profile; full campaign **not launched**. The v5 campaign remains paused at **2,256 cases**.
The separate [188-case smoke export](results/h1/partial/) contains validation results only and must not be pooled with v5.

Reconstruction is **3.01x faster** in the paired benchmark, with **93.26% fewer allocated bytes**.
It reuses QR/LAPACK work buffers, runs independent frequency searches and replay rows across eight threads,
and caches deterministic replay data across SNR levels. Bounded replay indices use Int16;
signal arithmetic remains ComplexF64/Float64. Decoder, search budgets and selection rules are unchanged.
This is a reconstruction measurement, not a measured whole-campaign speedup.

Validation: **120 exact reconstruction comparisons**, 14 QR edge cases, and **188/188 smoke cases**.
All 752 decoded-artifact value comparisons and 564 persisted artifact hash comparisons match v5.
Eight compute threads were observed doing work; peak measured utilization was 7.89 busy-core equivalents.
Native C replay and narrower decoder scratch indices were tested but not adopted because they gave no consistent benefit.

The [source manifest](manifest.json) maps canonical files to runtime/workspace locations, reusing unchanged v5 sources.
The [validation receipt](validation/FAST-FRONTEND-VALIDATION.json) pins the tested source hashes and measurements.
The [implementation notes](validation/OPTIMIZATION-V6.txt) explain the memory policy and offline commands.
The default v6 destination is a new `campaign-results-windows-010` attempt. Existing v5 results retain their original identity.

Restore `runtime_files` under the existing offline Windows bundle and `workspace_files` under its parent workspace.
`DARIA-FAST.cmd` displays status; `DARIA-FAST.cmd check` verifies prerequisites. Running requires an explicit
`DARIA-FAST.cmd run`. The repository does not distribute recordings, runtime/depot binaries or raw receiver-state artifacts.
Computation remains offline. The repository's unrelated active-attempt pointer is unchanged.
