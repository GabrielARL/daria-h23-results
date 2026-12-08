# joint CWZ Red12 queue

This is the active N=1024 Red12 queue for `joint_cwz`, the code-facing
constructor for joint CWZ. It keeps the Standard, Partial FFT and
`joint_CZ_Receiver` rows already used by N1024V7.

## Configuration

Each job replays one Red capture, one hydrophone and one pilot setting. The
waveform uses two LFM chirps, CP 512, QPSK, frame-wide rate-1/4 LDPC coding with
`ldpc_npc = 14`, and before-encoding pilots interspersed among the codeword.
The Partial FFT view count is four, and joint CWZ estimates C, W and z by
gradient descent.

The queued pilot settings are 2.5%, 5%, 7.5%, 12%, 15% and 20%. Each job uses
47 one-second frames and the SNR grid 0:2:30 dB. The N=1024 frame has five OFDM
symbols and a 10,200-bit LDPC codeword.

## Job count

The queue contains 72 jobs: six pilot settings, four Red captures, three
hydrophones and one receiver. Each job has 752 receiver evaluations, for 54,144
evaluations total.

## Machine split

`DESKTOP-BIIAJA2` owns hydrophones 1 and 3. `DESKTOP-18TO2OC` owns
hydrophone 2. The earlier ThinkPad hydrophone-1 worker was stopped because it
used an older source snapshot.

## Commands

Inspect the queue after pulling:

```bash
python3 -B experiments/joint_gradient_red12/queue.py --plan experiments/joint_gradient_red12/plan_n1024_joint_cwz.json
```

Run DESKTOP-BIIAJA2 hydrophone 1:

```bash
python -B experiments/joint_gradient_red12/queue.py --plan experiments/joint_gradient_red12/plan_n1024_joint_cwz.json --run --hydrophone 1 --receivers joint_cwz --skip-published experiments/joint_gradient_red12/results/20260915-n1024-red12-joint-cwz-priority --data-dir "C:/Users/ARL/Documents/juna/runs/junav2-red12-10292a0-n2048-20260908/inputs" --output "C:/Users/ARL/Documents/juna/runs/joint-gradient-red12-cwz-20260915-h1-reassigned"
```

Run DESKTOP-18TO2OC:

```bash
python -B experiments/joint_gradient_red12/queue.py --plan experiments/joint_gradient_red12/plan_n1024_joint_cwz.json --run --hydrophone 2 --receivers joint_cwz --skip-published experiments/joint_gradient_red12/results/20260915-n1024-red12-joint-cwz-priority --data-dir "C:/Users/Admin/Documents/JunaV2-runs/rate025-f47-630d749-20260909/inputs" --output "C:/Users/Admin/Documents/JunaV2-runs/joint-gradient-red12-cwz-20260915-h2"
```

Run DESKTOP-BIIAJA2 hydrophone 3:

```bash
python -B experiments/joint_gradient_red12/queue.py --plan experiments/joint_gradient_red12/plan_n1024_joint_cwz.json --run --hydrophone 3 --receivers joint_cwz --skip-published experiments/joint_gradient_red12/results/20260915-n1024-red12-joint-cwz-priority --data-dir "C:/Users/ARL/Documents/juna/runs/junav2-red12-10292a0-n2048-20260908/inputs" --output "C:/Users/ARL/Documents/juna/runs/joint-gradient-red12-cwz-20260915-h3"
```

Publish completed output into the active package:

```bash
python3 -B experiments/joint_gradient_red12/publish.py RUN_OUTPUT experiments/joint_gradient_red12/results/20260915-n1024-red12-joint-cwz-priority
```

After publishing, stage only the changed result package and record the machine,
hydrophone, completed-job count and remaining-job count in the commit message.
