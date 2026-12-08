module DariaSpeed02Policy

using SHA

const ATTEMPT_ID = "DARIA-N2048-R14-3PILOT-12PAIR-SPEED02-002"
const IMPLEMENTATION_ID = "DARIA-SPEED-02"
const OUTPUT_IDENTITY = "daria_speed_02_s3_policy"
const SCHEDULE_ID = "R3-PARITY-ADMM-TEMPORAL-SPEED-S3-001"
const STOPPING_POLICY_INPUT = "specified_snr_db"
const LOW_SNR_THRESHOLD_DB = 2.0
const LOW_SNR_MAXIMUM_UPDATES = 10
const NORMAL_MAXIMUM_UPDATES = 50

const ROOT = normpath(joinpath(@__DIR__, ".."))
const SOURCE_ROOT = joinpath(ROOT, "frozen", "daria_speed_02")
const SOURCE_HASHES = Dict(
    "current_routemap/joint_cbz_coordinate_admm.jl" =>
        "23115d0aef0ddb73a231e8428906f14c754e5790d04d1c1efcbd884b16d5ab84",
    "current_routemap/joint_cbz_robust_admm.jl" =>
        "14fa3762e0f124d998b5a268ee069948aa9dc2835695b04a5e84ff522d7590a0",
    "current_routemap/joint_cbz_temporal_admm.jl" =>
        "10b30829be4cc0673dfa3ac5a9ce98ab2ea863f545bed17658fd88547558bea8",
    "current_routemap/joint_cbz_temporal_receiver.jl" =>
        "47f94e61203c48a9ebb9f3b72308a992fc6333e198006621f6e28ab5668dc35c",
    "current_routemap/joint_cbz_temporal_speed_s1.jl" =>
        "eae91e2f745e8b443a90774d00566898b078a59c84576aac1a431a860b147caa",
    "current_routemap/joint_cbz_temporal_speed_s2.jl" =>
        "f936ab65bffb2e6ad70f0713fbb61a3be72db9715a8c8965e0bcf0ffabd33cdd",
    "current_routemap/joint_cbz_temporal_speed_s5.jl" =>
        "7d95c8ad429bd14284eb2500a6c6ab16feed0f1f4e3df4aa971403729328f773",
    "current_routemap/joint_cbz_temporal_speed_s6.jl" =>
        "75343b944a9bad45200767919cac348b4ab2cbca39a36a89534fe64dc8ef02d7",
    "jade_red12/joint_parity_admm.jl" =>
        "6abad6f921e08ba5fbd8507f19d7004bbfc316ab3cff336718bf31505869573b",
)
const NUMERICAL_CLOSURE_SHA256 =
    "b9775e1d11e5d6e64f1fe69f1d195d3026a4ee86c1ac696e0d6a21c75fa87192"
const SPEED02_SOURCE_SHA256 = SOURCE_HASHES[
    "current_routemap/joint_cbz_temporal_speed_s6.jl"]

sha_file(path) = bytes2hex(open(SHA.sha256, path))

function source_files()
    observed = String[]
    for (directory, _, files) in walkdir(SOURCE_ROOT)
        for file in files
            path = joinpath(directory, file)
            isfile(path) || continue
            push!(observed, replace(relpath(path, SOURCE_ROOT), '\\' => '/'))
        end
    end
    sort!(observed)
end

function verify_sources(stage::AbstractString)
    isdir(SOURCE_ROOT) || error("$stage: frozen SPEED-02 source root is missing")
    expected = sort!(collect(keys(SOURCE_HASHES)))
    source_files() == expected || error(
        "$stage: frozen SPEED-02 source population changed")
    lines = String[]
    for relative in expected
        path = joinpath(SOURCE_ROOT, relative)
        observed = sha_file(path)
        observed == SOURCE_HASHES[relative] || error(
            "$stage: frozen SPEED-02 source changed: $relative")
        push!(lines, "cajode/src/$relative\t$observed")
    end
    closure = bytes2hex(SHA.sha256(codeunits(join(lines, '\n') * "\n")))
    closure == NUMERICAL_CLOSURE_SHA256 || error(
        "$stage: SPEED-02 numerical closure digest changed")
    (; stage=String(stage), source_root=realpath(SOURCE_ROOT),
       speed02_sha256=SPEED02_SOURCE_SHA256,
       numerical_closure_sha256=closure,
       files=Dict(relative => SOURCE_HASHES[relative] for relative in expected))
end

const PRELOAD_VERIFICATION = verify_sources("pre-module-load")

module CandidateStack end
Base.include(CandidateStack, joinpath(SOURCE_ROOT, "current_routemap",
    "joint_cbz_temporal_speed_s6.jl"))
const S6 = CandidateStack.JointCBZTemporalSpeedS6

S6.S5.S2.S1.RX.JC.Parity === S6.JC.Parity || error(
    "DARIA-SPEED-02 did not load one independent parity type stack")

"""Return the retained SPEED-S3 ceiling for a finite specified SNR."""
function maximum_updates(specified_snr_db::Real)
    snr = Float64(specified_snr_db)
    isfinite(snr) || throw(ArgumentError("specified SNR must be finite"))
    snr <= LOW_SNR_THRESHOLD_DB ?
        LOW_SNR_MAXIMUM_UPDATES : NORMAL_MAXIMUM_UPDATES
end

