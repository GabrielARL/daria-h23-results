The adapter exposes 14 archived full-receiver variants through
`CompatibleRebecca.decode_variant(id, context; optimized=true)`. Call
`prepare_variant!` outside timed repetitions to load the source modules; every
decode still includes that algorithm's waveform-to-model frontend and solver
initialization. The shared fixture's earlier DARIA model materialization must not
be added to REBECCA's timing as if it were required by this receiver.
CCCP and D-root require `context.original_receiver` from
`fixture.context.receivers.jade`. The full-C prepared modem deliberately narrows
its CFO grid to zero; using that modem for the older receivers would silently
change their candidate-acquisition budget, so the adapter rejects that shortcut.

`sources/rebecca/source_manifest.json` records the Git blob path and SHA-256 of
every extracted Julia source. Source files are exact retained bytes. The dense
analytic and cyclic-coordinate revisions use their actual earlier snapshots;
the coordinate snapshot retains its 2,000 inner-iteration limit. No numerical
objective, coefficient, tolerance, iteration limit, or stopping rule is changed.

The optimized full-channel and physical-point NMS adapters reuse the waveform
immutability-check buffer, a compact parity graph and per-decode message
buffers. Fast-full also uses the shared DARIA channel solve buffers and
converted sparse matrix. Both retain the exact native reduction order,
clipping, two passes of three NMS sweeps, and their five-second deadline.
They preserve the original validation,
plan locking, before/after dynamic-state scrubbing, receiver kernel, output
validation, and trace construction. Scratch is zeroed in a `finally` block,
including receiver failures and detected input mutations. Other variant IDs
currently use the retained implementation for both optimization settings, and
their returned `effective_config.optimization` says so explicitly.

Full/point/Gaussian routes use the common fixture's exact loaded JadeJcade type
universe; all other modules assert that their `ReceiverCore` is the same module.
Every Gaussian call creates fresh solver messages and mutable channel beliefs.
Geometry can persist, while each complete decode resets waveform-derived state.

`decode_seconds` is the complete receiver boundary after acquisition and static
geometry setup. `solve_seconds` uses the source trace where available; for CCCP
and D-root it is explicitly labeled as the observer's initial-to-finished
iterative interval, which excludes the solver's initial graph construction.
Do not compare those narrower solve intervals to complete decode times.

`test_rebecca_adapter.jl` checks scratch reuse, memory allocation, immutability,
exception cleanup and source availability. Its `test_rebecca_fixture(context)`
function checks original/optimized/repeated full and point runs for matching
decoded words, payloads, status, iteration counts, posterior, channel estimates,
channel LLRs and empty dynamic-state audits. That fixture test requires the
common offline runtime and authenticated waveform to be loaded first.

`test_rebecca_sources.jl` loads all ten CCCP/D-root source entrypoints in the
shared JadeJcade universe and verifies that historical revisions remain
distinct. Its 33 checks pass with Julia `--depwarn=error`; shared source modules
are loaded once instead of creating redundant copies for different entrypoints.

The first authenticated p05/H2/Red1/18dB/frame1 integration attempt passed
25 of 26 checks. Decoded words, payloads, posteriors, channel estimates, LLRs,
iteration counts and dynamic-state audits matched exactly. One status comparison
failed: the original call completed, the optimized call crossed the unchanged
five-second limit, and its repeat completed. This is **not a full validation
pass or a demonstrated end-to-end speed improvement**. The cause of the deadline
mismatch has not been isolated. The failed checkpoint and its limits are
preserved in `rebecca_validation_receipt.json` and the accompanying transcript;
the strict status comparison remains in the test.

The current optimized runner adds channel and NMS buffer reuse. Its strict
comparisons and paired timing receipts are linked from
[validation/EXISTING_OFDM_SPEED.md](validation/EXISTING_OFDM_SPEED.md). The older
deadline mismatch above remains part of the original checkpoint's history.
