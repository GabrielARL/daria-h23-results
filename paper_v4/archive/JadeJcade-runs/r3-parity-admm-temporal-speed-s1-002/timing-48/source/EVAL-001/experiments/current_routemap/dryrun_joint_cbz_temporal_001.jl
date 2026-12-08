#!/usr/bin/env julia
# Generated-data-only dry run of the complete registered ranking body on a clean
# frame of the registered p075 modem (payload seed = configuration seed +
# 90,305, a clean delay channel, no measured samples).  It never opens a Red
# capture, never creates the registered result root and never calls a receiver.
#
#   SONIQUE_ROOT=... julia --startup-file=no --project=<env> \
#     experiments/current_routemap/dryrun_joint_cbz_temporal_001.jl OUTPUT_DIRECTORY
#
# It runs the body twice: as the `red3` stage (the complete path: prior, both
# truth profiles, every neighbour and weight-four profile, the tables and the
# gate record), and as the `red2` stage, where the XFER-001 reproduction
# prerequisite must fail on a clean frame and must be recorded as such.

using JadeJcade
using Random
using Statistics
using TOML

length(ARGS) == 1 || error("usage: dryrun_joint_cbz_temporal_001.jl OUTPUT_DIRECTORY")
include(joinpath(@__DIR__, "run_joint_cbz_temporal_001.jl"))
const TR = TEMPORAL001Runner
const OUT = TR.assert_dryrun_output_path(abspath(ARGS[1]))
(ispath(OUT) || islink(OUT)) && error("output already exists: $OUT")
const R = TR.R
const B = TR.B
const CORE = TR.CORE

function clean_case(spec, paper)
    support, lfm = paper.support, paper.lfm
    settings = support.read_configuration(TR.EXPECTED_CONFIG_PATH)
    R.check_geometry(settings)
    receivers = R.build_receivers_for_case(settings)
    jade, candidate, code = receivers.jade, receivers.candidate, receivers.code
    layouts = CORE._frame_layouts(candidate, settings.fs)
    lfm_config = settings.config["lfm"]
    geometry = lfm.Geometry(fs=settings.fs,
        chirp_samples=Int(lfm_config["chirp_samples"]),
        guard_samples=Int(lfm_config["guard_samples"]),
        bandwidth=Float64(lfm_config["bandwidth_fraction"]))
    pilot_guard = R.acquisition_guard(jade, settings, lfm)
    seed = settings.seed + 90_305
    payload = rand(MersenneTwister(seed), Bool, settings.nbits)
    waveform = JadeJcade.modulate(jade, payload, settings.fc, settings.fs)
    wrapped = lfm.wrap(waveform, geometry)
    # A clean delay channel with a little noise; no measured samples.
    received = [zeros(ComplexF64, 40); wrapped; zeros(ComplexF64, 256)]
    received .+= 0.01 .* randn(MersenneTwister(seed + 1), ComplexF64, length(received))
    acquired = lfm.acquire(received, geometry; fc=settings.fc, pilot_guard)
    acquired.diagnostics.acquired || error("clean dry-run acquisition failed")
    corrected = acquired.waveform
    audit = CORE._SolverDecoderAudit(strategy=:r3_parity_admm_temporal_001_dryrun)
    candidate.decoder_audit = audit
    observations = acquisition = selected = problem = nothing
    selected_index = 0
    try
        observations = CORE._frame_observations(candidate, corrected, length(layouts))
        acquisition = CORE._joint_cz_acquisition_candidates(candidate, layouts, observations)
        selected_index = argmin([(item.pilot_score, abs(item.cfo), item.cfo)
                                 for item in acquisition])
        selected = acquisition[selected_index]
        problem = CORE._joint_cz_materialize_candidate(candidate, code, layouts,
            observations, CORE._joint_cz_problem, selected)
    finally
        candidate.decoder_audit = nothing
    end
    construction_audit = R.audit_zero(audit)
    truth = R.full_codeword(candidate, code, payload).word
    active_responses = sum(lp.neighbor_idx[response, carrier] > 0
        for lp in problem.locals for carrier in lp.active for response in axes(problem.C0, 1))
    clean_spec = TR.CaseSpec(spec.stage, spec.capture, "clean_" * spec.name, spec.hydrophone,
        spec.frame, 1, spec.snr_db, seed, seed + 1, "generated:clean-frame",
        repeat("0", 64), support.sha_payload(payload), support.sha_signal(wrapped),
        repeat("0", 64), repeat("0", 64), support.sha_signal(received),
        support.sha_signal(corrected), mean(abs2, wrapped), 1e-4,
        length(acquisition), selected_index, problem.cfo, problem.pilot_score,
        Tuple(problem.variances), R.word_sha256(truth),
        TR.complex_array_sha256(problem.C0), TR.complex_array_sha256(problem.y))
    (; spec=clean_spec, settings, jade, candidate, code, layouts, payload, problem,
       snapshot=1, reference_power=clean_spec.reference_power,
       noise_power=clean_spec.noise_power, acquisition, selected_index,
       hashes=(; payload=clean_spec.payload_sha256, transmitted=clean_spec.transmitted_sha256,
           replayed="generated", noise="generated", received=clean_spec.received_sha256,
           corrected=clean_spec.corrected_sha256),
       active_responses, construction_forbidden_call_audit=construction_audit)
