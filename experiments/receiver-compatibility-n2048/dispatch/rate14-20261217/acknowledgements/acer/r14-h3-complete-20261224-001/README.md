# Acer H3 R14 completed-results checkpoint

This checkpoint records the completed local N=2048, rate-1/4, hydrophone-3
campaign. DARIA and IRIS each completed all 9,024 planned cases with zero
failed or incomplete attempts.

The campaign resumed from the 7,728-case DARIA checkpoint using the safe GC
worker fix. The geometry and four-case DARIA/IRIS preflights passed under the
new run binding. The final IRIS chunk was 8,978--9,024.

This commit publishes compact completion metadata only. The large physical
input and receiver-state payloads remain on the Acer host.
