#!/usr/bin/env julia
module JointGradientRed1Repair
using TOML, Dates, Random, Statistics, LinearAlgebra, FFTW
include(joinpath(@__DIR__, "..", "two_lfm", "run.jl"))
include(joinpath(@__DIR__, "..", "joint_gradient_red1_h1", "replay_contract.jl"))
const T = TwoLFMCampaign
const R = T.R
const M = T.M
const RECEIVERS = ("receiver3", "receiver4", "receiver5")
const FACADES = Dict("receiver3" => :JunaReceiver3, "receiver4" => :JunaReceiver4,
                     "receiver5" => :JunaReceiver5, "standard" => :JunaStandard)
const HASH_FIELDS = (:payload_sha256, :transmitted_sha256, :replayed_sha256,
                     :noise_sha256, :received_sha256, :corrected_sha256)
const TRACE_FIELDS = (:mode, :initial_objective, :final_objective, :steps_requested,
    :steps_attempted, :accepted_steps, :rejected_steps, :initial_gradient_norm,
    :final_gradient_norm, :status, :ici_half_width, :fallback_used, :bp_input,
    :ldpc_scope, :ofdm_symbols, :codewords, :decoder_calls, :decoder_syndrome,
    :decoder_valid, :bp_iterations, :decoder_iterations)
const CAPTURES = Dict{Tuple{String,Int},Any}()
const RAW_DATA = Dict{String,Any}()

function corrected_samples(received, geometry, row)
    row["acquired"] || return zeros(ComplexF64, geometry.packet_samples)
    scale = row["time_scale"]
    drift = (scale - 1) * geometry.tail_start
    1 + drift / geometry.tail_start == scale || error("archived scale cannot be reproduced exactly")
    T.TwoLFM.correct(received, geometry,
        [row["timing_samples"], drift, row["frequency_offset_hz"]])
end

function make_receivers(settings; baseline_check=false)
    names = baseline_check ? [RECEIVERS...; "standard"] : collect(RECEIVERS)
    result = Dict{String,Any}()
    for name in names
        receiver = getfield(R.JunaCore, FACADES[name]).Modulation(; R.constructor_options(settings.modem)...)
        receiver.mode == Symbol(name) || error("wrong receiver mode: $name")
        receiver.baseline_likelihood == :legacy || error("unexpected likelihood: $name")
        if !isempty(result)
            first_receiver = result[first(names)]
            R.code_configuration(receiver) == R.code_configuration(first_receiver) || error("code configuration differs")
            receiver.code = R.JunaCore.Juna._code(first_receiver)
        end
        isvalid(receiver, settings.fc, settings.fs) || error("invalid receiver: $name")
        result[name] = receiver
    end
    result
end

function capture_for(path, hydrophone)
    get!(CAPTURES, (path, hydrophone)) do
        data = get!(RAW_DATA, path) do
            R.capture_data(path)
        end
        R.capture_from_dict(data; receiver=hydrophone, name="red_1")
    end
end

function check_hashes(hashes, archived; cross_platform=false, allow_cross_platform=false)
    matches = true
    for (name, value) in pairs(hashes)
        equal = value == archived[string(name)]
        matches &= equal
        equal || (cross_platform && allow_cross_platform && name != :payload_sha256) ||
            error("archived sample mismatch: $name, frame $(archived["frame"]), SNR $(archived["snr_db"])")
    end
    matches
end

function source_metadata()
    source = R.source_evidence()
    environment = R.environment_evidence()
    own = [(; path=joinpath(@__DIR__, file), sha256=R.sha_file(joinpath(@__DIR__, file)),
            archive="source/joint_gradient_red1_repair/" * file)
           for file in ("run.jl", "prepare.py", "validate.py", "publish.py", "test_contract.py", "README.md")]
    for (directory, files) in (("two_lfm", ("run.jl", "frontend.jl", "receiver5_queue.py")),
                               ("joint_gradient_red1_h1", ("replay_contract.jl",)),
                               ("receiver_diagnostics", ("tracking.jl",)))
        for file in files
            path = normpath(joinpath(@__DIR__, "..", directory, file))
            push!(own, (; path, sha256=R.sha_file(path), archive="source/" * directory * "/" * file))
        end
    end
    repository = normpath(joinpath(@__DIR__, "../.."))
    git(args...) = try
        readchomp(pipeline(`git -C $repository $args`; stderr=devnull))
    catch
        "unavailable"
    end
    runner_source = (; repository, commit=git("rev-parse", "HEAD"),
        dirty_state=git("status", "--porcelain=v1", "--untracked-files=all"))
    (; source, environment, own, runner_source)
