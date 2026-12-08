#!/usr/bin/env julia

module RunRebeccaFastPairedBenchmark

using Dates, FFTW, LinearAlgebra, Serialization, SHA, Statistics, TOML
import JadeJcade

const ROOT = normpath(joinpath(@__DIR__, "..", ".."))
const PACKAGE_ROOT = normpath(joinpath(ROOT, ".."))
const DEFAULT_BASELINE_ROOT =
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/rebecca-red-anchor-01-v4-20261124/source"
const ATTEMPT_ID = "R3-REBECCA-ANALYTIC-SP-NEWTON-SPEED-001"
const CASE_ID = "p05-snr10-red1-h1-f36"
const CONFIG_SHA256 = "fb7ebac0ec3c8dc4824538c03e0fe64ad7af4bdb6c7fc8588658bc9d290323cf"
const GRAPH_SHA256 = "fd8a50fb12c3206cbed2df604168bc2aa7d338b5a4317efdc4974a7c913bf9e7"
const SERIALIZED_WAVEFORM_SHA256 = "44d81c71c57c16a40d443734f0c6ef5286aa7d33adb09d3a938d289f18a7d24e"
const SERIALIZED_TRUTH_SHA256 = "2ae1b1bfa8e13538cee8f6794674a0ff215853dc9ffb03cf8d40ef2d44d0714b"
const CORRECTED_WAVEFORM_SHA256 = "b3edd5cb78f7ce4f9d69fdd1bcb0e3bfd527b26cecc5aa7a704819d3b7951217"
const PAYLOAD_SHA256 = "dd58f66736bebb7a90e008615b64a0cbff46e85b0896811b45f5b947543e5075"
const SOURCES = (
    "Project.toml",
    "Manifest.toml",
    "experiments/jade_awgn/bethe_cccp.jl",
    "experiments/jade_awgn/bethe_cccp_newton.jl",
    "experiments/jade_awgn/bethe_cccp_coordinate.jl",
    "experiments/jade_awgn/bethe_cccp_analytic_newton.jl",
    "experiments/jade_red12/bethe_cccp_conditioning.jl",
    "experiments/jade_red12/bethe_cccp_coupled.jl",
    "experiments/jade_red12/bethe_cccp_physical.jl",
    "experiments/jade_red12/bethe_cccp_receiver.jl",
    "experiments/jade_red12/run_paper_graph.jl",
    "experiments/rebecca_fast_exact_01/EXPERIMENT_CARD.md",
    "experiments/rebecca_fast_exact_01/ANALYTIC_NEWTON_CARD.md",
    "experiments/rebecca_fast_exact_01/run_paired_benchmark.jl",
    "experiments/jade_awgn/test_bethe_cccp_coordinate.jl",
    "experiments/jade_awgn/test_bethe_cccp_analytic_newton.jl",
)
const BASELINE_SOURCES = (
    "experiments/jade_awgn/bethe_cccp.jl",
    "experiments/jade_awgn/bethe_cccp_newton.jl",
    "experiments/jade_red12/bethe_cccp_conditioning.jl",
    "experiments/jade_red12/bethe_cccp_coupled.jl",
    "experiments/jade_red12/bethe_cccp_physical.jl",
    "experiments/jade_red12/bethe_cccp_receiver.jl",
)
const CURRENT_OPTION_NAMES = Dict("jade_ici_half_width" => "joint_cz_ici_half_width")
const SYMBOL_OPTIONS = Set((
    "sync_profile", "compatibility_profile", "ldpc_method", "pilot_placement",
    "ldpc_scope", "partial_fft_combiner", "baseline_likelihood",
    "joint_cz_algorithm", "candidate_selection", "decoding_route",
))
const TUPLE_OPTIONS = Set((
    "residual_cfo_candidates", "relaxed_bit_initialization_temperatures",
))

