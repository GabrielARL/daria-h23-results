# R2-PHYSICAL-GAUSSIAN-SP-001

This card registers the implemented speed-oriented Route-2 experiment before
its measured anchor is run. The attempt ID is an internal identifier, not a
proposed reader-visible receiver name. The calculation is not REBECCA, exact
REBECCA, REBECCA A2, or RED-SP.

```text
attempt ID: R2-PHYSICAL-GAUSSIAN-SP-001
mechanism fingerprint: persistent coded-bit LLR messages on the conditioned LDPC graph; exact sum-product parity-check updates; one shared 12-dimensional proper-complex Gaussian channel approximation with a full covariance matrix; a four-delay by three-Doppler physical basis built directly for the archived OFDM observation geometry; one block expected-likelihood update of the Gaussian natural parameters from soft QPSK means and variances; covariance-aware conditional-Gaussian channel-to-bit LLRs; one persistent Tanner-graph sum-product sweep per joint sweep; no per-observation Gaussian sites, local QPSK enumeration, recipient-excluding channel cavity, deterministic channel-gradient step, CCCP, D-root update, parity-polytope projection, external decoder entry point, decoder derivative, list, oracle, or fallback word
protocol fingerprint: mathematical and implementation preflight followed by exactly one authenticated p05-snr10-red1-h1-f36 diagnostic; candidate and frozen A2 process the same archived corrected waveform, receiver configuration, graph, fixed coordinates, and payload length; one Julia process and one logical CPU; six alternating paired repetitions after one full receiver warm-up per arm; payload truth remains serialized until all twelve measured outputs, traces, states, and raw timing records are durable
closest retained attempt: R2-PERSIST-SP-001 and R3-REBECCA-RED-SP-EQUIVALENCE-AUDIT-001; R1-PILOT-PREDICTIVE-001; CTRL-OFDM-BP-ICI-001-A1; RQ3-GBPE-1111-JOINT-C-RED-003; R3-REBECCA-DROOT-SINGLE-SWEEP-APPROX-001; JunaV2 joint_solver at b00b95e3
only causal difference: replace the deterministic fitted banded response, or a fixed diagonal uncertainty correction, by one code-informed full-covariance Gaussian approximation over twelve shared physical channel coefficients; use that covariance in the conditional channel LLRs supplied to the persistent coded-bit sum-product loop
blocking observation addressed: the retained point-channel receivers do not propagate channel-estimation uncertainty through their physical-to-bit update, while R1-PILOT-PREDICTIVE-001 inserted only a fixed diagonal pilot-interpolation variance and failed its payload and strict-success gates; the shared 12-dimensional basis makes a dynamically updated full covariance matrix small enough to test without materializing the full OFDM ICI matrix
predicted diagnostic change: one dense 12 by 12 natural-parameter solve replaces per-entry banded channel descent, and the conditional channel LLR includes channel as well as QPSK uncertainty; fewer channel parameters do not imply lower end-to-end time because every active observation contributes a dense 12 by 12 moment, so complete decode time and allocation are measured rather than inferred
anchor case and paired baseline: n1024-p05, Red 1, hydrophone 1, frame 36, specified SNR 10 dB, 2,024 payload bits; paired against a fresh same-process execution of frozen R3-REBECCA-DROOT-SINGLE-SWEEP-APPROX-001 from the A2 campaign package
iteration and runtime budgets: at most 80 complete joint sweeps; at least two sweeps before certified early exit; coded-message damping 1.0; channel natural-parameter damping 1.0; LLR clip plus or minus 50; initial channel mean zero and covariance 10 I; initial precision jitter 1e-10; 120-second hard limit per call; six measured calls per arm in alternating order
correctness, parity, and consistency gates: known-h=1 reduction test; exact soft-QPSK first and second moments against enumeration; dense-reference Gaussian natural update; finite normalized messages; Hermitian positive-definite full channel covariance; deterministic basis identity; fresh message initialization once per call and no reset within the call; exact payload, zero syndrome, valid fixed coordinates, and valid CRC on every measured call; zero external decoder, normalized-min-sum, decoder-derivative, point-channel-gradient, CCCP, D-root, list, truth-selection, and fallback calls
stop rule after failure: preserve the first terminal artifact and stop; do not run another frame, SNR, pilot fraction, capture, hydrophone, delay grid, Doppler grid, prior variance, damping value, iteration budget, or covariance approximation under this attempt ID; a correct but slow result is reported as such and does not authorize a curve or automatic tuning
```

