# Acer IRIS H3 tail launched

N=1024, rate 1/2; cases 6001–8272. Source `047ce5e2afce1acbc4822b0ef711ca55f68e41fb`. This publication authenticates 27 completed tail cases (6027 including the preserved prefix).

All source/input tests and the two-case raw/BP equality and lossless-state preflight passed. Production reuses both preflight cases. The native p05 and p15 gates both passed. Liveness was verified through the owning supervisors and advancing completed work.

One worker/thread, fully local offline runtime and inputs, unchanged receiver algorithms, legacy likelihood, native strict stopping, maximum four BP calls of eight iterations. 83 existing receiver/controller/source files are byte-identical to the baseline. All 6000 predecessor states, receipts and markers were reauthenticated before launch.

Receipts and completion markers for the snapshot are included; lossless compressed states remain locally preserved and their hashes are included. This is a partial result, not a complete 9024-case result. Cases 8273–9024 remain pending independent reference records.
