using Printf
using Random
using Statistics

const package_root = get(ENV, "DARIA_PACKAGE_ROOT", "")
isempty(package_root) && error("DARIA_PACKAGE_ROOT is required")
const data_root = get(ENV, "DARIA_DATA_ROOT", joinpath(package_root, "inputs", "data"))
const repository_root = get(ENV, "DARIA_REPO_ROOT", "")
isempty(repository_root) && error("DARIA_REPO_ROOT is required")
const output_path = get(ENV, "DARIA_H3_REFERENCE_OUTPUT", "")
isempty(output_path) && error("DARIA_H3_REFERENCE_OUTPUT is required")
const limit = parse(Int, get(ENV, "DARIA_H3_REFERENCE_LIMIT", "0"))
const only_capture = parse(Int, get(ENV, "DARIA_H3_REFERENCE_CAPTURE", "0"))
const only_configuration = get(ENV, "DARIA_H3_REFERENCE_CONFIGURATION", "")
const frame_start = parse(Int, get(ENV, "DARIA_H3_REFERENCE_FRAME_START", "1"))
const frame_end = parse(Int, get(ENV, "DARIA_H3_REFERENCE_FRAME_END", "47"))

include(joinpath(repository_root, "experiments", "receiver-compatibility-n1024", "fixtures.jl"))
const F = CompatibleN1024Fixtures

csv_row(values) = join(string.(values), ",")

function build_reference()
    runtime = F.load_runtime(package_root=package_root)
    replay = runtime.modules.replay
    support = runtime.paper.support
    replay_lane = Base.invokelatest(getfield, support, :ReplayLane)
    jadejcade = Base.invokelatest(getfield, replay, :JadeJcade)
    modulate = Base.invokelatest(getfield, jadejcade, :modulate)
    lfm = runtime.paper.lfm
    record = deepcopy(runtime.record)
    record["population"]["hydrophone"] = 3
    record["paths"]["data_root"] = realpath(data_root)

    mkpath(dirname(output_path))
    header = [
        "case_id", "configuration", "pilot_id", "capture", "hydrophone",
        "snr_db", "frame", "snapshot", "payload_seed", "noise_seed",
        "payload_bits", "capture_sha256", "payload_sha256",
        "transmitted_sha256", "replayed_sha256", "noise_sha256",
        "received_sha256", "corrected_sha256",
    ]
    rows = 0
    open(output_path, "w") do io
        println(io, csv_row(header))
        for configuration in ("n1024-p025", "n1024-p05", "n1024-p15")
            !isempty(only_configuration) && configuration != only_configuration && continue
            pilot = replace(configuration, "n1024-" => "")
            config_path = joinpath(runtime.scaffold, "frozen", "sonique", "research",
                "jade", "experiments", "two_lfm", "configs", "$configuration.toml")
            settings = Base.invokelatest(support.read_configuration, config_path)
            Base.invokelatest(replay.check_geometry, settings)
            receivers = Base.invokelatest(replay.build_paper_receivers, settings)
            base_modem = receivers.jade
            lfm_config = settings.config["lfm"]
            geometry = Base.invokelatest(lfm.Geometry;
                fs=settings.fs,
                chirp_samples=Int(lfm_config["chirp_samples"]),
                guard_samples=Int(lfm_config["guard_samples"]),
                bandwidth=Float64(lfm_config["bandwidth_fraction"]),
            )
            pilot_guard = Base.invokelatest(replay.acquisition_guard, base_modem, settings, lfm)
            context = Base.invokelatest(runtime.worker.configuration_context,
                runtime.scaffold, record, runtime.modules, runtime.paper, configuration)

            for capture_id in 1:4
                only_capture != 0 && only_capture != capture_id && continue
                capture_entry = Base.invokelatest(replay.selected_capture, data_root, capture_id, support)
                capture_data = Base.invokelatest(support.capture_data, capture_entry.path)
                capture = Base.invokelatest(replay_lane.capture_from_dict, capture_data;
                    receiver=3, name="red_$capture_id")
                capture_context = Base.invokelatest(runtime.worker.capture_context,
                    record, runtime.modules, runtime.paper, context, capture_id)
                warm_bits = falses(settings.nbits)
                warm_payload = Base.invokelatest(modulate,
                    base_modem, warm_bits, settings.fc, settings.fs)
                warm_tx = Base.invokelatest(lfm.wrap, warm_payload, geometry)
                channel_samples = length(Base.invokelatest(support.channel_input,
                    warm_tx, capture.fs, settings.fs))
                schedule = Base.invokelatest(support.snapshots,
                    capture, channel_samples, settings.frames)

                for frame in frame_start:frame_end
                    payload_seed = Base.invokelatest(replay.gate_payload_seed,
                        settings.seed, capture_id, frame)
                    noise_seed = Base.invokelatest(replay.gate_noise_seed,
                        settings.seed, capture_id, 3, frame)
                    bits = rand(MersenneTwister(payload_seed), Bool, settings.nbits)
                    payload = Base.invokelatest(modulate,
                        base_modem, bits, settings.fc, settings.fs)
                    transmitted = Base.invokelatest(lfm.wrap, payload, geometry)
                    channel_input = Base.invokelatest(support.channel_input,
                        transmitted, capture.fs, settings.fs)
                    guarded = Base.invokelatest(replay_lane.apply_capture,
                        capture, channel_input; snapshot=schedule.starts[frame])
                    replayed = Base.invokelatest(support.modem_output,
                        guarded, capture.fs, settings.fs)
                    reference_power = mean(abs2, replayed)
                    isfinite(reference_power) && reference_power > 0 ||
                        error("invalid replay power at capture=$capture_id frame=$frame")
                    unit_noise = randn(MersenneTwister(noise_seed), ComplexF64, length(replayed))

                    for snr in 0:2:30
                        noise_power = reference_power / 10.0^(snr / 10.0)
                        noise = sqrt(noise_power) .* unit_noise
                        received = replayed + noise
                        acquired = Base.invokelatest(lfm.acquire, received, geometry;
                            fc=settings.fc, pilot_guard)
                        acquired.diagnostics.acquired || error(
                            "two-arrival acquisition failed at capture=$capture_id snr=$snr frame=$frame")
                        case_id = "$pilot-snr$(lpad(snr, 2, '0'))-red$capture_id-h3-f$(lpad(frame, 2, '0'))"
                        println(io, csv_row((
                            case_id, configuration, pilot, capture_id, 3,
                            @sprintf("%.1f", Float64(snr)), frame, schedule.starts[frame],
                            payload_seed, noise_seed, settings.nbits, capture_entry.sha256,
                            Base.invokelatest(support.sha_payload, bits),
                            Base.invokelatest(support.sha_signal, transmitted),
                            Base.invokelatest(support.sha_signal, replayed),
                            Base.invokelatest(support.sha_signal, noise),
                            Base.invokelatest(support.sha_signal, received),
                            Base.invokelatest(support.sha_signal, acquired.waveform),
                        )))
                        rows += 1
                        limit > 0 && rows >= limit && break
                    end
                    limit > 0 && rows >= limit && break
                end
                limit > 0 && rows >= limit && break
            end
            limit > 0 && rows >= limit && break
        end
    end
    rows == (limit > 0 ? limit : 9024) || error("generated $rows rows")
    println("generated_rows=$rows")
    println("reference_sha256=$(F.sha_file(output_path))")
end

build_reference()
