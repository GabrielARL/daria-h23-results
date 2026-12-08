# joint_CZ_Receiver priority Red12 queue

This is the active N=1024 Red12 queue. It runs only `receiver6`, the
code-facing constructor for `joint_CZ_Receiver`.

## Configuration

Each job replays one Red capture, one hydrophone and one pilot setting. The
waveform uses two LFM chirps, CP 512, QPSK, frame-wide rate-1/4 LDPC coding with
`ldpc_npc = 14`, and before-encoding pilots interspersed among the codeword.
The Partial FFT baseline uses four segments and the anchored combiner.

The queued pilot settings are 2.5%, 5%, 7.5%, 12%, 15% and 20%. Each job uses 47
one-second frames and the SNR grid 0:2:30 dB. The N=1024 frame has five OFDM
symbols and a 10,200-bit LDPC codeword.

## Job count

The queue contains 72 jobs: six pilot settings, four Red captures, three
hydrophones and one receiver. Each job has 752 receiver evaluations, for 54,144
evaluations total.

## Commands

Inspect the queue after pulling:

```bash
python3 -B experiments/joint_gradient_red12/queue.py
```

Run the current ThinkPad h2 fill slice:

```bash
python3 -B experiments/joint_gradient_red12/queue.py --run --hydrophone 2 --configs n1024-p05,n1024-p075,n1024-p12,n1024-p15,n1024-p20 --captures 1,2,3,4 --receivers receiver6 --skip-published experiments/joint_gradient_red12/results/20260913-n1024-red12-receiver6-priority --data-dir "/home/gabiel/Documents/GitHub/Juna/JunaCore/experiments/2026-08-01-red-lite-search/data" --output "/home/gabiel/Documents/GitHub/JunaV2-runs/joint-gradient-red12-r6-priority-20260915-h2-fill-retry2"
```

Publish completed output into the active package:

```bash
python3 -B experiments/joint_gradient_red12/publish.py RUN_OUTPUT experiments/joint_gradient_red12/results/20260913-n1024-red12-receiver6-priority
```

After publishing, stage only the changed result package and record the machine,
hydrophone, completed-job count and remaining-job count in the commit message.

The publisher writes a receipt name that includes the machine, hydrophone,
configuration range, Red captures and receiver. This prevents a later ThinkPad
h2 publication from replacing the earlier ThinkPad h1 receipt.

The 20% h2 row also needs Standard and Partial FFT baselines. Those four
baseline jobs are queued for the ThinkPad in
`experiments/v7_baselines/N1024_P20_H2_QUEUE.md`.
