# N2048 joint CZ priority queue

This is the active N=2048 Red12 queue. It runs only joint CZ. The legacy
code-facing key for that receiver is `receiver6`.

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

## Active catch-up reassignment, 16 September 2026

After the latest pull, the committed N2048 result packages still lack 20 unique
`joint CZ` jobs. Assign these remaining jobs to `DESKTOP-18TO2OC`.
The work is split into two commands so that the output folders stay small and
the hydrophone slices remain clear.

The first command array in `plan_n2048_receiver6.json` runs hydrophone 1 at
12% and 15% pilots for all four Red captures.

The second command array in `plan_n2048_receiver6.json` runs hydrophone 3 at
7.5%, 12% and 15% pilots for all four Red captures.

Publish completed output into the active package with the existing publish
command. Record `DESKTOP-18TO2OC`, the completed job count and any remaining
job count in the commit message.

## Commands

Inspect the queue after pulling:

```bash
python3 -B experiments/joint_gradient_red12/queue.py --plan experiments/joint_gradient_red12/plan_n2048_receiver6.json
```

Run a selected slice by copying the matching `command` array from
`plan_n2048_receiver6.json`.

Publish output into the active package.

```bash
python3 -B experiments/joint_gradient_red12/publish.py RUN_OUTPUT PACKAGE_ROOT
```

After publishing, stage only the changed result package and record the machine,
hydrophone, completed-job count and remaining-job count in the commit message.

## DESKTOP-18TO2OC launch note, 16 September 2026

At 2026-09-16 09:03:32 +08:00, DESKTOP-18TO2OC started the N=2048 joint CZ catch-up assignment from commit 6c87b5da.

Launched slices:

- h1: `n2048-p12,n2048-p15`, Red 1-4, output `C:/Users/Admin/Documents/JunaV2-runs/joint-gradient-red12-n2048-r6-catchup-20260916-h1-p12-p15`.
- h3: `n2048-p075,n2048-p12,n2048-p15`, Red 1-4, output `C:/Users/Admin/Documents/JunaV2-runs/joint-gradient-red12-n2048-r6-catchup-20260916-h3-p075-p12-p15`.

Planned completion count: 20 jobs. Planned remaining count after successful publication: 0 for this reassigned catch-up set.
