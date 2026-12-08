# Joint gradient Red 1/h1 queue

This queue assigns one gradient-based joint receiver to each machine. It tests
only Red 1, hydrophone 1, with the archived N1024R3 geometry and all 47 frames.
The comparison reuses the existing Standard orthogonal frequency-division
multiplexing (OFDM) with forward error correction (FEC) and Partial FFT with FEC
rows from the Red 1/h1 reference package. It does not run Receiver 6 or Receiver 7.
The active queue now runs only the four pilot ratios after 2.5%. The 2.5%
Receiver 3 and Receiver 4 rows are treated as existing evidence. The 2.5%
Receiver 5 attempt is preserved separately and is not requeued under this
request.

## Configuration

The queue retains the archived N1024R3 waveform. It uses N=1024, cyclic prefix
512, quadrature phase-shift keying (QPSK), and rate-1/4 low-density parity-check
(LDPC) coding with `ldpc_npc=14`. Each frame contains five OFDM symbols and lasts
one second. The signal-to-noise ratio (SNR) grid is 0:2:30 dB. Partial FFT uses
four segments, and the joint intercarrier-interference half width is one adjacent tap.

The five pilot settings are:

- 2.5% nominal coded pilots, 25/1020 actual coded fraction, 2,284 payload bits.
- 5% nominal coded pilots, 51/1020 actual coded fraction, 2,024 payload bits.
- 7.5% nominal coded pilots, 76/1020 actual coded fraction, 1,774 payload bits.
- 12% nominal coded pilots, 122/1020 actual coded fraction, 1,314 payload bits.
- 15% nominal coded pilots, 153/1020 actual coded fraction, 1,004 payload bits.

Each receiver originally had five jobs, one for each pilot fraction. The active
queue excludes the 2.5% pilot job and keeps four jobs per receiver. Each active
job has 47 frames and 16 SNR points, giving 752 receiver evaluations. The
active queue has 12 jobs and 9,024 receiver evaluations.

## Assignment

The work is divided by receiver:

- gabiel-ThinkPad-L440 runs Receiver 3 for four jobs and 3,008 evaluations.
- DESKTOP-18TO2OC runs Receiver 4 for four jobs and 3,008 evaluations.
- DESKTOP-BIIAJA2 runs Receiver 5 for four jobs and 3,008 evaluations.

Active job list:

- Receiver 3: `n1024-p05`, `n1024-p075`, `n1024-p12`, `n1024-p15`.
- Receiver 4: `n1024-p05`, `n1024-p075`, `n1024-p12`, `n1024-p15`.
- Receiver 5: `n1024-p05`, `n1024-p075`, `n1024-p12`, `n1024-p15`.

Each owner should first pull the repository and run the queue inspection command.
Use `python -B experiments/joint_gradient_red1_h1/queue.py` on Windows. Use
`python3 -B experiments/joint_gradient_red1_h1/queue.py` on the ThinkPad.

The exact run command for each machine is recorded in `plan.json`. The launcher
selects only the current machine's assigned receiver. The output folder must be
new and outside the repository. The runner requires Julia 1.12.6 and one Julia
thread.

## Comparison

`baseline_reference.csv` contains the reused Standard and Partial FFT aggregate
rows. After a machine finishes, publish its validated rows with
`queue.py --publish --output PATH_TO_EXTERNAL_RUN`.

The combined comparison can be inspected with `compare.py`. The comparison is
partial until all 15 joint-gradient jobs are published. Replay windows overlap,
so the 47 frames are not independent deployments.
