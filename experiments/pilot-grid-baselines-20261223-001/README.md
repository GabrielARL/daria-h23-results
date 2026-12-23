# Additional pilot ratios: two baseline receivers

The user authorized this local sweep on 23 December 2026. It evaluates
Standard OFDM and Partial FFT with an eight-iteration BP limit at N=1024, rate 1/4,
nominal pilot ratios 7/10/12/18/20/22%, SNR 10/20/30 dB, Red1–4, H1–H3
and frames 1–47. There are 10,152 received-frame cases and 20,304 receiver
evaluations. This does not launch another DARIA or IRIS campaign or edit a paper.

The transmitter, deterministic seeds, physical replay and shared acquisition
follow the published `tools/run_pilot_grid_campaign.jl` source. The two
baseline decoders retain their frozen public numerical implementations.
The pilot-grid CSV has no recorded physical-array hashes. New receipts record
all reconstruction hashes, but do not claim a fresh comparison against the
historical grid's original array bytes.

`controller.py prepare` creates a new frozen registration. `preflight` runs
selected real-input cases, and `campaign` reuses those completed cases and
executes only the remainder. All numerical work holds the existing Linux
numerical lock, uses one numerical thread and retains a 10 GiB disk reserve.
A failed or unfinished attempt is retained and requires review before retry.

Each case retains both receivers' numerical results, including full decoded
words and LLRs, in a losslessly read-back state before payload scoring. Only
zero payload errors contribute correct payload bits; every evaluated frame
retains its full transmitted duration. Completion markers authenticate the
input receipt, saved state and both receiver receipts. Source, capture,
geometry, code-graph, case-plan and score checks remain separate.

Tests (no physical replay):

```sh
python3.11 -B -m unittest discover -s experiments/pilot-grid-baselines-20261223-001 -p test_controller.py -v
julia --startup-file=no --threads=1 experiments/pilot-grid-baselines-20261223-001/test_baseline_worker.jl
```

`prepare_baseline_runtime.py` reuses only hash-verified offline assets from
the runtime, REBECCA, decoder and IRIS dependency inventories. Its report
explicitly preserves the generic preparation failure for an unrelated DARIA
S4 variant inventory. That variant is not loaded; no expected hash or frozen
source is changed to make the failure pass.

Runtime status and scored rows are written under the new execution directory,
not into this source checkout. A completed local sweep still needs its own
result/provenance review before extending the paper's figure. Existing paper
SERA points use S2-log, whereas the extended pilot grid selects older S2;
those versions must remain identified correctly.

## SPEED-01 continuation

`prepare --import-run OLDROOT --acquisition speed01` creates a separate frozen
continuation. Authenticated completed cases keep their original receipts and
run hashes; incomplete directories and attempt logs remain in the old run.
The old worker must be stopped before taking this immutable import snapshot.
The native runtime, capture files, configurations and decoder implementations
must remain byte-identical. Only the acquisition adapter changes.

The adapter caches fixed front-chirp FFTs, omits an unused coarse tail
correlation, and avoids rebuilding fixed observations and unused fit metadata.
It retains the search, pivoted QR, pilot guard, final correction and diagnostics.
The two-entry template cache is process-local. It does not change BP iterations,
the numerical lock, worker count or CPU quota.

Run `python3.11 -B .../run_speed01_gate.py --output NEWROOT --reference-run OLDROOT`
under the registered service limits. The gate compares ten retained cases,
including all six pilot settings and cases with changed arrival selections.
It requires exact physical-array hashes, corrected sample bytes, complete
acquisition diagnostics, decoded words, both LLR vectors and receiver traces.
Only timing, allocation and GC fields are excluded from decoder comparisons.
Gate states are saved and read back before payload scoring. Its paired timings
describe warmed acquisition only, not campaign wall time or BER performance.

After review, `accept-gate --output NEWROOT --report NEWROOT/speed01-gate/report.json`
authenticates the report. Optimized preflight/campaign cannot start without it.
Use Python `-B` for all frozen entrypoints to avoid adding bytecode to the
immutable source closure. No failed gate or failed attempt is retried in place.

## Published partial results

[Execution 004's compact export](attempts/speed01-004/README.md) contains the
complete 7%, 10% and 12% pilot points for both receivers at all three SNRs. Each
point includes all 564 scheduled frames across H1–H3 and Red1–4. The export
preserves the native execution 003 receipts imported into continuation 004;
it does not mark the remaining pilot settings complete.

`export_completed.py --run RUN004 --output FRESH_DIRECTORY` validates local
source, capture and selected saved-state hashes before exporting complete
pooled points. `export_completed.py --verify EXPORT_DIRECTORY` checks the
compact publication without requiring the omitted recordings or Julia
states. Its unit tests run with:

```sh
python3.11 -B -m unittest discover -s experiments/pilot-grid-baselines-20261223-001 -p test_export_completed.py -v
```
