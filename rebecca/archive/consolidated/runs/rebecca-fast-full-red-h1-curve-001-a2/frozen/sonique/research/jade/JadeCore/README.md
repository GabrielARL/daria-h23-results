# JunaCore.jl

Julia modules for the JUNA underwater acoustic OFDM modem, developed in this
repository with sibling `JunaTest` and `JadeExplorer` components.
The package name, Julia module and package UUID remain `JunaCore` for
compatibility with existing environments.

From the `research/jade` directory, develop the local package:

```julia
using Pkg
Pkg.develop(path="JadeCore")
using JunaCore
```

The public receivers expose the shared `Modulations` interface:

| Receiver | Constructor | Equalization |
| --- | --- | --- |
| Standard OFDM+FEC | `JunaCore.StandardOFDM.Modulation()` | One-tap, pilot-interpolated response |
| Partial FFT+FEC | `JunaCore.PartialFFT.Modulation()` | Pilot-trained, unity-anchored partial-FFT combining per OFDM symbol |
| JADE | `JunaCore.JADE.Modulation()` | Joint banded channel response and relaxed coded bits with calibrated likelihoods and BP feedback |
| JADE-P | `JunaCore.JADEP.Modulation()` | Joint banded channel response, relative segment phases and relaxed coded bits |
| Receiver 7 | `JunaCore.Receiver7.Modulation()` | Anchored Partial FFT with pilot-variance likelihoods; not part of the paper comparison |

All default to per-block LDPC encoding and belief-propagation decoding. They
support inner and outer pilots and optional LFM or Rpchan acquisition. Standard
OFDM+FEC and Partial FFT+FEC support BPSK and QPSK. JADE, JADE-P and
Receiver 7 require QPSK. Julia spells JADE-P as `JADEP`. The generic
`JunaCore.Juna.Modulation()` defaults to `mode=:standard`. The canonical modes
are `:standard`, `:partial_fft`, `:jade`, `:jade_p` and `:receiver7`.

`JunaCore.JunaStandard`, `JunaCore.JunaPartialFFT`,
`JunaCore.JunaReceiver6`, `JunaCore.JunaReceiver7` and
`JunaCore.JunaJointCWZ` remain compatibility facades. They retain their
historical modes, and the constructor accepts their historical configuration
keys. The calibrated Receiver 6 calculation and frozen-phase Joint CWZ
controls remain available as explicit legacy configurations; they are not
labelled JADE or JADE-P. Historical manifests and result archives retain their
recorded names. Public property access, mutation and `hasproperty` also accept
the legacy field names. The five retired generic joint-solver settings remain
accepted as no-op compatibility properties; they are not physical fields and
do not appear in the paper view. Code that depends on positional construction,
raw field layout or serialized `Modulation` internals must migrate to the
canonical fields.

Set `ldpc_scope=:frame` with `pilot_placement=:before_encoding` to encode one
message across every complete OFDM symbol fitting `frame_duration_s`. Pilots
are inserted into the global message before encoding and distributed as
complete known tones in each symbol. The remaining time is transmitted as
trailing zeros, so the frame occupies the exact configured sample count.
There is one belief-propagation decode and one payload extraction per frame.
In this mode, `bitspersymbol(m)` and `framepayloadbits(m, fs)` both return the
payload capacity of the single frame codeword. Payloads above that capacity
are rejected; shorter payloads are padded once inside the global message.

Frame coding also supports `pilot_placement=:outer_comb`. This retains separate
outer pilot tones and periodic known input bits. Codeword bits remain in their
original contiguous order across symbols; known input bits are not regrouped
into complete pilot tones. Unused data tones transmit the fixed symbol `1+0im`.
Each symbol must hold the same integer number of complete coded symbols.

`frame_ofdm_symbols=0` keeps the maximum-fitting default. A positive value
explicitly selects that many fitting OFDM symbols, with the remaining frame
budget padded by zeros. `frame_crc_bits=16` appends CRC-16/CCITT after the actual payload,
before zero padding and known-input insertion (polynomial `0x1021`, initial
state `0xffff`, most-significant bit first). The default is zero CRC bits.
Both options apply only to frame coding. Payload-capacity methods exclude CRC
overhead. Demodulation returns only the requested payload and records `crc_valid`
as a diagnostic. The optional decision-directed RLS combiner also checks CRC
during candidate selection, as described below. With CRC disabled the trace
value is `nothing`.

