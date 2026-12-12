# Why the selective H3 rerun is needed

Decision recorded on 2026-12-12 for N=1024, rate 1/4, H3, s2-log.

The accompanying [evidence summary](H3_CANONICAL_RERUN_20261212.json) pins the
published comparison files, the limited local probe and the execution plan.

The rerun supplies the missing results for the paper's comparison on identical
received samples. It does not replace Acer's measurements because their BER
was shown to be wrong. Acer's 6,000 executed cases pass their own registered
reference checks, but those references do not reproduce the samples used by
the paper's archived DARIA, IRIS-BP and Standard OFDM controls.

## What failed the paper's comparison requirement

Cases are paired by pilot ratio, recording, hydrophone, SNR and frame number.
The paper additionally requires exact hashes for the payload, transmitted
waveform, noiseless replay, added noise and received samples. Agreeing case
identifiers or payload bits alone does not establish this equality.

For the **6,000 executed Acer prefix cases**, comparison against the canonical
reference gives:

| Recorded quantity | Cases with different hashes |
| --- | ---: |
| Payload bits | 0 |
| Transmitted waveform | 6,000 |
| Noiseless replay | 6,000 |
| Added noise | 596 |
| Received samples | 6,000 |

Capture hashes, seeds and snapshot positions agree. Corrected-sample hashes
also differ in all 6,000 cases, but corrected samples are receiver-specific
and are assessed separately; equality of corrected samples across receivers
is not the five-field requirement above.

The full 9,024-row Acer reference comparison includes 3,024 **unexecuted Acer
reference rows**. Differences in those rows do not invalidate the completed
ThinkPad tail: its 3,024 executed results agree with the canonical reference.
The canonical reference SHA-256 is
`56a0352965ed6a6f4c2f1792b4058ff3c671357de542651143f3522d82ce623d`.
It agrees with all five required fields in the paper's DARIA, IRIS-BP and
Standard BP8/BP32 records for all 9,024 H3 cases. The historical Partial FFT
comparison remains separately marked because its received samples differ.

The published evidence is in
[the population audit](results/h3-input-diagnostics-20261212-001/population-audit.json),
[per-case hash comparisons](results/h3-input-diagnostics-20261212-001/population-hash-comparison.csv)
and [receipt bindings](results/h3-input-diagnostics-20261212-001/population-receipt-bindings.csv).
The prefix counts above select `executing_host == Acer`; they are not the
full-reference totals copied onto the executed prefix.

## Why the numerical diagnostics do not certify all cases

Representative local comparisons found very small differences in transmitted
and received arrays. One tested frame also had a larger difference after
acquisition, even when the same saved Acer received array was processed
locally. The precise cross-host cause remains unresolved. Hash disagreement
alone does not determine its numerical size or its effect on decoding.

Limited probes reproduced identical decoded words, including the canonical
50-update test of `p05-snr00-red4-h3-f21`, which reproduced Acer's word and
497 errors in 2,024 payload bits. This is evidence for that case, not a
population-wide certificate. No approximate-equivalence tolerance has been
accepted, and no such certificate is available for the remaining 5,991 prefix
cases.
The local diagnostic record is pinned by SHA-256
`7c966f8e9e2c25c47e3199650c386ac7520fb989c50a935fb23ec6d78f0e4b86`
(`reconciliation-resolution.json`); the decoded word SHA-256 is
`24e08c289cb1403a8f363f4b021602f2cd24c39e72590811516c488edcfbd5da`.

Therefore the current paper cannot describe the original mixed-host union as
having identical received samples to its archived alternatives. The selective
run fills that evidence gap without rewriting the original measurements or
changing the comparison requirement.

## Exactly what is retained and what is computed

| Canonical H3 results | Cases |
| --- | ---: |
| Preserve the completed tail, cases 6001--9024 | 3,024 |
| Reuse eight authenticated development results and one canonical diagnostic result | 9 |
| Compute the remaining prefix cases | 5,991 |
| Final population | 9,024 |

Thus **5,991 is the number of missing canonical outputs under the current
validation policy**, not a claim that 5,991 Acer decoded words are incorrect.
All Acer bundles, references, receipts, states and earlier failures are
preserved. H2 passed the corresponding paper checks; no H2 rerun is needed.

The active ThinkPad execution owns the missing canonical prefix. Other
machines should not duplicate this run. Its identifiers are:

- Execution: `H3-CANONICAL-PREFIX-20261212-002`.
- Run SHA-256: `d48a284a4d287d6e1640ff69bae4b8edb594f733cca4d3e70890449bc9b1beb4`.
- Orchestrator SHA-256: `1e52913ca246fe303d66bdc76a47e666a8983b045ce0f070dabbde24ae6d548d`.
- Frozen numerical source: `4867be4e222543df385a754991873d30fcca891b`.

The receiver retains `g(E) = 2 log(1 + E/2)`, its derivative `2/(2+E)`,
the existing coefficients, native pilot-derived initialization and exactly
50 updates without early acceptance. There is no BER-based retuning.
Per-case quantities derived from the pilots are recomputed from the canonical
samples rather than copied from another host's execution.

The nine imports passed a zero-new-solve preflight and a separate resumed-state
verification before new solves began. Completed cases are skipped on resume.
The initial wrapper-only failure and its artifacts remain preserved separately;
it occurred before any new receiver solve and is not the scientific reason
for the rerun.

Full H3 paper admission waits for the registered prefix completion, all
6,000 receipt/marker/state bindings, the exact 9,024-case union and the
paper's sample-identity checks. A guarded staged build then updates the
figures and PDF only if those checks pass and no intervening paper edit would
be overwritten. Until then, only the four complete 15%-pilot H3 curves are
admitted. This documentation commit publishes neither partial new BER curves
nor a claim that the full H3 paper update is complete.
