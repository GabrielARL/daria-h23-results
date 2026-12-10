# EXP-04 published grid coverage

27,824/81,216 cases; 3,760 verified imports and 24,064 new evaluations.

Each configuration/hydrophone targets 9,024 cases. Snapshots update after each completed curve.

| Configuration | H1 | H2 | H3 |
| --- | ---: | ---: | ---: |
| N=1024, rate 1/2 | 8,272/9,024 | 8,272/9,024 | 7,520/9,024 |
| N=2048, rate 1/4 | 2,256/9,024 | 1,504/9,024 | 0/9,024 |
| N=2048, rate 1/2 | 0/9,024 | 0/9,024 | 0/9,024 |

![Available BER curves](ber_h123.png)

BER uses the total payload errors divided by scored payload bits among cases that passed the numerical checks. Missing cases are omitted. Different panels can cover different captures and pilot ratios until the grid is complete. Payload recovery and CRC/parity acceptance remain separate fields.

Numerically eligible: 27,824; ineligible: 0.

[Frame records](frames.csv.gz) · [BER data](ber_by_snr.csv) · [Trace and receipt archives](curves/) · [Import provenance](imports.json) · [Live-run snapshot](status.json) · [Source pins](deployment.json) · [Worker versions and memory overlays](worker_provenance.json).