function stopping_policy_record()
    (; schedule_attempt_id=SCHEDULE_ID,
       stopping_policy_input=STOPPING_POLICY_INPUT,
       low_snr_threshold_db=LOW_SNR_THRESHOLD_DB,
       low_snr_maximum_updates=LOW_SNR_MAXIMUM_UPDATES,
       normal_maximum_updates=NORMAL_MAXIMUM_UPDATES,
       maximum_updates_ceiling=NORMAL_MAXIMUM_UPDATES,
       strict_acceptance_early_stopping=true)
end

"""Rebuild the registered configuration in the independent SPEED-02 types."""
function candidate_config(frozen)
    source_jc = frozen.robust.jc
    jc = S6.JC.Config(
        expected_variance_weight=source_jc.expected_variance_weight,
        channel_anchor_weight=source_jc.channel_anchor_weight,
        channel_smoothness_weight=source_jc.channel_smoothness_weight,
        beta=source_jc.beta,
        rho=source_jc.rho)
    robust = S6.JR.RobustConfig(jc, frozen.robust.delta)
    prior = S6.JT.TemporalPrior(
        frozen.prior.gain, frozen.prior.precision)
    S6.JT.TemporalConfig(robust, prior)
end

function config_values(config)
    jc = config.robust.jc
    (; expected_variance_weight=jc.expected_variance_weight,
       channel_anchor_weight=jc.channel_anchor_weight,
       channel_smoothness_weight=jc.channel_smoothness_weight,
       beta=jc.beta, rho=jc.rho,
       delta=config.robust.delta,
       prior_gain=copy(config.prior.gain),
       prior_precision=copy(config.prior.precision))
end

"""
Run DARIA-SPEED-02 under the retained SPEED-S3 specified-SNR policy.

The wrapper consumes `specified_snr_db`; that campaign metadata is never
forwarded to S6. An explicit iteration count is accepted only when it equals
the frozen policy ceiling.
"""
function solve(problem, initial_C, initial_b;
               frozen_config,
               specified_snr_db::Real,
               iterations::Union{Nothing,Integer}=nothing,
               kwargs...)
    expected = maximum_updates(specified_snr_db)
    requested = iterations === nothing ? expected : Int(iterations)
    requested == expected || throw(ArgumentError(
        "iteration budget $requested does not match the SPEED-S3 policy " *
        "($expected at specified SNR $(Float64(specified_snr_db)) dB)"))
    config = candidate_config(frozen_config)
    config_values(config) == config_values(frozen_config) || error(
        "registered configuration changed during SPEED-02 type conversion")
    plan = Base.invokelatest(S6.JC.prepare, problem)
    cache = Base.invokelatest(S6.SolveCache)
    result = Base.invokelatest(S6.solve,
        problem, initial_C, initial_b;
        plan, config, cache, iterations=expected, kwargs...)
    evaluation = Base.invokelatest(S6.evaluation_record, cache)
    (; result, cache, evaluation, plan, config,
       maximum_updates=expected,
       specified_snr_db=Float64(specified_snr_db))
end

function assert_result(solved)
    result = solved.result
    expected = solved.maximum_updates
    result.trace.iterations_requested == expected || error(
        "SPEED-02 trace requested another update ceiling")
    0 <= result.trace.iterations_run <= result.trace.update_attempts <= expected ||
        error("SPEED-02 trace exceeded its update ceiling")
    hasproperty(result, :workspace_counters) || error(
        "SPEED-02 workspace audit is absent")
    counters = result.workspace_counters
    counters.bit_workspace_builds == 1 || error(
        "SPEED-02 did not build one bit workspace")
    counters.bit_workspace_refills == result.trace.update_attempts || error(
        "SPEED-02 bit-workspace refills differ from update attempts")
    counters.csc_pattern_builds == 1 || error(
        "SPEED-02 did not build one bit-CSC pattern")
    counters.csc_numeric_refills == max(result.trace.update_attempts - 1, 0) ||
        error("SPEED-02 bit-CSC refill count changed")
    counters.csc_topology_checks == result.trace.update_attempts || error(
        "SPEED-02 bit-CSC topology-check count changed")
    counters.csc_poison_events == 0 && counters.csc_fallbacks == 0 &&
        counters.csc_poisoned == false || error(
            "SPEED-02 bit-CSC cache poisoned or fell back")
    solved.evaluation.evaluation_cache_builds == 1 || error(
        "SPEED-02 did not build one evaluation cache")
    solved.evaluation.channel_buffer_resizes <= 1 || error(
        "SPEED-02 channel buffers were repeatedly resized")
    true
end

function source_record()
    verification = verify_sources("source-record")
    (; implementation_id=IMPLEMENTATION_ID,
       output_identity=OUTPUT_IDENTITY,
       schedule_attempt_id=SCHEDULE_ID,
       speed02_sha256=SPEED02_SOURCE_SHA256,
       numerical_closure_sha256=verification.numerical_closure_sha256,
       numerical_files=verification.files,
       policy=stopping_policy_record())
end

export ATTEMPT_ID, IMPLEMENTATION_ID, OUTPUT_IDENTITY, SCHEDULE_ID,
       STOPPING_POLICY_INPUT, LOW_SNR_THRESHOLD_DB,
       LOW_SNR_MAXIMUM_UPDATES, NORMAL_MAXIMUM_UPDATES,
       SOURCE_ROOT, SOURCE_HASHES, NUMERICAL_CLOSURE_SHA256,
       SPEED02_SOURCE_SHA256, S6, verify_sources, maximum_updates,
       stopping_policy_record, candidate_config, config_values, solve,
       assert_result, source_record

end # module
