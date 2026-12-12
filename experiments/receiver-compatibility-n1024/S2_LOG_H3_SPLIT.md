# H3 work split, 12 December 2026

The user confirmed disjoint ownership for the frozen s2-log campaign:

| Owner | Inclusive canonical ordinals | Cases | First and last case |
| --- | --- | ---: | --- |
| Acer | 1–6000 | 6000 | `p025-snr00-red1-h3-f01` … `p05-snr30-red4-h3-f31` |
| ThinkPad | 6001–9024 | 3024 | `p05-snr30-red4-h3-f32` … `p15-snr30-red4-h3-f47` |

Ordinals are one-based in the existing order: pilot `p025,p05,p15`, Red
capture 1–4, SNR 0:2:30 dB, then frame 1–47. A case limit alone does not
select the tail. The new runner/controller accept explicit `--case-start`
and `--case-end`, freeze those bounds, and verify them on resume. The
default range remains the complete 1–9024 population.

The receiver is unchanged: 50 forced outer updates, the original normalized
s2-log cost, coefficients, initialization, identity checks and numerical
gates. This is additional execution of the existing registered population,
not another receiver or tuning experiment. The execution card is
`s2_log_h3_tail_card.toml`.

Use a new output root for a range. Do not modify Acer's existing immutable
run registration or copy its completed receipts under another run hash.
The user confirmed Acer stops at 6000 and the tail was unrun. A repository
record does not itself stop, launch or inspect a remote worker.

Completion of the ThinkPad range means 3024 selected cases, not complete
H3. Final H3 assembly must authenticate both run/source closures and every
case receipt/state/identity, require disjoint case IDs with a complete
9024-case union, and sum integer errors and tested bits. The last p05 cell
contains 31 Acer frames and 16 ThinkPad frames. Do not present that cell as
complete from either side alone or combine cross-host runtime measurements
into a paired speed claim. The existing full-population exporter must not
be used to label a shard as complete H3.
