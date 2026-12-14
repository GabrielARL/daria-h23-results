# H2 offline receiver sequence queued

The user requested DARIA followed automatically by IRIS, including operation
without internet. Both jobs use N=2048, rate 1/2 and the same registered H2 input
bytes for all 9,024 cases. This commit registers the queue before production.

The source checkout and exact commit are frozen in queue.json. The launch
sequence first requires four real low/high-SNR cases per receiver to pass full
native/optimized equality and lossless XZ readback, alongside all geometry and
input-admission tests. It then starts DARIA and starts IRIS only after DARIA's
9,024-case interval is complete. It uses one worker/thread, retains full states
and case receipts before scoring, and writes local BER/SNR CSV summaries.

No Git, network request, dependency download or chat action is required between
receivers. Python and Julia are already installed; source caches and inputs are
local. Numerical failures are preserved without automatic retry. The controller
pauses at its measured storage limit while keeping at least 10 GiB free.

A separate observed launch receipt will follow. The earlier failed setup attempts
and successful gzip preflight are retained locally. No cost, likelihood, stopping
rule, precision or update schedule changed. XZ tests recovered the complete
original serialization bytes exactly.
