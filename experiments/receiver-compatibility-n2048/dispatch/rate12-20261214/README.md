# N=2048, rate-1/2 DARIA s2-log and IRIS-BP queue

Campaign: `DARIA-IRIS-R12-N2048-20261214-001`.

The user requested both receivers on the three existing machines. This registers six future jobs after each machine's runnable N=1024 work. It does not stop current work, transfer H2/H3 ownership to the ThinkPad, or launch an unvalidated N=2048 worker.

| Owner | Hydrophone | Receiver order | Planned cases |
|---|---:|---|---:|
| `gabiel-ThinkPad-L440` | H1 | DARIA s2-log, then IRIS-BP | 9,024 each |
| `DESKTOP-BIIAJA2` | H2 | DARIA s2-log, then IRIS-BP | 9,024 each |
| Acer / `DESKTOP-S3CP09N` | H3 | DARIA s2-log, then IRIS-BP | 9,024 each |

Every job is **queued pending N=2048 preparation and preflight**, not running. There is no generic automatic queue consumer on the other machines. Pull this handoff and publish a host acknowledgement before execution. Existing N=1024-specific watchers do not consume this queue.

## What must happen before a host launches

1. Finish, preserve and authenticate runnable N=1024 work on that host. N=1024 H2/H3 IRIS each have a published 8,272-case executable interval; their remaining 752 cases stay pending missing independent references. Do not call those pending cases complete or require an unavailable reference indefinitely to advance this separate queue.
2. Prepare and test the N=2048 campaign layer in a new source worktree. The receiver kernels and frozen replay admit N=2048, but the current fixture, worker and controller hardcode N=1024, `(n,k)=(10200,5100)` and five OFDM symbols. Required geometry is N=2048, `(n,k)=(12240,6120)` and three symbols. Do not just change an N=1024 label or card.
3. Register exact new input provenance before decoding. The pinned archived paper-grid index has zero N=2048 rate-1/2 rows. Generate a separately pinned, receiver-independent canonical input manifest and physical-array bundle from the frozen modem/configuration source. DARIA and IRIS must consume those same registered inputs. This is a new experiment, not a claim of equivalence with absent archived inputs. For Acer, transfer and register the canonical arrays; do not substitute a platform-dependent Windows reconstruction for a published bundle.
4. Publish an ACK identifying the actual hostname, assigned job IDs, frozen implementation commit, configuration and input hashes, output paths, prior-worker/lock release, Julia/offline environment, disk and memory. The null implementation pins in the initial queue are deliberate launch holds; replace them only through a separately verified readiness registration.
5. Validate all three pilot configurations and pilot/LDPC coordinate mappings. Reject N=1024 reference files and bundles. For IRIS, test complete native/optimized array, BP scratch, decision, stopping and selected-round equivalence at N=2048.
6. Authenticate two N=2048 preflight cases and their saved states. Measure peak RSS and retained-state size. Set an explicit bounded execution budget preserving at least 10 GiB free. Keep one Julia worker and one Julia/BLAS/OMP/FFTW numerical thread per host. Do not reuse N=1024 storage estimates without measurement.
7. Publish a separate launch receipt after the gates pass. Run DARIA then IRIS on each host without overlap, using the same canonical inputs. Preserve checkpoints, failures and complete state hashes; resume authenticated outputs rather than recomputing finished cases. No automatic retry after failed execution.

## Fixed experiment and source boundaries

The queue records historical geometry using the three `paper_grid/plan/configs/n2048-r05-{p025,p05,p15}.toml` files from base commit `6becefb56c1e32165527c9457cbf863a706ac474`. Actual execution must use the separately pinned schema-2 runtime configurations from source revision `d6f9d89390480658a077822fb8cd6b2b34f8322c`, already listed in `experiments/receiver-compatibility-n1024/sources/runtime/manifest.json`. Their exact source/cache paths and SHA-256 values are in `runtime_configs` in `queue.json`. The old paper-grid files are not byte-identical runtime substitutes. Payloads are 5,804 / 5,492 / 4,268 bits. Each job covers three pilot settings, Red1--Red4, SNR 0:2:30 dB, and 47 frames: 9,024 cases, 54,144 across both receivers and three hydrophones.

Keep DARIA s2-log's normalized `2*log(1+E/2)` loss and existing receiver settings; do not tune loss or receiver parameters against BER. Preserve IRIS's native eight BP iterations per call, maximum four calls, strict early stopping and legacy likelihood unless a separately reviewed implementation requires an explicitly documented change.

Relevant existing source locations at the base commit are under `experiments/receiver-compatibility-n1024/`: `fixtures.jl`, `s2_log_campaign.jl`, `s2_log_controller.py`, `iris_campaign.jl`, `iris_controller.py`, `iris_speed_receiver_fixture.jl`, and `iris_speed_test_rates.jl`. Audit actual file names and call sites before implementation. New N=2048 changes must not mutate any active/frozen N=1024 worktree or reuse N=1024 output roots.

## Handoff validation

From this dispatch directory, run:

```sh
python3 -B validate_queue.py queue.json
python3 -B -m unittest -v test_validate_queue.py
```

Passing these tests validates the queue's ownership, geometry and non-executable initial state. It does **not** validate the receiver port or authorize automatic launch. Place host ACKs, readiness records, preflight evidence and launch receipts in separate `acknowledgements/<host>/<attempt>/` directories; never overwrite earlier failed attempts. Pull and validate in a publication checkout; keep active numerical source worktrees frozen.