sha_file(path) = bytes2hex(open(SHA.sha256, path))
sha_signal(values) = bytes2hex(SHA.sha256(reinterpret(UInt8, ComplexF64.(values))))
sha_payload(bits) = bytes2hex(SHA.sha256(UInt8.(bits)))
sha_indices(values) = bytes2hex(SHA.sha256(join(Int.(vec(values)), ",")))

function save_toml(path, value)
    open(path, "w") do io
        TOML.print(io, value; sorted=true)
    end
end

function parse_arguments(args)
    options = Dict(
        "out" => "",
        "evidence" => joinpath(PACKAGE_ROOT, "evidence", "terminal"),
        "baseline" => DEFAULT_BASELINE_ROOT,
        "pairs" => "6",
        "contention" => "true",
    )
    iseven(length(args)) || error("arguments must be --key value pairs")
    for i in 1:2:length(args)
        startswith(args[i], "--") || error("expected option name")
        key = args[i][3:end]
        haskey(options, key) || error("unsupported option --$key")
        options[key] = args[i+1]
    end
    isempty(options["out"]) && error("--out is required")
    pairs = parse(Int, options["pairs"])
    pairs >= 2 || error("at least two paired repetitions are required")
    contention = lowercase(options["contention"]) in ("true", "yes", "1")
    (; out=abspath(options["out"]), evidence=abspath(options["evidence"]),
       baseline=abspath(options["baseline"]), pairs, contention)
end

function archive_sources(output, baseline_root)
    for (label, root, sources) in (("old", baseline_root, BASELINE_SOURCES),
                                   ("fast", ROOT, SOURCES))
        for relative in sources
            source = joinpath(root, relative)
            isfile(source) || error("missing $label source: $source")
            destination = joinpath(output, "source", label, relative)
            mkpath(dirname(destination))
            cp(source, destination)
            sha_file(destination) == sha_file(source) || error("source copy changed: $relative")
        end
    end
end

function load_modules(output)
    old_file = joinpath(output, "source", "old", "experiments/jade_red12/bethe_cccp_receiver.jl")
    isfile(old_file) || error("frozen old REBECCA source is missing: $old_file")
    old_container = Module(:RebeccaFrozenOldContainer)
    Base.include(old_container, old_file)
    fast_container = Module(:RebeccaFastBenchmarkCandidate)
    Base.include(fast_container,
        joinpath(output, "source", "fast", "experiments/jade_red12/bethe_cccp_receiver.jl"))
    Base.invokelatest(getfield, old_container, :BetheCCCPReceiver),
    Base.invokelatest(getfield, fast_container, :BetheCCCPReceiver)
end

function receiver_options(modem)
    fields = Set(fieldnames(JadeJcade.ReceiverCore.Modulation))
    result = Dict{Symbol,Any}()
    for (raw_key, raw_value) in modem
        key = get(CURRENT_OPTION_NAMES, String(raw_key), String(raw_key))
        symbol = Symbol(key)
        symbol in fields || error("modem option has no standalone mapping: $raw_key")
        value = if key in SYMBOL_OPTIONS
            Symbol(raw_value)
        elseif key in TUPLE_OPTIONS && raw_value isa AbstractVector
            Tuple(raw_value)
        else
            raw_value
        end
        result[symbol] = value
    end
    result
end

