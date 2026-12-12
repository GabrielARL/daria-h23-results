# H3 rate 1/2: canonical-input staging request

Status: production has NOT launched. The requested target is 6,000 H3 cases
at N=1024, rate 1/2, fixed 50-update s2-log, with eight single-thread workers.
The separate completed rate-1/4 execution is preserved.

Guidance pulled from commit 2aafdf69eed6525f7e9d56c41599ba3302053d0d:
payload, transmitted, noiseless replay, noise and received bytes must match
the canonical paper reference exactly. Corrected samples are receiver-specific
and must be recorded separately. No approximate tolerance is accepted.

All 6,000 requested IDs have published half-rate references. All nine existing
Windows probes fail the required five-field gate (before considering corrected
samples). Therefore the current Windows-generated observations cannot launch
this canonical campaign. No existing Windows result has been relabelled.

## Produce transferable inputs on the canonical host

Use its existing Julia 1.12.6 environment and pinned CAJODE source e3a994d.
The source archive in the repository is paper_grid/source-e3a994d.tar.gz,
SHA-256 5e120630b4bb04b99869e7083c52428be14e262d34365d029a59b4c404758fc6.
The exporter requires its pinned run_paper_curve_completion.jl and existing
canonical replay dependencies. It has passed syntax checking here; canonical
host execution cannot be validated until access/input location is supplied.

Set JULIA_NUM_THREADS, OPENBLAS_NUM_THREADS and FFTW_NUM_THREADS to 1, then:

    julia --startup-file=no --project=SOURCE export_h3_half_canonical_inputs.jl SOURCE DATA CONFIGS canonical-input-request.toml OUTPUT

SOURCE is the canonical source checkout; DATA holds red_1.mat through red_4.mat;
CONFIGS is this request's configs directory; OUTPUT must be a new directory.
The exporter checks all five published hashes before exporting each case.
It performs no receiver solve and stores immutable content-addressed objects,
deduplicating common payload/transmitted/replayed arrays. Clean replay is
cached across SNRs for each capture. Export failure preserves its artifacts;
an incomplete directory cannot pass the consumer gate.

Transfer the entire OUTPUT directory to this Windows machine. Verify offline:

    python verify_h3_half_canonical_inputs.py canonical-input-request.toml OUTPUT --output input-validation.json

The verifier checks exact coverage, request binding, per-case metadata,
configuration/graph, byte order, dimensions and every unique object's SHA-256.
The original request hash is recorded in plan.json. No reference hash is
derived from or replaced by the export.

## Launch gates still required

Only after canonical input verification may the runner's canonical-array
adapter, native/optimized smoke on those inputs, checkpoint readback and
eight-worker reproducibility/resource checks pass. The existing half-rate
worker remains a draft until this input path is validated. Neither the
input verifier nor this staging request starts production or claims that
the campaign is running. Inputs and runtime must be fully local before launch
so subsequent execution does not need internet.

Four input-gate tests passed: each required field is enforced; missing fields
are rejected; corrected hashes are separate; object integrity/path/shape
checks reject corrupt data; all nine prior Windows probes are rejected.
Original smoke evidence remains a numerical diagnostic, not canonical-input
approval. Full initial states must be recomputed from the canonical samples.