## Scientific question

Can a small shared physical channel state carry full channel uncertainty inside
a persistent coded-bit sum-product loop at useful decoding time on the exact
REBECCA A2 anchor?

The registered hypothesis is one mechanism package. A fixed twelve-variable
delay--Doppler basis makes one full covariance matrix tractable; the same
matrix then changes the physical likelihood supplied to the coded-bit loop.
This experiment does not separate basis restriction from uncertainty
propagation. A point estimate on the same basis, a diagonal covariance matrix,
or another basis grid is a different attempt.

## Anti-duplication decision

The inspected source, Git refs, worktrees, and retained result packets contain
no implementation with this exact information representation and update.
The closest mechanisms set the following boundaries.

- `R2-PERSIST-SP-001` and RED-SP retain directed coded-bit messages but update
  a deterministic three-diagonal response by an analytical channel step.
  Keeping only the mean of the new Gaussian approximation would return to the
  point-channel family rather than implement this attempt.
- `R1-PILOT-PREDICTIVE-001` added a fixed diagonal channel-error variance to
  the conditional-LLR denominator. It improved its registered low-SNR channel
  log-loss but worsened total payload errors and strict successes and
  introduced an 8-dB regression. This attempt is different because every
  joint sweep recomputes a full covariance matrix from the received samples
  and the current coded-bit probabilities.
- IRIS-BP fits a deterministic centre and two adjacent response diagonals
  from decoder information. It does not maintain a channel distribution.
- `RQ3-GBPE-1111-JOINT-C-RED-003` carries check-local natural parameters and
  multipliers but conditionally solves a deterministic banded channel block.
  Its measured Red anchor was parity-invalid and closed that unchanged
  mechanism.
- REBECCA A2 retains one marginal multiplier per conditioned Tanner edge and
  one deterministic banded response. It performs a D-root sweep followed by
  an analytical channel step. The new receiver uses neither operation.
- JunaV2 commit `b00b95e3` enumerates a tiny coded distribution jointly with
  a point channel. Its retained description explicitly excludes a joint
  posterior distribution over the channel and codeword.

The proposal is therefore a new information representation inside Route 2,
not a new canonical route. It combines a Gaussian expected-likelihood channel
update with sum-product decoding. It is not per-observation expectation
propagation and is not exact sum-product on the enlarged continuous loopy
factor graph.

## Frozen physical basis

The one shared channel vector is

\[
 \bm h=\{h_{\ell,q}:\ell=1,\ldots,4,\ q=1,\ldots,3\}
 \in\mathbb C^{12}.
\]

The delay and Doppler grids are frozen as

```text
delays_samples = [0.0, 2.5, 7.0, 10.0]
dopplers_bins  = [-0.5, 0.0, 0.5]
```

One complex coefficient is assigned to each delay--Doppler pair. The same
twelve coefficients apply to every active carrier and every OFDM symbol in
the frame. The implementation uses the closed-form full-FFT Dirichlet kernel
that is algebraically equivalent to the retained
`FixedPathChannel.partial_fft_atom` operator. The sampled retained operator
remains the fallback for more than one partial-FFT branch. The implementation
does not materialize an `Nfft` by `Nfft` ICI matrix.

The FFT size, cyclic-prefix length, active and null carriers, number of OFDM
symbols, QPSK mapping, code graph, pilot/fixed coordinates, acquisition
correction, and per-symbol normalization come from the archived A2
configuration and evidence. This card does not replace the archived cyclic
prefix or any other frame setting with a hand-written value. The current
full-FFT observation uses one partial-FFT part and branch one, as required by
the materialized joint-CZ problem. Each basis row absorbs the archived
per-symbol observation scale.

The prior is frozen as

\[
 q_0(\bm h)=\mathcal{CN}(\bm h;\bm 0,10\bm I_{12}).
\]

The existing pilot-screened residual-frequency selection runs before the
joint calculation. No fitted banded `C0` coefficient is used as the new
channel mean, and there is no centre-only or point-channel fallback.

