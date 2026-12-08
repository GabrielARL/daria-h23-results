# joint CZ priority Red12 queue

This is the active N=1024 Red12 queue. It runs only joint CZ. The
legacy code-facing key for that receiver is `receiver6`.

The separate N=1024 joint CWZ queue lives in `CWZ_QUEUE.md` and
`plan_n1024_joint_cwz.json`. The N=2048 joint CWZ queue lives in
`N2048_CWZ_QUEUE.md` and `plan_n2048_joint_cwz.json`. These queues add
`joint_cwz` without rerunning the existing Standard, Partial FFT or `joint CZ`
rows.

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

Jobs evaluate the SNR grid in ascending order. Once every scheduled frame at an
SNR decodes with zero payload bit errors, the runner stops receiver evaluation
and records every higher SNR as an explicit zero-BER assumption. `frames.csv`,
`aggregate.csv`, `completion.json` and the validation receipt distinguish
executed rows from assumed rows, so the saved matrix remains complete without
presenting the skipped receiver calls as measurements. Smoke runs always
evaluate every requested SNR.

## Commands

Inspect the queue after pulling:

```bash
python3 -B experiments/joint_gradient_red12/queue.py
```

Do not restart the old ThinkPad h2 fill command. It was stopped on 2026-09-15T09:39:16+08:00
because DESKTOP-18TO2OC is already running the overlapping N=1024 hydrophone 2
joint CZ work.

The ThinkPad p05 hydrophone 2 jobs that were already published are retained as
provenance. The unpublished ThinkPad h2 jobs from
`/home/gabiel/Documents/GitHub/JunaV2-runs/joint-gradient-red12-r6-priority-20260915-h2-fill-retry2`
should not be published unless duplicate outputs are compared deliberately.

DESKTOP-18TO2OC owns the remaining hydrophone 2 jobs for p075, p12, p15 and p20.
Those jobs still run only `receiver6`.

Publish completed output with this command.

```bash
python3 -B experiments/joint_gradient_red12/publish.py RUN_OUTPUT experiments/joint_gradient_red12/results/20260913-n1024-red12-receiver6-priority
```

After publishing, stage only the changed result package and record the machine,
hydrophone, completed-job count and remaining-job count in the commit message.

The publisher writes a receipt name that includes the machine, hydrophone,
configuration range, Red captures and receiver. This prevents a later machine
receipt from replacing an earlier receipt for a different run.

The 20% h2 row also needs Standard and Partial FFT baselines. Those four
baseline jobs are queued for the ThinkPad in
`experiments/v7_baselines/N1024_P20_H2_QUEUE.md`.