end

function write_trace(io, receiver, name, outcome, frame, snr, output; full_traces=false)
    entries = outcome.status == "decoded" ? R.JunaCore.Juna.receiver_trace(receiver) : NamedTuple[]
    compact = [Dict(string(field) => getproperty(entry, field)
                    for field in TRACE_FIELDS if hasproperty(entry, field)) for entry in entries]
    full_file, full_sha = "", ""
    if full_traces
        full_file = "traces/f$(frame)_s$(Int(snr))_$(name).json"
        mkpath(joinpath(output, "traces"))
        R.write_json(joinpath(output, full_file), entries)
        full_sha = R.sha_file(joinpath(output, full_file))
    end
    record = (; frame, snr_db=snr, receiver=name, status=outcome.status,
        entries=compact, full_trace_file=full_file, full_trace_sha256=full_sha)
    buffer = IOBuffer(); R.json_write(buffer, record)
    text = String(take!(buffer))
    println(io, text)
    bytes2hex(R.SHA.sha256(text))
end

function run_panel(config_path, cases_path, data_dir, output;
                   frames=collect(1:47), snrs=collect(0:2:30),
                   baseline_check=false, full_traces=false, allow_cross_platform=false)
    VERSION == v"1.12.6" || error("repair requires Julia 1.12.6")
    Threads.nthreads() == 1 || error("repair requires one Julia thread")
    BLAS.set_num_threads(1); FFTW.set_num_threads(1)
    frames == sort(unique(frames)) && !isempty(frames) && all(f -> f in 1:47, frames) || error("invalid frame selection")
    snrs == sort(unique(snrs)) && !isempty(snrs) && all(s -> s in 0:2:30, snrs) || error("invalid SNR selection")
    reference = TOML.parsefile(cases_path)
    reference["capture"] == 1 && reference["hydrophone"] in 1:3 || error("repair only supports Red 1 hydrophones 1-3")
    all_cases = reference["cases"]
    length(all_cases) == 752 && Set((r["frame"], r["snr_db"]) for r in all_cases) ==
        Set(Iterators.product(1:47, 0:2:30)) || error("incomplete archived case matrix")
    for (name, digest) in reference["reference_hashes"]
        R.sha_file(joinpath(reference["reference_root"], reference["reference_job"], name)) == digest ||
            error("archived reference changed: $name")
    end
    settings = R.read_configuration(config_path)
    settings.configuration_sha256 == reference["reference_hashes"]["config.toml"] || error("reference configuration differs")
    modem = settings.modem
    (modem["nc"], modem["np"], modem["ldpc_n"], modem["ldpc_k"], modem["ldpc_npc"],
     modem["frame_ofdm_symbols"], modem["frame_duration_s"]) == (1024,512,10200,2550,14,5,1) || error("wrong N1024 geometry")
    all(row["payload_bits"] == settings.nbits && row["capture"] == 1 &&
        row["hydrophone"] == reference["hydrophone"] for row in all_cases) || error("wrong archived row geometry")
    input_path = abspath(joinpath(data_dir, "red_1.mat"))
    isfile(input_path) && !islink(input_path) || error("missing regular Red 1 capture")
    digest = R.sha_file(input_path)
    digest == reference["reference_input"]["sha256"] == R.RED_SHA256[1] || error("Red 1 input hash differs")
    filesize(input_path) == reference["reference_input"]["bytes"] || error("Red 1 input size differs")
    inputs = [(; capture=1, path=input_path, sha256=digest, bytes=filesize(input_path))]
    hydrophone = reference["hydrophone"]
    capture = capture_for(input_path, hydrophone)
    receivers = make_receivers(settings; baseline_check)
    lfm = settings.config["lfm"]
    geometry = T.TwoLFM.Geometry(; fs=settings.fs, chirp_samples=lfm["chirp_samples"],
        guard_samples=lfm["guard_samples"], bandwidth=lfm["bandwidth_fraction"])
    meta = source_metadata()
    cross_platform = meta.environment.kernel != reference["reference_kernel"]
    output = R.make_output(output)
    R.archive_files(output, [meta.source.files; meta.environment.files; meta.own])
    cp(config_path, joinpath(output, "config.toml")); cp(cases_path, joinpath(output, "reference_cases.toml"))
    warmbits = rand(MersenneTwister(26091335), Bool, settings.nbits)
    expected_payload = M.modulate(receivers["receiver3"], warmbits, settings.fc, settings.fs)
    warmup = NamedTuple[]
    codes = Dict{String,Any}()
    for name in [RECEIVERS...; baseline_check ? ["standard"] : String[]]
        println("$(reference["job_id"]): clean roundtrip and code check for $name"); flush(stdout)
        receiver = receivers[name]
        warm_payload = M.modulate(receiver, warmbits, settings.fc, settings.fs)
        warm_payload == expected_payload || error("receivers do not share the transmitted waveform")
        outcome = R.decode(receiver, warmbits, copy(warm_payload), settings)
        outcome.frame_success || error("$name clean payload roundtrip failed")
        code = R.code_evidence(receiver)
        T.check_ldpc_identity(code)
        all(getproperty(code, Symbol(key)) == value for (key, value) in reference["reference_code"]) || error("LDPC identity differs from reference")
        codes[name] = code
        push!(warmup, (; receiver=name, errors=outcome.bit_errors))
    end
    rows = [r for r in all_cases if r["frame"] in frames && r["snr_db"] in snrs]
    records = NamedTuple[]
    baseline_records = NamedTuple[]
    open(joinpath(output, "frames.csv"), "w") do io
        open(joinpath(output, "receiver_traces.jsonl"), "w") do trace_io
            for frame in frames
                group = sort(filter(r -> r["frame"] == frame, rows); by=r -> r["snr_db"])
                JointGradientRed1H1Contract.replay_fields_match(group)
                first_row = first(group)
                bits = rand(MersenneTwister(first_row["payload_seed"]), Bool, settings.nbits)
                payload = M.modulate(receivers["receiver3"], bits, settings.fc, settings.fs)
                tx = T.TwoLFM.wrap(payload, geometry)
                channel_input = R.channel_input(tx, capture.fs, settings.fs)
                clean = R.modem_output(R.apply_capture(capture, channel_input; snapshot=first_row["snapshot"]), capture.fs, settings.fs)
                power = mean(abs2, clean)
                unit = randn(MersenneTwister(first_row["noise_seed"]), ComplexF64, length(clean))
                fixed_hashes = (; payload_sha256=R.sha_payload(bits), transmitted_sha256=R.sha_signal(tx), replayed_sha256=R.sha_signal(clean))
                for archived in group
                    snr = archived["snr_db"]
                    noise = sqrt(power / 10^(snr/10)) * unit
                    received = clean + noise
                    corrected = corrected_samples(received, geometry, archived)
                    hashes = (; fixed_hashes..., noise_sha256=R.sha_signal(noise), received_sha256=R.sha_signal(received), corrected_sha256=R.sha_signal(corrected))
                    if !allow_cross_platform && any(value != archived[string(name)] for (name, value) in pairs(hashes))
                        R.write_json(joinpath(output, "sample_mismatch.json"),
                            (; status="failed", frame, snr_db=snr, hashes,
                               reference_hashes=Dict(string(name) => archived[string(name)] for name in keys(hashes)),
                               current_kernel=meta.environment.kernel, reference_kernel=reference["reference_kernel"],
                               input_sha256=digest, reference_job=reference["reference_job"]))
                    end
                    sample_hashes_match = check_hashes(hashes, archived; cross_platform, allow_cross_platform)
                    isapprox(power, archived["reference_power"]; rtol=1e-12, atol=1e-30) || error("replay power differs")
                    isapprox(mean(abs2, noise), archived["noise_power"]; rtol=1e-12, atol=1e-30) || error("noise power differs")
                    reference_samples = (; (Symbol("reference_", key) => archived[string(key)] for key in keys(hashes))...)
                    decode(name) = archived["acquired"] ? R.decode(receivers[name], bits, copy(corrected), settings) :
                        (; status="acquisition_error", bit_errors=nothing, decoded_bits=0, frame_success=false,
                            decode_seconds=0.0, cfo=nothing, error="archived common LFM acquisition failed")
                    if baseline_check
                        outcome = decode("standard")
                        for key in (:status, :bit_errors, :decoded_bits, :frame_success)
                            R.csv_field(getproperty(outcome, key)) == archived["standard_" * string(key)] ||
                                error("Standard baseline changed at frame $frame, SNR $snr: $key")
                        end
                        push!(baseline_records, (; frame, snr_db=snr, outcome...))
                    end
                    for name in RECEIVERS
                        outcome = decode(name)
                        trace_sha = write_trace(trace_io, receivers[name], name, outcome, frame, snr, output; full_traces)
                        row = (; configuration=reference["configuration"], capture=1, hydrophone, frame,
                            snr_db=snr, receiver=name, snapshot=archived["snapshot"],
                            payload_seed=archived["payload_seed"], noise_seed=archived["noise_seed"],
                            payload_bits=settings.nbits, hashes..., reference_samples..., sample_hashes_match,
                            transmit_samples=length(tx), transmit_seconds=length(tx)/settings.fs,
                            received_samples=length(received), reference_power=power, noise_power=mean(abs2, noise),
                            acquired=archived["acquired"], timing_samples=archived["timing_samples"],
                            time_scale=archived["time_scale"], frequency_offset_hz=archived["frequency_offset_hz"],
                            reference_trace_sha256=archived["trace_sha256"],
                            receiver_trace_record_line=length(records)+1, receiver_trace_record_sha256=trace_sha,
                            outcome...)
                        isempty(records) && R.write_row(io, keys(row))
                        R.write_row(io, values(row)); push!(records, row)
                    end
                end
                flush(io); flush(trace_io)
                println("$(reference["job_id"]) frame $frame; $(length(records))/$(length(rows)*3) receiver evaluations"); flush(stdout)
            end
        end
    end
    length(records) == length(rows)*3 || error("incomplete repair matrix")
    aggregate = R.aggregate(records)
    open(joinpath(output, "aggregate.csv"), "w") do io
        R.write_row(io, keys(first(aggregate))); foreach(r -> R.write_row(io, values(r)), aggregate)
    end
    if baseline_check
        open(joinpath(output, "baseline_check.csv"), "w") do io
            R.write_row(io, keys(first(baseline_records))); foreach(r -> R.write_row(io, values(r)), baseline_records)
        end
    end
    full = frames == collect(1:47) && snrs == collect(0:2:30)
    manifest = (; schema_version=1, study="joint_gradient_red1_repair", scope=full ? "full" : "partial",
        created_utc=string(now(UTC)), configuration=settings.config, configuration_sha256=settings.configuration_sha256,
        matrix=(; configuration=reference["configuration"], capture=1, hydrophone, receivers=collect(RECEIVERS),
            frame_indices=frames, snr_db=snrs, frame_rows=length(records)),
        source=meta.source, runner_source=meta.runner_source, environment=meta.environment, frontend_source=meta.own,
        inputs, warmup, ldpc_codes=codes, baseline_check, full_traces,
        reference_job=reference["reference_job"], reference_hashes=reference["reference_hashes"],
        reference_plan_sha256=reference["reference_plan_sha256"],
        reference_cases_sha256=R.sha_file(cases_path), reference_kernel=reference["reference_kernel"],
        cross_platform, allow_cross_platform, comparison_reuse=["standard", "partial_fft"],
        acquisition="Archived common LFM acquisition decision, timing, scale and CFO are reused.",
        sample_identity=allow_cross_platform ?
            "Different-platform sample differences are explicitly enabled. Payload hashes always match; all six hashes and their reference values are retained." :
            "Payload, transmitted, replayed, noise, received and corrected sample hashes match the archived reference for every evaluated case.",
        limitations=allow_cross_platform ?
            "Different-platform hash differences do not bound per-sample error. Replay and noise powers must agree within relative tolerance 1e-12. Replay windows overlap." :
            "This replay reuses archived acquisition estimates. Replay windows overlap.",
        trace_format="One JSON record per receiver evaluation; retained fields are copied from the runtime receiver trace.", command=copy(ARGS))
    R.write_json(joinpath(output, "manifest.json"), manifest)
    for entry in [meta.source.files; meta.environment.files; meta.own; inputs]
        R.sha_file(entry.path) == entry.sha256 || error("source or input changed during repair")
    end
    R.sha_file(config_path) == settings.configuration_sha256 || error("configuration changed during repair")
    R.sha_file(cases_path) == manifest.reference_cases_sha256 || error("reference changed during repair")
    completion = (; status="complete", frame_rows=length(records), aggregate_rows=length(aggregate),
        finished_utc=string(now(UTC)), manifest_sha256=R.sha_file(joinpath(output, "manifest.json")),
        frames_sha256=R.sha_file(joinpath(output, "frames.csv")), aggregate_sha256=R.sha_file(joinpath(output, "aggregate.csv")),
        receiver_traces_sha256=R.sha_file(joinpath(output, "receiver_traces.jsonl")),
        baseline_check_sha256=baseline_check ? R.sha_file(joinpath(output, "baseline_check.csv")) : "")
    R.write_json(joinpath(output, "completion.json"), completion)
    output