This twelve-variable model is deliberately restricted. It is neither the
full ICI matrix nor guaranteed to reproduce the independently fitted banded
response. Model mismatch is retained as part of the result and cannot be
removed by changing the grid after inspecting the anchor.

## Frozen Gaussian block update

For observation `n`, the physical basis and the QPSK symbols define a random
design vector `a_n`. The coded-bit cavity LLRs are the current a-posteriori
LLRs with the previous channel LLR removed. Independent QPSK means and
variances from those cavity LLRs give

\[
 \overline{\bm a}_n=\mathbb E[\bm a_n],\qquad
 \bm S_n=\mathbb E[\overline{\bm a}_n^{\vphantom T}
                              \bm a_n^T].
\]

The code evaluates these moments directly from each symbol mean and variance;
it does not enumerate the local QPSK assignments. One block update constructs

\[
 \bm\Lambda_\star
 =\bm\Lambda_0+\sum_n\frac{\bm S_n}{\sigma_n^2},
 \qquad
 \bm\eta_\star
 =\bm\eta_0+\sum_n
    \frac{\overline{\mathbb E[\bm a_n]}\,y_n}{\sigma_n^2}.
\]

Natural-parameter damping is frozen to one, so the committed values are
`Lambda_star` and `eta_star`. The code symmetrizes the precision matrix and
uses a dense Hermitian Cholesky factorization to form

\[
 \bm\Sigma=\bm\Lambda^{-1},\qquad
 \bm\mu=\bm\Sigma\bm\eta.
\]

The initial diagonal precision jitter is `1e-10`. If Cholesky fails, the code
may increase that jitter by a factor of ten for at most eight attempts. The
used value is retained in the trace. Exhausting those attempts is a numerical
failure, not permission to change the prior or basis.

There is one global block update per joint sweep. There are no stored
per-observation channel sites, no observation-specific channel cavities, and
no recipient-excluding Gaussian site subtraction.

## Frozen covariance-aware channel LLR

For each observation and each coded bit touching that observation, the target
bit is forced once to zero and once to one. The other QPSK coordinates retain
their independent soft means and variances. For forced value `b`, the code
forms a conditional design mean and second moment, then evaluates

\[
 \widehat y_{n,b}=\overline{\bm a}_{n,b}^{,T}\bm\mu,
\]

\[
 V_{n,b}=\sigma_n^2+
 \mathbb E_{q(\bm h)}\mathbb E[|\bm a_{n,b}^{T}\bm h|^2]
 -|\widehat y_{n,b}|^2,
\]

\[
 \ell_{n,b}=-\log V_{n,b}
 -\frac{|y_n-\widehat y_{n,b}|^2}{V_{n,b}}.
\]

The observation contribution is `ell_n,0 - ell_n,1`; contributions from all
touching observations are summed and clipped to `[-50,50]`. This is a
conditional Gaussian approximation using both the channel covariance and the
soft QPSK variance. It is not an exact local enumeration and does not remove
observation `n` from the channel block before evaluating its LLR.

## Frozen coded-bit update and schedule

After the channel LLR vector is refreshed, the persistent coded-bit messages
are rebased with retention one. Each parity-check factor then sends the exact
sum-product message

\[
 R_{c\to i}=2\operatorname{atanh}\!\left[
 \prod_{j\in\partial c\setminus i}
 \tanh(Q_{j\to c}/2)\right],
\]

using the retained signed, zero-safe implementation. Message damping and the
factor-counting weight are both one. Fixed coordinates remain clamped.

One complete joint sweep is therefore:

1. remove the previous channel LLR from each coded-bit a-posteriori LLR;
2. update the one full-covariance Gaussian channel approximation from all
   active observations and current soft QPSK moments;
3. form the covariance-aware conditional channel LLRs;
4. rebase the persistent coded-bit messages; and
5. perform exactly one Tanner-graph sum-product sweep and test the hard
   certificate.

The message state is initialized once per receiver call, retained across
sweeps, and discarded between calls. Certified early exit is disabled for the
first sweep. From sweep two onward, the receiver may exit only when the hard
word has zero LDPC syndrome, all fixed coordinates are valid, and the frame
CRC is valid. Otherwise it stops after 80 sweeps or at the 120-second call
limit. Payload errors, runtime, comparison with A2, and channel values are not
receiver stopping conditions.

