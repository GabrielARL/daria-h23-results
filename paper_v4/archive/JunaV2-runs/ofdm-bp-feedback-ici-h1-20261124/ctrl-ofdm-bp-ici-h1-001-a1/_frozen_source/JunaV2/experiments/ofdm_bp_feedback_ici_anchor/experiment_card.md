# CTRL-OFDM-BP-ICI-001 experiment card

## Approved project name

Decision `NAME-13` approves **IRIS-BP**, i.e., **I**CI-aware **R**eceiver with **I**terative **S**oft-decision feedback and **BP** decoding, as this project's name for the tested control.

We retain the attempt ID, artifact paths, internal code identifiers, receiver mechanism, parameters, controls, and terminal negative result.

## Registered comparison

attempt ID: `CTRL-OFDM-BP-ICI-001-A1`

mechanism fingerprint: Round 0 is the existing Standard summed-FFT receiver, pilot-only one-tap equalizer, and at most eight normalized min-sum message-passing iterations. Each later update converts decoder a-posteriori LLRs to soft QPSK means and variances for the channel fit. It converts decoder extrinsic information separately for soft interference cancellation, so the decoder's incoming channel LLR is not fed back as new evidence. The update then fits three diagonals of the frequency-domain channel matrix, forms target-excluded likelihoods, and continues the retained normalized min-sum edge messages. The three diagonals connect each centre carrier to its two immediate active neighbours. Data carriers are divided into three groups. When the fit will be used for one group, that group's decoder means are replaced by zero and its symbol variances by one. Thus a target carrier's decoder information cannot enter the channel fit used for that target. The fit never connects across DC, an inactive carrier, or the FFT boundary.

protocol fingerprint: The anchor uses all 47 Red 2 frames, hydrophone 1, 5% pilots, and signal-to-noise ratios of 16 dB and 30 dB from the authenticated CE-002 anchor. Every arm processes the same corrected samples, payload, code, pilot positions, and added-noise realization in each case. The four arms are Standard OFDM with forward error correction at eight iterations, Standard OFDM with forward error correction at 32 iterations, a pilot-only fixed three-diagonal response followed by one cold 32-iteration decoder call, and the three-diagonal persistent-feedback control.

closest retained attempt: `CTRL-OFDM-BP-CE-002-A1`. Its 94 authenticated contexts produced 16,831 payload-bit errors and 22 exact payloads with Standard BP8, 14,307 errors and 27 exact payloads with Standard BP32, and 7,165 errors and 22 exact payloads with one-tap persistent feedback. CE-002 improved the error count but failed because it lost five payloads decoded exactly by BP32. Receiver 6 is the closest three-diagonal block-feedback implementation, but it jointly changes relaxed bits and the channel response, restarts the decoder, and uses a larger computation budget.

only causal difference: Relative to CE-002, the feedback arm replaces the one-tap response and one-tap likelihood with a three-diagonal response and target-excluded soft interference cancellation. Acquisition, round-0 likelihoods, soft-symbol mapping, normalized min-sum continuation, strict acceptance, candidate selection, and the 32-iteration decoder ceiling remain fixed. The fixed-response arm is diagnostic and is not part of the release decision.

blocking observation addressed: CE-002 cannot represent leakage from either adjacent active carrier. A wrong one-tap residual can therefore survive channel refitting and overturn a BP32-exact payload. The proposed response gives that energy an explicit adjacent-carrier path while excluding the target's own decoder information from the fit and likelihood used for that target.

predicted diagnostic change: On the five CE-002 contexts that BP32 decoded exactly but one-tap feedback did not, the adjacent-carrier residual should decrease and at least one exact payload should be recovered. Across all 94 contexts, the persistent-ICI arm should retain at least 27 exact payloads without increasing the 7,165-error CE-002 total. The fixed-response arm indicates whether a pilot-only three-diagonal model helps before decoder feedback is used.

anchor case and matched baseline: Red 2, hydrophone 1, 5% pilots, all 47 frames, at 16 dB and 30 dB. The matched baselines are the authenticated Standard BP8 and Standard BP32 outcomes from CE-002. The implementation must reproduce those outcomes and all corrected-sample hashes before the new arms are compared. Because these contexts were already inspected during CE-002, this is a development comparison rather than unseen confirmation; any positive result requires a frozen check on an unseen recording-hydrophone path before a paper claim or complete campaign.

iteration and runtime budgets: The persistent-ICI arm uses one eight-iteration round-0 decoder call and at most three eight-iteration continuations, for at most 32 message-passing iterations. Each feedback update uses eight backtracked channel-only gradient steps for each of the three held-out carrier groups. The fixed-response arm uses eight channel-only gradient steps and one cold decoder call of at most 32 iterations. Residual carrier-offset search and parameter sweeps are disabled. The anchor runs with one Julia thread.

correctness, parity, and consistency gates: (1) At half-width zero, the implementation delegates to CE-002 and is bit-for-bit identical. (2) With the off-diagonal coefficients fixed to zero, the likelihood equals the one-tap likelihood. (3) Analytical channel derivatives agree with centred finite differences. (4) A deterministic synthetic three-diagonal channel is cancelled correctly. (5) Changing a target's held-out soft information cannot change its fitted response or likelihood. (6) Round 0 is bit-for-bit identical to Standard BP8, and an unchanged continuation agrees with Standard BP32. (7) No output selection uses transmitted payload bits or measured bit errors. (8) Source and input hashes are complete, all four arms share each corrected sample, and neither new arm exceeds its registered decoder budget. (9) The persistent-ICI arm has no more payload-bit errors and no fewer exact payloads than both Standard controls, with at least one strict improvement. It also has no more than 7,165 payload-bit errors and at least 27 exact payloads across the 94 contexts.

stop rule after failure: A failure of gates 1 through 8 stops the run for implementation repair. A failure of gate 9 is a valid negative result. Retain the artifacts, record the attempt in the route ledger, and do not launch the 12-path campaign, increase the budgets, tune the registered parameters, or sweep adjacent variants.

## Fixed parameters

The adjacent-carrier half-width is one. The channel-response anchor weight is 4.0, the smoothness weight is 0.2, the initial channel step size is 0.2, the maximum number of backtracks is 16, and the feedback damping is 0.5. The three feedback updates retain CE-002's data-information caps of 0.25, 0.5, and 1.0. The data carriers remain divided into three held-out groups. Soft LLRs are clipped to 20 before conversion to QPSK means. These values are fixed before decoding any anchor case.

## Execution repair

The first launch stopped during source archiving, before the manifest was written and before any measured context was decoded. The package source list and experiment source list both named `Juna.jl`, so the second copy refused to overwrite the first one. Revision `archive-dedup-001` removes the duplicate experiment-source entries, validates the already archived package sources explicitly, and writes to a new result root. It does not change the receiver, parameters, controls, input cases, budgets, or scientific gate.
