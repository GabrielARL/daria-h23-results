# Acer H3 R14 partial-results checkpoint

This checkpoint records the local N=2048, rate-1/4, hydrophone-3 campaign
after DARIA reached 7,728 complete cases. It is metadata only; the large
physical input and receiver-state payloads remain on the Acer host.

DARIA stopped in the active 7,709--7,755 chunk after case 7,728 when Julia
reported an access violation during garbage collection at
`r14_receiver_worker.jl:137` (`gc_mark_objarray`). IRIS was not started.

Three state-hash anomalies (cases 3018, 3167 and 3536) were preserved in
quarantine and regenerated before the campaign resumed. This checkpoint is not
a claim of full campaign completion or published physical arrays.
