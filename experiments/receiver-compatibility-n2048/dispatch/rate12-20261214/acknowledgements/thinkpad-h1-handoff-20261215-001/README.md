# ThinkPad H1: guarded launch hand-off

The user requested pushing completed results and running the next queued job.
IRIS H3 N1024 rate-1/2 is complete (9,024/9,024), published in `036e1fa`.
The next local assignment is DARIA s2-log H1, N2048, rate 1/2.

All 9,024 new H1 inputs passed the original independent physical-array verifier.
The synthetic checks passed: DARIA 28/28, geometry 46/46, and native/optimized
IRIS equivalence 292/292. Both scientific subprocesses exited zero. The original
temporary prerequisite service was unloaded; the hand-off audits the preserved
source, receipt, subprocess and live-lock evidence without claiming an unavailable
overall systemd exit status or rerunning successful tests.

The initial input guard failed an additional cross-host transmitted-waveform
hash check. Its failure and reviewed prospective H1 acceptance remain preserved.
All logical payload/configuration/graph identities agree with H2; waveform-byte
equivalence across operating systems is not claimed. Both H1 receivers must
consume the same exact registered H1 arrays. No inputs were regenerated.

This tested, hash-pinned hand-off will register and publish the exact receiver
sources/configuration before its two-case real-input preflight. Only a passed
native/full-state/readback/RSS/disk preflight permits production. Production then
uses one numerical worker/thread, a 10 GiB disk reserve and verified inherited
global-lock descriptors. Errors stop the hand-off without automatic retries.

Publication status here: hand-off implementation ready; real-input preflight and
production have not started. A separate acknowledgement is published only after
the production service is live and verified. No partial BER curves are included.
H2 and Acer ownership is unchanged. IRIS H1 stays queued, not automatically run.

Runner SHA-256: `d148d3d7f5051a0add7bee0e9c68c92258c39e1d5bc505ec7d7993dcdb29152a`.
Recipe SHA-256: `461d081168ba6b75ba9c30c47194c3ec7120d51cbe0601a20451103883437b4d`.
Fourteen hand-off tests and all 43 source/evidence pin checks passed.
