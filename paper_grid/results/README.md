# EXP-04 published grid coverage

19,552/81,216 cases; 3,760 verified imports and 15,792 new evaluations.

Each configuration/hydrophone targets 9,024 cases. Snapshots update after each completed curve.

| Configuration | H1 | H2 | H3 |
| --- | ---: | ---: | ---: |
| N=1024, rate 1/2 | 5,264/9,024 | 5,264/9,024 | 5,264/9,024 |
| N=2048, rate 1/4 | 2,256/9,024 | 1,504/9,024 | 0/9,024 |
| N=2048, rate 1/2 | 0/9,024 | 0/9,024 | 0/9,024 |

![Available BER curves](ber_h123.png)

BER uses the total payload errors divided by scored payload bits among cases that passed the numerical checks. Missing cases are omitted. Different panels can cover different captures and pilot ratios until the grid is complete. Payload recovery and CRC/parity acceptance remain separate fields.

Numerically eligible: 19,552; ineligible: 0.

[Frame records](frames.csv.gz) · [BER data](ber_by_snr.csv) · [Trace and receipt archives](curves/) · [Import provenance](imports.json) · [Live-run snapshot](status.json) · [Source pins](deployment.json) · [Worker versions and memory overlays](worker_provenance.json).
