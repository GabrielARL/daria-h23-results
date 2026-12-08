# JunaV2 development workflow

## Current JADE experiment dispatch

For JADE speed or BP-feedback replacement work, read
`experiments/jade_speed_remote/ACTIVE_PLAN.json` and its referenced plan before
following any older machine assignment. The current plan takes precedence over
the historical BP-01 through BP-20 assignments.
Earlier JADE jobs are superseded for new launches when the current plan says so.
Preserve their results and switch work at a safe checkpoint.
Check `experiments/STOP_ALL_JOBS.json` and the current host authorization.
Each desktop follows its own FIFO without waiting for the other desktop.
This does not restart unrelated experiment queues.

The coordinator may reassign, add, reorder or retire JADE jobs based on new
evidence, under `experiments/jade_speed_remote/bp_fifo_001/replan_authorization_001.json`.
This does not let workers skip the published FIFO or its local checks.
Continue current assignments until a validated replacement revision is published.
Preserve active attempts and all results at a safe handover boundary.
Record local acknowledgement without requiring a peer acknowledgement.

Develop receiver code together with the tests and evidence that explain its
behavior. Define what success means before implementation, keep the change
reviewable, and report what was actually verified. These principles adopt the
Juna workflow for this repository's own layout and current scope.

## Repository and scope

- Verify the Git root, branch, working changes, and applicable instructions
  before editing. Preserve unrelated work.
- `JunaCore/` owns the Julia implementation and bundled LDPC tools.
- `JunaTest/` owns behavioral tests. `JunaTest/test/suites.toml` is the test
  inventory; register new suites there and update affected entries deliberately.
- `JunaCoreExplorer/` owns the source browser and its contracts. It scans the
  sibling `JunaCore/src` tree and uses port 8754 by default.
- `paper/` contains reference PDFs. Their presence does not establish that
  their methods or results describe this checkout.
- The current measured Red-channel reports are `paper/n1024v7/` and
  `paper/n2048v7/`. Keep their plotted receiver set to Standard OFDM+FEC,
  Partial FFT+FEC, and `joint CZ` unless the user changes the scope.
  Clean Standard and Partial FFT inputs live in `experiments/v7_baselines/`;
  retained `joint CZ` measurements live under
  `experiments/joint_gradient_red12/results/`.
- Supported receivers are `JunaStandard`, `JunaPartialFFT`,
  `JunaReceiver6`, `JunaReceiver7`, and `JunaJointCWZ`. `JunaJointCWZ` adds
  joint gradient estimation of segment phase weights to the joint CZ model,
  using the same banded response, coded bits, likelihoods and decoder feedback.
  `JunaReceiver6` is the code-facing
  constructor for joint CZ. It uses gradient estimation of a banded
  full-FFT response and relaxed coded bits, pilot-variance likelihoods,
  residual-CFO candidates, and BP feedback. Its default
  `receiver6_selection=:gradient` returns a gradient candidate; `:guarded`
  retains the earlier calibrated-seed selection rule.
  `receiver6_algorithm=:calibrated_standard` retains its original calibrated
  Standard calculation. Receiver 7 uses anchored PFFT with those likelihoods.
  Receivers 6 and 7 require QPSK. Standard is the generic default. Adding or
  restoring other receivers is a design change that needs a user request or
  approval.
- JunaV2 has its own implementation history. Do not copy old Juna paths, ports,
  receiver counts, generated files, or external skill requirements by assumption.

## House writing skill

- Always apply the Mandar writing skill in this repository for papers, notes,
  reports, slide decks, README text, captions, abstracts, and other
  reader-visible technical prose. The live skill file is
  `/home/gabiel/.codex/skills/mandar/mandar_skill.md`, which resolves to
  `/home/gabiel/.claude/skills/mandar/mandar_skill.md`.
- Read that skill completely before changing reader-visible prose or scientific
  claims. Treat its vocabulary, naming, claim-discipline, equation, abstract,
  introduction, conclusion, and slide rules as mandatory unless the user
  explicitly disables them for the current session.
- Run the skill checker on changed prose-bearing files before declaring document
  work complete:

```bash
python3 /home/gabiel/.codex/skills/mandar/style_check.py FILE
```

- Classify TeX syntax false positives manually, but do not suppress genuine
  style defects. If the skill requires a reader-visible naming or claim decision,
  explain the issue plainly and ask the user before editing that claim.

## Before and during a change

1. State the requested behavior, affected receiver stages, and acceptance
   criteria in plain language. Identify what must remain unchanged.
2. Choose validation that could detect the intended error or regression.
   Inspect the existing tests first. For a behavior change, add or adapt the
   relevant check before implementation and observe the expected failure when
   practical. Explain when a failing check cannot meaningfully be demonstrated.
   For document-only, mechanical, or read-only work, use a concrete review
   checklist; do not invent tests that merely repeat the edit.
3. Make the smallest change that meets the criteria. Keep public interfaces,
   receiver defaults, waveform geometry, and decoding conventions explicit.
4. Update affected tests, receiver lists, examples, pipeline descriptions, and
   documentation in the same change. Update expected results only when the
   intended behavior change explains the difference; do not weaken a check
   just to make it pass.