end

function main()
    paper = R.load_paper_support(R.require_sonique())
    mkpath(OUT)
    # The complete path as the blind stage.
    red3_stage = joinpath(OUT, "red3")
    mkpath(red3_stage)
    case3 = Base.invokelatest(clean_case, TR.RED3, paper)
    started = time()
    completion = Base.invokelatest(TR.ranking_body, red3_stage, case3)
    completion["output_sha256"] = TR.hash_outputs(red3_stage)
    completion["elapsed_seconds"] = time() - started
    TR.write_toml(joinpath(red3_stage, "completion.toml"), completion)
    # The seen stage: on a clean frame the XFER-001 reproduction must fail after
    # the marker and be recorded.
    red2_stage = joinpath(OUT, "red2")
    mkpath(red2_stage)
    case2 = Base.invokelatest(clean_case, TR.RED2, paper)
    red2_error = nothing
    try
        Base.invokelatest(TR.ranking_body, red2_stage, case2)
    catch err
        red2_error = sprint(showerror, err)
    end
    red2_prerequisite = TOML.parsefile(joinpath(red2_stage, "prerequisite.toml"))
    red2_error !== nothing && occursin("XFER-001 truth reproduction", red2_error) &&
        red2_prerequisite["xfer_reproduction_passed"] === false &&
        red2_prerequisite["measured_work_started"] === true &&
        ispath(joinpath(red2_stage, TR.MEASURED_MARKER)) &&
        !ispath(joinpath(red2_stage, "neighbours.csv")) ||
        error("the clean-frame red2 path did not fail at the XFER-001 reproduction as registered")
    completion["temporal_profiles_numerical_passed"] === true &&
        completion["temporal_profiles_all_coupled"] === true &&
        completion["reduction_passed"] === true &&
        completion["word_identities"]["registered_rows"] == TR.NEIGHBOUR_COUNT + TR.SEARCH_K + TR.LEGACY_STRESS_K ||
        error("the clean-frame red3 path did not pass its numerical prerequisites")
    TR.write_toml(joinpath(OUT, "dryrun_summary.toml"), Dict(
        "attempt_id" => TR.ATTEMPT_ID,
        "generated_data_only" => true,
        "red_captures_opened" => false,
        "registered_result_root_created" => false,
        "receiver_run" => false,
        "bit_block_calls" => 0,
        "admm_updates" => 0,
        "red3_path" => Dict(
            "gate_passed" => completion["gate_passed"],
            "failure_class" => completion["failure_class"],
            "prerequisites_passed" => completion["prerequisites_passed"],
            "reduction_passed" => completion["reduction_passed"],
            "temporal_profiles_numerical_passed" => completion["temporal_profiles_numerical_passed"],
            "temporal_profiles_all_coupled" => completion["temporal_profiles_all_coupled"],
            "start_independence_passed" => completion["start_independence_passed"],
            "registered_rows" => completion["word_identities"]["registered_rows"],
            "minimum_temporal_profiled_gap" => completion["minimum_temporal_profiled_gap"],
            "minimum_robust_profiled_gap" => completion["minimum_robust_profiled_gap"],
            "prior_precision" => completion["prior"]["precision"],
            "prior_floor_active" => [r["floor_active"] for r in completion["prior"]["records"]],
            "maximum_temporal_iterations" => completion["neighbours"]["maximum_temporal_iterations"],
            "elapsed_seconds" => completion["elapsed_seconds"]),
        "red2_path" => Dict(
            "error" => something(red2_error, "none"),
            "xfer_reproduction_failed_as_expected" =>
                red2_error !== nothing && occursin("XFER-001 truth reproduction", red2_error) &&
                red2_prerequisite["xfer_reproduction_passed"] === false &&
                red2_prerequisite["measured_work_started"] === true)))
    println("dry run complete: red3_gate_passed=", completion["gate_passed"],
        " failure_class=", completion["failure_class"],
        " rows=", completion["word_identities"]["registered_rows"],
        " red2_xfer_failed_as_expected=",
        red2_error !== nothing && occursin("XFER-001 truth reproduction", red2_error),
        " receiver_run=false")
end

main()