`ldpc_method=:frame_sparse` explicitly selects the existing systematic sparse
construction with the supplied `ldpc_seed`, while retaining the native Juna
carrier and pilot conventions. Its parity-check matrix is `[G I]`: `ldpc_npc`
sets message-column degree, while parity columns have degree one. The recorded
`ldpc_no4cycle` flag is not enforced by this builder. It makes no cycle-removal
guarantee. Native `:auto`, `:evencol`, `:evenboth`, and Rpchan defaults retain
their existing construction behavior. `bp_iterations` sets the BP limit from
1 to 1,000, defaulting to 20; it does not change joint-solver iterations.

`partial_fft_combiner` selects how the Partial FFT combiner is fitted. The
default `:anchored` fits one phase-only weight vector per OFDM symbol. Its
frame-wide fit compares two predictions at the combined-observation pilots:
the response from neighbouring frequencies, and the response at the same
carrier in neighbouring OFDM symbols. Each neighbouring symbol's common
complex gain is aligned using the other pilots. This second prediction
retains the measured frequency response when gaps between pilots are large.

Each symbol uses the prediction with the smaller squared error, divided by
the sum of observed and predicted energy. A prediction that shrinks toward
zero therefore does not win just by reducing its power. The choice stays
fixed during fitting, and the receiver trace records both errors and the
selected prediction. This comparison reuses received pilots; it is not an
independent validation set. A noiseless static channel gives the Standard
sum; variation within a symbol can produce different segment weights.
Sparse pilots mean wider gaps between pilots, and this change does not
increase their ratio.

The fit is anchored to unity with weight `0.3` times the mean per-view pilot
energy, alternates twice, and hands the combined carriers to the same
per-carrier pilot equalization as Standard. A single symbol, block-wide
coding, or a frame without common pilot carriers retains the frequency-neighbour
fit: its target at pilot `i` is the pilot symbol times the response from the
two neighbouring pilots. That fit can still confuse sparse interpolation
error with variation within a symbol. `partial_fft_nbands` still shapes the
partial-FFT band layout, but the anchored combiner does not fit per band. With
`partial_fft_parts = 1` the only view is the full FFT, and the combiner is
one unit-magnitude scalar per symbol. The per-carrier pilot equalization
cancels that scalar, so the Partial FFT receiver reduces to Standard up to
rounding.
`:raw` fits the
transmitted pilot symbols per band from the raw views, which is the behavior
of the sweeps archived on 9 and 10 September 2026. That fit asks one weight
vector per band to invert the channel across the whole band. With a nominal
frame origin and a frequency-selective channel the band-average inverse
collapses, and the archived Partial FFT results reflect that collapse. With
one view `:raw` still fits one scalar per band, and the pilot interpolation
across band edges mixes those scalars, so it does not reduce to Standard.
These combiner options retain the transmitter, the pilot set, the LDPC code
and the decoder.

`partial_fft_combiner=:rls` uses recursive least squares (RLS) to compute the
same anchored pilot fit. We fix the forgetting factor at one, reset the
recursion for each alternation, and project to unit magnitude after each pass.
The pilot targets, regularization and equalization match `:anchored`; numerical
rounding can differ. We retain `:anchored` as the default.

For decision-directed operation, we enable decoded-tone feedback explicitly:

```julia
m = JunaCore.PartialFFT.Modulation(
    partial_fft_combiner=:rls,
    partial_fft_decision_directed=true,
)
```

This option supports QPSK, block and frame coding, and both pilot placements.
We first fit the pilots and decode with the existing belief-propagation decoder.
A feedback pass requires zero syndrome or a passing configured frame CRC.
We re-encode the decoded message, restore known bits, and admit non-pilot tones
only when their posterior signs agree with that codeword.

Every admitted bit must have metric magnitude at least
`partial_fft_dd_min_metric=4`. A decision row has weight at most
`partial_fft_dd_weight=0.1`; its target includes the response interpolated from
the previous pass, multiplied by the re-encoded symbol. Known tones keep weight
one. We cap the total decision weight at `partial_fft_dd_max_weight=0.5` times
the pilot count per symbol and retain the original pilot-derived anchor.