5. Run targeted validation, then the applicable regression checks below.
   Investigate failures before proceeding. Repeat checks when new changes or
   unresolved concerns justify it.
6. Review the complete diff and report the changed behavior, commands, results,
   and remaining limitations. Distinguish implemented, tested, and proposed work.

## What receiver validation must establish

- Preserve shared modulation, framing, synchronization, pilot handling, LDPC
  encoding, and belief-propagation decoding unless the requested change alters
  them. Verify payload size, waveform length, metric polarity, and invalid-input
  behavior at the public interface.
- Use exact decoded-payload comparisons for clean roundtrips. Include meaningful
  distorted-channel cases so a wrong receiver or a silent fallback cannot pass
  only because the channel is easy.
- For changes intended to preserve behavior, compare deterministic cases with
  the pre-change implementation or independently established expected results.
- If optimization or gradients are introduced, verify their mathematics with
  independent checks such as finite differences, objective changes, and known
  conditional solutions. A solver returning successfully is insufficient.
- Treat static call relationships, textual test references, runtime execution,
  test outcomes, and measured experiment results as different kinds of evidence.
  Do not report a source reference as execution coverage.

## Verification commands

Run these from the JunaV2 repository root.
The repository validator checks structure and provenance:

```bash
python3 -B tools/validate_repository.py
python3 -B JunaCoreExplorer/test/layout_contract.py
python3 -B JunaCoreExplorer/test/source_explorer_contract.py
```

Run both Explorer contracts when changing source symbols, public interfaces,
the source layout, or Explorer code/content. Inspect affected rendered views
when changing the browser presentation; a successful parser is insufficient
to establish readability.

For Julia implementation, dependency, or test changes, resolve the local
package and run the full registered suite. Use a disposable copy of the exact
working tree, including the proposed edits, with its root directory named
`JunaV2`.
Run the following from that copy.
This keeps generated manifests and build artifacts outside the reviewed tree.

```bash
# Resolve JunaCore.
julia --startup-file=no --project=JunaCore -e \
  'using Pkg; Pkg.instantiate(); using JunaCore'
# Resolve JunaTest.
julia --startup-file=no --project=JunaTest -e \
  'using Pkg; Pkg.develop(path=abspath("JunaCore")); Pkg.instantiate()'
# Run the registered suite.
JUNA_CORE_ROOT="$PWD/JunaCore" \
  julia --startup-file=no --project=JunaTest JunaTest/test/runtests.jl all
```

The Julia commands create manifests, which structural validation rejects even
when Git ignores them. Run structural checks before resolving that disposable
copy. Never remove a user's existing environment or results to make a check pass.

Keep the existing CI jobs and Julia-version coverage unless their change is
explicitly authorized. The current matrix is Julia 1.10 and 1.12.6. Report local
and CI results separately; passing one version does not establish the other.
Documentation-only changes need structural/link review, not an unrelated Julia
test rerun. A missing dependency or an unrun required check must be reported.

## Experiments, claims, and provenance

- Preserve `provenance/junacore.sha256` as the original import record.
  `--initial-snapshot` checks that historical state; normal development does
  not require current code to match it. Explain later changes through Git and
  the relevant provenance documentation.
- For an experiment used to support a claim, retain source revision and dirty
  state or source hashes, input identities and hashes, configuration, seed,
  environment/version information, commands, and result files. Record the
  actual source and inputs used, including external worktree dependencies.
- Confirm inputs exist and match their recorded identities. Ignored captures
  and machine-local paths do not become portable through a Git push.
- Distinguish configured rate, uncoded BER, modeled success probability, and
  measured decoded-payload goodput. State denominators, sample counts, and
  coverage. A zero-error observation does not establish a zero-error guarantee.
- Mark illustrations, partial runs, failed conditions, and historical results
  explicitly. A runner printing completion or producing a plot does not prove
  the intended experiment matrix completed.
- If paper claims, code, and results disagree, expose the discrepancy and seek
  the user's decision when resolving it would change the scientific meaning.
  Do not silently rewrite one to appear consistent with another.
- Use the user's established terminology. Seek agreement before introducing
  new reader-facing names or scientific claims, with a stable decision ID.

## Collaboration and Git

- The user's current instructions and already-granted authorization govern
  the task. Do not ask again for work already authorized. Ask for a genuinely
  new design decision, scope expansion, or consequential unresolved conflict;
  provide a concrete proposal and a stable ID when approval is needed.
- Use separate worktrees and branches for concurrent editing agents. Shared
  read-only inspection does not require another worktree.
- Stage explicit paths. Do not use `git add .` or `git add -A`. Keep transient
  environments, generated caches, and unrelated files out of commits.
- Commit, push, or merge when the user authorizes that action and scope.
  Verify the destination and divergence. Use fast-forward synchronization when
  possible, preserve local work, and avoid rewriting shared history. Concurrent
  agents' changes require review before merging.
- Check the listener before starting a server; stop only the intended process
  by PID. Do not assume a browser tab is serving this checkout.
- Give concise progress updates and a self-contained final report. When a
  resource budget is requested, report measured usage when available and label
  estimates as estimates. Never invent precise costs, timings, or test results.

Work is complete when the accepted scope is implemented, applicable checks
have passed, the diff is understood, and any remaining limitations are explicit.
