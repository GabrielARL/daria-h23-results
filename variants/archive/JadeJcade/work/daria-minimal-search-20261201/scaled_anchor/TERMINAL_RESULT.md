# Normalized-anchor candidate: rejected at bit stationarity

Execution 002 fixed only the harness's local-variable scope. Both deterministic
repeats completed 14 outer updates, then stopped during attempt 15's bit block.
Its 50 sweeps left maximum projected KKT residual 1.2468357736e-4 versus the
registered tolerance 1e-8. The partial returned state had 40 payload errors,
syndrome 852, fixed bits valid and CRC invalid. This is not a completed
50-update receiver endpoint and must not be used to rank its BER against the
other truncated candidates.

The last completed consensus had syndrome 886. Channel movement squared was
101.8890 and normalized anchor cost 708.9227. Warmed solver time was
0.549321169 s. Sample/source integrity, deterministic repeats and resource
gates passed, but the primary numerical gate failed. No screen or curve ran.

The repeated finite inner-stationarity blocker motivates a separate transfer
of old DARIA's bounded majorized bit operator. It does not justify increasing
the sweep budget or loosening this candidate's tolerance.
