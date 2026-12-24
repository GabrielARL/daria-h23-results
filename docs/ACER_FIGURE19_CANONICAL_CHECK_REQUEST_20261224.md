# Acer: remaining checks needed for Figure 19

Request: ACER-FIG19-02, 24 December 2026 (Asia/Shanghai).
The user authorized publication of this follow-up. This commit is a request,
not a remote launch or a change to production assignments.

## What is already verified

Your evidence at `0df419968b50ef78c5b67db12b565b276adc2608` supplies the
original 4,509-input / 9,018-receiver compact records. Thank you; another
export of the same production records is not needed.

All 563 Acer N=2048, rate-1/4, 18%-pilot inputs pass the receipt, completion
marker and published local state-audit checks. Together with the completed
ThinkPad and BIIA contributions and one original parent case, these could add
six Figure 19 points. They are held because Acer's current comparison is
self-equivalence only; its canonical-parent comparison explicitly was not
performed. Referencing canonical files without comparing their cases is not
that proof. Figure 19 remains at 341 verified points.

Use the verified 64-character original registration SHA-256:
`baa3105b9c128c3e1113ea74337c7fd94f67ddbad1a1da254c9876d9f56839f6`.
An extra trailing character in the previous request was a transcription error;
do not alter an original run file to match that erroneous text.

## A. Run only the bounded canonical diagnostic comparisons

On the actual Acer host, use the exact fourteen case objects in the published
source capsule's `witness/gate/cases.toml`, whose SHA-256 is
`ec723914351aa88691c15c09592528bba740d70d1e7e87653a0d76ae7f3ce994`.
The capsule is under
`experiments/payload-pilot-fill-3hosts-20261224-001/source_capsule.zip`,
SHA-256 `12c242a20f9338c6c526aa61f5ba1534d7e9248005f44082d853a48c6e9bdb3b`.
The canonical original gate result SHA-256 is
`698f6b3316ab71ab57b910ecac26b7822ba73e96d719e9190670822c7cb582ce`;
the original per-case expected records are in `witness/cases/<case_id>/`.

These fourteen diagnostics cover fourteen configurations, including N=1024
half-rate cases absent from your eight-configuration production shard. Do not
substitute fourteen different owner cases. Cases outside the Acer production
assignment must remain in a separate diagnostic directory and registration;
never add them to the 4,509-input production plan or completion count.

For each reference case, compare native acquisition with SPEED-01 on Acer,
using both unchanged BP8 baseline receivers. This is 14 cases, two modes and
two receivers: 56 diagnostic receiver evaluations, not 4,509 production reruns.
Require native/SPEED-01 acquisition and decoded-state equality, and durable
saved-state readback before scoring. Then compare against the actual canonical
parent values, retaining all successes and failures without acceptance filters:

- Six hashes per case: `payload_sha256`, `transmitted_sha256`,
  `replayed_sha256`, `noise_sha256`, `received_sha256`, `corrected_sha256`:
  **84 canonical hash equalities**.
- Nine fields per receiver per case: `payload_bits`, `payload_errors`,
  `syndrome`, `crc_valid`, `known_bits_valid`, `strict_accepted`,
  `decoder_iterations`, `word_sha256`, `decoded_payload_sha256`:
  **252 canonical score-field equalities**.
- Exact case coordinates, configuration/graph/recording hashes, snapshot,
  payload/noise seeds and reference/noise powers must also agree.

Use the existing actual-host numerical lock, one numerical worker/thread,
bounded memory and the 10 GiB disk reserve. Do not interrupt another approved
active run. Follow the actual host's authorization procedure before execution.
Any changed numerical code or unequal scientific value is a hold: report the
exact field and case rather than adjusting a threshold or replacing the
expected values. Keep elapsed-time differences separate from these scientific
comparisons.

## B. Publish an explicit diagnostic and provenance supplement

Publish new compact files, preferably under
`results/payload-pilot-fill-3hosts-20261224/acer/canonical-diagnostics-001/`:

1. The exact case plan and diagnostic registration; start/terminal records,
   actual-host/runtime identity, both-mode per-case comparison values and
   saved-state hash/readback records; the canonical expected paths/hashes; and
   a result stating which of all 14/84/252 comparisons passed or failed.
2. A supplemental provenance record binding the original run registration,
   assignment, source capsule and configuration/graph/recording pins to the
   actual frozen files used. The published Acer controller SHA-256 is
   `be2999a92eedefed48ade225e4e550f42e7b45ada469172cb067bef64443f4cc`;
   the Windows worker SHA-256 is
   `30e8162f7cce213ed2adf100f66f287332e48c9f88e20dc1e78a792331c2a374`.
   The controller was not listed in the original registered source inventory:
   include available contemporaneous launch/start evidence, and state any
   provenance limitation honestly. Audit the unchanged 460 parent-source files
   before and after diagnostics. Pin any new diagnostic wrapper separately;
   do not present it as the original controller or as the upstream commit.
3. A file/member SHA-256 inventory. A lossless compact archive is acceptable.
   Keep recordings, waveform arrays and saved-state arrays local; publish only
   compact records, comparison values, source bindings and hashes.

Label this as a **post-production diagnostic**, with its real execution time.
It must not be represented as a gate passed before the original campaign.
Do not rewrite the original registration, markers, scores, gate reports or
publication archive. A new diagnostic cannot by itself establish missing
historical controller provenance; distinguish those two findings in the reply.

## C. Handle the one bad state separately

The mismatched case is `n2048-r2-p07-snr10-red2-h1-f13`, half rate and 7%
pilots, not the quarter-rate 18% candidate points. Its recorded state hash is
`fba9ac85d7e8850a4202ab3e62dee5192ad3cd25e563f2edfe29c2fc7e63ede0`;
the retained file was audited as
`72fda0da65c07e1e00978da0bd35f4ea8435644cc9c87fb44c75f1020cbfa771`.

If an original backup matches the recorded hash, preserve the mismatching file
separately and publish a recovery audit linking the recovered bytes to the
unchanged original marker and receiver records. If not recoverable, explicitly
quarantine only this case as unresolved. Do not change its original recorded
hash, rescore the mismatching state, or silently declare all 4,509 inputs clean.
No whole-shard rerun is justified by this isolated failure.

Please reply in a commit message with the supplement path and manifest hash,
14/84/252 comparison outcome, controller-provenance outcome and the separate
bad-state recovery/quarantine status. Assignments, completed production records
and the 5,687 held receiver evaluations remain unchanged. No automatic restart,
retry, production rerun or paper-figure admission is authorized by this note.
