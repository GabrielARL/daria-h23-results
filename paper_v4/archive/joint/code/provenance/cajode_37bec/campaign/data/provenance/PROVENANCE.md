# Provenance

## Target figures

The target is the first panel in the three-frame `p0_fig9.tex` source, which is
currently used as slide 9:

- `paper/p1/p1_assets/frames/p0_fig9.tex`, SHA-256
  `5ad94a5b3e7c469275c240b60dd6d16e44aa2172da05ab91268304ede33afedd`;
- plotting source `p0_scatter_rate_quarter.py`, SHA-256
  `118edc4ac2ea0858cd2f14dfdcc28cc9fe1b802bfc731b48683cfc8472ec7099`;
- plotting helper `scatter_parts.py`, SHA-256
  `53f066b6450622a4656662d642bd5b316c0ce685619994ba4a8c2b9015d2d7b2`.

The slide-9 panel contains Standard, Partial FFT, JADE, and JADE-P. This
repository preserves their cached table and adds a fifth CAJODE column. The
later two frames in the same TeX source are outside this campaign.

## Cached baseline evidence

`data/baseline/receiver_frame_errors.csv` and its JSON sidecar are copied
byte-for-byte from the JadeJcade slide assets. They were extracted from the
Sonique campaign at commit
`860e09bef381aef6cd7a76b804c363f818874ad4`. Their expected SHA-256 values
are recorded in `config/p0_slide_09.toml`.

The CSV is a histogram table and does not retain case identities. Therefore,
the final figure compares receivers on the same configured frame, code, pilot,
channel, and specified-SNR grid; it is not evidence that all five receivers
used identical corrected samples packet by packet. The four cached columns are
not recomputed here.

## CAJODE implementation

The `vendor/CAJODE` submodule is pinned to commit
`37bec8a345896e5660b0d715f7465430402d7877`. CAJODE is the published name
for the frozen Route-3C temporal parity-polytope receiver retained by
`R3-PARITY-ADMM-TEMPORAL-SPEED-S1-002`; it is not a new receiver mechanism.

The simulation runtime also verifies JadeJcade commit
`57599f73ead8fa6d968ca1525d2866eb3fca5eea`, Sonique runtime commit
`590347bb8fb09af2e8b4f8bd5d7322a411853a1e`, the two slide-9 configuration
files, the separate p075 anchor configuration, and the four external
Red-capture hashes before measured work.

## Excluded data

The four Red `.mat` files total about 766 MB and are not redistributed. Their
hashes and byte counts are recorded in the campaign manifest so that a local
copy can be authenticated.
