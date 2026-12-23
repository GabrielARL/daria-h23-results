# Acer H3 R14 partial-results checkpoint

This checkpoint records the resumed local N=2048, rate-1/4, hydrophone-3
campaign. DARIA completed all 9,024 cases. IRIS has completed through case
6,721; the last completed chunk was 6,675--6,721.

The campaign resumed from the 7,728-case DARIA checkpoint using the safe GC
worker fix. The geometry and four-case DARIA/IRIS preflights passed under the
new run binding. IRIS was launched only after DARIA reached 9,024 cases.

This checkpoint is not a claim of full IRIS completion or published physical
arrays. The large physical input and receiver-state payloads remain on the
Acer host; this commit publishes compact progress metadata only.
