"""Prepare and decode one new N=1024 pilot-grid frame with the opt-in receiver."""

using Random, Statistics

include(joinpath(@__DIR__, "..", "experiments", "receiver-compatibility-n1024", "fixtures.jl"))

const F = CompatibleN1024Fixtures
const CONFIG = get(ENV, "PILOT_GRID_CONFIG", "experiments/pilot-grid-20261221/configs/n1024-p07.toml")
const HYDROPHONE = parse(Int, get(ENV, "PILOT_GRID_HYDROPHONE", "2"))
const CAPTURE = parse(Int, get(ENV, "PILOT_GRID_CAPTURE", "1"))
const SNR_DB = parse(Int, get(ENV, "PILOT_GRID_SNR_DB", "10"))
const FRAME = parse(Int, get(ENV, "PILOT_GRID_FRAME", "1"))

rt = F.load_runtime()
f = rt.modules.candidate
Base.include(f.Curve, joinpath(@__DIR__, "..", "experiments", "pilot-grid-20261221",
    "runtime", "rebecca_physical_point_nms_2pass_pilot_grid_001",
    "geometry_generalized_receiver.jl"))
pg = f.Curve.PhysicalPointNMS2PassRedCurvePilotGrid
settings = rt.paper.support.read_configuration(CONFIG)
receivers = rt.modules.replay.build_paper_receivers(settings)
code = receivers.code
graph = rt.modules.replay.paper_graph_evidence(code)
plan = pg.prepare_registered_plan(receivers.jade, settings.nbits, settings.fc, settings.fs)
lfm_config = settings.config["lfm"]
geometry = rt.paper.lfm.Geometry(fs=settings.fs,
    chirp_samples=Int(lfm_config["chirp_samples"]),
    guard_samples=Int(lfm_config["guard_samples"]),
    bandwidth=Float64(lfm_config["bandwidth_fraction"]))
pilot = replace(basename(CONFIG), ".toml" => "")
pilot_guard = rt.modules.replay.acquisition_guard(receivers.jade, settings, rt.paper.lfm)
context = (; configuration=pilot, pilot, settings, receivers, code, graph, plan,
    geometry, pilot_guard)
record = deepcopy(rt.record)
record["population"]["hydrophone"] = HYDROPHONE
record["paths"]["data_root"] = get(ENV, "DARIA_DATA_ROOT", joinpath(rt.package_root, "inputs", "data"))
capture_context = rt.worker.capture_context(record, rt.modules, rt.paper, context, CAPTURE)
replay = rt.modules.replay
support, lfm = rt.paper.support, rt.paper.lfm
capture = capture_context.capture
payload_seed = replay.gate_payload_seed(settings.seed, CAPTURE, FRAME)
noise_seed = replay.gate_noise_seed(settings.seed, CAPTURE, HYDROPHONE, FRAME)
bits = rand(MersenneTwister(payload_seed), Bool, settings.nbits)
payload = replay.JadeJcade.modulate(receivers.jade, bits, settings.fc, settings.fs)
transmitted = lfm.wrap(payload, geometry)
channel_input = support.channel_input(transmitted, capture.fs, settings.fs)
guarded = support.apply_capture(capture, channel_input;
    snapshot=capture_context.schedule.starts[FRAME])
replayed = support.modem_output(guarded, capture.fs, settings.fs)
reference_power = mean(abs2, replayed)
noise_power = reference_power / 10.0^(Float64(SNR_DB) / 10.0)
noise = sqrt(noise_power) .* randn(MersenneTwister(noise_seed), ComplexF64, length(replayed))
received = replayed + noise
acquired = lfm.acquire(received, geometry; fc=settings.fc, pilot_guard=pilot_guard)
acquired.diagnostics.acquired || error("two-arrival acquisition failed")
outcome = pg.decode_prepared(plan, acquired.waveform; time_limit=30.0)
println((config=pilot, payload_bits=length(bits), prepared_payload=plan.payload_length,
    acquired=acquired.diagnostics.acquired, status=outcome.status,
    certificate=outcome.certificate_valid, outcome_fields=propertynames(outcome),
    scrub_issues=pg.dynamic_scrub_issues(plan)))
