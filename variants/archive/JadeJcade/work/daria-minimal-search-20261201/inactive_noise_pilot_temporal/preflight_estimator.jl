#!/usr/bin/env julia

# Estimator preflight for
# R3-PILOT-TEMPORAL-ROBUST-FREQUENCY-INACTIVE-NOISE-MAJOR-RED-H1-001.
#
# It drives the frozen harness snapshot up to the materialized receiver
# problem of the anchor frame and of the first screen frame, and evaluates
# only the candidate's estimator and temporal prior.  It executes no receiver
# solve and no bit, channel, replica or dual update.  It never reads the
# transmitted bits or the injected noise power: of each reconstructed case it
# uses the case identifier, the corrected waveform and the acquisition record.

using Dates
using LinearAlgebra
using SHA
using TOML

const PREFLIGHT_DIR = @__DIR__
include(joinpath(PREFLIGHT_DIR, "harness-snapshot", "run_profile.jl"))
const R = RunDARIAMinimalSearchProfile
const A = R.Adapter

const ATTEMPT_ID =
    "R3-PILOT-TEMPORAL-ROBUST-FREQUENCY-INACTIVE-NOISE-MAJOR-RED-H1-001"
const CAMPAIGN = "/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/rebecca-fast-full-red-h1-curve-001-a3"
const CANDIDATE = joinpath(PREFLIGHT_DIR,
    "inactive_noise_pilot_temporal_parity_admm.jl")
const REGISTERED_CONFIG = Dict{Symbol,Float64}(
    :lambda => 4.0, :beta => 0.8, :expected_variance_weight => 1.0,
    :rho => 3.0, :temporal_weight => 1.0, :delta => 0.926,
    :frequency_weight => 0.2, :noise_subtraction => 1.0)

# Registered in the experiment card from
# DARIA-FRONTEND-NOISE-TRANSFER-DIAGNOSTIC-001 (precomparison a542d4bd...).
const SCREEN_CASE = "p025-snr12-red1-h1-f42"
const ANCHOR_CASE = "p05-snr30-red1-h1-f23"
const REGISTERED_ESTIMATE = 0.08937347717084106
const REGISTERED_PRECISION = [9.876995715482332, 3.6910466059786473,
                              6.538693375520583, 5.7482596587116]
const RELATIVE_TOLERANCE = 1.0e-10

length(ARGS) == 2 && ARGS[1] == "--out" || error("usage: --out DIRECTORY")
const OUT = abspath(ARGS[2])
ispath(OUT) && error("refusing to replace existing output: $OUT")

const SOURCE_SHA256 = R.sha_file(CANDIDATE)
const JULIA_EXECUTABLE = R.verify_runtime()
const REGISTRY = TOML.parsefile(joinpath(PREFLIGHT_DIR, "harness-snapshot",
    "cases.toml"))
const SOURCES = Dict(
    "preflight" => R.sha_file(@__FILE__),
    "runner" => R.sha_file(joinpath(PREFLIGHT_DIR, "harness-snapshot",
        "run_profile.jl")),
    "adapter" => R.sha_file(joinpath(PREFLIGHT_DIR, "harness-snapshot",
        "receiver_adapter.jl")),
    "cases" => R.sha_file(joinpath(PREFLIGHT_DIR, "harness-snapshot",
        "cases.toml")),
    "candidate" => SOURCE_SHA256,
    "card" => R.sha_file(joinpath(PREFLIGHT_DIR, "EXPERIMENT_CARD.md")))

const CAMPAIGN_RECORD = TOML.parsefile(joinpath(CAMPAIGN, "campaign.toml"))
CAMPAIGN_RECORD["attempt_id"] == "REBECCA-FAST-FULL-RED-CURVE-001" ||
    error("preflight requires the authenticated 9,024-case scaffold")
Int(CAMPAIGN_RECORD["population"]["hydrophone"]) == 1 ||
    error("preflight requires hydrophone 1")
realpath(dirname(Base.active_project())) == realpath(joinpath(CAMPAIGN,
    CAMPAIGN_RECORD["paths"]["frozen_environment"])) ||
    error("preflight must use the frozen campaign environment")

Base.include(R, joinpath(CAMPAIGN, CAMPAIGN_RECORD["paths"]["frozen_runtime"],
    "experiments", "rebecca_fast_full_red_curve_001", "run_worker.jl"))
const WORKER = Base.invokelatest(getfield, R,
    :RunRebeccaFastFullRedCurveWorker)
const GENERIC = Base.invokelatest(getfield, WORKER, :Generic)
const ENTRIES = Base.invokelatest(GENERIC.source_lock_entries, CAMPAIGN,
    CAMPAIGN_RECORD)
Base.invokelatest(GENERIC.verify_frozen, CAMPAIGN, ENTRIES)
const REFERENCE_PATH = joinpath(CAMPAIGN,
    CAMPAIGN_RECORD["paths"]["reference_index"])
