# Matched paper-DARIA speed comparison

This experiment compares S1, S2, S5/SPEED-01 and S6/SPEED-02 with the paper-DARIA objective fixed. The target is the majority archived configuration: N=1024, rate 1/4, with the original 10,200-bit LDPC code and each of the 2.5%, 5% and 15% pilot ratios. It does not compare different objective functions.

## Registered workload

- All 12 recorded channels: Red1–4 × H1–3.
- Three cases per channel, one per pilot ratio: 36 cases total, frame 1.
- SNR 0, 18 and 30 dB assigned cyclically across pilots and channels. Each channel sees all three SNRs; each pilot/SNR pair has four channels.
- Exactly 50 ADMM updates for every variant, with CRC early termination disabled.
- One Julia thread, one BLAS thread and one FFTW thread. The existing N2048 campaign stays active on this host.
- One untimed warm-up per variant per case, then four measured repetitions. A four-treatment Williams order balances position and predecessor effects. The starting row rotates across cases.
- Cases are grouped by pilot ratio so only one immutable receiver configuration is retained. The controller pins a 1600M Julia heap hint, 2400 MiB soft worker recycling threshold and 2800 MiB hard limit.

This is a representative fixed-budget speed benchmark, not a full BER curve or a measurement of native early-exit latency. Its 576 measured decodes are repeated timings of 36 distinct inputs. BER is scored once per distinct case, never multiplied by timing repetitions.

## Boundaries and validity

The primary timing measures **isolated warm decode latency**: the common post-acquisition per-frame frontend, fresh mutable solver workspaces, and decoding. Authenticated waveform reconstruction, source/module loading, immutable topology preparation, and equivalence checks are excluded. Solver time, frontend time, allocation bytes and GC time are recorded separately.

Every warm-up and measured trial starts with full GC and Linux allocator trimming **outside the timer**. Their time is recorded separately. Natural GC inside timed work remains included. This prevents untimed waveform reconstruction and state validation from leaving accumulated garbage for a later variant to collect. The result is not sustained campaign throughput: callers that force collection between real decodes would also pay the separately recorded reset time. Each row records live heap, JIT bytes, RSS, GC pauses, full sweeps, and heap-limit-triggered sweeps.

Input hashing between the frontend and decoder timers still allocates; a decoder collection can reclaim that current trial's validation garbage. Only the S1 reference state is deliberately retained between trials.

Every reconstructed waveform is checked against the original campaign identity hashes. Decoder inputs are hashed before and after each call. S1 is the per-case reference. Returned words, payloads, syndrome, update counts, C/b/x, parity q/z/dual, available hard-word history and objective/update traces must agree. Floating-point comparisons use elementwise rtol=1e-10 and atol=1e-12; bitwise equality is reported separately. Invalid or incomplete solves cannot qualify through agreement with another failed solve. CRC failure is a BER outcome and is retained if implementations agree and complete their numerical budget.

S1/S2 use the frozen bisection parity kernel. S5/S6 use the exact archived S4 active-set parity kernel in an isolated module stack. Immutable geometry reuse is enabled equally for all variants. Manifests pin the source closure; no global parity-method replacement is used.

The current S6 includes a [native workspace ownership repair](validation/S6_NATIVE_MEMORY.md)
for the installed Julia sparse-solver path. The same CHOLMOD solve operation,
equations, and update order are retained. Archival, maintained-helper, and
effective-source hashes are recorded separately. Reports label this revision
`S6 / SPEED-02 (workspace ownership fix)`; timings from the earlier leaking
implementation are diagnostic and are not mixed into its ranking.

Run006 measured the archived S1/S2 implementations with immutable geometry
reuse. Run007 repeats the same 36 inputs, fixed cost, update budget, balanced
orders and timing boundary with the newer S1/S2 Julia workspace implementations.
S5 and the repaired S6 remain in the comparison. Each report identifies the
implementation revision and its complete source hashes; timings from separate
runs are not pooled to decide the winner.

Run007 executes from a local copy of its committed source files and prepared
source cache. Its controller verifies that the registered workload and runtime
settings match run006 before launch. Changes to the main checkout cannot alter
the running comparison. The completion publisher runs separately and includes
the measured ranking, validation counts and scope in its commit message.

## Ranking

The analysis first takes each variant's median of four repetitions per case. It compares paired geometric time ratios, resampling the 12 channel blocks with all three pilot cases kept together. Fixed-seed bootstrap confidence intervals account for multiple pairwise comparisons. A unique winner is reported only after all 36 cases pass validation and it separates from every rival; otherwise the report says that no unique winner is established. Concurrent host load limits absolute-time interpretation even with balanced order.

## Offline execution and recovery

From the repository in the installed WSL environment:

```sh
python3 experiments/receiver-compatibility-n1024/prepare_sources.py --check
python3 experiments/receiver-compatibility-n1024/run_speed_comparison.py \
  --output /opt/daria-speed-n1024-s1-s2-s5-s6-001
```

All sources, raw captures, reference indices, Julia packages and the frozen runtime must already be installed locally. `JULIA_PKG_OFFLINE=true` is set by the launcher. Neither the worker nor controller performs network operations; Git publication is separate from computation.

The controller pins a plan, writes a heartbeat and worker logs, and restarts bounded memory-recycling workers. Each decode is saved atomically; complete cases are skipped on resume. An interrupted case restarts its balanced timing sequence. Source changes invalidate resume rather than mixing implementations in one run. Large raw capture arrays are released between cases; previous pilot configurations are released when the pilot changes. Original reference indexes are authenticated in full, then compacted to the registered case identifiers. The controller leaves the separate N2048 campaign untouched.

```sh
python3 experiments/receiver-compatibility-n1024/speed_analysis.py \
  --input /opt/daria-speed-n1024-s1-s2-s5-s6-001
```

This writes `summary.json` and `REPORT.md`. A partial report can show coverage and descriptive timings, but cannot declare a winner.