function load_frozen_case(options)
    config = joinpath(options.evidence, "config.toml")
    waveform_file = joinpath(options.evidence, "inputs", "acquired_samples.bin")
    truth_file = joinpath(options.evidence, "truth", "transmitted_bits.bin")
    sha_file(config) == CONFIG_SHA256 || error("archived configuration changed")
    sha_file(waveform_file) == SERIALIZED_WAVEFORM_SHA256 ||
        error("serialized archived waveform changed")
    sha_file(truth_file) == SERIALIZED_TRUTH_SHA256 || error("serialized truth changed")
    identity = TOML.parsefile(joinpath(options.evidence, "input_identity.toml"))
    identity["case_id"] == CASE_ID || error("wrong archived case")
    identity["hashes"]["corrected_sha256"] == CORRECTED_WAVEFORM_SHA256 ||
        error("archived corrected-waveform identity changed")
    identity["hashes"]["payload_sha256"] == PAYLOAD_SHA256 ||
        error("archived payload identity changed")

    parsed = TOML.parsefile(config)
    campaign = parsed["campaign"]
    settings = (nbits=Int(campaign["payload_bits"]), seed=Int(campaign["seed"]),
                fc=Float64(campaign["modem_fc"]), fs=Float64(campaign["modem_fs"]))
    settings.nbits == 2024 && settings.seed == 4 && settings.fc == 25000.0 &&
        settings.fs == 9600.0 || error("payload or modem configuration changed")
    modem = JadeJcade.Jade.Modulation(; receiver_options(parsed["modem"])...)
    code = JadeJcade.ReceiverCore._code(modem)
    modem.code = code
    modem.mode === :joint_cz && modem.ldpc_scope === :frame && !modem.sync ||
        error("receiver geometry changed")
    code.n == 10200 && code.k == 2550 && length(code.check_vars) == 7650 &&
        sum(length, code.check_vars) == 43350 || error("LDPC dimensions changed")
    flat_graph = reduce(vcat, [[length(check); check] for check in code.check_vars])
    sha_indices(flat_graph) == GRAPH_SHA256 || error("LDPC graph changed")
    waveform = deserialize(waveform_file)
    sha_signal(waveform) == CORRECTED_WAVEFORM_SHA256 ||
        error("deserialized waveform identity changed")
    (; config, waveform_file, truth_file, settings, modem, waveform)
end

function work_totals(trace)
    accepted = filter(record -> record.accepted, trace.records)
    bitrecords = [record.bit for record in accepted]
    total(field) = sum(record -> hasproperty(record, field) ? getproperty(record, field) : 0,
                       bitrecords; init=0)
    Dict(
        "inner_iterations" => total(:inner_iterations),
        "dual_evaluations" => total(:dual_evaluations),
        "cg_iterations" => total(:cg_iterations),
        "hessian_products" => total(:hessian_products),
        "coordinate_sweeps" => total(:coordinate_sweeps),
        "coordinate_root_iterations" => total(:coordinate_root_iterations),
        "coordinate_check_messages" => total(:coordinate_check_messages),
        "analytic_evaluations" => total(:analytic_evaluations),
        "pattern_evaluations" => total(:pattern_evaluations),
        "analytic_check_messages" => total(:analytic_check_messages),
        "analytic_hessian_builds" => total(:analytic_hessian_builds),
    )
end

function validate_trace(arm, outcome)
    trace = outcome.trace
    outcome.status === :certified_exit || error("$arm did not use the certified exit")
    trace.multiplier_initializations == 1 && trace.multiplier_resets == 0 ||
        error("$arm changed multiplier persistence")
    trace.checks == 7452 && trace.edges == 36012 || error("$arm conditioned graph changed")
    all(iszero, values(trace.decoder_audit.work)) ||
        error("$arm decoder audit reports hidden work")
    isempty(trace.records) && error("$arm returned no solve records")
    for record in trace.records
        record.accepted || error("$arm retained a rejected outer record")
        bit = record.bit
        all(isfinite, (record.objective_before, record.objective_after, bit.objective,
                       bit.prior_objective, bit.upper_bound, bit.prior_upper_bound,
                       bit.residual, bit.gradient_norm, bit.normalization_error,
                       bit.min_probability, bit.max_probability)) ||
            error("$arm retained nonfinite diagnostics")
        bit.residual <= 1e-7 || error("$arm exceeded marginal tolerance")
        bit.normalization_error <= 1e-7 || error("$arm exceeded normalization tolerance")
        bit.min_probability >= -1e-12 && bit.max_probability <= 1+1e-12 ||
            error("$arm returned invalid probabilities")
        allowance = 1e-10 * (1 + max(abs(record.objective_before),
                                     abs(record.objective_after)))
        record.objective_after <= record.objective_before + allowance ||
            error("$arm increased the joint objective")
        bit.objective <= bit.prior_objective + allowance ||
            error("$arm increased the objective in its belief block")
        record.channel.accepted || error("$arm retained a rejected channel step")
        record.channel.after <= record.channel.before + allowance ||
            error("$arm increased the channel objective")
    end
    nothing
