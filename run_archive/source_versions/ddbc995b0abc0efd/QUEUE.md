# Joint-gradient Red12 queue

This queue extends the Red 1, hydrophone 1 gradient receiver comparison to all
Red capture--hydrophone paths and to both FFT lengths. It runs Receiver 3,
Receiver 4 and Receiver 5 only. Standard and Partial FFT rows remain comparison
baselines from the two-LFM campaigns when a report needs them.

## Configuration

Each job replays one Red capture, one hydrophone, one pilot configuration and
one receiver. The waveform uses two linear frequency-modulated (LFM) chirps,
cyclic prefix (CP) 512, quadrature phase-shift keying (QPSK), frame-wide
rate-1/4 low-density parity-check (LDPC) coding with `ldpc_npc = 14`, and
before-encoding pilots interspersed among the codeword. Partial FFT uses four
segments and the anchored combiner. The joint intercarrier-interference half
width is one adjacent tap.

The queued pilot configurations are 2.5%, 5%, 7.5%, 12% and 15%. Each job uses
47 one-second frames and the SNR grid 0:2:30 dB. The N=1024 frame has five OFDM
symbols and a 10,200-bit LDPC codeword. The N=2048 frame has three OFDM symbols
and a 12,240-bit LDPC codeword.

## Job count

The queue contains 360 jobs:

- two FFT lengths,
- five pilot configurations,
- four Red captures,
- three hydrophones,
- three gradient receivers.

Each job has 752 receiver evaluations. The full queue has 270,720 receiver
evaluations.

## Machine assignment

The work is divided by hydrophone so that every machine runs all three gradient
receivers for one hydrophone.

| Machine | Hydrophone | Jobs | Receiver evaluations |
|---|---:|---:|---:|
| gabiel-ThinkPad-L440 | 1 | 120 | 90,240 |
| DESKTOP-18TO2OC | 2 | 120 | 90,240 |
| DESKTOP-BIIAJA2 | 3 | 120 | 90,240 |

This split distributes Receiver 5 across the three machines. It also avoids
using the older N=2048, hydrophone 1 two-LFM reference archive, which was made
before the later LFM and Partial FFT repair. The launcher replays the channel
with the current checked-out source instead.

## Commands

Inspect the queue after pulling:

```bash
python3 -B experiments/joint_gradient_red12/queue.py
```

ThinkPad, hydrophone 1:

```bash
python3 -B experiments/joint_gradient_red12/queue.py --run --hydrophone 1 --data-dir "/home/gabiel/Documents/GitHub/Juna/JunaCore/experiments/2026-08-01-red-lite-search/data" --output "/home/gabiel/Documents/GitHub/JunaV2-runs/joint-gradient-red12-20260913-h1"
```

DESKTOP-18TO2OC, hydrophone 2:

```powershell
python -B experiments/joint_gradient_red12/queue.py --run --hydrophone 2 --data-dir "C:/Users/Admin/Documents/JunaV2-runs/rate025-f47-630d749-20260909/inputs" --output "C:/Users/Admin/Documents/JunaV2-runs/joint-gradient-red12-20260913-h2"
```

DESKTOP-BIIAJA2, hydrophone 3:

```powershell
python -B experiments/joint_gradient_red12/queue.py --run --hydrophone 3 --data-dir "C:/Users/ARL/Documents/juna/runs/junav2-red12-10292a0-n2048-20260908/inputs" --output "C:/Users/ARL/Documents/juna/runs/joint-gradient-red12-20260913-h3"
```

A smoke run can select one job before the full queue starts:

```bash
python3 -B experiments/joint_gradient_red12/queue.py --run --hydrophone 1 --nfft 1024 --configs n1024-p05 --captures 1 --receivers receiver3 --smoke --data-dir "/home/gabiel/Documents/GitHub/Juna/JunaCore/experiments/2026-08-01-red-lite-search/data" --output "/home/gabiel/Documents/GitHub/JunaV2-runs/joint-gradient-red12-smoke"
```

Publish a completed machine package from the live checkout:

```bash
python3 -B experiments/joint_gradient_red12/publish.py RUN_OUTPUT experiments/joint_gradient_red12/results/20260913-n1024-n2048-red12-gradient
```

After publishing, stage only the changed result package and the status file for
that machine. Include the machine, hydrophone, completed-job count and remaining
job count in the commit message. Push the job results to `origin/main`, then
pull before publishing the next batch.
