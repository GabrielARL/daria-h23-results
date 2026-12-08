# N2048 Receiver 6 priority queue

This is the active N=2048 queue after this commit. Do not start or continue new
N=2048 Receiver 3, Receiver 4 or Receiver 5 jobs. If one of those older jobs is
already running, stop it at the next safe job boundary and publish only work that
was already complete if it is needed for provenance. New N=2048 work should run
Receiver 6 only.

## Configuration

Each job replays one Red capture, one hydrophone, one pilot setting and Receiver
6. The waveform uses two linear frequency-modulated (LFM) chirps, cyclic prefix
(CP) 512, quadrature phase-shift keying (QPSK), frame-wide rate-1/4 low-density
parity-check (LDPC) coding with `ldpc_npc = 14`, and before-encoding pilots
interspersed among the codeword. N=2048 uses three OFDM symbols per one-second
frame.

The queued pilot settings are 2.5%, 5%, 7.5%, 12% and 15%. Each job uses 47
frames and the signal-to-noise ratio (SNR) grid 0:2:30 dB.

## Job count

The queue contains 60 jobs:

- one FFT length, N=2048,
- five pilot settings,
- four Red captures,
- three hydrophones,
- one receiver, Receiver 6.

Each job has 752 receiver evaluations. The full queue has 45,120 receiver
evaluations.

## Machine assignment

- `gabiel-ThinkPad-L440`: hydrophone 1, Red 1--4, all five pilot settings.
- `DESKTOP-18TO2OC`: hydrophone 2, Red 1--4, all five pilot settings.
- `DESKTOP-BIIAJA2`: hydrophone 3, Red 1--4, all five pilot settings.

## Commands

Inspect the N=2048 Receiver 6 queue after pulling:

```bash
python3 -B experiments/joint_gradient_red12/queue.py --plan experiments/joint_gradient_red12/plan_n2048_receiver6.json
```

ThinkPad, hydrophone 1:

```bash
python3 -B experiments/joint_gradient_red12/queue.py --plan experiments/joint_gradient_red12/plan_n2048_receiver6.json --run --hydrophone 1 --captures 1,2,3,4 --receivers receiver6 --data-dir "/home/gabiel/Documents/GitHub/Juna/JunaCore/experiments/2026-08-01-red-lite-search/data" --output "/home/gabiel/Documents/GitHub/JunaV2-runs/joint-gradient-red12-n2048-r6-priority-20260914-h1"
```

DESKTOP-18TO2OC, hydrophone 2:

```powershell
python -B experiments/joint_gradient_red12/queue.py --plan experiments/joint_gradient_red12/plan_n2048_receiver6.json --run --hydrophone 2 --captures 1,2,3,4 --receivers receiver6 --data-dir "C:/Users/Admin/Documents/JunaV2-runs/rate025-f47-630d749-20260909/inputs" --output "C:/Users/Admin/Documents/JunaV2-runs/joint-gradient-red12-n2048-r6-priority-20260914-h2"
```

DESKTOP-BIIAJA2, hydrophone 3:

```powershell
python -B experiments/joint_gradient_red12/queue.py --plan experiments/joint_gradient_red12/plan_n2048_receiver6.json --run --hydrophone 3 --captures 1,2,3,4 --receivers receiver6 --data-dir "C:/Users/ARL/Documents/juna/runs/junav2-red12-10292a0-n2048-20260908/inputs" --output "C:/Users/ARL/Documents/juna/runs/joint-gradient-red12-n2048-r6-priority-20260914-h3"
```

Publish completed output into the N=2048 Receiver 6 package:

```bash
python3 -B experiments/joint_gradient_red12/publish.py RUN_OUTPUT experiments/joint_gradient_red12/results/20260914-n2048-red12-receiver6-priority
```

After publishing, stage only the changed result package and the status file for
that machine. Include the machine, hydrophone, completed-job count and remaining
job count in the commit message. State that N=2048 Receiver 6 has priority and
that Receivers 3--5 should not be run for N=2048 anymore.
