# N=2048, rate-1/2, H1 DARIA registration

Status at this publication: registered; real-case preflight and production have not started. The unchanged published synthetic DARIA and IRIS/geometry checks passed. IRIS is queued, not automatically launched.

Current input-to-registration flow: the original pinned producer generated the H1 inputs, and its independent verifier passed all 9,024 cases. The initial input service then failed only the additional cross-host transmitted-hash equality gate; the original failure is preserved and no arrays were rerun. `review_input_acceptance.py` produced the separately reviewed acceptance; `finalize_receiver_config_v2.py --register` bound its proofs into the final configuration and registered the receiver after the synthetic checks passed. The original `finalize_receiver_config.py` and `RECEIVER_OPERATIONS.md` are preserved historical records of the earlier stronger cross-host gate, not the current acceptance instructions.

All six logical fields agree for all 9,024 H1/H2 comparisons. Transmitted waveform SHA-256 matches: 0/9,024; the difference cause is unverified and cross-host waveform equivalence is not claimed. Both H1 receivers must use the same exact pinned H1 arrays.

The Linux/H1 wrapper makes exactly three bounded source-text changes: disk-space admission, H1 input-pin admission and two prospective-input metadata fields. It additionally scopes and restores the frozen worker SOURCE_PATH so nested includes resolve correctly. The reversible adapter proof and regression tests preserve the published scientific math and scoring operations.

This metadata package contains no physical input arrays, capture recordings, synthetic solver states, or real-case receiver results. Synthetic receipt state hashes remain as evidence; the states stay local. Content-addressed source snapshots may include immutable source build helpers.

The active source-publication proof is deliberately absent: it is created only after this registration is pushed and the remote commit is verified. It binds the four published run/config/wrapper/controller paths. Only then can the separately authorized two-case real-input preflight run, followed by explicit production. This registration makes no BER, timing-performance or plot/result claim.
