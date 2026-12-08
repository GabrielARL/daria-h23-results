# Twenty-case results publisher

This controller publishes authenticated results from campaign
`R3-LS-PARITY-ADMM-RED-H1-REPEAT-001` to the private results-only repository
`GabrielARL/ls-parity-admm-red-h1-repeat-001-results`.

It lives outside the results repository. The repository receives only the six
atomic files for each case plus result metadata: an all-9,024-run Markdown
checklist, current publication status, checksums, and immutable batch receipts.

## Safety and transaction boundary

- Every commit and push contains exactly 20 previously unpublished,
  source-authenticated cases.
- The frozen `campaign_io.py` defines canonical order and validates each case.
- A single-instance file lock prevents concurrent publishers.
- `active-state.json` records a batch before repository changes begin. A rerun
  resumes an interrupted copy, commit, or push and confirms `origin/main` by SHA.
- Existing snapshot receipts are checked against the initial verified commit and
  are never rewritten.
- Git staging is an explicit path list; source, tools, logs, recordings, and
  campaign runtime files cannot enter the result commit.
- Publication stops normally when fewer than 20 authenticated unpublished cases
  remain.

## Commands

Read-only validation and dry-run selection:

```sh
./publish_results.py check
```

Publish and remotely confirm one batch:

```sh
./publish_results.py publish-one
```

Publish every currently available full batch, stopping below 20:

```sh
./publish_results.py run
```

For a bounded live test, use `./publish_results.py run --max-batches 1`.
Do not start `run` concurrently from another shell or computer.
