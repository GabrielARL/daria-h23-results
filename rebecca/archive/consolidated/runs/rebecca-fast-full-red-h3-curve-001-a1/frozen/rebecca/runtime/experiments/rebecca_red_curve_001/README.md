# REBECCA Red single-hydrophone curve harness

This directory contains a source-frozen, resumable map/reduce harness for the
9,024-case REBECCA overlay requested for one Red hydrophone plot.  Existing
H1 campaigns remain the default; new references explicitly select H1, H2, or
H3.
It has not been launched.

## Required launch sequence

1. Build and audit the historical identity index:

   ```bash
   python3 -B build_reference_index.py \
     --hydrophone 1 \
     --output /tmp/rebecca-red-reference
   ```

2. After a decoder passes the speed gate, prepare a new immutable campaign
   root.  The speed receipt must record `launch_eligible = true`, the measured
   frame and normalized times, the decoder attempt ID, and source hashes that
   match the files being frozen.

   ```bash
   JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 \
   julia --startup-file=no --project=../.. prepare_campaign.jl \
     --out /home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/rebecca-red-curve-001 \
     --runtime ../.. \
     --sonique /path/to/pinned/sonique \
     --environment /path/to/pinned/paper/environment \
     --data /path/to/red/data \
     --reference-index /tmp/rebecca-red-reference/reference_index.csv \
     --reference-receipt /tmp/rebecca-red-reference/reference_receipt.toml \
     --speed-receipt /path/to/passing/speed_manifest.toml \
     --decoder-file experiments/jade_red12/bethe_cccp_receiver.jl \
     --decoder-module BetheCCCPReceiver \
     --decoder-symbol SELECTED_ENTRYPOINT \
     --decoder-attempt SELECTED_ATTEMPT_ID \
     --warmup-symbol warmup_cccp \
     --workers 4 \
     --time-limit 120
   ```

   If the selected decoder adds source outside `src/`, `experiments/jade_awgn/`,
   `experiments/jade_red12/`, or this directory, list each additional
   runtime-relative file in a newline-delimited file and pass
   `--source-list FILE`.

3. Run the static validation before launch:

   ```bash
   python3 -B validate_campaign.py CAMPAIGN_ROOT
   ```

4. Detached launch, with one worker pinned to each listed logical CPU:

   ```bash
   nohup bash CAMPAIGN_ROOT/frozen/runtime/experiments/rebecca_red_curve_001/launch_detached.sh \
     CAMPAIGN_ROOT 0,1,2,3 \
     > CAMPAIGN_ROOT/logs/launch-console.log 2>&1 < /dev/null &
   ```

5. Resume by issuing the same launch command after all old workers have
   exited.  Valid atomic case receipts are skipped.  Stale staging directories
   are reported but never treated as results.

6. Validate and aggregate at any time:

   ```bash
   python3 -B validate_campaign.py CAMPAIGN_ROOT
   python3 -B aggregate_campaign.py CAMPAIGN_ROOT
   ```

`aggregate_campaign.py` writes `frames.csv`, `aggregate.csv`, and
`campaign_completion.toml` atomically.  A BER value is blank unless all 47
frames in that pilot/capture/SNR cell are eligible.

Each worker first executes and archives one generated clean full-receiver
warm-up.  That call removes compilation from the measured case timings and is
never included in a BER denominator.

## Decoder result contract

The selected function is called as:

```julia
decode(modem, corrected_waveform, payload_bits, fc, fs; time_limit=seconds)
```

It must return an object with these properties:

```text
usable_output, numerical_valid, payload, status,
syndrome, known_bits_valid, crc_valid, trace
```

The trace must carry the frozen `attempt_id` and the audited BP, min-sum, and
decoder-derivative counters.  The default campaign gate requires all three
counters to be zero.  If the selected algorithm intentionally changes that
contract, it needs a new preregistered mechanism card; do not loosen the gate
inside a prepared campaign.

A case enters the BER numerator and denominator when the decoder call returns,
the trace audit passes, the output is numerical and usable, and the returned
payload has exactly the expected length.  `certificate_valid` (syndrome,
known-bit, and CRC checks) and `strict_accepted` are reported separately as
packet/certificate metrics; they do not censor a wrong but usable word from
the BER curve.

Preparation freezes and hashes every live `src/**/*.jl` file in addition to
the selected experiment closure, and it requires the passing speed receipt to
hash that same live package-source set.  Workers are pinned to one logical CPU and
require every common Julia, BLAS, OpenMP, MKL, BLIS, Accelerate, NumExpr, and
FFTW thread control to be one; dynamic OpenMP/MKL teams are disabled.

## Known blocker

The harness is launch-ready structurally, but no currently retained exact
REBECCA implementation satisfies the speed gate.  Preparation therefore
requires a new passing speed receipt tied to the exact selected source.  The
old 22.4-second warm-start anchor cannot be used to bypass that gate.

