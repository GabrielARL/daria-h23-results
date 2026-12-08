# Majorized bit-operator candidate: numerical pass, accuracy rejection

On 2026-12-01 both authenticated anchor repeats completed all 50 updates with
the registered surrogate/upper-bound/actual-descent and exact-channel checks.
Each returned 7 payload errors, syndrome 188, valid fixed bits and invalid CRC.
The actual old-DARIA reference has one payload error and syndrome zero.
The final soft-bit integrality RMS was 0.0544138221. The warmed solve took
0.942844689 seconds; outer allocation was 53,157,936 bytes. Source, samples,
deterministic-repeat and resource checks passed.

This replaces the repeated finite cyclic-KKT blocker with a bounded valid
operator, but does not meet the decoding gate. Close this candidate with no
additional iterations, operator damping, coefficient sweep, screen or full
campaign. The numerical certificate is not a binary-codeword certificate.

At update 50 the physical, normalized anchor, binary-attraction and expected
variance costs were 1068.6177971, 774.1651010, 102.6676899 and 163.2452381.
The separate frozen-dual consensus cost was 9009.1993521. No descent claim
applies across dual updates. Post-output diagnostics will distinguish wrong
word ranking, residual concentration and missing channel coupling before a
successor is registered; truth is not supplied to the receiver.

Artifacts:
`/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-ls-ev-scaled-anchor-major-red-h1-001/execution-001/anchor/`.
Case receipt SHA-256:
`3c3d33673e3a80085079c7ac1e91108311d25a6f2438e2de85312f371e827b02`.