Base.invokelatest(GENERIC.sha_file, REFERENCE_PATH) ==
    CAMPAIGN_RECORD["provenance"]["reference_index_sha256"] ||
    error("reference index changed")
const REFERENCE = Base.invokelatest(GENERIC.load_reference, REFERENCE_PATH)
const MODULES = Base.invokelatest(WORKER.load_modules,
    joinpath(CAMPAIGN, CAMPAIGN_RECORD["paths"]["frozen_runtime"]),
    CAMPAIGN_RECORD["decoder"])
const PAPER = Base.invokelatest(GENERIC.load_support_latest,
    joinpath(CAMPAIGN, CAMPAIGN_RECORD["paths"]["frozen_sonique"]))
const COORDINATE = Base.invokelatest(
    () -> MODULES.candidate.CAJODE.CoordinateADMM)
const SOLVER = Base.invokelatest(A.load_solver!, COORDINATE, CANDIDATE,
    SOURCE_SHA256)

const PROFILE = A.ReceiverProfile(attempt_id=ATTEMPT_ID,
    source_sha256=SOURCE_SHA256, config=REGISTERED_CONFIG)
const CONFIG = Base.invokelatest(A.solver_config, SOLVER, PROFILE)
const PARENT_PROFILE = A.ReceiverProfile(attempt_id=ATTEMPT_ID,
    source_sha256=SOURCE_SHA256,
    config=merge(REGISTERED_CONFIG,
        Dict{Symbol,Float64}(:noise_subtraction => 0.0)))
const PARENT_CONFIG = Base.invokelatest(A.solver_config, SOLVER,
    PARENT_PROFILE)

relative_difference(value, reference) =
    abs(value - reference) / max(abs(reference), floatmin(Float64))

function case_spec(case_id)
    matches = [case for case in REGISTRY["cases"]
               if String(case["case_id"]) == case_id]
    length(matches) == 1 || error("case $case_id is not registered once")
    only(matches)
end

function evaluate_case(case_id)
    spec = case_spec(case_id)
    configuration = String(spec["configuration"])
    context = WORKER.configuration_context(
        CAMPAIGN, CAMPAIGN_RECORD, MODULES, PAPER, configuration)
    capture = WORKER.capture_context(
        CAMPAIGN_RECORD, MODULES, PAPER, context, Int(spec["capture"]))
    case = WORKER.reconstruct_frame(
        MODULES, PAPER, context, capture, REFERENCE,
        Float64(spec["snr_db"]), Int(spec["frame"]))
    case.case_id == case_id || error("reconstructed the wrong case")
    frontend = R.frontend_record(case, context)
    waveform = copy(case.waveform)
    before = copy(waveform)
    # Same decoder-audit bracket as the adapter's decode path.
    receiver_core = A.JadeJcade.ReceiverCore
    context.plan.modem.decoder_audit === nothing || error(
        "a decoder audit is already active")
    audit = receiver_core._SolverDecoderAudit(
        strategy=:daria_minimal_search_parity_admm)
    context.plan.modem.decoder_audit = audit
    materialized = try
        A._materialize_problem(context.plan, waveform)
    finally
        context.plan.modem.decoder_audit = nothing
    end
    A._audit_record(receiver_core, audit).zero || error(
        "materialization invoked a decoder path")
    waveform == before || error("materialization modified the waveform")
    problem = materialized.problem
    isempty(Base.invokelatest(MODULES.scrub, context.plan)) || error(
        "prepared plan retained dynamic state")

    estimate = Base.invokelatest(
        getfield(SOLVER, :inactive_noise_estimate), problem, frontend)
    estimated = Base.invokelatest(
        getfield(SOLVER, :pilot_temporal_context), problem, CONFIG;
        frontend)
    parent = Base.invokelatest(
        getfield(SOLVER, :pilot_temporal_context), problem, PARENT_CONFIG)
    estimated.noise_estimate.noise_input_estimate ==
        estimate.noise_input_estimate || error(
            "context estimate differs from the direct estimate")
    estimated.noise_subtraction === :frontend_normalized_inactive_bins ||
        error("the registered subtraction is not active")
    !estimated.noise_metadata_used || error("noise metadata was used")
    record = Dict{String,Any}(
        "case_id" => case_id,
        "configuration" => configuration,
        "corrected_sha256" => String(case.input_record["corrected_sha256"]),
        "received_sha256" => String(case.input_record["received_sha256"]),
        "frontend" => Dict{String,Any}(
            String(name) => getproperty(frontend, name)
            for name in propertynames(frontend)),
        "selected_residual_cfo_subcarriers" => Float64(problem.cfo),
        "selected_candidate_index" => materialized.selected_index,
        "fft_length" => size(problem.y, 1),
        "symbols" => length(problem.locals),
        "inactive_bins" => estimate.inactive_bins,
        "inactive_bin_count" => estimate.inactive_bin_count,
        "row_gains" => estimate.row_gains,
        "bin_energies" => estimate.bin_energies,
        "numerator" => estimate.numerator,
        "total_gain" => estimate.total_gain,
        "pooled_gain_per_bin_over_N" => estimate.pooled_gain_per_bin_over_N,
        "noise_input_estimate" => estimate.noise_input_estimate,
        "pilot_noise" => estimate.pilot_noise,
        "scales" => estimate.scales,
        "problem_variances" => Float64.(problem.variances),
        "estimated_precision" => Float64.(estimated.precision),
        "estimated_floor_active" =>
            Bool[Bool(item.floor_active) for item in estimated.records],
        "estimated_raw" => Float64[item.raw for item in estimated.records],
        "estimated_noise" => Float64[item.noise for item in estimated.records],
        "estimated_floor" => Float64[item.floor for item in estimated.records],
        "zero_subtraction_precision" => Float64.(parent.precision),
        "zero_subtraction_floor_active" =>
            Bool[Bool(item.floor_active) for item in parent.records],
        "receiver_solves" => 0,
        "outer_updates" => 0,
        "transmitted_bits_read" => false,
        "injected_noise_read" => false,
    )
    record
