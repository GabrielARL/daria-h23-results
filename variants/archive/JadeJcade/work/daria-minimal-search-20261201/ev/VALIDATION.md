# R3-LS-BETA-EV-PARITY-ADMM-RED-H1-001: implementation validation

The scientific preregistration is `../SEARCH_PLAN.md`. This file records
implementation checks completed before the first received-data measurement.

- Candidate source SHA-256:
  `6ffaa56c30f98bbb6f4ca45473933f7cc259175c12aa0a92d3daf076b02f54b2`.
- Focused test SHA-256:
  `5a99ac283b59474170c3e9096aceadbc78d68c032f53049b898f04143a7dc4ad`.
- Julia 1.12.6, one thread, exact frozen replay environment:
  `/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/rebecca-fast-full-red-h1-curve-001-a3/frozen/environment`.
- Focused tests: 52/52 passed. Coverage includes a manually evaluated
  objective, bit derivatives and curvature, finite differences, independently
  constructed dense channel normal equations, unequal symbol variances,
  fixed pilots, block descent, KKT residuals, and reduction to the frozen
  LS implementation when both beta and expected-variance weights are zero.
- An earlier test-fixture assertion incorrectly expected explicit fixed pilot
  tones in a before-encoding fixture. It was corrected by adding an
  outer-comb fixture. No receiver equation was changed for that correction.

These are implementation checks, not evidence of BER performance. The
registered anchor and cross-capture screen must still pass before launch.