## Preflight tests

These are implementation checks, not receiver-performance evidence. They must
pass before the paired anchor starts.

- The 12-column basis has the frozen delays and Dopplers, the archived carrier
  and symbol geometry, finite atoms, and a deterministic SHA-256 identity.
- Soft-QPSK design means and full second moments agree with independent
  enumeration on small fixed, partly fixed, and all-unknown fixtures.
- The block precision, information vector, mean, and covariance agree with an
  independently assembled dense reference.
- Every returned covariance is Hermitian and positive definite, and a fixture
  with coupled basis columns retains nonzero off-diagonal covariance.
- In the known unit-channel limit `h=1`, zero ICI, and zero channel
  uncertainty, the conditional QPSK LLR and the resulting clipped sum-product
  trajectory agree with the repository's native clipped sum-product path.
- Repeating one deterministic fixture returns the same hard word, posterior
  LLRs, channel mean, covariance, sweep count, and audit counters.
- External decoder, normalized-min-sum, point-channel-gradient, CCCP, D-root,
  decoder-derivative, list, truth-selection, and fallback counters remain
  zero.

There is no separate generated full-frame authorization stage. The frozen
runner proceeds from these preflight checks directly to the one registered Red
anchor and may not substitute a generated success for a failed measured call.

## One authenticated Red anchor

The only measured case is

```text
configuration = n1024-p05
capture = Red 1
hydrophone = 1
frame = 36
specified SNR = 10 dB
payload bits = 2,024
candidate sweep ceiling = 80
A2 outer-update ceiling = 80
```

The runner reads the immutable A2 evidence files `config.toml`,
`input_identity.toml`, `inputs/acquired_samples.bin`, and
`truth/transmitted_bits.bin`. It verifies the registered configuration,
graph, corrected-waveform, and payload hashes. Candidate and baseline process
the same acquired waveform and archived receiver configuration. The live
shared runtime source must be byte-identical to the frozen A2 runtime before
either receiver is loaded.

The candidate source closure, frozen A2 source closure, and evidence files are
hashed and copied into the result directory before execution. Any source or
evidence change before completion changes the terminal status to
`source_changed`.

### Paired A2 timing protocol

- Julia `1.12.6`, one Julia thread, one BLAS thread, one FFTW thread, and one
  OpenMP thread are mandatory. The process must be pinned to exactly one
  logical CPU. Concurrent scientific work is disclosed in the manifest.
- Each arm receives one complete untimed warm-up on the archived case. Warm-up
  receiver state is discarded and cannot enter a measured call.
- Exactly six measured pairs are run in one Julia process. Odd pairs execute
  `A2,candidate`; even pairs execute `candidate,A2`. This gives six calls per
  arm and balances first position three to three.
- Full garbage collection runs before every arm call, as implemented by the
  frozen runner. A call is never removed because it is slow.
- Every call starts with fresh receiver and message state and reads the same
  immutable acquired waveform. The waveform is checked after every call for
  mutation.
- `end_to_end_seconds` is measured around the complete decoder entry point. It
  includes per-frame acquisition, problem and basis construction, message
  initialization, joint sweeps, certification, and payload reconstruction.
  Source loading, source archiving, evidence loading, hashing, validation, and
  truth scoring lie outside this field.
- `solve_seconds`, allocated bytes, garbage-collection time, compilation time,
  accepted updates, sweep counts, Gaussian updates, conditional-LLR
  evaluations, basis identity, trace, payload, and complete candidate channel
  state are also retained.
- Each call has a 120-second hard limit. A timeout or exception is a retained
  failure and is not replaced by another call.

The payload truth is first deserialized after all twelve measured payloads,
traces, candidate states, and raw timing records are durable. No receiver may
read it or use a payload error count to choose a state, output, or stopping
time.

## Registered anchor gates

The terminal correctness gate passes only if all conditions hold.

1. Every candidate and A2 call returns a usable finite output with zero
   syndrome, valid fixed coordinates, and valid CRC.