end

function run_arm(old_candidate, fast_candidate, arm::Symbol, frozen, output, label; measured::Bool)
    decoder = arm === :old ?
        Base.invokelatest(getfield, old_candidate, :decode_rebecca) :
        Base.invokelatest(getfield, fast_candidate, :decode_rebecca_fast)
    GC.gc(true)
    before = copy(frozen.waveform)
    timed = @timed Base.invokelatest(decoder, frozen.modem, frozen.waveform,
        frozen.settings.nbits, frozen.settings.fc, frozen.settings.fs; time_limit=120.0)
    frozen.waveform == before || error("$arm modified the frozen waveform")
    outcome = timed.value
    trace_path = joinpath(output, measured ? "traces" : "warmup", "$label-trace.bin")
    payload_path = joinpath(output, measured ? "payloads" : "warmup", "$label-payload.bin")
    mkpath(dirname(trace_path)); mkpath(dirname(payload_path))
    serialize(trace_path, outcome.trace)
    serialize(payload_path, outcome.payload)
    trace = outcome.trace
    trace.penalty_beta == 0.0 && trace.temperature == 1.0 && trace.centered_dual === true ||
        error("$arm objective identity changed")
    trace.bp_calls == 0 && trace.minsum_calls == 0 &&
        trace.decoder_derivative_calls == 0 && trace.decoder_audit.bp_calls == 0 ||
        error("$arm invoked a forbidden decoder operation")
    if arm === :old
        !hasproperty(trace, :inner_solver) || trace.inner_solver === :newton_cg ||
            error("old arm used the wrong belief solver")
        trace.attempt_id == "RUN-REBECCA-RED-ANCHOR-01" ||
            error("old arm is not the frozen anchor implementation")
    else
        trace.inner_solver === :analytic_sp_newton || error("fast arm used the wrong belief solver")
        trace.attempt_id == ATTEMPT_ID || error("fast arm attempt identity changed")
    end
    valid = outcome.usable_output && outcome.numerical_valid && outcome.payload !== nothing &&
        outcome.syndrome == 0 && outcome.known_bits_valid && outcome.crc_valid
    valid || error("$arm failed the receiver certificate: $(outcome.status)")
    validate_trace(arm, outcome)
    records = trace.records
    solve_seconds = isempty(records) ? 0.0 : records[end].elapsed_s
    residual = isempty(records) ? Inf : maximum(
        record.bit.residual for record in records if record.accepted; init=0.0)
    gradient_norm = isempty(records) ? Inf : maximum(
        record.bit.gradient_norm for record in records if record.accepted; init=0.0)
    work = work_totals(trace)
    row = Dict{String,Any}(
        "label" => label,
        "arm" => String(arm),
        "measured" => measured,
        "status" => String(outcome.status),
        "end_to_end_seconds" => timed.time,
        "solve_seconds" => solve_seconds,
        "allocated_bytes" => timed.bytes,
        "gc_seconds" => timed.gctime,
        "compile_seconds" => timed.compile_time,
        "accepted_outer" => trace.accepted_outer,
        "initial_objective" => trace.initial_objective,
        "final_objective" => trace.final_objective,
        "max_accepted_residual" => residual,
        "max_accepted_gradient_norm" => gradient_norm,
        "payload_sha256" => sha_payload(outcome.payload),
        "trace_sha256" => sha_file(trace_path),
        "payload_artifact_sha256" => sha_file(payload_path),
        "syndrome" => outcome.syndrome,
        "known_bits_valid" => outcome.known_bits_valid,
        "crc_valid" => outcome.crc_valid,
    )
    merge!(row, work)
    row, outcome.payload
end

