# Three-machine IRIS-BP queue

The user approved N=1024, code rate 1/2, H1–H3. The exact source is
`4605e5f283b317c1ab4cb9000f0466257a290995`, not whichever commit is newest when
a host starts. [queue.json](queue.json) records ownership and immutable hashes.

- ThinkPad: H1 cases 1–9024 registered; two-case preflight passed. Launch the
  next 4,000 cases, then pause and reassess storage before the remaining 5,022.
- DESKTOP-BIIAJA2: H2 cases 1–8272, queued after current S2-log work.
- Acer: H3 cases 1–6000, queued after current S2-log work, using its verified
  half-rate input bundle.

The remaining H2/H3 ranges are also listed, with their input/reference
prerequisites. They are not silently omitted or reported as completed.
Publication does not start a remote machine.

Local checkpoints measured 2.35 and 2.33 MB each. With about 24.6 GB free,
the complete H1 output would not retain the 10 GiB reserve. The bounded local
execution makes progress without deleting user data or filling the disk.
H2/H3 operators must measure their own available storage before a full run.

## H2 and H3: pick up after existing work

1. Finish the current assigned S2-log work and preserve its states and receipts.
   Confirm that its workers and numerical locks are gone. Do not stop another
   campaign to make this queue run.
2. Pull this handoff in a publication checkout. Create a new clean source
   worktree at the exact commit above; leave existing campaign trees unchanged.
   Prepare the pinned source cache with `prepare_sources.py` using existing
   offline dependencies. Do not download a different Julia/package version.
3. Run the Python controller tests and Julia campaign tests listed in
   [the campaign instructions](../../IRIS_CAMPAIGN.md). Acer must also run
   `iris_input_bundle_test.jl` with `IRIS_INPUT_BUNDLE_TEST_ROOT` set to its
   existing verified canonical-input directory. The new loader reads those
   physical arrays; it does not regenerate them on Windows.
4. Generate the hydrophone's reference TOML with `prepare_iris_campaign.py`.
   Its printed digest must equal the job's `reference_export_sha256`.
5. Publish a host acknowledgement with source commit, job ID, exact output
   path, input/reference pins, test results, free disk, planned memory cap and
   confirmation that prior workers stopped. Do not claim a launch in that ACK
   until process/service and checkpoint evidence exist.
6. Start `iris_controller.py` from the pinned runner directory with the job's
   hydrophone/case interval, reference path/hash, a fresh absolute output path,
   and `--max-new-cases 2`. Acer also supplies `--input-bundle ABSOLUTE_INPUTS`.
   Set `DARIA_PACKAGE_ROOT`, `JULIA_BIN`, `DARIA_JULIA_PROJECT` and depot/data
   paths to the installed offline environment as needed. Native Windows can
   use its existing Python 3.11 executable; no Bash is required by the controller.
7. Verify both completed cases, native equivalence gate, raw-state hashes,
   actual iteration counts and compressed-state size. Resume the same source,
   output and interval with `--max-new-cases 0`. Keep one numerical worker
   initially, retain at least 10 GiB free, and publish authenticated progress.

The population-run flags below require values. Required flags are `--hydrophone`,
`--source-commit`, `--output`, `--reference-index`, `--reference-sha256`,
`--case-start`, and `--case-end`. The H2 interval ends at **8272**, not 9024;
the first H3 interval ends at **6000**. Use the full H3 reference TOML with its
8,272 references but select only the first 6,000 cases supported by the bundle.

Do not change likelihood, native BP budgets or early stopping, and do not
filter unsuccessful decodes. Raw states must be persisted before scoring.
Keep partial ranges separate from complete 9,024-case hydrophone curves.
