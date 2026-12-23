# Additional pilot ratios: two baseline receivers

The user authorized this local sweep on 23 December 2026. It evaluates
Standard OFDM and Partial FFT with eight BP iterations at N=1024, rate 1/4,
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