function csv_escape(value)
    text = string(value)
    occursin(r"[\",\n]", text) ? "\"" * replace(text, "\"" => "\"\"") * "\"" : text
end

function save_csv(path, rows)
    columns = [
        "pair", "order", "arm", "status", "end_to_end_seconds", "solve_seconds",
        "allocated_bytes", "gc_seconds", "accepted_outer", "initial_objective",
        "compile_seconds",
        "final_objective", "max_accepted_residual", "max_accepted_gradient_norm",
        "inner_iterations", "dual_evaluations", "cg_iterations", "hessian_products",
        "coordinate_sweeps", "coordinate_root_iterations", "coordinate_check_messages",
        "analytic_evaluations", "pattern_evaluations",
        "analytic_check_messages", "analytic_hessian_builds",
        "payload_sha256", "payload_errors", "syndrome", "known_bits_valid", "crc_valid",
        "trace_sha256", "payload_artifact_sha256",
    ]
    open(path, "w") do io
        println(io, join(columns, ','))
        for row in rows
            println(io, join((csv_escape(row[column]) for column in columns), ','))
        end
    end
end

function distribution(values)
    numbers = Float64.(values)
    Dict("minimum" => minimum(numbers), "q1" => quantile(numbers, 0.25),
         "median" => median(numbers), "q3" => quantile(numbers, 0.75),
         "maximum" => maximum(numbers), "mean" => mean(numbers))
end

function compare_pairs(rows, pairs)
    end_ratios = Float64[]
    solve_ratios = Float64[]
    allocation_ratios = Float64[]
    objective_differences = Float64[]
    for pair in 1:pairs
        old = only(filter(row -> row["pair"] == pair && row["arm"] == "old", rows))
        fast = only(filter(row -> row["pair"] == pair && row["arm"] == "fast", rows))
        old["payload_sha256"] == fast["payload_sha256"] ||
            error("decoded words differ in pair $pair")
        tolerance = 1e-7 * (1 + abs(old["final_objective"]))
        abs(old["final_objective"] - fast["final_objective"]) <= tolerance ||
            error("terminal objectives differ in pair $pair")
        push!(end_ratios, old["end_to_end_seconds"] / fast["end_to_end_seconds"])
        push!(solve_ratios, old["solve_seconds"] / fast["solve_seconds"])
        push!(allocation_ratios, old["allocated_bytes"] / fast["allocated_bytes"])
        push!(objective_differences, abs(old["final_objective"] - fast["final_objective"]))
    end
    Dict(
        "paired_end_to_end_speedup" => distribution(end_ratios),
        "paired_solve_speedup" => distribution(solve_ratios),
        "paired_allocation_ratio" => distribution(allocation_ratios),
        "candidate_faster_end_to_end_pairs" => count(>(1.0),end_ratios),
        "candidate_faster_solve_pairs" => count(>(1.0),solve_ratios),
        "maximum_objective_difference" => maximum(objective_differences),
        "maximum_accepted_outer_difference" => maximum(abs(
            only(filter(row -> row["pair"] == pair && row["arm"] == "old", rows))["accepted_outer"] -
            only(filter(row -> row["pair"] == pair && row["arm"] == "fast", rows))["accepted_outer"])
            for pair in 1:pairs),
    )
end

