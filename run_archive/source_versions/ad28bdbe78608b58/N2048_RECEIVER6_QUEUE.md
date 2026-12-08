# N2048 joint_CZ_Receiver priority queue

This is the active N=2048 Red12 queue. It runs only `receiver6`, the code-facing
constructor for `joint_CZ_Receiver`.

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

## Commands

Inspect the queue after pulling:

```bash
python3 -B experiments/joint_gradient_red12/queue.py --plan experiments/joint_gradient_red12/plan_n2048_receiver6.json
```

Run a selected local slice:

```bash
python3 -B experiments/joint_gradient_red12/queue.py --plan experiments/joint_gradient_red12/plan_n2048_receiver6.json --run --hydrophone 1 --captures 1,2,3,4 --receivers receiver6 --data-dir "/home/gabiel/Documents/GitHub/Juna/JunaCore/experiments/2026-08-01-red-lite-search/data" --output "/home/gabiel/Documents/GitHub/JunaV2-runs/joint-gradient-red12-n2048-r6-priority-20260914-h1"
```

Publish completed output into the active package:

```bash
python3 -B experiments/joint_gradient_red12/publish.py RUN_OUTPUT experiments/joint_gradient_red12/results/20260914-n2048-red12-receiver6-priority
```

After publishing, stage only the changed result package and record the machine,
hydrophone, completed-job count and remaining-job count in the commit message.
