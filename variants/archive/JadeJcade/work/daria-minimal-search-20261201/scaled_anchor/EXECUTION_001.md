# Normalized-anchor execution 001: harness output boundary failure

The receiver solve returned, but the newly added protocol audit attempted to
read `config` outside the `try` scope in which it had first been assigned.
Julia raised `UndefVarError: config` before durable output or truth scoring.
No authenticated candidate performance result is available from this launch.

The repair declares `config` in the surrounding function before entering the
try/finally block. It changes no receiver equation, update, coefficient,
tolerance, budget or sample. Original snapshot and failure logs are retained;
execution 002 uses a separate snapshot and output directory.
