# H2/H3 full-objective DARIA campaign handoff

This folder is an isolated, hydrophone-parameterized extension of the frozen
H1 campaign harness.  It has not launched or modified any campaign.  H2 and H3
must each pass a fresh anchor and fresh five-case screen before preparation;
H1 receipts are deliberately not accepted across hydrophones.

The candidate is the exact file `harness/candidate.jl` with SHA-256
`9930455301136f8bd4f6f9125698248f07bb909daaed2b89281ee086629821d2`.
The fixed configuration is beta 0.8, delta 0.926, expected-variance weight
1.0, frequency weight 0.2, lambda 4.0, noise subtraction 1.0, rho 3.0, and
temporal weight 1.0.  The schedule remains 50 outer updates, 60-second
post-return classification, bit KKT tolerance 1e-8, 50 bit sweeps, and channel
KKT tolerance 1e-10.

## Authenticated registries

`generated/cases-h2.toml` and `generated/cases-h3.toml` were generated from
the corresponding authenticated REBECCA reconstruction scaffold.  The
generator authenticates the scaffold manifest, frozen reference index,
reference receipt, and all four receipt-pinned CAJODE/DARIA frame tables.  It
then verifies every one of the 9,024 old-DARIA rows against the scaffold
identity index before recording the six gate cases.

Registered old-DARIA totals are:

| Hydrophone | Cases | Cells | Payload errors | Strict successes | Zero-error cells |
|---|---:|---:|---:|---:|---:|
| H2 | 9,024 | 192 | 546,477 | 4,546 | 63 |
| H3 | 9,024 | 192 | 417,467 | 5,637 | 89 |

Regenerate without overwriting the checked artifacts by choosing a new output
path:

```bash
python3.11 harness/generate_cases_registry.py \
  --scaffold /home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/rebecca-fast-full-red-h2-curve-001-a1 \
  --out /tmp/cases-h2.toml
python3.11 harness/generate_cases_registry.py \
  --scaffold /home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/rebecca-fast-full-red-h3-curve-001-a1 \
  --out /tmp/cases-h3.toml
cmp generated/cases-h2.toml /tmp/cases-h2.toml
cmp generated/cases-h3.toml /tmp/cases-h3.toml
```

## Dry-run-first launcher

The launcher prints JSON containing the exact argv and thread environment by
default.  It executes only when `--execute` is supplied.  Use a unique
execution root per hydrophone:

```bash
ROOT=/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-daria-full-red-h2-001/execution-001
python3.11 harness/hydrophone_launcher.py anchor  --hydrophone 2 --execution-root "$ROOT"
python3.11 harness/hydrophone_launcher.py screen  --hydrophone 2 --execution-root "$ROOT"
python3.11 harness/hydrophone_launcher.py prepare --hydrophone 2 --execution-root "$ROOT"
python3.11 harness/hydrophone_launcher.py check   --hydrophone 2 --execution-root "$ROOT"
python3.11 harness/hydrophone_launcher.py run     --hydrophone 2 --execution-root "$ROOT"
```

After reviewing each printed command, add `--execute` to that one invocation.
Do not run the screen before its matching anchor passes.  Preparation
re-authenticates both gate evidence roots and freezes the candidate, harness,
registry, and gate completion receipts into `campaign/source-snapshot/`.

For H3, use hydrophone `3` and an H3-specific execution root.  The default
attempt IDs are H2/H3-specific; `--attempt-id` can override them when the
operator has assigned a different unique ID.

The prepared manifest pins a single worker (`maximum_workers = 1`) and records
the disabled second-worker threshold as 65,536 MiB.  The launcher passes the
same threshold for `run` and `resume`; the controller authenticates it against
the manifest and cannot promote to a second worker.  The controller is
restart-safe:

```bash
python3.11 harness/hydrophone_launcher.py status --hydrophone 2 --execution-root "$ROOT" --execute
python3.11 harness/hydrophone_launcher.py resume --hydrophone 2 --execution-root "$ROOT" --execute
python3.11 harness/hydrophone_launcher.py stop   --hydrophone 2 --execution-root "$ROOT" --execute
```

`check` authenticates the manifest, completed case artifacts, and chunk
receipts without launching work.  A terminal campaign is not complete merely
because a status file says so: the final aggregation must authenticate all
9,024 atomic cases, all 192 cells, physical identity, the receipt-pinned old
DARIA sources, and the registered hydrophone-specific totals.  Aggregation
returns 0 for a complete performance pass, 2 for a complete population that
fails a comparison gate, and 3 for an incomplete population.

## Static verification

```bash
python3.11 -m compileall -q harness
python3.11 -m unittest discover -s harness/tests -v
/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia \
  --startup-file=no -e 'for p in ARGS; Meta.parseall(read(p, String)); println("parsed ", p); end' \
  harness/run_profile.jl harness/run_campaign_worker.jl \
  harness/receiver_adapter.jl harness/candidate.jl
```
