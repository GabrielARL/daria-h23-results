using SHA, TOML

include(joinpath(@__DIR__, "baseline_worker.jl"))
const W = PilotGridBaselineWorker

length(ARGS) == 2 || error("usage: reconstruction_canary.jl REGISTRATION OUTPUT")
registration = TOML.parsefile(ARGS[1])
W.verify_lock(registration)
W.verify_files(registration["source_files"])
W.verify_files(registration["capture_files"])
Base.include(Main, joinpath(registration["source_root"], "fixtures.jl"))
const F = CompatibleN1024Fixtures
rt = W.call(F.load_runtime; package_root=registration["package_root"])
fixture = withenv("DARIA_DATA_ROOT" => registration["data_root"]) do
    W.call(F.authenticated_fixture, rt; rate="1/4", pilot="p05", hydrophone=2,
           capture=1, snr_db=18, frame=1)
end
context = merge(fixture.context, (baselines=W.call(rt.modules.replay.paper_baselines,
                fixture.context.settings, fixture.context.code),))
cc = W.build_capture(rt, context, registration, 2, 1)
clean = W.clean_frame(rt, context, cc, 2, 1, 1)
noise_power = clean.power / 10.0^1.8
noise = sqrt(noise_power) .* clean.unit
received = clean.replayed + noise
acquired = W.call(rt.paper.lfm.acquire, received, context.geometry;
                 fc=context.settings.fc, pilot_guard=context.pilot_guard)
acquired.diagnostics.acquired || error("canary acquisition failed")
support = rt.paper.support
actual = Dict(
    "payload_sha256" => W.call(support.sha_payload, clean.bits),
    "transmitted_sha256" => W.call(support.sha_signal, clean.transmitted),
    "replayed_sha256" => W.call(support.sha_signal, clean.replayed),
    "noise_sha256" => W.call(support.sha_signal, noise),
    "received_sha256" => W.call(support.sha_signal, received),
    "corrected_sha256" => W.call(support.sha_signal, acquired.waveform))
expected = Dict(key => fixture.identity[key] for key in keys(actual))
actual == expected || error("canonical reconstruction differs: " *
                           join([key for key in keys(actual) if actual[key] != expected[key]], ","))
W.verify_files(registration["source_files"])
W.verify_lock(registration)
W.write_toml(ARGS[2], Dict("status"=>"passed", "scope"=>"canonical_p05_reconstruction_canary",
    "case_id"=>"p05-snr18-red1-h2-f01", "run_sha256"=>W.sha_file(ARGS[1]),
    "actual"=>actual, "reference"=>expected, "compared_hashes"=>6,
    "extra_grid_archived_bytes_authenticated"=>false, "completed_utc"=>W.utcnow()))
println("CANARY_PASSED six canonical physical-array hashes")
