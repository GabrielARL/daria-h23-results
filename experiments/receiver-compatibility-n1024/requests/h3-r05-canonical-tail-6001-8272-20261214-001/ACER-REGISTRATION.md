# IRIS H3 tail registration

This source admits only the independent canonical delivery for cases 6001–8272
(2,272 cases), N=1024, rate 1/2. It leaves the completed 1–6000 execution and
its frozen source unchanged. The five physical arrays are loaded losslessly
and checked against the delivered request; corrected waveforms are recomputed
locally and have no independent corrected-waveform hash in this delivery.

The receiver, native controller, legacy likelihood, strict stopping and maximum
four BP calls of eight iterations are unchanged. Start with one worker and one
numerical thread. The Windows entry point eagerly admits the bundle at top level
for Julia 1.12.6 and requires an externally frozen startup manifest with exact
file digests and the committed source revision.

Before execution, the source passed 37 Python controller tests (one POSIX-only
test skipped), 74 native Julia campaign checks, six Windows startup checks and
40 bundle checks. The independent offline verifier checked all 2,272 cases,
5,015 objects and 4,858 finite complex objects. These source/input tests do not
constitute receiver preflight or production launch evidence.

Use a fresh output with --case-start 6001 --case-end 8272. Pass the two-case
full raw/BP equality and lossless-state preflight, then resume that output with
--max-new-cases 0 so the preflight cases are reused. Preserve failed attempts.
Require 10 GiB free plus measured remaining state storage with 50% margin.
The native campaign also gates p15 when it reaches case 6017.

Cases 8273–9024 remain pending: the independent p15/Red4 reference records are
missing, and the user confirmed no archive is known. Do not synthesize them or
report the 8,272-case prefix as a complete 9,024-case population.
