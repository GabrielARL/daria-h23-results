# N2048 joint CWZ priority queue

This is the active N=2048 Red12 queue for `joint_cwz`, the code-facing
constructor for joint CWZ. It fills the joint CWZ column in N2048V7.

## Configuration

Each job replays one Red capture, one hydrophone and one pilot setting. The
waveform uses two LFM chirps, CP 512, QPSK, frame-wide rate-1/4 LDPC coding with
`ldpc_npc = 14`, and before-encoding pilots interspersed among the codeword.
N=2048 uses three OFDM symbols per one-second frame.

The queued pilot settings are 2.5%, 5%, 7.5%, 12% and 15%. Each job uses 47
frames and the SNR grid 0:2:30 dB.

## Job count

The queue contains 60 jobs: five pilot settings, four Red captures, three
hydrophones and one receiver. Each job has 752 receiver evaluations, for 45,120
evaluations total.

## Machine split

`DESKTOP-18TO2OC` owns Red 1 and Red 2 for all hydrophones and pilot settings.
`DESKTOP-BIIAJA2` owns Red 3 and Red 4 for all hydrophones and pilot settings.
This assigns 30 jobs and 22,560 receiver evaluations to each desktop.

## Commands

Inspect the queue after pulling:

```bash
python3 -B experiments/joint_gradient_red12/queue.py --plan experiments/joint_gradient_red12/plan_n2048_joint_cwz.json
```

Run `DESKTOP-18TO2OC` Red 1 and Red 2:

```bash
python -B experiments/joint_gradient_red12/queue.py --plan experiments/joint_gradient_red12/plan_n2048_joint_cwz.json --run --hydrophone 1 --captures 1,2 --receivers joint_cwz --skip-published experiments/joint_gradient_red12/results/20260916-n2048-red12-joint-cwz-priority --data-dir "C:/Users/Admin/Documents/JunaV2-runs/rate025-f47-630d749-20260909/inputs" --output "C:/Users/Admin/Documents/JunaV2-runs/joint-gradient-red12-n2048-cwz-20260916-red1-red2-h1"
```

```bash
python -B experiments/joint_gradient_red12/queue.py --plan experiments/joint_gradient_red12/plan_n2048_joint_cwz.json --run --hydrophone 2 --captures 1,2 --receivers joint_cwz --skip-published experiments/joint_gradient_red12/results/20260916-n2048-red12-joint-cwz-priority --data-dir "C:/Users/Admin/Documents/JunaV2-runs/rate025-f47-630d749-20260909/inputs" --output "C:/Users/Admin/Documents/JunaV2-runs/joint-gradient-red12-n2048-cwz-20260916-red1-red2-h2"
```

```bash
python -B experiments/joint_gradient_red12/queue.py --plan experiments/joint_gradient_red12/plan_n2048_joint_cwz.json --run --hydrophone 3 --captures 1,2 --receivers joint_cwz --skip-published experiments/joint_gradient_red12/results/20260916-n2048-red12-joint-cwz-priority --data-dir "C:/Users/Admin/Documents/JunaV2-runs/rate025-f47-630d749-20260909/inputs" --output "C:/Users/Admin/Documents/JunaV2-runs/joint-gradient-red12-n2048-cwz-20260916-red1-red2-h3"
```

Run `DESKTOP-BIIAJA2` Red 3 and Red 4:

```bash
python -B experiments/joint_gradient_red12/queue.py --plan experiments/joint_gradient_red12/plan_n2048_joint_cwz.json --run --hydrophone 1 --captures 3,4 --receivers joint_cwz --skip-published experiments/joint_gradient_red12/results/20260916-n2048-red12-joint-cwz-priority --data-dir "C:/Users/ARL/Documents/juna/runs/junav2-red12-10292a0-n2048-20260908/inputs" --output "C:/Users/ARL/Documents/juna/runs/joint-gradient-red12-n2048-cwz-20260916-red3-red4-h1"
```

```bash
python -B experiments/joint_gradient_red12/queue.py --plan experiments/joint_gradient_red12/plan_n2048_joint_cwz.json --run --hydrophone 2 --captures 3,4 --receivers joint_cwz --skip-published experiments/joint_gradient_red12/results/20260916-n2048-red12-joint-cwz-priority --data-dir "C:/Users/ARL/Documents/juna/runs/junav2-red12-10292a0-n2048-20260908/inputs" --output "C:/Users/ARL/Documents/juna/runs/joint-gradient-red12-n2048-cwz-20260916-red3-red4-h2"
```

```bash
python -B experiments/joint_gradient_red12/queue.py --plan experiments/joint_gradient_red12/plan_n2048_joint_cwz.json --run --hydrophone 3 --captures 3,4 --receivers joint_cwz --skip-published experiments/joint_gradient_red12/results/20260916-n2048-red12-joint-cwz-priority --data-dir "C:/Users/ARL/Documents/juna/runs/junav2-red12-10292a0-n2048-20260908/inputs" --output "C:/Users/ARL/Documents/juna/runs/joint-gradient-red12-n2048-cwz-20260916-red3-red4-h3"
```

Publish completed output into the active package:

```bash
python3 -B experiments/joint_gradient_red12/publish.py RUN_OUTPUT experiments/joint_gradient_red12/results/20260916-n2048-red12-joint-cwz-priority
```

After publishing, stage only the changed result package and record the machine,
completed-job count and remaining-job count in the commit message.