function run_loaded(options, old_candidate, fast_candidate, output)
    FFTW.set_num_threads(1)
    runtime_root = realpath(dirname(dirname(pathof(JadeJcade))))
    runtime_root == realpath(ROOT) || error("JadeJcade loaded from another checkout")
    frozen = load_frozen_case(options)

    old_warmup = Base.invokelatest(getfield, old_candidate, :warmup_cccp)
    fast_warmup = Base.invokelatest(getfield, fast_candidate, :warmup_cccp)
    Base.invokelatest(old_warmup; penalty_beta=0.0)
    Base.invokelatest(fast_warmup; penalty_beta=0.0,
                      belief_solver=:analytic_sp_newton,belief_inner_limit=80)
    warm_old, _ = run_arm(old_candidate, fast_candidate, :old, frozen, output, "old";
                          measured=false)
    warm_fast, _ = run_arm(old_candidate, fast_candidate, :fast, frozen, output, "fast";
                           measured=false)
    warm_old["payload_sha256"] == warm_fast["payload_sha256"] ||
        error("warmed full-receiver decoded words differ")
    warm_tolerance = 1e-7 * (1 + abs(warm_old["final_objective"]))
    abs(warm_old["final_objective"] - warm_fast["final_objective"]) <= warm_tolerance ||
        error("warmed full-receiver objectives differ")
    save_toml(joinpath(output, "warmup", "measurements.toml"),
              Dict("old" => warm_old, "fast" => warm_fast))

    rows = Dict{String,Any}[]
    payloads = Dict{Tuple{Int,String},BitVector}()
    for pair in 1:options.pairs
        order = isodd(pair) ? (:old, :fast) : (:fast, :old)
        for (position, arm) in enumerate(order)
            label = "pair-$(lpad(pair, 2, '0'))-$(String(arm))"
            row, payload = run_arm(old_candidate, fast_candidate, arm, frozen, output, label;
                                   measured=true)
            row["pair"] = pair
            row["order"] = position
            payloads[(pair, String(arm))] = payload
            push!(rows, row)
        end
    end

    # Truth is deliberately deserialized only after every measured candidate
    # output and trace has been persisted.
    truth = deserialize(frozen.truth_file)
    sha_payload(truth) == PAYLOAD_SHA256 || error("truth identity changed")
    for row in rows
        payload = payloads[(row["pair"], row["arm"])]
        row["payload_errors"] = count(payload .!= truth)
        row["payload_errors"] == 0 || error("$(row["label"]) returned payload errors")
    end
    save_csv(joinpath(output, "runs.csv"), rows)

    old_rows = filter(row -> row["arm"] == "old", rows)
    fast_rows = filter(row -> row["arm"] == "fast", rows)
    comparison = compare_pairs(rows, options.pairs)
    speed_gate_passed =
        comparison["paired_end_to_end_speedup"]["median"] > 1.0 &&
        comparison["paired_solve_speedup"]["median"] > 1.0 &&
        comparison["candidate_faster_end_to_end_pairs"] >= options.pairs-1 &&
        comparison["candidate_faster_solve_pairs"] >= options.pairs-1 &&
        comparison["paired_allocation_ratio"]["median"] >= 1.0
    summary = Dict(
        "attempt_id" => ATTEMPT_ID,
        "case_id" => CASE_ID,
        "pairs" => options.pairs,
        "old" => Dict(
            "end_to_end_seconds" => distribution(getindex.(old_rows, "end_to_end_seconds")),
            "solve_seconds" => distribution(getindex.(old_rows, "solve_seconds")),
            "allocated_bytes" => distribution(getindex.(old_rows, "allocated_bytes")),
        ),
        "fast" => Dict(
            "end_to_end_seconds" => distribution(getindex.(fast_rows, "end_to_end_seconds")),
            "solve_seconds" => distribution(getindex.(fast_rows, "solve_seconds")),
            "allocated_bytes" => distribution(getindex.(fast_rows, "allocated_bytes")),
        ),
        "comparison" => comparison,
        "speed_gate" => Dict(
            "passed" => speed_gate_passed,
            "requirements" => "median end-to-end and solve speedup > 1; faster in at least five of six pairs; median old/fast allocation ratio >= 1",
        ),
        "all_payloads_exact" => all(row -> row["payload_errors"] == 0, rows),
        "all_certificates_valid" => all(row -> row["syndrome"] == 0 &&
            row["known_bits_valid"] && row["crc_valid"], rows),
        "contention_disclosed" => options.contention,
        "claim_boundary" => "one authenticated Red anchor; no BER or population-speed claim",
    )
    save_toml(joinpath(output, "summary.toml"), summary)
    summary
end

