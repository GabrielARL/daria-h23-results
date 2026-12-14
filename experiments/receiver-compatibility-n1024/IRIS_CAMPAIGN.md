# IRIS-BP, N=1024, code rate 1/2

This campaign supplies the missing IRIS-BP results for the half-rate comparison.
It uses the optimized Julia implementation without changing the native BP
updates, stopping tests or candidate selection. The campaign explicitly sets
the archived IRIS-BP likelihood setting, `legacy`; it does not inherit the
different setting from the JADE configuration used to construct the waveform.
The complete parameters and persistence rules are in
[the registration](iris_campaign_card.toml).

Each hydrophone has 9,024 planned cases: three pilot settings, four Red
recordings, sixteen SNR values and 47 frames. Payload lengths are 4,834, 4,574
and 3,554 bits. Decode failures remain in the BER denominator. No high-SNR
case is assumed to have zero errors, and no incomplete range is a full curve.

## Machine assignments

The [dispatch plan](dispatch/iris-bp-rate12-20261213/queue.json) records the
immutable source commit, reference hashes and non-overlapping case intervals.
Publication of that plan queues work; it does not prove a remote launch.

| Owner | First assignment | What must wait |
|---|---|---|
| gabiel-ThinkPad-L440 | H1, cases 1–9024 | Disk reserve and exact native/optimized checks |
| DESKTOP-BIIAJA2 | H2, cases 1–8272 | Finish existing work; acknowledge and preflight the new source |
| Acer | H3, cases 1–6000, using its verified input bundle | Finish existing work; acknowledge and preflight the new source |

H3 cases 6001–8272 now have a separate
[verified input delivery](dispatch/iris-bp-rate12-20261213/deliveries/acer-tail-inputs-6001-8272-20261214-001/HANDOFF.md)
and [public archive](https://github.com/GabrielARL/daria-h23-results/releases/tag/h3-r05-canonical-tail-6001-8272-20261214-001).
This supplies 2,272 inputs, not receiver results: Acer must register the scoped
loader and pass the receiver preflight before launching this range. H2 and H3
cases 8273–9024 lack independent archived input references; they remain pending
instead of being certified from their own reconstruction. The user explicitly
confirmed that the final 752 H3 cases must stay pending. Existing quarter-rate
IRIS-BP curves and S2-log checkpoints are not overwritten or rerun by this plan.

## Launch and resume

Use a separate, clean worktree at the queue's exact source commit. Do not pull
or edit an active source worktree. Each machine needs its installed Julia
1.12.6 environment and local package depot; the runner works offline.

Generate the reference TOML from the repository's pinned CSV index:

```sh
python3.11 -B prepare_iris_campaign.py --index ../../paper_grid/results/frames.csv.gz --hydrophone 1 --output /absolute/new/path/h1.toml
```

Use hydrophone 2 or 3 for the other exports. Their fixed SHA-256 values are
recorded in the dispatch plan. Run `iris_controller.py` with that plan's
source commit, hydrophone, case interval, absolute output directory, reference
path and reference hash. Acer additionally supplies `--input-bundle` pointing
to its existing verified half-rate bundle. Windows needs `DARIA_PYTHON`,
`JULIA_BIN`, `DARIA_PACKAGE_ROOT` and, where necessary, `DARIA_JULIA_PROJECT`
or `JULIA_DEPOT_PATH` set to its installed offline environment.

Start with `--max-new-cases 2`. This is an execution limit, not a change to the
registered interval. After both cases, check their full-state hashes, input
reference checks, native equivalence gate, iteration counts, memory and
compressed state sizes. Resume with the same source, output and interval,
using `--max-new-cases 0`; completed cases are authenticated, not recomputed.
First-case checks for the other pilot settings run when those settings are
reached. These checks are excluded from timing summaries.

The controller holds a machine-wide numerical lock; the worker also holds an
output-specific lock. Remote operators must confirm their current campaign
has finished before starting IRIS-BP. A `STOP` file pauses between completed
cases. Previous failure records, incomplete states, unknown receipts or changed
source bytes block a silent retry. Keep at least 10 GiB free; compressed states
still need a measured storage budget before committing the full interval.

## Validate before production

```sh
python3.11 -B -m unittest -v test_iris_controller.py
bash run_julia.sh --depwarn=error iris_campaign.jl --self-test
bash run_julia.sh --depwarn=error iris_input_bundle_test.jl
```

The bundle suite checks local arrays when `IRIS_INPUT_BUNDLE_TEST_ROOT` points
to the verified bundle. For background Linux execution, use a bounded systemd
service and retain its log and launch receipt. A remote job stays queued until
its host publishes an acknowledgement and authenticated progress.

The handoff retains existing terminology. Its terminology ledger uses corpus
manifest `255f4aece68bd073d16381e9832403ca826ac536d91e5984516e2e4478ac5b6f`;
four existing PDFs remain unavailable to text search. BP is used in Wan (2021),
*Joint CFO, gridless channel and data estimation*, page 12; BER in Yang (2019),
*Reusing recorded sea-trial data*, page 10; SNR in Li (2026), *Public library of
measured underwater acoustic channels*, page 1. IRIS-BP and JADE remain
approved project names, not literature-derived new names.
