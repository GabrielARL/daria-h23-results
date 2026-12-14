# Acer acknowledged N2048 H3 queue

DARIA s2-log followed by IRIS-BP; N=2048, rate 1/2, H3, 9024 cases each. This ACK records queued work only. No receiver or preflight was launched.

The 21 dispatch tests and queue validator passed. All three historical geometry files and all three schema-2 runtime configurations were fetched at their pinned revisions and verified byte-for-byte. Runtime geometry is n=12240, k=6120, three OFDM symbols; payloads are 5804/5492/4268 bits. Old working-copy configuration bytes were not used as substitutes for the pinned Git blobs.

Registered prior DARIA work reached 6000 cases, with all eight lane workers stopped. IRIS reached 8272 verified and published cases. Prior locks are released. The unavailable N1024 final 752 stay pending and do not block preparation of this separate experiment. Completed sources, inputs and results remain unchanged.

Needed next: a tested N2048 campaign implementation and a shared receiver-independent canonical H3 input bundle covering all 9024 cases. Deliver exact configuration, capture, graph, payload/transmitted/replayed/noise/received hashes, actual dimensions, source/runtime provenance and archive checksums. These are new experiment inputs, not archived N2048 equivalence. Transfer the arrays to Acer; do not certify a Windows reconstruction from its own hashes. Both receivers must consume the same pinned arrays.

Before any launch, test every pilot mapping, reject N1024 artifacts, pass complete native/optimized IRIS equivalence, authenticate two cases, and measure N2048 peak RSS and retained-state storage. Use one worker/thread and an explicit budget leaving 10 GiB free. Implementation/input hashes stay null until independently registered. The dispatch is queue-only and has no automatic launch authorization.