We allow at most `partial_fft_dd_passes=2` refits. Each pass equalizes and decodes
again before selection. A candidate must improve syndrome or the normalized
excluded-pilot residual, without worsening the other score or a passing CRC.
We preserve a valid seed codeword unless a failing CRC becomes passing.
Consequently, successful feedback can change weights and soft metrics while
retaining exactly the same decoded bits.

For the residual score, we predict each pilot response from the other pilots
and normalize by observed plus predicted energy. This avoids the zero residual
created by equalizing a pilot with its own response estimate. However, the
combiner and decoded decisions still use all pilots; this score is not an
independent validation set. A rejected pass retains the previous candidate.

`receiver_trace(m)` records decision-row counts, weight sums, proposed weight
changes, syndrome, CRC, residual scores, acceptance and fallback reasons.
The option uses no transmitted payload truth. It is a conservative extension
of the tutorial: equal zero syndromes may accept an improved residual with the
same codeword, whereas requiring a strictly lower syndrome would disable that
feedback path. It does not claim recovery of frames that fail the decoder gate.
The [RLS tests](../JadeTest/test/partial_fft_rls.jl) and
[paired Red benchmark](../experiments/pfft_rls/) record its checks.

`baseline_likelihood=:pilot_variance` enables the tested likelihood calculation
for Standard and anchored Partial FFT with quadrature phase-shift keying (QPSK).
We retain `:legacy` as the default. The option uses the interpolated complex
response and an excluded-pilot residual variance in the decoder input.
For each excluded pilot, we predict its response from the remaining pilots
and account for the noise in that interpolation. The Partial FFT weights
remain fixed at their all-pilot fit during this variance calculation.

The option requires at least three pilots per symbol and supports block and
frame coding, including outer pilots and pilots inserted before encoding.
It leaves the waveform, code, decoder, clipping and known-bit clamps unchanged.
The archived `:raw` Partial FFT combiner and binary phase-shift keying remain
available with `:legacy`; the new likelihood option rejects those combinations.

The variance is an effective residual estimate; channel curvature and adaptive
combiner fitting can prevent it from representing thermal noise alone. The
current measured reports use this likelihood through `JADE` and
record their coverage in `paper/n1024v7/` and `paper/n2048v7/`. For an existing
supported configuration:

```julia
m.baseline_likelihood = :pilot_variance
# Return to the existing calculation with :legacy.
```

The compatibility path for old `mode=:receiver6` calibrated-baseline results
and Receiver 7 both select this calculation with separate public identities.
To reproduce those old calibrated-baseline rows, set
`receiver6_algorithm=:calibrated_standard`; its decoder inputs and outputs match
Standard with `baseline_likelihood=:pilot_variance`. Receiver 7 retains the
corresponding anchored Partial FFT calculation.

These profiles always use pilot-variance likelihoods. The stored
`baseline_likelihood` field may retain its generic `:legacy` default because
the selected profile determines the effective setting. A legacy field value
does not disable this calculation. Both profiles require QPSK and at least
three pilots per symbol; Receiver 7 rejects `partial_fft_combiner=:raw`.

For these calibrated baseline calculations, the public trace records the mode,
front end and effective likelihood setting. `demodulate_methods` applies that
setting to both baseline comparisons and preserves the input profile as provenance.

### JADE

The `JADE` facade fixes the joint-gradient calculation and paper candidate
selection. Its public API is `JunaCore.JADE.Modulation()` or
`JunaCore.JADEModulation()`, both with `mode=:jade`. The receiver jointly updates a
banded channel response $C$ and relaxed bipolar coded bits $\xi$ in the
interval $[-1,1]$.
Known pilot bits remain fixed throughout estimation. The other receiver defaults
and the transmitted waveform retain their existing definitions; historical
calibrated-baseline `mode=:receiver6` data retain their calibrated Standard meaning.

We sum the partial views to obtain the combined frequency-domain observation
and estimate effective noise
variance from excluded-pilot prediction errors. We initialize the diagonal
response by pilot interpolation and initialize adjacent response coefficients to
zero. The variance and pilot response remain fixed references throughout fitting.

We minimize the following continuous relaxation:

