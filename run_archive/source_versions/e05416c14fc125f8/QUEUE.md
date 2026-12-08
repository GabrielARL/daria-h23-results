# Receiver 6 priority Red12 queue

This is the active priority queue. After pulling this commit, each machine
should run Receiver 6 before starting or continuing any older Red12 queue.
The queue runs only the new gradient-based Receiver 6. Standard, Partial FFT,
Receiver 3, Receiver 4 and Receiver 5 rows remain comparison data from the
existing result packages.

## Configuration

Each job replays one Red capture, one hydrophone, one pilot setting and
Receiver 6. The waveform uses two linear frequency-modulated (LFM) chirps,
cyclic prefix (CP) 512, quadrature phase-shift keying (QPSK), frame-wide
rate-1/4 low-density parity-check (LDPC) coding with `ldpc_npc = 14`, and
before-encoding pilots interspersed among the codeword. Partial FFT settings
remain four segments and the anchored combiner for comparison rows only.

The queued pilot settings are 2.5%, 5%, 7.5%, 12%, 15% and 20%. Each job uses
47 one-second frames and the signal-to-noise ratio (SNR) grid 0:2:30 dB. The
N=1024 frame has five OFDM symbols and a 10,200-bit LDPC codeword.

N=2048 now has a separate Receiver 6-only priority queue in
`N2048_RECEIVER6_QUEUE.md`. Do not use older N=2048 Receiver 3, Receiver 4 or
Receiver 5 queue instructions for new work.

## Job Count

The queue contains 72 jobs:

- one FFT length,
- six pilot settings,
- four Red captures,
- three hydrophones,
- one receiver.

Each job has 752 receiver evaluations. The full queue has 54,144 receiver
evaluations.

## Machine Assignment

Receiver 6 remains the priority queue. The original split was one hydrophone per
machine. The ThinkPad h1 queue is now moving slowly, so the unfinished h1 work is
reassigned while preserving the completed h1 results already in the package.

- `gabiel-ThinkPad-L440` keeps the smaller 20% h1 fraction: `n1024-p20`, Red 1--4.
- `DESKTOP-18TO2OC` takes the unfinished 7.5% and 12% h1 jobs: `n1024-p075` and `n1024-p12`, Red 1--4, with `--skip-published` so completed 7.5% rows are skipped.
- `DESKTOP-BIIAJA2` takes the unfinished 15% h1 jobs: `n1024-p15`, Red 1--4.
- The existing hydrophone 2 and hydrophone 3 Receiver 6 commands remain valid. If a desktop is idle, run the h1 catch-up command first, then resume its original hydrophone queue.

## Commands

Inspect the queue after pulling:

```bash
python3 -B experiments/joint_gradient_red12/queue.py
```

ThinkPad, reduced h1 share, 20% pilots only:

```bash
python3 -B experiments/joint_gradient_red12/queue.py --run --hydrophone 1 --configs n1024-p20 --captures 1,2,3,4 --receivers receiver6 --skip-published experiments/joint_gradient_red12/results/20260913-n1024-red12-receiver6-priority --data-dir "/home/gabiel/Documents/GitHub/Juna/JunaCore/experiments/2026-08-01-red-lite-search/data" --output "/home/gabiel/Documents/GitHub/JunaV2-runs/joint-gradient-red12-r6-priority-20260914-h1-p20"
```

DESKTOP-18TO2OC, h1 catch-up before other queues:

```powershell
python -B experiments/joint_gradient_red12/queue.py --run --hydrophone 1 --configs n1024-p075,n1024-p12 --captures 1,2,3,4 --receivers receiver6 --skip-published experiments/joint_gradient_red12/results/20260913-n1024-red12-receiver6-priority --data-dir "C:/Users/Admin/Documents/JunaV2-runs/rate025-f47-630d749-20260909/inputs" --output "C:/Users/Admin/Documents/JunaV2-runs/joint-gradient-red12-r6-priority-20260914-h1-catchup"
```

DESKTOP-BIIAJA2, h1 catch-up before other queues:

```powershell
python -B experiments/joint_gradient_red12/queue.py --run --hydrophone 1 --configs n1024-p15 --captures 1,2,3,4 --receivers receiver6 --skip-published experiments/joint_gradient_red12/results/20260913-n1024-red12-receiver6-priority --data-dir "C:/Users/ARL/Documents/juna/runs/junav2-red12-10292a0-n2048-20260908/inputs" --output "C:/Users/ARL/Documents/juna/runs/joint-gradient-red12-r6-priority-20260914-h1-catchup"
```

DESKTOP-18TO2OC, original hydrophone 2 queue:

```powershell
python -B experiments/joint_gradient_red12/queue.py --run --hydrophone 2 --data-dir "C:/Users/Admin/Documents/JunaV2-runs/rate025-f47-630d749-20260909/inputs" --output "C:/Users/Admin/Documents/JunaV2-runs/joint-gradient-red12-r6-priority-20260913-h2"
```

DESKTOP-BIIAJA2, hydrophone 3:

```powershell
python -B experiments/joint_gradient_red12/queue.py --run --hydrophone 3 --data-dir "C:/Users/ARL/Documents/juna/runs/junav2-red12-10292a0-n2048-20260908/inputs" --output "C:/Users/ARL/Documents/juna/runs/joint-gradient-red12-r6-priority-20260913-h3"
```

A smoke run can select one Receiver 6 job before the full queue starts:

```bash
python3 -B experiments/joint_gradient_red12/queue.py --run --hydrophone 1 --nfft 1024 --configs n1024-p05 --captures 1 --receivers receiver6 --smoke --data-dir "/home/gabiel/Documents/GitHub/Juna/JunaCore/experiments/2026-08-01-red-lite-search/data" --output "/home/gabiel/Documents/GitHub/JunaV2-runs/joint-gradient-red12-r6-smoke"
```

Publish a completed machine package from the live checkout:

```bash
python3 -B experiments/joint_gradient_red12/publish.py RUN_OUTPUT experiments/joint_gradient_red12/results/20260913-n1024-red12-receiver6-priority
```

After publishing, stage only the changed result package and the status file for
that machine. Include the machine, hydrophone, completed-job count and remaining
job count in the commit message. For this reassignment, mention that Receiver 6 h1 catch-up has priority and that ThinkPad keeps only 20% h1. Push the job results to `origin/main`, then
pull before publishing the next batch.
