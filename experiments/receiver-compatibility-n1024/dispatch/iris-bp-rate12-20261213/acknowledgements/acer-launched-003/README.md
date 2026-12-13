# IRIS H3 startup recovery 003

The user explicitly requested launching IRIS after the first preflight stopped with a Julia 1.12 global-binding world-age error. The failed execution-001 directory remains unchanged. It has no run.toml, validation state, case receipt, saved decoder state or completion marker: no scientific case was decoded. Its files and original error are recorded in preserved-startup-failure.json. Volatile controller lock bytes are excluded from the hash inventory.

Source commit 4605e5f283b317c1ab4cb9000f0466257a290995 and every numerical file stay unchanged. The external iris_h3_startup_v2.jl entry point loads the original iris_campaign.jl, then includes its original iris_input_bundle.jl at top level before entering the original main function. This makes the bundle binding visible in Julia 1.12 function worlds. No receiver function, native stopping rule, budget, likelihood, waveform or scoring rule is replaced.

Julia documents this binding behavior at https://docs.julialang.org/en/v1.12/manual/worldage/. The bootstrap verifies its registered source hashes and writes startup_adapter.toml, binding the frozen startup manifest and bootstrap digest to the new output. The same manifest and bootstrap are required for the two-case preflight and production continuation.

The fresh output is outputs/iris-r12-h3-execution-003. H3, N=1024, rate 1/2, cases 1-6000, legacy likelihood, native 8 iterations per call and at most 4 calls are unchanged. One numerical worker and one numerical thread are used, as assigned. All canonical inputs and packages are local.

The watcher authenticates the completed 6000-case S2 predecessor, requires its workers stopped and both controller locks free, runs Python/native tests and a new real-bundle startup regression, then performs a two-case preflight. Native raw/BP equivalence, state hashes and round-trip checks, actual work counts, unchanged inputs and the measured storage reserve must pass before resuming the same new output. Failed scientific outcomes remain in the denominator. No automatic retry follows any new failed execution.

Active runner: outputs/daria-windows/runtime/python/python.exe work/iris_h3_handoff_v4.py

Safe status: outputs/daria-windows/runtime/python/python.exe work/h3_status.py

The prior scheduled handoff check has been retired while this explicit launch is supervised in the current chat. The local controller runs offline and preserves its logs and failures. Use the new output's STOP file for a graceful pause.

The intermediate launcher tests exposed a Julia comment/import syntax issue and a conditional Test macro import. Both failed test logs are preserved here; neither reached a receiver case. The corrected bootstrap passed all six real-input startup checks and all 74 native campaign tests before registration.

Production liveness was verified from both frozen owning supervisors polling their child handles, fresh advancing heartbeats, matching registered launch commands/PIDs and additional completed cases during observation. Windows denied direct OpenProcess queries from the separate sandboxed verification command; the proof records that limitation and does not claim that process-image queries succeeded.