function main(args=ARGS)
    options = parse_arguments(args)
    VERSION == v"1.12.6" && Threads.nthreads() == 1 ||
        error("Julia 1.12.6 and one Julia thread required")
    BLAS.set_num_threads(1)
    affinity = let
        line = only(filter(line -> startswith(line, "Cpus_allowed_list:"),
                           readlines("/proc/self/status")))
        strip(split(line, ':'; limit=2)[2])
    end
    options.contention && !occursin(r"^\d+$", affinity) &&
        error("contended benchmark must be pinned to one logical CPU, got $affinity")
    ispath(options.out) && error("refusing to replace existing output: $(options.out)")
    mkpath(options.out)
    current_hashes = Dict(name => sha_file(joinpath(ROOT, name)) for name in SOURCES)
    baseline_hashes = Dict(name => sha_file(joinpath(options.baseline, name))
                           for name in BASELINE_SOURCES)
    status, failure, summary = "execution_failed", "", Dict{String,Any}()
    started = now(UTC)
    try
        archive_sources(options.out, options.baseline)
        old_candidate, fast_candidate = load_modules(options.out)
        summary = Base.invokelatest(run_loaded, options, old_candidate,
                                    fast_candidate, options.out)
        status = "passed"
    catch err
        failure = sprint(showerror, err, catch_backtrace())
    end
    source_unchanged = Dict(name => sha_file(joinpath(ROOT, name)) for name in SOURCES) ==
        current_hashes && Dict(name => sha_file(joinpath(options.baseline, name))
                               for name in BASELINE_SOURCES) == baseline_hashes
    source_unchanged || (status = "source_changed")
    manifest = Dict(
        "attempt_id" => ATTEMPT_ID,
        "case_id" => CASE_ID,
        "started_utc" => string(started),
        "finished_utc" => string(now(UTC)),
        "status" => status,
        "failure" => failure,
        "source_root" => ROOT,
        "source_hashes" => current_hashes,
        "frozen_baseline_source_hashes" => baseline_hashes,
        "source_unchanged" => source_unchanged,
        "evidence_root" => options.evidence,
        "frozen_baseline_root" => options.baseline,
        "frozen_baseline_receiver_sha256" => sha_file(joinpath(options.baseline,
            "experiments/jade_red12/bethe_cccp_receiver.jl")),
        "julia_version" => string(VERSION),
        "julia_threads" => Threads.nthreads(),
        "blas_threads" => BLAS.get_num_threads(),
        "omp_threads" => get(ENV, "OMP_NUM_THREADS", "unset"),
        "cpu_affinity" => affinity,
        "pairs" => options.pairs,
        "order" => "alternating old-fast / fast-old",
        "full_receiver_warmup" => true,
        "wall_clock_limit_seconds_per_call" => 120.0,
        "contention_disclosed" => options.contention,
        "contention_note" => options.contention ?
            "unrelated single-thread Red-curve production worker active; benchmark externally pinned to one logical CPU" :
            "caller declared no unrelated worker",
        "truth_policy" => "truth deserialized only after every measured output and trace was persisted",
        "summary" => summary,
    )
    save_toml(joinpath(options.out, "manifest.toml"), manifest)
    artifacts = Dict{String,String}()
    for (directory, _, files) in walkdir(options.out), name in files
        relative = relpath(joinpath(directory, name), options.out)
        relative == "completion.toml" && continue
        artifacts[relative] = sha_file(joinpath(directory, name))
    end
    completion = Dict(
        "attempt_id" => ATTEMPT_ID,
        "status" => status,
        "failure" => failure,
        "source_unchanged" => source_unchanged,
        "artifact_hashes" => artifacts,
    )
    save_toml(joinpath(options.out, "completion.toml"), completion)
    println("REBECCA analytic-SP Newton benchmark: $status; $(options.out)")
    isempty(failure) || println(stderr, failure)
    status == "passed" ? 0 : 2
end

end

if abspath(PROGRAM_FILE) == @__FILE__
    exit(RunRebeccaFastPairedBenchmark.main())
end
