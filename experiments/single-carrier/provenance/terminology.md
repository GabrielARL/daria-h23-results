# Terminology used in the single-carrier documentation

Corpus manifest:
`255f4aece68bd073d16381e9832403ca826ac536d91e5984516e2e4478ac5b6f`.
The receiver names DARIA, REBECCA (fast-full) and IRIS-BP are the existing project names
explicitly requested by the user. No new receiver name or acronym expansion
was introduced. No unsupported technical expression is pending.

New waveform terminology was checked in the curated library
`/home/gabiel/Dropbox/Phd/papers/`:

- `01_underwater_acoustic_communications/02_channel_data_and_replay/Reusing_recorded_sea-trial_data_for_UWA_modem_development__Yang_2019.pdf`,
  PDF pp. 3–4: single-carrier QAM transmission and a time-varying finite-impulse
  response at each received time. This supports the terminology of the direct
  causal channel model; it does not validate the present receiver's performance.
- `01_underwater_acoustic_communications/03_ofdm_receivers/Cancelling_partial-band_partial-block_interference_in_UWA_OFDM__Wang_2012.pdf`,
  PDF p. 1: intersymbol interference for single-carrier transmission and
  intercarrier interference for multicarrier transmission.
- `03_joint_channel_estimation_and_decoding/Joint_MAP_equalization_and_channel_estimation_for_fast_fading__Davis_2001.pdf`,
  PDF p. 2: a discrete finite-impulse-response transmission model.

Other receiver wording is preserved from the existing implementation and its
checked explanation: symbol mean and variance, channel LLR, a posteriori LLR,
normalized min-sum, parity polytope, scaled dual variable and normal equations.

The corpus contains 131 searchable PDFs and four extraction gaps: the Sayed
chapters `Constrained_linear_estimation__Sayed_Ch06.pdf`,
`Estimation_in_linear_models__Sayed_Ch05.pdf`,
`Problems_and_computer_projects__Sayed.pdf`, and
`Iterative_decoding_of_turbo_and_serial_concatenated_codes_book_chapter__Vucetic_2000.pdf`.
No selected waveform expression relies on those unavailable extractions.

The IRIS-BP addition preserves the explicitly requested existing project name
and introduces no acronym expansion. Its terminology ledger is
`iris_terminology_terms.txt`; the check is saved as
`results/iris_terminology_check.log` under the same corpus manifest. New
feedback wording is supported by:

- `01_underwater_acoustic_communications/06_single_carrier_equalization/Adaptive_linear_turbo_equalizer_for_doubly_selective_UWA_channels__Choi_2011.pdf`,
  PDF p. 4: a posteriori LLR and extrinsic LLRs in equalization and decoding.
- `01_underwater_acoustic_communications/06_single_carrier_equalization/Overview_of_turbo_equalization_for_single-carrier_UWA__Zheng_2015.pdf`,
  PDF p. 4: soft interference cancellation.
- `01_underwater_acoustic_communications/03_ofdm_receivers/Cancelling_partial-band_partial-block_interference_in_UWA_OFDM__Wang_2012.pdf`,
  PDF p. 5: extrinsic information exchanged between equalization and decoding.

No unsupported expression is pending. These references establish terminology;
the transfer's numerical evidence comes from its source and tests.
