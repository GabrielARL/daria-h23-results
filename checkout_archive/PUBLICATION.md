# PUB-03: three-folder public export

On 2026-12-08 the owner approved **all three folders** and **also push to
public DARIA**, preserving recorded license notices and raw-data exclusions:

- `JunaV2-publish-n1024r5-h1`
- `CAJODE_simulations`
- `JadeJcade-results`

The approved destination is `GabrielARL/daria-h23-results`. This permission
covers the eligible implementation, configuration, tests, derived results,
failed-attempt records, result figures and their provenance. The export also
includes the implementation sources recovered from the revisions recorded by
the decoder reports. Unrecovered revisions are identified explicitly.

Original private-repository and license-status statements remain unchanged
inside the snapshots as historical records. PUB-03 records the owner's
approval for this export; it does not assign a new blanket open-source license
or change third-party terms. Raw recordings, receiver-state binaries,
runtime/depot caches, private Git metadata, credentials and manuscripts remain
outside the export.

## Companion notices

The original JunaV2 checkout referenced two upstream license texts that were
absent locally. This export includes them separately, with sources and hashes
in [SUPPLEMENT.json](SUPPLEMENT.json), and installs them when restoring JunaV2:

- [Radford Neal's copyright notice](notices/LDPC-COPYRIGHT) is retained
  unchanged. The LDPC helper C source and build files accompany the archived
  helpers. [LGPL 2.1](notices/LDPC-LGPL), including the upstream explanation of
  its scope, comes from the
  [LDPC-codes source repository](https://github.com/radfordneal/LDPC-codes/blob/74a8e283be8259dbff7a6bab38ad7e9327825cbf/LGPL)
  and accompanies the GNU C Library portions of `rand.c`.
- The Explorer's original notice selects MIT for vis-network 9.1.9. The
  [complete MIT notice](notices/vis-network-LICENSE-MIT) comes from the
  [corresponding upstream tag](https://github.com/visjs/vis-network/blob/v9.1.9/LICENSE-MIT).
  The original JavaScript copyright header is preserved.

These companion files are additions to the export, not changes to the
historical source bytes. No receiver campaign was launched for this check-in.
