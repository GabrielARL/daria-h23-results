"""N=2048 pilot-grid DARIA smoke test using a generated receiver-independent frame."""

using Random, Statistics, Dates
include(joinpath(@__DIR__, "..", "experiments", "receiver-compatibility-n2048",
    "dispatch", "rate14-20261217", "implementation", "r14_worker_fixtures.jl"))
include(joinpath(@__DIR__, "..", "experiments", "receiver-compatibility-n1024", "daria_adapter.jl"))
include(joinpath(@__DIR__, "..", "experiments", "receiver-compatibility-n1024", "iris_campaign.jl"))

const F = CompatibleN2048Fixtures
const CONFIG = get(ENV, "PILOT_GRID_CONFIG", "experiments/pilot-grid-20261221/configs/n2048-p07.toml")
const HYDROPHONE = parse(Int, get(ENV, "PILOT_GRID_HYDROPHONE", "2"))
const CAPTURE = parse(Int, get(ENV, "PILOT_GRID_CAPTURE", "1"))
const SNR_DB = parse(Int, get(ENV, "PILOT_GRID_SNR_DB", "10"))
const FRAME = parse(Int, get(ENV, "PILOT_GRID_FRAME", "1"))
const RECEIVER = Symbol(get(ENV, "PILOT_GRID_RECEIVER", "daria"))

rt = F.load_runtime()
settings = rt.paper.support.read_configuration(CONFIG)
receivers = rt.modules.replay.build_paper_receivers(settings)
code = receivers.code
graph = rt.modules.replay.paper_graph_evidence(code)
layouts = rt.core._frame_layouts(receivers.jade, settings.fs)
plan = (; modem=receivers.jade, code, layouts, payload_length=settings.nbits,
    fc=settings.fc, fs=settings.fs)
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
fixture_rate = occursin("r05", pilot) ? "1/2" : "1/4"
fixture = (; runtime=rt, context, case=(; waveform=acquired.waveform,
    noise_power, case_id="$pilot-snr$(SNR_DB)-red$(CAPTURE)-h$(HYDROPHONE)-f$(FRAME)",
    diagnostics=acquired.diagnostics), identity=Dict("snr_db" => Float64(SNR_DB)),
    truth=bits, rate=fixture_rate)
ctx = F.decoder_context(fixture; iterations=50)
result = if RECEIVER === :daria
    CompatibleDARIA.decode_variant(:speed_s2, ctx; optimized=true)
else
    iris_context = IRISCampaign.prepare_context(fixture, Dict{Symbol,Any}())
    IRISCampaign.IA.decode_variant(:iris_bp, iris_context; optimized=true)
end
if haskey(ENV, "PILOT_GRID_OUTPUT")
    output = ENV["PILOT_GRID_OUTPUT"]
    csv = joinpath(output, "results.csv")
    payload_errors = count(result.payload .!= bits)
    syndrome = hasproperty(result, :syndrome) ? result.syndrome : -1
    known = hasproperty(result, :known_bits_valid) ? result.known_bits_valid : false
    strict = payload_errors == 0 && syndrome == 0 && known
    numerical = hasproperty(result, :numerical_status) ? result.numerical_status : :unknown
    solve = hasproperty(result, :solve_seconds) && result.solve_seconds !== nothing ? result.solve_seconds : "missing"
    elapsed = hasproperty(result, :decode_seconds) ? result.decode_seconds : "missing"
    allocated = hasproperty(result, :allocated_bytes) ? result.allocated_bytes : "missing"
    gc = hasproperty(result, :gc_seconds) ? result.gc_seconds : "missing"
    pilot_id = replace(replace(pilot, "n2048-r05-" => ""), "n2048-" => "")
    rate = occursin("r05", pilot) ? "1/2" : "1/4"
    row = ["$pilot_id-snr$(lpad(SNR_DB,2,'0'))-red$(CAPTURE)-h$(HYDROPHONE)-f$(lpad(FRAME,2,'0'))",
        pilot, 2048, rate, RECEIVER, HYDROPHONE, CAPTURE, SNR_DB, FRAME, length(bits),
        payload_errors, syndrome, known, strict, numerical, solve, elapsed, allocated, gc, string(now(UTC))]
    open(csv, "a") do io
        println(io, join(string.(row), ",")); flush(io)
    end
end
println((config=pilot, payload_bits=length(bits), acquired=true,
    status=result.numerical_status,
    accepted=hasproperty(result, :accepted) ? result.accepted : strict,
    fields=propertynames(result),
    payload_errors=count(result.word .!= bits), input_digest=F.input_digest(ctx)))
