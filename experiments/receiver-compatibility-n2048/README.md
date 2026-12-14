# N2048 rate-1/2 receiver preparation

This directory contains the separate N2048 fixture and receiver adapter layer.
It reuses the frozen receiver kernels in `../receiver-compatibility-n1024` without
changing those sources. It is not yet a production campaign controller.

`fixtures.jl` pins the three schema-2 runtime configurations from revision
`d6f9d89390480658a077822fb8cd6b2b34f8322c`: N=2048, LDPC n=12240/k=6120,
three OFDM symbols and payloads 5804/5492/4268. The LDPC graph digest measured
for all three configurations is
`8207aabba0f06c1ad458f5e89b9bb7054866807bd329279774bb910d04b53d39`.
N1024 geometry is explicitly rejected. The default authenticated-fixture entry
point refuses local input reconstruction; it cannot accidentally run a Red case.

`test_geometry_and_iris.jl` checks all pilot mappings and compares the complete
native and optimized IRIS outputs, BP scratch fields, decisions, stopping and
selected round on six synthetic corrected waveforms. All 338 assertions passed
on Julia 1.12.6 on Acer with one numerical thread. Both one-call strict acceptance
and the full four-call, 32-iteration path were exercised. These waveforms are
implementation tests only, not a substitute for receiver-independent Red inputs.

`daria_adapter.jl` uses the same frozen normalized `2*log(1+E/2)` backend,
50 iterations, existing coordinate settings and numerical tolerances. Its
`test_daria.jl` compares the native and owned-buffer paths and lossless saved
states for all three pilot geometries. Read the published validation receipt
for the actual test outcome; the presence of a test file is not evidence it passed.

Run either Julia test with the sibling N1024 Julia project, its prepared source
cache, the existing offline depot and the existing `DARIA_*` runtime environment.
Use `--startup-file=no --compiled-modules=no --threads=1 --gcthreads=1`.
Set `N2048_GEOMETRY_TEST_RECEIPT` to a new TOML filename for the IRIS test, or
`N2048_DARIA_TEST_OUTPUT` to a new directory for DARIA. Neither test overwrites
existing evidence. They perform no network access.

## H3 launch status and required delivery

The user authorized launch on 2026-12-14 after the original queue-only ACK.
This supersedes the ACK's lack of launch authorization, but does not waive the
scientific gates. The production campaigns have not been launched. See
`requests/h3-n2048-r12-001/REQUEST.md` for the missing input delivery.

After independently published H3 inputs arrive, the remaining work is to finish
and test the authenticated input consumer and bounded Windows worker/controller,
freeze their implementation/source/input registration, pass two real canonical
preflight cases with full saved-state readback, and measure peak RSS and retained
state size. Set a measured budget leaving at least 10 GiB free. Synthetic tests
do not satisfy that preflight. Launch one worker with one numerical thread,
DARIA then IRIS without overlap; resume authenticated completed cases, retain
failed evidence, and never automatically retry a numerical failure.

The confirmed takeover at `82ce59f9e4b33bc050e67c2a754acae234a2da69`
assigns unfinished N1024 work to the ThinkPad. Acer must not restart its old
DARIA cases6001-9024 or IRIS cases8273-9024. Existing completed outputs remain
unchanged; this ownership change does not alter the N2048 H3 assignment.
