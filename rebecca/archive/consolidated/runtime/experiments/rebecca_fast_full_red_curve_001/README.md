# REBECCA (fast-full) Red campaign

Order of operations:

1. prepare a frozen campaign with `prepare_campaign.jl`;
2. run `run_preflight.jl --campaign ... --out .../preflight`;
3. launch only after `preflight/receipt.toml` reports `launch_eligible = true`;
4. validate and aggregate with the frozen generic Red campaign tools.

`prepare_campaign.jl` defaults to the established H1 protocol.  For H2 or H3,
pass `--hydrophone 2` or `--hydrophone 3`; the campaign attempt ID is then
derived as `REBECCA-FAST-FULL-RED-H2-CURVE-001` or
`REBECCA-FAST-FULL-RED-H3-CURVE-001`.  An explicit matching ID may instead be
supplied with `--campaign-attempt-id`.

The campaign runs only the new candidate.  Existing Standard OFDM+FEC,
Partial FFT+FEC, CORAL, DARIA, and IRIS tables are imported later for plotting;
they are not recomputed or used to select candidate output.

