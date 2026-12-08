#!/usr/bin/env julia

# Run one authenticated campaign case through the production worker internals.
# The production CLI still enforces registered 188-case chunk boundaries; this
# helper exists only for prelaunch endpoint-policy validation.

using TOML

length(ARGS) == 3 || error(
    "usage: VALIDATE_N2048_ENDPOINT.jl START_ORDINAL STOP_ORDINAL LABEL")
start_ordinal = parse(Int, ARGS[1])
stop_ordinal = parse(Int, ARGS[2])
label = ARGS[3]
1 <= start_ordinal <= stop_ordinal <= 9_024 || error(
    "validation ordinal range is outside the campaign")
occursin(r"^validation-[a-z0-9._-]+$", label) || error(
    "validation label must start with validation-")

campaign = realpath(
    "/opt/daria-n2048-optgc-deadline-results/h1/campaign")
scaffold = realpath("/opt/daria-n2048-scaffolds/h1")
candidate = realpath(joinpath(campaign, "source-snapshot", "candidate.jl"))
worker_path = realpath(joinpath(
    campaign, "source-snapshot", "run_campaign_worker.jl"))
include(worker_path)
const CampaignWorker = RunDARIAMinimalSearchCampaignWorker

parsed = (
    campaign=campaign,
    scaffold=scaffold,
    candidate_source=candidate,
    source_sha256="9b7091d1fe9a5bf432b00668ec26026da07edf28c6e4886e87c7edac6db0690f",
    attempt_id=(
        "DARIA-SIMP-NORMALIZED-ERROR-RED-H1-" *
        "N2048-OPTGC-DEADLINE-SINGLE-003"
    ),
    ordinal_start=start_ordinal,
    ordinal_stop=stop_ordinal,
    chunk_label=label,
    worker=1,
    time_limit=60.0,
    outer_updates=50,
    bit_kkt_tolerance=1e-8,
    bit_max_sweeps=50,
    channel_kkt_tolerance=1e-10,
    rss_limit_mib=2_800,
    config=Dict{Symbol,Float64}(
        :beta => 0.8,
        :expected_variance_weight => 1.0,
        :frequency_weight => 0.2,
        :lambda => 4.0,
        :noise_subtraction => 1.0,
        :rho => 3.0,
        :temporal_weight => 1.0,
    ),
)

CampaignWorker.verify_runtime()
validation = CampaignWorker.validate_manifest(parsed)
scaffold_record = TOML.parsefile(joinpath(scaffold, "campaign.toml"))
data_root = get(ENV, "DARIA_DATA_ROOT", "")
isdir(data_root) || error("DARIA_DATA_ROOT is not a directory: $data_root")
scaffold_record["paths"]["data_root"] = realpath(data_root)
hydrophone = Int(scaffold_record["population"]["hydrophone"])
hydrophone == validation.hydrophone || error(
    "campaign and scaffold hydrophones differ")
scaffold_record["attempt_id"] == CampaignWorker.SCAFFOLD_ATTEMPTS[hydrophone] ||
    error("scaffold attempt identity differs")
environment = joinpath(
    scaffold, scaffold_record["paths"]["frozen_environment"])
realpath(dirname(Base.active_project())) == realpath(environment) || error(
    "validator must use the frozen scaffold environment")
frozen_worker = joinpath(
    scaffold,
    scaffold_record["paths"]["frozen_runtime"],
    "experiments",
    "rebecca_fast_full_red_curve_001",
    "run_worker.jl",
)
Base.include(CampaignWorker, frozen_worker)
worker = Base.invokelatest(
    getfield, CampaignWorker, :RunRebeccaFastFullRedCurveWorker)
Base.invokelatest(
    CampaignWorker.main_loaded,
    parsed,
    validation.manifest,
    scaffold_record,
    worker,
)