\[
\begin{aligned}
n_c\mathcal L(\mathbf C,\boldsymbol\xi;\mathbf y)
={}&\sum_s\frac{\|\mathbf y_s-\mathbf C_s\mathbf x_s(\boldsymbol\xi)\|_{\mathcal K}^2
+\kappa_a\|\mathbf C_s-\mathbf C_s^0\|_{\rm F}^2}{v_s}\\
&+\sum_s\frac{\kappa_s\|\mathcal D(\mathbf C_s-\mathbf C_s^0)\|^2}{v_s}
+\mu_{\rm p}\sum_c\left(1-\prod_{i\in\mathcal N(c)}\xi_i\right)^2\\
&+\mu_{\rm b}\sum_{i\notin\mathcal P}(1-\xi_i^2)^2,
\qquad \boldsymbol\xi\in\mathcal I_\pi.
\end{aligned}
\]

Here $n_c$ is the codeword length, $s$ indexes OFDM symbols, $\mathbf y_s$ is
the normalized frequency-domain observation, $\mathbf C_s$ is the banded
channel response, and $\mathbf x_s(\boldsymbol\xi)$ maps relaxed bits to QPSK
symbols.
The residual norm uses active carriers; inactive-carrier residuals are constant
within each CFO hypothesis and enter candidate scoring separately.
Here $\mathbf C_s^0$ is the pilot response, $v_s$ is effective variance,
$\mathcal D$ differences adjacent valid coefficients, $c$ indexes parity
checks, and $\mathcal P$ contains known pilot bits. The weights
$\kappa_a$, $\kappa_s$, $\mu_{\rm p}$ and $\mu_{\rm b}$ control response
anchors, response smoothness, parity and binary values. The two code terms
encourage admissible binary words while allowing gradients to move a wrong bit
at either endpoint without a saturated tanh derivative.