end

function main(args=ARGS)
    length(args) >= 3 || error("usage: run.jl PREPARED_DIR DATA_DIR OUTPUT_ROOT [--jobs IDS] [--frames IDS] [--snrs VALUES] [--baseline-check] [--full-traces] [--allow-cross-platform] [--resume]")
    prepared, data, output = abspath.(args[1:3])
    options = Dict{String,String}(); flags = Set{String}(); i = 4
    while i <= length(args)
        argument = args[i]
        if argument in ("--baseline-check", "--full-traces", "--allow-cross-platform", "--resume")
            push!(flags, argument)
        elseif argument in ("--jobs", "--frames", "--snrs")
            i += 1; i <= length(args) || error("missing value for $argument")
            options[argument] = args[i]
        elseif occursin('=', argument) && first(split(argument, '='; limit=2)) in ("--jobs", "--frames", "--snrs")
            key, value = split(argument, '='; limit=2); options[key] = value
        else
            error("unknown option $argument")
        end
        i += 1
    end
    plan = TOML.parsefile(joinpath(prepared, "plan.toml"))
    for repository in (normpath(joinpath(@__DIR__, "../..")), abspath(plan["reference_root"]))
        relative = relpath(output, repository)
        (relative == "." || (!isabspath(relative) && first(splitpath(relative)) != "..")) &&
            error("repair output must be outside both repositories")
    end
    jobs = haskey(options, "--jobs") ? split(options["--jobs"], ',') : plan["job_ids"]
    all(job -> job in plan["job_ids"], jobs) || error("unknown prepared panel")
    frames = haskey(options, "--frames") ? parse.(Int, split(options["--frames"], ',')) : collect(1:47)
    snrs = haskey(options, "--snrs") ? parse.(Int, split(options["--snrs"], ',')) : collect(0:2:30)
    python = get(ENV, "JUNA_PYTHON", Sys.iswindows() ? "python" : "python3")
    function validate_destination(destination)
        meta = source_metadata()
        mktemp() do path, io
            R.json_write(io, (; source=meta.source, frontend_source=meta.own, environment=meta.environment))
            close(io)
            run(`$python -B $(joinpath(@__DIR__, "validate.py")) $destination --reference-root $(plan["reference_root"]) --frames $(join(frames, ',')) --snrs $(join(snrs, ',')) --expected-baseline-check $(string("--baseline-check" in flags)) --expected-full-traces $(string("--full-traces" in flags)) --expected-allow-cross-platform $(string("--allow-cross-platform" in flags)) --expected-source $path`)
        end
    end
    mkpath(output)
    for job in jobs
        destination = joinpath(output, job)
        if isdir(destination) && "--resume" in flags
            isfile(joinpath(destination, "completion.json")) || error("incomplete output requires a new output directory: $destination")
            validate_destination(destination)
            println("Validated existing panel: $job")
            continue
        end
        run_panel(joinpath(prepared, "jobs", job, "config.toml"), joinpath(prepared, "jobs", job, "reference_cases.toml"),
            data, destination; frames, snrs, baseline_check="--baseline-check" in flags,
            full_traces="--full-traces" in flags, allow_cross_platform="--allow-cross-platform" in flags)
        validate_destination(destination)
        GC.gc()
    end
end

if abspath(PROGRAM_FILE) == @__FILE__
    main()
end
end
