# DARIA H2/H3 Windows four-worker package

This folder is a self-contained, offline Windows transfer of the frozen
plain normalized-error DARIA receiver. It runs the complete hydrophone 2
(H2) population and then the complete hydrophone 3 (H3) population with four
independent single-threaded Julia processes.

## Run it

1. Copy the ZIP from the USB drive to the Windows computer.
   Keep the sibling `.zip.sha256` file with it if you want to verify the USB
   copy before extraction. Optionally run
   `certutil -hashfile DARIA_H23_WINDOWS_4CORE_001.zip SHA256` in Command
   Prompt and compare the printed SHA-256 value with the sibling file.
2. Extract the complete ZIP to a short local path, preferably
   `C:\DARIA_H23`. Do not run it inside the ZIP or directly from the USB drive.
3. Double-click **`RUN_H2_H3_4CORE.bat`**.

That one batch command verifies the package, tests the bundled offline Julia
environment, runs the deterministic H2 anchor and five-case screen, runs all
9,024 H2 cases, aggregates them, then does the same for H3. Running the same
batch file again revalidates and resumes completed cases and chunks. If a
partial artifact is damaged, it is moved into a quarantine folder and that
case is reconstructed. Do not launch two copies at once: the package holds an
exclusive run lock and a second launch stops without touching the active run.

The anchor is also the Windows platform-identity gate. It checks the stored
hashes of the transmitted, replayed, noise, received, and corrected samples
before the 9,024-case population is authorized. If that gate fails, retain the
log and do not bypass it: the Windows computation would not be an exact
received-sample comparison.

Use `STATUS.bat` for a progress snapshot. Its individual-case count is a
structural receipt check; completed-chunk and final-aggregate states also
authenticate the recorded artifact hashes. Results are written under
`results\h2` and `results\h3`; the final combined status is
written to `results\WINDOWS_RUN_SUMMARY.json` once a receiver run reaches a
terminal result or an in-run failure.

## Computer requirements

- 64-bit Windows 10 or Windows 11.
- At least four logical processors.
- At least 12 GiB installed RAM and 8 GiB currently available. 16 GiB or more
  is recommended.
- At least 12 GiB free local-disk space after extraction; 20 GiB is
  recommended.

The package contains Python 3.11.9, Julia 1.12.6, the Windows Julia package
artifacts, all four Red recordings, both frozen reconstruction environments,
and the retained old-DARIA rows. It does not need administrator access, a
Julia installation, a Python installation, Git, or internet access.

The four-worker setting means four separate single-threaded receiver
processes; the computer must expose at least four logical processors. No CPU
affinity is requested. Each process uses one Julia thread and one BLAS, FFTW,
and OpenMP thread. The receiver solve itself is not changed to a four-thread
algorithm.

## What is compared

For every case, the launcher reconstructs the received samples and checks the
registered configuration, pilot ratio, Red recording, hydrophone, SNR, frame,
payload and noise seeds, payload length, and the SHA-256 values of the source
recording, payload, transmitted waveform, replay, noise, received samples,
and corrected samples. Only then is the returned payload scored against the
retained old-DARIA result for that exact case.

The provisional full-population limits are:

- H2: no more than 573,800 payload-bit errors, compared with old DARIA's
  546,477.
- H3: no more than 438,340 payload-bit errors, compared with old DARIA's
  417,467.

All 9,024 cases and all 192 SNR/pilot/recording cells are required for each
hydrophone. Missing, invalid, identity-mismatched, or unscored cases prevent a
pass. CRC, parity-check syndrome, and strict packet success remain diagnostic;
they do not remove payload errors from the total.

Historical Standard OFDM and Partial FFT H2/H3 tables are not used as formal
comparators in this package. Their payloads match, but their transmitted,
replayed, received, and corrected-sample hashes do not match this DARIA
population. Plotting those old curves can be descriptive, but it is not an
exact received-sample comparison. Windows and Linux timing are also not
compared; BER and payload-bit errors are the portable measurements.

## Frozen receiver

Candidate source SHA-256:

`9930455301136f8bd4f6f9125698248f07bb909daaed2b89281ee086629821d2`

The objective and update schedule are unchanged from the H1 normalized-error
candidate: `lambda=4`, `rho=3`, `beta=0.8`, symbol-variance weight `1`, the
coefficient of the pilot-derived term across consecutive OFDM symbols `1`,
the coefficient on differences between neighboring channel coefficients
`0.2`, noise-subtraction weight `1`, and no finite pseudo-Huber delta. Each case requests 50 outer
updates, at most 50 soft-bit sweeps per update, bit KKT tolerance `1e-8`, and
channel KKT tolerance `1e-10`.

The Windows execution identities are
`DARIA-SIMP-NORMALIZED-ERROR-RED-H2-WIN4-001` and
`DARIA-SIMP-NORMALIZED-ERROR-RED-H3-WIN4-001`. They distinguish the Windows
four-process schedule from the earlier Linux single-worker protocol; they do
not identify a new receiver.

`VERIFY_PACKAGE.bat` performs the same package and offline-runtime check
without starting receiver cases. Pressing Ctrl+C can interrupt the run;
completed atomic cases remain usable, and the main batch file resumes them.