This is a continuous maximum a posteriori (MAP) relaxation with additional
response and code penalties. It is not an exact codeword posterior or a
marginal likelihood over uncertain symbols. In particular, the squared residual
does not include the symbol-uncertainty term of an expected Gaussian loss.
The polynomial code constraint follows the approach discussed by
[Wadayama and Takabe](https://arxiv.org/abs/2102.05256). Although it supplies
nonzero gradients at violated binary checks, a wrong valid codeword remains a
possible local solution.

We test residual carrier offsets at `(-4,-3,-2,-1,-0.5,0,0.5,1,2,3,4)`
subcarrier spacings after shared acquisition. A pilot prediction score retains
the best alternative and the zero-offset candidate. Each retained candidate
starts from calibrated channel evidence plus damped BP extrinsic information at
temperatures 1 and 4, followed by
three rounds of up to 30 projected gradient steps of size 0.2 with backtracking.
Positive diagonal curvature scales the gradient coordinates, avoiding unit-size
response updates when the residual is already close to zero.
The response half-width is `jade_ici_half_width`, defaulting to one adjacent
carrier on each side. `jade_residual_cfo_candidates`,
`jade_retained_cfo_count`, `jade_relaxation_temperatures`,
`jade_feedback_rounds`, `jade_gradient_steps` and `jade_initial_step_size`
expose this budget for controlled comparisons.

After each gradient round, we calculate conditional QPSK channel likelihoods
using the fitted response, received samples and effective variance. The target
symbol is excluded from interference cancellation and interference variance.
Belief propagation (BP) receives these likelihoods, rather than optimized bit
values. We subtract the actual clipped and pilot-clamped input from the BP
posterior, then use the resulting extrinsic information with damping 0.5 to
initialize the next gradient round. This follows the information-exchange idea
of [turbo equalization](https://doi.org/10.1002/ett.4460060506). We do not
differentiate through BP or add its posterior as another likelihood term.
Objective descent applies within each gradient round, not across BP initialization.

The default weights are `jade_parity_weight=2`, `jade_binary_weight=0.2`,
`jade_channel_anchor_weight=4`, and `jade_channel_smoothness_weight=0.2`.
`jade_feedback_damping` controls BP feedback. The optimization remains local
within each start; multiple starts and decoder feedback do not establish
global optimality.

We update the response and coded bits together by projected gradient descent:

\[
 \mathbf C^{+}=\mathbf C-\alpha(\mathbf h^C)^{-1}\odot
       \frac{\partial\mathcal L}{\partial\mathbf C^*},\qquad
 \boldsymbol{\xi}^{+}=\Pi_{\mathcal I_\pi}\left[
       \boldsymbol{\xi}-\alpha(\mathbf h^\xi)^{-1}\odot
       \nabla_{\boldsymbol\xi}\mathcal L\right],
\]

where $\mathbf h^C$ and $\mathbf h^\xi$ are positive coordinate scales,
$\alpha$ is the shared step size, and $\mathcal I_\pi$ constrains relaxed bits
to $[-1,1]$ while fixing known pilot bits.
Both gradients use the same current state and objective; backtracking accepts
the combined update only when that objective decreases.

The response gradient depends on the current bits, and the bit gradient depends
on the current response. Independent finite differences and coupled-variable tests
check these dependencies. We use no alternating least-squares solve or Adam step
inside this optimization.

We record the calibrated seed for comparison and select among decoded gradient
candidates. A candidate's pilot prediction score must not exceed the zero-offset
reference score. We then prefer agreement with known bits, lower syndrome weight,
and finally a lower Gaussian score using the frozen pilot response and variance.
All FFT bins enter that score, including inactive bins. Neither transmitted
payload nor measured bit errors enter candidate selection; the CRC remains diagnostic.

A codeword correction can increase received-data cost while reducing code violations.
The previous `receiver6_selection=:guarded` calculation remains available
through `JunaReceiver6.Modulation()`. It requires a candidate's Gaussian score
not to exceed the calibrated seed's score. This restriction can block useful
corrections to an invalid seed. Although JADE permits such corrections, a wrong
codeword at the same CFO can still win. Neither selection guarantees lower
payload BER.

We expose `jade_update_channel_response` and `jade_update_relaxed_bits` for
matched controls; both default to true. Setting one false disables its
gradient updates. BP can still initialize bits between rounds when bit-gradient
updates are disabled. `jade_gradient_steps=0` disables both gradient updates. With the default selection,
it marks the selected output as `gradient_disabled` for an ablation. The archived
`:guarded` selection can still return a calibrated seed.

The trace records every candidate, objective history, accepted step size and
directional derivative. Selected response and bit changes describe movement within
the selected round; initial projection is recorded separately from gradient movement.
The selected likelihood change compares the applied decoder input with the original
calibrated seed at that CFO.
The returned CFO retains the shared acquisition meaning, while
`selected_cfo_subcarriers` records the additional correction.
Residual CFO candidates do not replace timing or time-scale acquisition, and
the finite grid cannot repair every acquisition error.

The conditional likelihood approximation treats residual interference as proper
complex noise and omits correlations between observations sharing uncertain
symbols. White frequency-domain noise requires white noise at the FFT input; acquisition
resampling can violate this condition. These assumptions and channel refitting
make BP feedback approximate, even though the frozen-channel calculation
excludes the target symbol's incoming information.

The PFFT diagnostics return the current receiver's channel metrics before
BP decoding. Their `solver`, `ridge_kind`, `bands` and held-out error fields
describe separate per-band diagnostic fits. Those held-out refits do not
validate the current anchored frame combiner; its pilot-prediction choices
are recorded separately.

The sparse builder uses Julia's `Random.MersenneTwister` and integer sampling.
The same seed produces different graph bytes on Julia 1.10.11 and 1.12.6,
matching the retained original builder within each runtime. Record the Julia
version and actual parity-check matrix hash alongside the seed when reproducing
a graph or comparing results. The code dimensions and requested column degree
alone do not establish that two runs used the same graph.

At 9,600 Hz with N=1,024, CP=512, `sync=false`, and a one-second frame, six
complete OFDM symbols occupy 9,216 samples and the last 384 samples are zeros.
For rate-1/4 LDPC, `ldpc_n=12240`, `ldpc_k=3060`, and
`inner_pilot_ratio=0.8` give 2,448 known input bits and 612 payload bits. The
known codeword coordinates occupy 204 of 1,020 active QPSK tones per symbol.
Disabling synchronization requires an input aligned to the known frame start
and skips shared preamble acquisition and its carrier-frequency offset estimate.
JADE can still test its residual CFO hypotheses on that aligned input.

```julia
using JunaCore

fc = fs = 24_000.0
m = JunaCore.PartialFFT.Modulation()
bits = Bool[isodd(i) for i in 1:JunaCore.Modulations.bitspersymbol(m)]
x = JunaCore.Modulations.modulate(m, bits, fc, fs)
metrics, cfo = JunaCore.Modulations.demodulate(m, length(bits), x, fc, fs)
@assert (metrics .> 0) == bits
```

`Modulations.demodulate` returns signed decoded payload decisions: a positive
value denotes bit 1. Use it for acquisition-enabled inputs.

`Juna.demodulate_methods(m, nbits, x, fc, fs)` retains its baseline comparison
interface on already aligned OFDM blocks, returning
`(standard=metrics, partial=metrics, provenance=mode)`. To compare public receivers, call `Modulations.demodulate` on each
constructor with the same received waveform.

The shared modem lives in `src/juna/common.jl`. The active JADE and JADE-P
calculations live in `src/juna/jade.jl` and `src/juna/jade_p.jl`. The exact
pre-migration sources used by the archived campaign are immutable evidence in
`../provenance/campaign_source/schema_v1/JunaCore/`; they are not included by
JunaCore. Measured replay dependencies belong to the experiment environment,
outside JunaCore.

## JADE

JADE uses the combined frequency-domain observation and jointly updates a
banded channel response `C` and relaxed coded bits `xi`. The receiver starts
from calibrated Standard metrics, keeps the known pilot bits clamped and
exchanges extrinsic information with belief propagation during the gradient
rounds. Its public constructor is `JunaCore.JADE.Modulation()`.

The response model for carrier `k` is
`Y[k] ≈ sum(C[d,k] * soft_symbols[k+d](xi))`, where `d` covers the configured
neighbouring carrier offsets and `soft_symbols(xi)` maps the relaxed coded bits
to QPSK symbols. Missing
neighbours outside the occupied grid contribute zero. The response is anchored
to the pilot-interpolated diagonal response and smoothed only across adjacent
active carriers.

The code term uses LDPC parity products on the same relaxed bits that appear in
the response model. Known pre-encoding pilot bits are fixed in the objective and
in the decoder input. The receiver tests residual CFO candidates around the
front-end estimate, keeps pilot-selected candidates, accepts backtracked descent
steps, and ranks decoded candidates by the recorded code and pilot checks.

With frame coding, JADE shares one `xi` over the whole codeword and
uses one `C` array per OFDM symbol. The trace records the selected residual CFO,
objective history, parameter movement, decoder iterations, syndrome, CRC status,
and whether a calibrated seed was retained.

Set `jade_ici_half_width=K` to include `K` neighbouring frequency offsets on
each side of a carrier. For example, `K=1` uses offsets `-1,0,1` where those
neighbours are active. These offsets describe intercarrier interference (ICI),
rather than impulse-response delay taps.

```julia
m = JunaCore.JADE.Modulation(
    jade_ici_half_width=1,
)
```

The reference is [the supplied joint paper](../paper/juna_joint_ieee.pdf),
especially its relaxed-bit representation, parity penalty and banded channel
model.
Results from the reference PDFs are not results for this code.

## Pilots inserted before encoding

Set `pilot_placement=:before_encoding`, `pilot_ratio=0`, and an explicit
`inner_pilot_ratio` to use known message bits as the only pilot tones in the
OFDM codeword. The original `:outer_comb` setting remains the default.

The transmitter places the known bits at the start of the `k`-bit message,
fills the remaining positions with payload, and performs the same systematic
LDPC encoding. An invertible bit permutation then distributes the known
systematic coordinates over the transmitted carriers. QPSK pilots contain two
known bits. Every codeword bit is transmitted exactly once, and the receiver
restores the original bit order before using the parity-check matrix. Spare
FFT bins are nulled at the occupied-band edges. No extra comb pilots or known
filler tones are added in this mode.

```mermaid
flowchart LR
  A[Known bits plus payload] --> B[Systematic LDPC encoding]
  B --> C[Invertible bit mapping]
  C --> D[QPSK with known pilot tones]
  D --> E[Receiver metrics]
  E --> F[Original codeword order and LDPC checks]
```

`inner_pilot_ratio` always uses the encoder input as its denominator. In this
mode, `k * inner_pilot_ratio` must be an integer and a multiple of the bits per
carrier. The known fraction of the encoded block is
`inner_pilot_ratio * k / n`. For rate-½ LDPC:

| Input pilot fraction | Encoded-block pilot fraction | Payload with k=1020 | Payload with k=2040 |
| --- | --- | --- | --- |
| 20% | 10% | 816 bits | 1632 bits |
| 40% | 20% | 612 bits | 1224 bits |

These fractions describe the OFDM codeword. The common synchronization
preamble and guard are recorded separately in frame duration and goodput.
The conceptual placement follows slide 5 of
[the supplied DFEC slides](../paper/ucomgab2026_slides.pdf); its later total
pilot-ratio labels require an explicit denominator when specifying a campaign.

For native `:evencol`/`:evenboth` construction, the `dc` LDPC parameter is
`ldpc_npc`: the requested number of checks per column (per bit), rather than
the degree of a check-node row. It is separate from the RF-centre setting `dc0`.
Explicit `ldpc_method=:evencol` uses the requested
`ldpc_seed`. The native `:auto` setting derives its seed from code geometry.
Helper repairs may change a few column degrees; the experiment manifest
records the actual matrix and degree histograms.

## Frequency geometry

The modem has a fixed 24 kHz reference centre and 24 kHz reference bandwidth.
`bw` is the occupied width as a fraction of that reference bandwidth, while
`dc0` is the tuned RF-centre offset from 24 kHz in integer kHz. `init(m, fc, fs)`
derives both values from a channel declaration. The RF geometry is

```text
centre = 24000 + 1000 * dc0 = fc
width  = bw * 24000
edges  = centre + (-width/2, +width/2)
```

For `fc=fs=24_000`, `bw=0.5`, and `dc0=0`, the occupied band is approximately
18--30 kHz. A Red channel declaring `fc=25_000` and `fs=9_600` derives
`dc0=1` and `bw=0.4`, occupying 20.2--29.8 kHz. `fs` is the representable
complex-baseband width, so this channel fills the FFT grid. RF tuning does not
circularly shift the baseband bins; actual occupied edges are quantized to the
nearest FFT bin and DC remains nulled.

Radford Neal's LDPC helpers are vendored under `tools/ldpc/`; see
`THIRD_PARTY_NOTICES.md`.

## JADE-P

We use the user-requested name `JADE-P` for the receiver constructed by
`JunaCore.JADEP.Modulation()` or `mode=:jade_p`. Julia spells JADE-P as
`JADEP`. It jointly estimates the banded channel response `C`, relative segment
phases `vartheta` and relaxed coded bits `xi`.

We retain the JADE objective and its decoder feedback, and replace its
observation by the sum of partial FFTs multiplied by unit-magnitude weights.
Each OFDM symbol has one weight per segment. We fix the first weight to one
and estimate the other phases, removing the common phase ambiguity with `C`.
The default four segments therefore add three real parameters per OFDM symbol.

The `jade_p_phase_penalty_weight=0.2` field sets the mean squared free-phase
penalty. JADE-P updates `C`, `vartheta` and `xi` together from the same
objective and current state.
A common backtracking step accepts the simultaneous update only when the
objective decreases. Belief propagation updates the bit initialization between
rounds; the fitted response and segment phases persist into the next round.

The objective includes inactive carriers because their energy depends on the
derived phase multipliers.
We subtract their original, constant energy so that unity weights reproduce
the JADE objective exactly. Carrier-offset candidates rotate the time samples
before we reconstruct their partial FFTs. Conditional decoder likelihoods use
the fitted combined observation, while candidate selection uses the original
observation and frozen pilot response, independently of the fitted channel and
segment phases.

Unit-magnitude segment weights preserve signal energy. For fixed weights and
white noise before the FFT, they also preserve the noise covariance. However,
resampling and fitting weights from the same data limit that noise approximation.
The finite response band, continuous code relaxation and local gradient search
retain the limitations of JADE; extra parameters do not guarantee lower BER.

The compatibility facade `JunaJointCWZ.Modulation()` accepts the old
`cwz_update_weights=false` control or one segment for ablations. The first
setting fixes the relative phases at zero, so every derived weight is unity;
the second leaves no free phase. Both cases use the JADE gradient calculation,
permitting an exact decoder-metric comparison. The canonical
`JADEP.Modulation()` facade instead requires `jade_p_update_phases=true`, more
than one segment and at least one gradient step. The transmitter, pilot
insertion, code, CFO candidates and decoder budget are shared with JADE.
`Modulation` remains mutable for compatibility. Changing one of these enforced
fields after construction creates an ablation configuration, which should not
be reported as canonical JADE-P.

`src/juna/jade_p.jl` contains the additional calculation.
`JadeTest/test/jade_p.jl` checks finite differences for C, phases and bits,
simultaneous descent, waveform identity, noise-energy preservation, and the
reduction to JADE. The paired Red-channel diagnostic uses 20% known coded tones,
with its commands and coverage recorded in `experiments/joint_cwz20/`.