end

mkpath(dirname(OUT))
const STAGING = OUT * ".staging-$(getpid())"
ispath(STAGING) && error("staging path exists: $STAGING")
mkpath(STAGING)

const RECORDS = Dict{String,Any}()
for case_id in (SCREEN_CASE, ANCHOR_CASE)
    RECORDS[case_id] = Base.invokelatest(evaluate_case, case_id)
end

const SCREEN = RECORDS[SCREEN_CASE]
const ESTIMATE_DIFFERENCE = relative_difference(
    SCREEN["noise_input_estimate"], REGISTERED_ESTIMATE)
const PRECISION_DIFFERENCE = maximum(relative_difference.(
    SCREEN["estimated_precision"], REGISTERED_PRECISION))
const CONSISTENT = length(SCREEN["estimated_precision"]) ==
    length(REGISTERED_PRECISION) &&
    ESTIMATE_DIFFERENCE <= RELATIVE_TOLERANCE &&
    PRECISION_DIFFERENCE <= RELATIVE_TOLERANCE

Base.invokelatest(GENERIC.verify_frozen, CAMPAIGN, ENTRIES)
for (name, path) in (
        "preflight" => @__FILE__,
        "runner" => joinpath(PREFLIGHT_DIR, "harness-snapshot",
            "run_profile.jl"),
        "adapter" => joinpath(PREFLIGHT_DIR, "harness-snapshot",
            "receiver_adapter.jl"),
        "cases" => joinpath(PREFLIGHT_DIR, "harness-snapshot", "cases.toml"),
        "candidate" => CANDIDATE,
        "card" => joinpath(PREFLIGHT_DIR, "EXPERIMENT_CARD.md"))
    R.sha_file(path) == SOURCES[name] || error("$name changed during preflight")
end

const SUMMARY = Dict{String,Any}(
    "schema_version" => 1,
    "kind" => "estimator preflight: no receiver solve, no truth access",
    "attempt_id" => ATTEMPT_ID,
    "status" => CONSISTENT ? "preflight_passed" : "preflight_failed",
    "registered_screen_case" => SCREEN_CASE,
    "registered_noise_input_estimate" => REGISTERED_ESTIMATE,
    "registered_precision" => REGISTERED_PRECISION,
    "relative_tolerance" => RELATIVE_TOLERANCE,
    "screen_estimate_relative_difference" => ESTIMATE_DIFFERENCE,
    "screen_precision_maximum_relative_difference" => PRECISION_DIFFERENCE,
    "screen_consistency_passed" => CONSISTENT,
    "anchor_estimate_compared_with_injected_noise" => false,
    "registered_config" => Dict(String(key) => value
        for (key, value) in REGISTERED_CONFIG),
    "source_sha256" => SOURCES,
    "julia_executable" => JULIA_EXECUTABLE,
    "julia_version" => string(VERSION),
    "cases" => RECORDS,
    "finished_utc" => string(now(UTC)),
)
open(joinpath(STAGING, "preflight.toml"), "w") do io
    TOML.print(io, SUMMARY; sorted=true)
end
mv(STAGING, OUT)
println("estimator preflight $(SUMMARY["status"]): $OUT")
println("screen noise_input_estimate=$(SCREEN["noise_input_estimate"]) ",
    "relative_difference=$ESTIMATE_DIFFERENCE")
println("screen precision=$(SCREEN["estimated_precision"]) ",
    "maximum_relative_difference=$PRECISION_DIFFERENCE")
println("anchor noise_input_estimate=",
    RECORDS[ANCHOR_CASE]["noise_input_estimate"],
    " precision=", RECORDS[ANCHOR_CASE]["estimated_precision"],
    " zero_subtraction_precision=",
    RECORDS[ANCHOR_CASE]["zero_subtraction_precision"])
exit(CONSISTENT ? 0 : 3)
