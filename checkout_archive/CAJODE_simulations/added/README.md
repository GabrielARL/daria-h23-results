# CAJODE simulations

This private repository contains the simulation and plotting workflow that
adds **CAJODE** as a fifth receiver column to `p0.tex` slides 9–11 and to a
five-by-five documentation panel. The existing Standard, Partial FFT, JADE,
and JADE-P data remain unchanged; only CAJODE is run.

CAJODE means **Code-Aided Joint OFDM Demodulation and Error Correction**. Here
it is the frozen temporal parity-polytope receiver from the Route-3C work, not
a new or retuned receiver.

## Exact scope

| Quantity | Value |
| --- | --- |
| FFT length | 1024 |
| Modulation | QPSK |
| Code | LDPC `(2550, 10200)`, nominal rate 1/4, plus CRC-16 |
| Pilot labels | 2.5%, 5%, 7.5%, 12%, 15% |
| SNR | 0:2:30 dB, nominal variance-parameter SNR (not Eb/N0) |
| Measured paths | Red 1–4 × hydrophones 1–3 |
| Frames | 47 per path |
| CAJODE attempts | 45,120 in 60 resumable shards |

The target PDFs are:

- `figures/p0_slide09_cajode.pdf`: 2.5% and 5% pilots;
- `figures/p0_slide10_cajode.pdf`: 7.5% and 12% pilots; and
- `figures/p0_slide11_cajode.pdf`: 15% pilots; and
- `figures/cajode_5x5_panel.pdf`: all five pilot settings by all five receivers.

The plotter will not generate these files from incomplete CAJODE coverage.

## Repository status

The workflow is prepared for the complete grid. The measured 45,120-case
campaign is intentionally not represented as complete until its result files
and hashes exist. This is a tens-of-hours serial campaign; low-SNR cases can
raise the wall time substantially, so the grid is split into 60 resumable
pilot/capture/hydrophone shards.

The registered anchor terminated with a Julia world-age exception before a
measured packet was constructed or scored and before the receiver was invoked.
That frozen zero-measurement attempt is preserved in
[`results/cajode/anchor-launch-failure-20261018.md`](results/cajode/anchor-launch-failure-20261018.md);
it provides no CAJODE performance result.

## Provenance and comparison boundary

The cached four-receiver table under `data/baseline/` is copied byte-for-byte
from the current JadeJcade slide assets and traces to Sonique result commit
`860e09bef381aef6cd7a76b804c363f818874ad4`. Those receivers are never called
by the plotting workflow. None of the four baseline receive/decoding
algorithms is executed by the CAJODE runner.

The cached table is already aggregated and no longer contains packet IDs. The
five columns therefore share the same campaign design, code rate, pilot
layouts, channel captures, hydrophones, frame count, and SNR grid, but the
repository does not claim byte-identical corrected samples across all five
receivers. See `data/provenance/PROVENANCE.md` and the registered protocol for
the precise boundary.

## Setup on the registered machine

```bash
git clone --recurse-submodules git@github.com:GabrielARL/CAJODE_simulations.git
cd CAJODE_simulations
python3 -m venv .venv
.venv/bin/pip install -r requirements.txt
.venv/bin/python -B scripts/import_baselines.py
```

Julia 1.12.6 is used with the committed `Project.toml` and `Manifest.toml`.
The manifest records the exact local JadeJcade and JunaCore checkouts used by
the frozen receiver. It is intentionally a registered-machine environment,
not a portable public package manifest. The runner verifies those commits
rather than silently substituting another implementation. Set the external
roots described by `scripts/run_cajode.jl --help` if the registered paths are
not used; equivalent source and data still have to pass every frozen digest.

## Validate, run, aggregate, and render

```bash
julia --startup-file=no --project=. test/runtests.jl
python3 -B -m unittest discover -s test -p 'test_*.py' -v
julia --startup-file=no --project=. scripts/run_cajode.jl preflight
julia --startup-file=no --project=. scripts/run_cajode.jl list-shards
julia --startup-file=no --project=. scripts/run_cajode.jl run-anchor
julia --startup-file=no --project=. scripts/run_cajode.jl run-shard p075 red1 h1
julia --startup-file=no --project=. scripts/run_cajode.jl aggregate
python3 -B scripts/render_panels.py
```

Run each of the 60 shards once. A shard resumes only from authenticated,
completed packet rows. The exact command interface is also printed by
`scripts/run_cajode.jl --help`.

## Scientific boundary

This repository can measure CAJODE's BER and exact-payload fraction over the
same campaign design as the four cached receivers. It does not, by itself,
establish that code constraints reduce the pilots required, that CAJODE is
better than another receiver, or that its corrected front-end samples are
identical to the historical jobs. Those are conclusions to assess only after
the complete result is available.

See `LICENSE_STATUS.md` before sharing or publishing this repository.
