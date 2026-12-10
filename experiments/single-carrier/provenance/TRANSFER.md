# Requested single-carrier transfer, 2026-12-10

The user explicitly requested DARIA and REBECCA (fast-full) with their current
mechanisms, replacing OFDM by single-carrier joint channel estimation and
decoding, in `/home/gabiel/Documents/GitHub/single carrier`.

The retained attempt ledger was consulted. Its closest mechanisms are DARIA
`R3-PARITY-ADMM-TEMPORAL-SPEED-S2-001` and Rebecca `FIX-FAST-FULLC-01`.
Searches of the relevant Git refs/history, worktree names, retained experiment
cards and run-directory names found no retained single-carrier counterpart.
This task transfers the user-selected mechanisms to a different waveform. It
does not reopen their solver families for tuning or create a new inference
route. Only local unit checks and single-frame smoke checks are performed.

## Mechanism identities

DARIA retains shared soft bits, all retained complex channel coefficients,
one replica and scaled dual per Tanner edge, the robust expected QPSK
observation term, pilot anchor, correction smoothness and temporal innovation
term. Every update is the original SPEED-S2 majorized Jacobi bit block, coupled
weighted sparse channel solve, exact check-local projection and dual update.
The state is initialized once and kept. Binary decisions undergo syndrome,
known-bit and CRC tests after completed updates. The adapter uses the evaluated
50-update robust profile; the general retained solver API defaults to 200.

Rebecca retains all valid channel coefficients, one directed message in each
direction on every Tanner edge, robust channel terms, two exact weighted
channel solves, three plus three normalized min-sum iterations at most,
one code-extrinsic refit and one replacement of channel likelihoods with
retained check messages. Unknown bits start at one half. Its code feedback
uses the original posterior-minus-channel arithmetic and ±50 saturation;
channel/check messages use the original ±20 saturation. CRC early exits save
message iterations, while the second channel solve remains mandatory.

## Protocol identities and changes

The default `frame_sparse` graph dimensions, degree, seed, CRC and count of
known bits are copied from the retained `n1024-p05.toml` profile. The graph is
reconstructed with the unchanged current builder and checked against that
reference configuration. There are 7,650 checks and 43,350 Tanner edges.

The sample model changes to causal linear time-domain convolution. A full
time-varying FIR array replaces the banded frequency-domain channel array.
Each block carries a known prefix formed from the same known code bits, then
data, then L-1 zeros. Observations include the guard's channel tail. Training
LS, scaling and LS covariance replace OFDM pilot-channel interpolation and
FFT-dependent noise scaling. Smoothness acts along time rather than frequency.
At least two blocks are required by the retained coupled temporal solver;
the default frame retains five blocks.
The root module supplies generic sparse maps to unchanged kernels; unused
OFDM functions remain in the vendored package for source identity only.

Both candidates process exactly the same simulated payload, transmitted
symbols, channel, noise and received samples within a comparison. No waveform,
graph, decoding parameter or stopping rule is tuned after inspecting output.
Truth enters only simulation and reported error/MSE calculations, after
decoding. Numerical validity, code membership, CRC acceptance and payload
recovery are separate fields.

## Validation gates

- Direct convolution, initial/tail boundaries and both complex adjoints must
  agree with independently constructed reference calculations.
- Native bit gradients, LLRs and channel normal equations must agree with
  independent time-domain formulas; channel solve tolerance remains 1e-10.
- Original source hashes, code coordinates, graph identity and CRC convention
  must agree with the copied reference artifacts.
- DARIA must retain its parity state and pass its per-update numerical checks.
- Rebecca must initialize messages once, perform exactly two channel solves,
  retain check messages across one likelihood replacement, and perform no
  DARIA parity/bit updates or external decoder call.
- Noiseless full-size recovery and one fixed noisy synthetic smoke are checked.
  No BER waterfall or receiver performance claim is authorized by these tests.

## Allocation maintenance

The subsequent user request explicitly authorizes Julia allocation
optimization. This changes storage and type inference, retaining the mechanism
and protocol identities above. Original vendored files and the pre-optimization
adapter are retained. Package-owned problem types select specialized methods;
the raw problem still selects the original reference methods.

The fixed parity plan is prepared once with the frame. Mutable solver state
and scratch belong to each decode. Sparse triplet order, duplicate reduction,
factorization, numerical tolerances, CRC, update schedules and stopping rules
are unchanged. Regression and benchmark checks require bitwise equality of
decisions, channels, likelihoods, messages, objective traces and work counters.

## Algorithmic speed maintenance

The subsequent speed request keeps these same receiver mechanisms. The
implementation constructs the fixed causal channel CSC graph directly,
caches the bit-quadratic structure after its first use, and fuses repeated
observation-moment calculations. Numeric contributions retain their original
order, numerical zero entries are compacted in the native order, and the
existing AMD factorization is retained. Unsupported geometry uses the generic
builder. Iteration budgets, likelihoods, constraints, robust weights,
tolerances, acceptance and stopping remain unchanged.

The immediately preceding allocation-optimized source is retained in
`baseline_before_speed/src/`; its relative vendor link refers to the same
hash-verified original kernels. `scripts/benchmark_speed.jl` compares this
snapshot and the current implementation in one process with identical input
samples, fresh solver states and alternating order.

## Decode speed maintenance

The next user request authorizes a further implementation speed pass with the
same model, update budgets, initialization, stopping and acceptance rules.
Each decode now owns the retained CHOLMOD matrix conversion as well as its
factor and scratch. Numerical refills preserve the original contributions,
factor ordering and counters. Validated causal geometry permits direct first
assignment of observation cliques; unsupported geometry retains the generic
assembly.

DARIA shares the objective and surrogate moments at each bit state, and
recomputes only the consensus term after the parity/dual update. Rebecca uses
the existing prepared flat parity incidence for persistent normalized-min-sum
messages. Its sample products are reused inside the likelihood calculation
without changing reduction order. Every trace field remains available.

The preceding source is retained in `baseline_before_decode_speed/src/`.
`scripts/benchmark_decode_speed.jl` compares it against the current source in
one process using identical samples, fresh decodes and alternating order.
The accompanying report distinguishes these timings from the earlier speed
and allocation stages.
