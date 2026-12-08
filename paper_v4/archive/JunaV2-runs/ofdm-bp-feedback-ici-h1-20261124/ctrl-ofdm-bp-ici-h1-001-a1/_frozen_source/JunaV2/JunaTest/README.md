# JunaTest

`JunaTest` is the independent behavioral test package for the sibling
`JunaCore` source tree. The registered catalog contains tests that use
generated inputs; it deliberately excludes measured replay data, sweep
outputs, paper builds, figures, and network downloads.

The suites cover the public receiver path: Standard OFDM+FEC, Partial FFT+FEC,
joint CZ, Receiver 7 and joint CWZ. joint CZ uses joint gradient
response and coded-bit estimation with belief-propagation feedback. Receiver 7
uses anchored Partial FFT with pilot-variance likelihoods. These receivers require QPSK.
joint CWZ also estimates partial-FFT segment phases by joint gradient descent.
Shared checks cover LDPC construction, framing, carrier mapping, the receive
front end, belief propagation, and fixed and synthetic channels. They verify
the same transmitted waveform, clean payload-exact roundtrips, receiver
dispatch on a time-varying channel, and a multipath/Doppler/noise waterfall.

The before-encoding-pilots suite checks exact known-bit budgets, complete QPSK
pilot pairs and all coded bits through the carrier permutation. It also checks
inverse soft-metric mapping and clean shared frames at the requested FFT sizes
with rate1/2 LDPC.

The frame-wide-ldpc suite verifies one global codeword across all OFDM
symbols, complete pilot and data mapping, cross-symbol parity constraints,
exact frame duration and zero padding, short-payload handling, and rejection
of oversized or truncated frames. It checks the public receivers on clean
frames and distinct complex channel responses per symbol. The production geometry
check covers six N=1024, CP=512 symbols in one second without a preamble,
LDPC rate1/4, and known pilot tones occupying 20% of each symbol. Optional
preamble acquisition is covered separately by a compact synthetic fixture.

The frame-reference-options suite checks explicit symbol counts, separate outer
pilots, contiguous global codeword mapping, sparse message-column degrees, and
CRC-16 diagnostics. Deterministic graph, message and codeword hashes were
established independently from retained Juna source at `bed84b3`; they do not
establish identity with the historical paper executable. Sparse graph and
codeword hashes are pinned separately for the CI Julia 1.10 family (verified
on 1.10.11) and exactly 1.12.6, because seeded integer sampling differs between
those runtimes. Other runtime versions report an unavailable fixture and skip
only those three hash pins; all behavioral checks still run. The suite checks the
five-symbol N=1024 geometry, 1,926-bit payload capacity and public receivers
on compact clean and distorted frames. It checks a correct payload with an
invalid CRC and the configured BP iteration limit.

The `two-lfm` suite checks acquisition from two linear frequency modulated
(LFM) signals, frame duration, missing-signal rejection and common acoustic
Doppler correction. Independent continuous signals test both Doppler signs
and exact payload recovery by the public receivers. These checks support the
[two-LFM experiment](../experiments/two_lfm/README.md).

The `baseline-likelihood` suite checks the experimental Standard and partial-FFT
decoder inputs. It compares QPSK likelihoods with independent symbol enumeration,
tests physical noise scaling and zero response, and verifies pilot exclusion.
One-segment equivalence and clean payload recovery cover block and frame coding.

The `baseline-likelihood-option` suite tests the public optional calculation
against the experimental reference, including its signed decoder input and
exact payload output. It covers both coding scopes, outer-pilot frames, the
padded final QPSK coordinate, minimum pilot counts and unsupported settings.
One-segment equivalence and identical payloads check that the option affects
only the two baseline receivers.

The `receiver67` suite compares the calibrated `mode=:receiver6` profile, selected explicitly with
`receiver6_algorithm=:calibrated_standard`, and Receiver 7 against their calibrated
baselines in block and frame coding, with both pilot placements. It checks
identical decoder inputs and payloads, shared waveform and code, one-segment
equivalence, trace identities, generic mode construction and invalid settings.
The shared public checks retain BPSK for Standard and Partial FFT and reject
it for the calibrated QPSK-only receivers.

The `receiver6-gradient` suite checks real and complex derivatives, movement of
a confidently wrong bit, objective descent, pilot constraints and calibrated
diagonal-channel likelihoods. It also checks gain scaling, target-prior exclusion,
BP extrinsic subtraction, residual-CFO recovery, legacy reproduction and invalid
inputs. New checks verify that the two gradients depend on each other and that
both parameters use the same accepted descent step. Zero-step and single-parameter
controls separate initialization from gradient movement. Selection checks preserve
the old guard while allowing codeword correction in the default gradient path.
Measured-channel gains are established separately by the paired experiment.

The `joint-cwz` suite checks response, phase and bit gradients, simultaneous
descent, recovery of known segment phase distortion, and inactive-carrier energy.
It also checks exact CZ reduction with frozen unity weights or one segment,
shared transmitted samples, and clean block and frame decoding.

The `lagrangian-consensus` and `lagrangian-soft` suites test private experimental
solvers; they do not change the public receiver defaults.
The former checks the valid-codeword subproblem against exhaustive enumeration
and checks joint channel, bit, and phase gradients by finite differences.
The latter checks derivatives through both the finite min-sum calculation and
the production physical likelihood, including interference variance and phase.
Both distinguish a valid codeword from a correct payload.
Nondifferentiable message branches, rejected proposals, and failed line searches
are reported rather than counted as successful optimization steps.

The `partial-fft-rls` suite compares complex weighted RLS with an independent
batch solve and checks public decoding against anchored ridge on distorted
signals. Decision-directed checks cover codeword mapping, actual weight updates,
confidence gates, training-weight limits, CRC guards and fallback.

From the JunaV2 repository root:

```bash
julia --startup-file=no --project=JunaTest -e \
  'using Pkg; Pkg.develop(path=abspath("JunaCore")); Pkg.instantiate()'
JUNA_CORE_ROOT="$PWD/JunaCore" \
  julia --startup-file=no --project=JunaTest JunaTest/test/runtests.jl ci
```

Use `list` to print the catalog, `all` to run every registered suite, or pass a
substring such as `partial-fft` or `ldpc-code`. No `Manifest.toml` is committed;
CI resolves the local sibling package on every run.

The two-LFM suite also checks the current V7 one-second geometry. Independent
continuous chirps and tones test acquisition and correction across the frame.
All pilot settings are checked against the codeword and payload budgets.
