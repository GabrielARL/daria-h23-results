# Receiver 6/7 assignment

The N1024R3 comparison has archived samples for all twelve Red channel and
hydrophone pairs. We queue only Receivers 6 and 7 against those samples.
The user authorized this queue on 12 September 2026 and requested that the
ThinkPad start its share after publication. This command starts only this assignment.

Receiver 6 uses Standard orthogonal frequency-division multiplexing (OFDM) reception
with pilot-derived variance and carrier-strength weighting for decoder confidence.
Receiver 7 applies the same likelihood calculation after anchored partial fast
Fourier transform (FFT) combining. The variance calculation holds the fitted combiner fixed.

We retain the original receiver results as references. The complete pinned
reference matrix contains Standard, Partial FFT, Receiver 3 and Receiver 4.
Any missing Receiver 5 results remain missing; this assignment does not compute them.

The [fixed comparison](../receiver_iterations/VALIDATION_RESULTS.md) tested each
selected calculation on 120 cases. Standard improved 91 cases and tied 29;
Partial FFT improved 88 and tied 32, with no case worse than its existing receiver.
However, that comparison used longer frames and CP=384. The queued comparison
must establish performance with the N1024R3 geometry.

We retain one Partial FFT calculation. Refitting recovered the same 63 exact
frames but took 0.5701 seconds at the median, compared with 0.1037 seconds for fixed weights.
The selected calculation passed the error tolerances specified before that run.
These timings describe the tested prototype, not new measurements of the named profiles.

## Configuration

We retain the archived N1024R3 configuration, with N=1024, cyclic prefix 512,
quadrature phase-shift keying (QPSK), rate-1/4 low-density parity-check (LDPC)
coding and `ldpc_npc=14`. Each frame has five OFDM symbols and one codeword
with 10,200 coded bits and 2,550 input bits.

Two linear frequency modulated (LFM) chirps and two guards complete the
9,600-sample packet. At 9,600 complex samples/s, its duration is one second.
The modem carrier frequency is 25 kHz. Partial FFT uses four segments.

| Nominal coded pilots | Actual coded fraction | Payload bits |
| --- | ---: | ---: |
| 2.5% | 25/1020 | 2,284 |
| 5% | 51/1020 | 2,024 |
| 7.5% | 76/1020 | 1,774 |
| 12% | 122/1020 | 1,314 |
| 15% | 153/1020 | 1,004 |

Pilots are inserted before encoding. Each job uses 47 frames and signal-to-noise
ratios (SNRs) from 0 to 30 dB in steps of 2 dB.
Each case is decoded by the two new receivers, giving 1,504 evaluations per job.
The original noise realization is scaled across SNR; it is not generated independently at each SNR.

## Three machines

We assign one hydrophone to each machine, with all four Red channels and
all five pilot ratios. Each assignment contains twenty jobs.

| Machine | Hydrophone | Jobs | Receiver evaluations |
| --- | ---: | ---: | ---: |
| gabiel-ThinkPad-L440 | 1 | 20 | 30,080 |
| DESKTOP-18TO2OC | 2 | 20 | 30,080 |
| DESKTOP-BIIAJA2 | 3 | 20 | 30,080 |

The complete comparison contains sixty jobs, 45,120 shared received cases and
90,240 receiver evaluations. Replay windows overlap and do not represent independent deployments.

Inspect the assignments without launching:

```bash
python3 -B experiments/receiver67_n1024/queue.py
```

The desktop equivalent uses `python` instead of `python3`. The launcher checks
all pinned sources and archived references without resolving packages or starting Julia.
`plan.json` records each machine's input directory, new output directory and publication directory.

The user authorized this campaign with “push them to the 3 machines and launch
them for yourself.” We set `launch_authorized` to true for this queue only.
There is no predecessor watcher or automatic launch. Other campaigns follow their own launch records.
The ThinkPad starts hydrophone 1 after publication. Both desktop assignments are ready
for their operators to pull and start; this machine has no configured remote access to them.

Commit `21ad2ba` reports that DESKTOP-BIIAJA2 resumed its older N1024R5 h3
worker under a separate user instruction. We retain that update. Its operator
should check the running work before starting the R6/R7 assignment.

Run from the repository root. First synchronize and check the assignment:

```bash
git pull --ff-only
python -B experiments/receiver67_n1024/queue.py
```

DESKTOP-18TO2OC, hydrophone 2:

```powershell
python -B experiments/receiver67_n1024/queue.py --run --data-dir "C:/Users/Admin/Documents/JunaV2-runs/rate025-f47-630d749-20260909/inputs" --output "C:/Users/Admin/Documents/JunaV2-runs/receiver67-n1024r3-20260912-h2"
```

DESKTOP-BIIAJA2, hydrophone 3:

```powershell
python -B experiments/receiver67_n1024/queue.py --run --data-dir "C:/Users/ARL/Documents/juna/runs/junav2-red12-10292a0-n2048-20260908/inputs" --output "C:/Users/ARL/Documents/juna/runs/receiver67-n1024r3-20260912-h3"
```

gabiel-ThinkPad-L440, hydrophone 1:

```bash
python3 -B experiments/receiver67_n1024/queue.py --run --data-dir "/home/gabiel/Documents/GitHub/Juna/JunaCore/experiments/2026-08-01-red-lite-search/data" --output "/home/gabiel/Documents/GitHub/JunaV2-runs/receiver67-n1024r3-20260912-h1"
```

Each command selects only the current machine's assignment and requires a new
external output directory. Use `--julia` to specify the executable if needed.
It requires Julia 1.12.6 and sets one Julia, BLAS and FFT thread.
Here BLAS denotes the Basic Linear Algebra Subprograms library.
Captures are not supplied through Git; all four regular MAT files must match their pinned hashes.

## Replay and validation

We reuse each reference configuration, payload seed, noise seed and channel snapshot.
We also reuse its acquisition decision and timing, scale and carrier frequency
offset (CFO) estimates. We do not run another acquisition search.
The runner constructs and decodes only Receivers 6 and 7.

The payload, transmitted waveform, replay, noise, received waveform and corrected
waveform must match their recorded hashes on the reference platform.
For another platform, any difference is recorded explicitly, while payload identity
and correction parameters remain exact. Replay and noise powers must agree within relative tolerance 1e-12.
However, those power checks do not bound the difference between individual samples.

The validator requires the complete two-receiver matrix and paired sample identities.
It checks decoder traces for the requested receiver, pilot-derived likelihoods
and fixed combiner weights. It also checks source, input, trace and result hashes.
Acquisition or decoding failures remain erasures with explicit denominators.

After each job completes, validate and publish it through the queue tool:

```bash
python3 -B experiments/receiver67_n1024/queue.py --publish --output RUN_OUTPUT
```

Publication copies only validated full jobs into the assigned package directory.
It retains the source, environment and traces needed for portable report validation.
The local archive retains the captured input paths and full execution logs.
Publishing files does not commit or push them. The report must retain all missing jobs as pending.
