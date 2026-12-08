# Robust pilot-temporal candidate: screen rejected on parity

The two-repeat p05/s30/Red1/H1/frame23 anchor passed, matching old DARIA's one
payload error and zero syndrome. The unchanged screen then stopped at its
first case, p025/s12/Red1/H1/frame42, as registered.

The candidate returned zero payload errors and valid CRC, but syndrome weight
eight. Old DARIA returned zero payload errors, valid CRC and zero syndrome.
Thus payload recovery matched on this case, but strict packet success and the
parity gate did not. All 50 numerical updates completed. Solve time was
2.704444406 seconds, allocation 2,185,810,176 bytes, and source, received-input,
fixed-bit, truth-boundary and resource checks passed.

Close this candidate on the screen's parity gate. The remaining four screen
cases were not run, and no full campaign was launched. Do not reinterpret the
gate as payload-only, increase the update budget, tune delta or silently add
the remaining old objective term. Continue with a post-output diagnostic of
the remaining non-payload bit/parity disagreement under the current robust,
pilot-only coupled objective. A successor requires a new causal registration.

- Source SHA-256:
  `ea74cf2fa57bf2d2fc4b3ac12b7e01c7ec4958a03052d148c79a44a9bb730ce2`.
- Screen completion SHA-256:
  `2e9a0a63b6f891a3f7bf67fe6a0107bcaa7eb9ccc623d909d27121a97590a29f`.
- Failed-case receipt SHA-256:
  `30edfa3954c76f4e148937e51bf2901aea20e018748d2ae65f53fe69280ff5f5`.
- Artifact root:
  `/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-pilot-temporal-robust-major-red-h1-001/execution-001/screen5/`.
