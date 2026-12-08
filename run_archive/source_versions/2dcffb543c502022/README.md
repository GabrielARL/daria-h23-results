# Red 1 archived acquisition

We rerun Receiver 3, Receiver 4 and Receiver 5 using the common acquisition decisions, timing, scale and carrier-frequency offsets recorded in the archived comparison.
We retain the five N1024 pilot settings and all three hydrophones, with 47 frames and 16 signal-to-noise ratio values per panel.
We compute each replay and correction once, then pass copies of the corrected waveform to the three receivers.

We require exact payload, transmitted, replayed, noise, received and corrected sample hashes for the comparison, together with the archived configuration and input identities.
The optional `--baseline-check` also verifies every selected Standard decoding result against its archived result; a mismatch stops the panel.

Prepare the reference cases outside the repositories:

```bash
python3 -B experiments/joint_gradient_red1_repair/prepare.py \
  --reference-root /path/to/JunaV2 --output /external/prepared
```

Run a selected case using a resolved Julia 1.12.6 environment:

```bash
JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 julia --startup-file=no \
  --project=/external/environment experiments/joint_gradient_red1_repair/run.jl \
  /external/prepared /external/data /external/smoke \
  --jobs n1024-p05-red1-h2 --frames 11 --snrs 20 --baseline-check
```

Omit `--frames` and `--snrs` for the full matrix, and omit `--jobs` for all 15 panels in the same Julia session.
We validate each completed panel automatically; `--resume` validates the existing files and requires the same frame and signal-to-noise ratio selections before skipping a panel.
Incomplete directories require another output directory, which preserves the failed or interrupted records.

We retain a compact runtime gradient trace for every receiver evaluation; `--full-traces` additionally retains the complete runtime trace in separate files.
We allow different-platform hash differences only with `--allow-cross-platform`, record them explicitly, and exclude those results from publication of this comparison.

Publish only complete panels with exact sample identities:

```bash
python3 -B experiments/joint_gradient_red1_repair/publish.py \
  --results /external/results --reference-root /path/to/JunaV2 \
  --package /path/to/JunaV2/experiments/joint_gradient_red1_repair/results/PACKAGE
```

We preserve previously published panels and reject replacement when any completed result file differs.
The package records all completed panels and their checksums; the original reference archives remain necessary for validation.

We assign hydrophone 2 to `DESKTOP-18TO2OC` and hydrophone 3 to `DESKTOP-BIIAJA2`, with the five pilot settings on each machine.
The portable queue selects the assignment from the machine name and verifies both the pinned source files and the actually loaded JunaCore package.
It runs the strict smoke case with Standard checks before starting the five full panels in the same Julia session.

```bash
python experiments/joint_gradient_red1_repair/queue.py \
  --project /external/environment --data-dir /external/data \
  --run-root /external/red1-repair
```

Use local paths for these three external directories; `--julia` supplies an executable when Julia is absent from the search path.
The queue supplies its Python executable to the Julia validator, including on Windows; `--smoke-only` runs only the strict smoke case.

Run the mutation checks with `python3 -B experiments/joint_gradient_red1_repair/test_contract.py`.
Python 3.11 provides the required TOML reader; Python 3.10 requires the `tomli` package.