2. After the truth firewall opens, every call has zero payload errors.
3. The six payload hashes from each arm are identical within that arm.
4. The candidate reports exactly twelve channel parameters, one Gaussian
   update per completed sum-product sweep, a full finite covariance matrix,
   one message-state initialization, zero message-state resets, and the frozen
   delay and Doppler counts.
5. All forbidden-operation and external-decoder audit counters are zero.

The runner records, but does not use as a correctness gate,

```text
candidate median end-to-end time < 2 seconds per frame
candidate median end-to-end time / 2.024 < 1 second per 1,000 payload bits
paired A2 time divided by candidate time for every pair
number of pairs in which the candidate is faster
```

A correct but slow result remains a valid timing result and does not become a
failed decode. Conversely, a fast result cannot pass when any correctness or
integrity gate fails. The runner always records
`campaign_launch_authorized=false`.

## Complexity and state accounting

The receiver stores one 12-element complex mean, one full `12 by 12` complex
covariance matrix, its precision and information vector, and the persistent
Tanner-edge LLRs. It does not store one Gaussian matrix per observation.

For `N_y` active observations and `p=12`, the channel block forms dense
second moments with work proportional to `N_y p^2`, followed by one dense
`p by p` Cholesky factorization. The physical-to-bit pass evaluates two
conditional Gaussian likelihoods for every touched observation--bit pair.
The code pass is linear in the Tanner-edge count. These counts, allocation,
and end-to-end time must be reported; the small parameter count alone is not a
speed claim.

## Stop rule

The first terminal anchor result is retained. A preflight, source-integrity,
input-identity, numerical, certificate, payload, or repeatability failure
closes this exact mechanism. Do not respond by changing the delays, Dopplers,
prior variance, precision jitter, damping, clipping, sweep ceiling, residual-
frequency selection, graph, or registered case under the same attempt ID.

A correct but slow result also stops this attempt after its timing is reported.
It authorizes neither another timing case nor adjacent optimization. Any
mechanism repair, speed optimization, ablation, Red transfer, or BER-to-SNR
curve requires a new card that names this result and its blocking diagnostic.

## Claim boundaries

- `R2-PHYSICAL-GAUSSIAN-SP-001` is an internal attempt ID. It introduces no
  approved reader-visible acronym or receiver name.
- The receiver is an approximate Route-2 joint loop. It is not exact REBECCA,
  REBECCA A2, RED-SP, ordinary exact sum-product over the continuous graph,
  expectation propagation with recipient-excluding sites, or guaranteed
  descent of a Bethe free energy.
- `Full covariance` means the covariance matrix of the twelve shared channel
  coefficients. It does not mean a posterior distribution over all entries of
  the full OFDM ICI matrix.
- The block channel update uses independent soft QPSK means and variances and
  reuses the resulting global channel approximation in the conditional LLRs.
  It is not an exact marginalization of the joint posterior.
- The frozen delays and Dopplers restrict the physical model. A decoding or
  timing result does not establish that this is the true Red channel or the
  best basis.
- One disclosed, already-easy Red anchor establishes only its recorded
  correctness and timing. It is not BER, decoding-threshold, population-speed,
  cross-frame, cross-SNR, cross-capture, or cross-hydrophone evidence.
- Timing under disclosed concurrent load remains a measurement of that run,
  not an uncontended hardware limit.
- No terminal BP call, normalized-min-sum call, list, CRC selector,
  truth-aware choice, or fallback may be hidden behind the returned word.

## Terminal artifacts

The result must retain the run-owned candidate and A2 source archives, evidence
archive, source and evidence hashes, environment, command, CPU affinity,
contention disclosure, warm-up records, all twelve raw and validated
measurement records, traces, payloads, candidate channel states, scoring
table, CSV table, summary, manifest, and atomic completion record. The first
failure is preserved; no result directory is overwritten.

Terminology for basis expansion model, Doppler frequencies, sum-product
algorithm, belief propagation, factor graph, variable node, check node,
Gaussian message, covariance matrix, proper complex Gaussian, extrinsic
information, and joint channel estimation and decoding was checked against
corpus manifest
`255f4aece68bd073d16381e9832403ca826ac536d91e5984516e2e4478ac5b6f`.
Four corpus PDFs were unavailable to text search.
