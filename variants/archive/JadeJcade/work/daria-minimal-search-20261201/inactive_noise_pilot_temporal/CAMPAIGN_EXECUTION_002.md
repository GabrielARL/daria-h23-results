# Campaign execution 002: harness-only retry

Registered 2026-12-01 after execution 001 stopped before producing a case.

- Scientific candidate and source are unchanged:
  `9930455301136f8bd4f6f9125698248f07bb909daaed2b89281ee086629821d2`.
- The authenticated anchor and five-case screen from execution 001 remain the
  launch gates. Their completion SHA-256 values are, respectively,
  `772a7c7c71ed934d921653fb05692bd0f4b87cf3b3228366d77a67315a24eea2`
  and `faf15937c618c7695368a4df144d30bbf7149e4592b70618b9c22f27180f7a89`.
- Execution 001's campaign worker stopped before case 1 because it called the
  frozen four-argument `case_identifier(pilot,capture,snr,frame)` function with
  a fifth hydrophone argument. It produced zero case results and is retained at
  `JadeJcade-runs/r3-pilot-temporal-robust-frequency-inactive-noise-major-red-h1-001/execution-001/campaign`.
- The only execution-002 change removes that fifth argument. The repaired
  worker SHA-256 is
  `2fa4b9c9c77300ff786bc4999ae595fdfa916ff6babb032acf7a6024661a3e20`.
  Every other harness file is byte-identical to execution 001.
- The receiver objective, estimator, schedule, iteration budget, inputs,
  comparison population and all full-campaign acceptance gates are unchanged.

The launched execution-002 campaign root is
`execution-001/campaign-exec-002`. Its prepared manifest SHA-256 is
`20df88f112ee488910c67303e5e517c29fe5741073b0ea02ae4477b359b6401c`.
It uses `harness-snapshot-002` and does not modify or reuse execution 001's
failed frozen campaign snapshot. A separately prepared but unlaunched root at
`execution-002/campaign` is not part of the measured execution.

The first full-campaign case, p025/s00/Red1/H1/frame1, was atomically published
with status `decoded_usable`; its result SHA-256 is
`4dec6a1ba61ae997df4fcd8579aac53c4a68c4567979e0c63c3f2b99016ccd37`.
The controller remains responsible for authenticating and aggregating the
complete population.
