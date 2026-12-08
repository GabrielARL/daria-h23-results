# R2-PHYSICAL-GAUSSIAN-SP-001 result

Status: **terminal anchor failure; no curve launch**

The implemented receiver completed the authenticated Red anchor without a
numerical failure, but it did not return a valid codeword. The one terminal
80-sweep call ended with syndrome weight 3,072 and an invalid CRC. The fixed
coordinates remained valid.

## Decoding time

The complete receiver entry point took **7.258344006 seconds per 2,024-bit
frame**, or **3.586138343 seconds per 1,000 payload bits**. The joint
Gaussian/sum-product loop accounted for 7.038888931 seconds. The remaining
0.219455075 seconds covered acquisition, materializing the joint problem,
constructing the physical basis, initializing state, certification, and
payload reconstruction.

The call allocated 43,124,072 bytes (41.126 MiB) and reported no garbage-
collection time inside the timed region. It completed all 80 requested
Gaussian channel updates and exact sum-product sweeps.

This is a **single contended diagnostic**, not the registered six-pair timing
comparison. The process was pinned to logical CPU 1 while the active REBECCA
A2 worker occupied its physical-core sibling CPU 0; CAJODE simultaneously
occupied the other physical core. Consequently, 7.258 seconds is the measured
time for this run, not an uncontended hardware limit. The paired harness was
not launched after the candidate failed its correctness gate.

For context only, the authenticated historical A2 anchor median is 0.842031227
seconds per frame. It was not measured in the same process as this terminal
call and is therefore not a formal speed ratio.

## Speed repair retained in the implementation

The first warmed integration profile exposed basis construction as the main
non-solver bottleneck: a one-sweep call took 15.150303757 seconds even though
the joint solve took 0.087882042 seconds. The vendored atom evaluator summed
1,024 exponentials for every physical atom.

The final implementation replaces that full-FFT sum by its exact O(1)
Dirichlet-kernel form, while retaining the sampled implementation for
multi-branch partial FFTs. On the full geometry, constructing 184,320 atoms
then had a warm median of 0.0234 seconds. This mechanical optimization did not
change the receiver equations.

## Correctness and audit outcome

```text
attempt_id                 = R2-PHYSICAL-GAUSSIAN-SP-001
case_id                    = p05-snr10-red1-h1-f36
channel_parameters         = 12 complex coefficients
basis                      = 4 delays x 3 Doppler frequencies
basis_sha256               = 0e46d5ae663e7a7934b8a0a7a5fbb0d951e256aa4e2a2ea07f13e8fa8192264e
completed_sweeps           = 80
terminal_status            = iteration_limit
syndrome_weight            = 3072
fixed_coordinates_valid    = true
crc_valid                  = false
finite_output              = true
curve_launch_authorized    = false
```

No point-channel gradient, CCCP update, D-root update, normalized-min-sum
call, external decoder entry point, decoder derivative, list, oracle, or
fallback word is present in the candidate path.

The regression suite passed **936/936** tests. It includes 876 equivalence
checks between the O(1) full-FFT atom and the retained sampled atom through
`Nfft=1024`, the known-`h=1` reduction against native exact sum-product
messages and hard decisions, full-covariance checks, absolute-symbol Doppler
phase, and the partial-FFT fallback.

## Decision

The smallest shared physical channel representation is computationally
workable, but this frozen 12-parameter model does not explain the Red anchor
well enough to decode it. Since the candidate failed before a valid word, its
timing cannot be reported as the time of a successful decoder, and no BER-to-
SNR campaign is authorized. A follow-up must change the channel model or
factorization under a new experiment ID; repeating this grid, prior, and
schedule is closed.
