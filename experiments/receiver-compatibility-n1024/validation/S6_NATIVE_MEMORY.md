# S6 native workspace lifetime repair

The installed Julia 1.12.6 `SparseArrays` three-argument CHOLMOD `ldiv!` passes temporary `Ref(Y_Handle)` and `Ref(E_Handle)` objects to `solve2`, then checks the original null pointer variables. Workspaces returned through the temporary references are lost. S6 uses this call in each channel update; the other three comparison variants do not use that path.

An authenticated N=1024, rate-1/4 probe repeated S1, S2, S5 and S6 on the same p15 / Red1 / H2 / 30 dB / frame-1 input. Each decode performed 50 updates. After two full collections and a scheduler yield, each archived S6 call still added **12,226,800 native bytes and 100 native allocation blocks**. S1/S2/S5 stayed flat. The retained reference result was about 2.1 MB, immutable parity-plan count stayed at two, FFTW's deferred-plan queue stayed empty, and compiled-code size stopped growing. The diagnostic log is [s6_native_memory_before.log](s6_native_memory_before.log).

The maintained [ownership helper](../speed_s6_owned.jl) keeps the actual native handle references and releases their returned Y/E workspaces in `finally`. It borrows the same Julia solution/RHS buffers and uses the same CHOLMOD solve operation, factor, equations and update order. It does not replace any global Julia method. A strict transformation changes one call in a privately loaded S6 module; the historical archive remains byte-for-byte unchanged. The [manifest](../speed_s6_owned_manifest.toml) records archival, helper and effective-source hashes separately.

[Native regression tests](../test_speed_s6_owned.jl) run 256 repeated solves in each Float64/ComplexF64 × Int32/Int64 configuration. They require bitwise agreement, zero native byte/block growth, and cleanup after an injected exception following native allocation. Receiver-state equivalence is checked separately by [test_daria_speed_contract.jl](../test_daria_speed_contract.jl) and by every measured comparison case.

Runs before this ownership repair are diagnostic partial runs. Their timings do not establish the final speed winner. The repaired S6 is labeled **S6 / SPEED-02 (workspace ownership fix)** in reports.
