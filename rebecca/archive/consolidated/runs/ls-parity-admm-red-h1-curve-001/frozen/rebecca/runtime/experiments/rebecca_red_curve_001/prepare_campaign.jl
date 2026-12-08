#!/usr/bin/env julia

module PrepareRebeccaRedCampaign

using Dates
using SHA
using TOML

const SUPPORT_COMMIT = "590347bb8fb09af2e8b4f8bd5d7322a411853a1e"
const EXPECTED_CASES = 9_024
const REQUIRED_OPTIONS = (
    "out", "runtime", "sonique", "environment", "data", "reference-index",
    "reference-receipt", "speed-receipt", "decoder-file",
    "decoder-module", "decoder-symbol", "decoder-attempt", "workers",
    "time-limit",
)
const OPTIONAL_OPTIONS = (
    "source-list", "trace-contract", "warmup-symbol", "warmup-solver",
    "warmup-inner-limit",
)

sha_file(path) = bytes2hex(open(SHA.sha256, path))

function save_toml(path, value)
    open(path, "w") do io
        TOML.print(io, value; sorted=true)
        flush(io)
    end
end

function parse_options(args)
    iseven(length(args)) || error("arguments must be --key value pairs")
    allowed = Set((REQUIRED_OPTIONS..., OPTIONAL_OPTIONS...))
    result = Dict{String,String}()
    for i in 1:2:length(args)
        startswith(args[i], "--") || error("expected --option, found $(args[i])")
        key = args[i][3:end]
        key in allowed || error("unsupported option --$key")
        haskey(result, key) && error("duplicate option --$key")
        isempty(args[i + 1]) && error("empty option --$key")
        result[key] = args[i + 1]
    end
    for key in REQUIRED_OPTIONS
        haskey(result, key) || error("missing required option --$key")
    end
    result
end

function parse_int(options, key; minimum=1)
    value = tryparse(Int, options[key])
    value === nothing && error("--$key must be an integer")
    value >= minimum || error("--$key must be at least $minimum")
    value
end

function parse_float(options, key; minimum=0.0)
    value = tryparse(Float64, options[key])
    value === nothing && error("--$key must be numeric")
    isfinite(value) && value > minimum || error("--$key must exceed $minimum")
    value
end

function git_output(root, args...)
    readchomp(pipeline(`git -C $root $args`; stderr=stderr))
end

function require_clean_sonique(root)
    isdir(joinpath(root, ".git")) || isfile(joinpath(root, ".git")) ||
        error("Sonique is not a Git checkout: $root")
    head = git_output(root, "rev-parse", "HEAD")
    head == SUPPORT_COMMIT || error("Sonique must be at $SUPPORT_COMMIT, found $head")
    status = git_output(root, "status", "--porcelain=v1", "--untracked-files=all")
    isempty(status) || error("Sonique must be clean before freezing:\n$status")
    head
end

function nested_values(value, key::AbstractString, result=Any[])
    if value isa AbstractDict
        for (name, child) in value
            String(name) == key && push!(result, child)
            nested_values(child, key, result)
        end
    elseif value isa AbstractVector
        foreach(child -> nested_values(child, key, result), value)
    end
    result
end

function unique_nested(record, key)
    values = nested_values(record, key)
    isempty(values) && error("speed receipt does not contain $key")
    first_value = first(values)
    all(==(first_value), values) || error("speed receipt has conflicting $key values")
    first_value
end

function dictionaries_with_key(value, key::AbstractString, result=Any[])
    if value isa AbstractDict
        haskey(value, key) && push!(result, value)
        foreach(child -> dictionaries_with_key(child, key, result), values(value))
    elseif value isa AbstractVector
        foreach(child -> dictionaries_with_key(child, key, result), value)
    end
    result
end

function verify_speed_receipt(path, runtime, decoder_relative, decoder_attempt)
    receipt = TOML.parsefile(path)
    get(receipt, "status", "") == "passed" ||
        error("speed receipt top-level status is not passed")
    get(receipt, "source_unchanged", false) === true ||
        error("speed receipt does not certify unchanged source")
    isempty(String(get(receipt, "failure", ""))) ||
        error("speed receipt records a failure")
    String(unique_nested(receipt, "attempt_id")) == decoder_attempt ||
        error("speed receipt attempt ID does not match selected decoder")
    launch_records = dictionaries_with_key(receipt, "launch_eligible")
    length(launch_records) == 1 || error(
        "speed receipt must contain exactly one launch_eligible record")
    launch = only(launch_records)
    launch["launch_eligible"] === true ||
        error("speed receipt does not authorize launch")
    measured = get(launch, "measured", launch)
    measured isa AbstractDict || error("speed receipt measured result is malformed")
    frame_seconds = if haskey(measured, "median_end_to_end_seconds")
        Float64(measured["median_end_to_end_seconds"])
    elseif haskey(measured, "end_to_end_seconds")
        Float64(measured["end_to_end_seconds"])
    elseif haskey(measured, "seconds_per_frame")
        Float64(measured["seconds_per_frame"])
    else
        error("speed receipt lacks measured frame seconds")
    end
    normalized_seconds = if haskey(measured,
            "median_seconds_per_1000_payload_bits")
        Float64(measured["median_seconds_per_1000_payload_bits"])
    elseif haskey(measured, "seconds_per_1000_payload_bits")
        Float64(measured["seconds_per_1000_payload_bits"])
    else
        error("speed receipt lacks normalized measured seconds")
    end
    isfinite(frame_seconds) && frame_seconds > 0 ||
        error("speed receipt frame timing must be positive and finite")
    isfinite(normalized_seconds) && normalized_seconds > 0 ||
        error("speed receipt normalized timing must be positive and finite")
    (frame_seconds < 2.0 || normalized_seconds < 1.0) ||
        error("speed receipt misses both launch thresholds")
    haskey(launch, "frame_gate_passed") &&
        Bool(launch["frame_gate_passed"]) != (frame_seconds < 2.0) &&
        error("speed receipt frame gate contradicts measured timing")
    haskey(launch, "normalized_gate_passed") &&
        Bool(launch["normalized_gate_passed"]) != (normalized_seconds < 1.0) &&
        error("speed receipt normalized gate contradicts measured timing")
    source_maps = nested_values(receipt, "source_hashes")
    isempty(source_maps) && error("speed receipt has no source_hashes map")
    merged = Dict{String,String}()
    for source_map in source_maps
        source_map isa AbstractDict || continue
        for (name, digest) in source_map
            relative = String(name)
            value = String(digest)
            haskey(merged, relative) && merged[relative] != value &&
                error("speed receipt has conflicting source hash for $relative")
            merged[relative] = value
        end
    end
    haskey(merged, decoder_relative) ||
        error("speed receipt does not hash selected decoder file $decoder_relative")
    checked = Dict{String,String}()
    for (relative, expected) in merged
        isabspath(relative) && error("absolute speed-receipt source path: $relative")
        candidate = normpath(joinpath(runtime, relative))
        within = relpath(candidate, runtime)
        (within == "." || startswith(within, "..")) &&
            error("speed-receipt source escapes runtime: $relative")
        isfile(candidate) || error("speed-receipt source is absent: $relative")
        actual = sha_file(candidate)
        actual == expected || error("source changed since speed gate: $relative")
        checked[relative] = actual
    end
    haskey(checked, decoder_relative) || error("selected decoder source was not checked")
    (; receipt, frame_seconds, normalized_seconds, source_hashes=checked)
end

function copy_file_checked(source, destination)
    isfile(source) || error("missing source file: $source")
    mkpath(dirname(destination))
    cp(source, destination; force=false)
    sha_file(source) == sha_file(destination) || error("copy changed: $source")
end

function copy_tree(source, destination; accept=(path -> true))
    isdir(source) || error("missing source directory: $source")
    for (directory, directories, files) in walkdir(source)
        filter!(name -> name != "results" && name != "__pycache__", directories)
        relative_directory = relpath(directory, source)
        target_directory = relative_directory == "." ? destination :
            joinpath(destination, relative_directory)
        mkpath(target_directory)
        for name in files
            path = joinpath(directory, name)
            accept(path) || continue
            copy_file_checked(path, joinpath(target_directory, name))
        end
    end
end

function runtime_sources(runtime, options)
    selected = Set{String}()
    for relative in ("Project.toml", "Manifest.toml")
        push!(selected, relative)
    end
    for directory in (
        "src",
        joinpath("experiments", "jade_awgn"),
        joinpath("experiments", "jade_red12"),
        joinpath("experiments", "rebecca_red_curve_001"),
    )
        root = joinpath(runtime, directory)
        isdir(root) || error("required runtime source directory absent: $directory")
        for (current, directories, files) in walkdir(root)
            filter!(name -> name != "results" && name != "__pycache__", directories)
            for name in files
                endswith(name, ".jl") || endswith(name, ".py") ||
                    endswith(name, ".sh") || endswith(name, ".toml") ||
                    endswith(name, ".md") || continue
                push!(selected, relpath(joinpath(current, name), runtime))
            end
        end
    end
    decoder_relative = normpath(options["decoder-file"])
    isabspath(decoder_relative) && error("--decoder-file must be runtime-relative")
    startswith(decoder_relative, "..") && error("decoder file escapes runtime root")
    push!(selected, decoder_relative)
    if haskey(options, "source-list")
        list_path = abspath(options["source-list"])
        isfile(list_path) || error("source list not found: $list_path")
        for raw in eachline(list_path)
            relative = strip(first(split(raw, '#'; limit=2)))
            isempty(relative) && continue
            isabspath(relative) && error("source-list entries must be runtime-relative")
            relative = normpath(relative)
            startswith(relative, "..") && error("source-list entry escapes runtime: $relative")
            push!(selected, relative)
        end
    end
    if haskey(options, "trace-contract")
        relative = normpath(options["trace-contract"])
        isabspath(relative) && error("--trace-contract must be runtime-relative")
        startswith(relative, "..") && error("trace contract escapes runtime root")
        push!(selected, relative)
    end
    ordered = sort!(collect(selected))
    for relative in ordered
        isfile(joinpath(runtime, relative)) || error("runtime source missing: $relative")
    end
    ordered
end

function require_speed_source_closure(source_hashes, live_src_julia)
    missing = sort!(collect(setdiff(
        Set(live_src_julia), Set(String.(keys(source_hashes))))))
    isempty(missing) || error(
        "speed receipt omits live runtime src/**/*.jl files: " * join(missing, ", "))
    true
end

function copy_runtime(runtime, destination, relatives)
    for relative in relatives
        copy_file_checked(joinpath(runtime, relative), joinpath(destination, relative))
    end
end

function copy_sonique(sonique, destination)
    required_paths = (
        "research/jade/JadeCore",
        "research/jade/experiments/two_lfm",
        "research/jade/experiments/receiver_schema.jl",
        "research/jade/experiments/receiver_schema.toml",
        "research/jade/experiments/receiver_diagnostics/tracking.jl",
    )
    raw = read(`git -C $sonique ls-files -z -- $required_paths`, String)
    relatives = filter(!isempty, split(raw, '\0'))
    isempty(relatives) && error("Sonique has no tracked files")
    for relative in relatives
        copy_file_checked(joinpath(sonique, relative), joinpath(destination, relative))
    end
    sort!(String.(relatives))
end

function copy_environment(template, destination)
    project_source = joinpath(template, "Project.toml")
    manifest_source = joinpath(template, "Manifest.toml")
    isfile(project_source) && isfile(manifest_source) ||
        error("--environment must contain Project.toml and Manifest.toml")
    project = TOML.parsefile(project_source)
    required = Set(("JadeJcade", "JunaCore", "MAT", "SignalAnalysis", "FFTW"))
    dependencies = Set(String.(keys(get(project, "deps", Dict()))))
    required <= dependencies || error(
        "environment template lacks replay dependencies: $(collect(setdiff(required, dependencies)))")
    mkpath(destination)
    copy_file_checked(project_source, joinpath(destination, "Project.toml"))
    manifest = TOML.parsefile(manifest_source)
    dependency_tables = manifest["deps"]
    for (name, relative) in (
        "JadeJcade" => "../runtime",
        "JunaCore" => "../sonique/research/jade/JadeCore",
    )
        haskey(dependency_tables, name) || error("environment manifest lacks $name")
        tables = dependency_tables[name]
        tables isa AbstractVector && length(tables) == 1 ||
            error("environment manifest has ambiguous $name entry")
        tables[1]["path"] = relative
    end
    save_toml(joinpath(destination, "Manifest.toml"), manifest)
    (; source_project_sha256=sha_file(project_source),
       source_manifest_sha256=sha_file(manifest_source))
end

function hash_tree(root)
    entries = NamedTuple[]
    for (directory, _, files) in walkdir(root), name in sort(files)
        path = joinpath(directory, name)
        push!(entries, (; relative_path=relpath(path, root), sha256=sha_file(path),
            bytes=filesize(path)))
    end
    sort!(entries; by=entry -> entry.relative_path)
end

function write_source_lock(path, entries)
    open(path, "w") do io
        println(io, "sha256,bytes,relative_path")
        for entry in entries
            occursin(',', entry.relative_path) && error("comma in frozen source path")
            println(io, "$(entry.sha256),$(entry.bytes),$(entry.relative_path)")
        end
        flush(io)
    end
end

function make_read_only(root)
    for (directory, directories, files) in walkdir(root; topdown=false)
        for name in files
            chmod(joinpath(directory, name), 0o444)
        end
        for name in directories
            chmod(joinpath(directory, name), 0o555)
        end
        chmod(directory, 0o555)
    end
end

function reference_hydrophones(index_path)
    lines = readlines(index_path)
    isempty(lines) && error("empty reference index")
    header = split(first(lines), ',')
    column = findfirst(==("hydrophone"), header)
    column === nothing && error("reference index lacks hydrophone column")
    result = Set{Int}()
    for line in lines[2:end]
        fields = split(line, ','; keepempty=true)
        length(fields) == length(header) || error("malformed reference-index row")
        value = tryparse(Int, fields[column])
        value === nothing && error("invalid hydrophone in reference index")
        push!(result, value)
    end
    result
end

function verify_reference(index_path, receipt_path; hydrophone=nothing)
    receipt = TOML.parsefile(receipt_path)
    receipt["status"] == "passed" || error("reference identity receipt did not pass")
    receipt["indexed_cases"] == EXPECTED_CASES || error("reference index has wrong population")
    receipt["coral_daria_identity_equal"] === true ||
        error("CORAL/DARIA identity was not established")
    sha_file(index_path) == receipt["reference_index_sha256"] ||
        error("reference index does not match its receipt")
    if hydrophone !== nothing
        hydrophone in 1:3 || error("hydrophone must be 1, 2, or 3")
        reference_hydrophones(index_path) == Set((hydrophone,)) ||
            error("reference index differs from requested hydrophone")
        if haskey(receipt, "hydrophone")
            Int(receipt["hydrophone"]) == hydrophone ||
                error("reference receipt differs from requested hydrophone")
        elseif hydrophone != 1
            error("non-H1 reference receipt lacks hydrophone authentication")
        end
    end
    receipt
end

function reference_capture_hashes(index_path)
    lines = readlines(index_path)
    isempty(lines) && error("empty reference index")
    header = split(first(lines), ',')
    capture_column = findfirst(==("capture"), header)
    hash_column = findfirst(==("capture_sha256"), header)
    capture_column === nothing && error("reference index lacks capture column")
    hash_column === nothing && error("reference index lacks capture_sha256 column")
    expected = Dict{Int,String}()
    for line in lines[2:end]
        fields = split(line, ','; keepempty=true)
        length(fields) == length(header) || error("malformed reference-index row")
        capture = tryparse(Int, fields[capture_column])
        capture === nothing && error("invalid capture in reference index")
        digest = fields[hash_column]
        isempty(digest) && error("empty capture hash in reference index")
        haskey(expected, capture) && expected[capture] != digest &&
            error("reference index has conflicting hashes for Red $capture")
        expected[capture] = digest
    end
    Set(keys(expected)) == Set(1:4) ||
        error("reference index does not register exactly Red 1 through Red 4")
    expected
end

function verify_data_captures(data, reference_index)
    expected = reference_capture_hashes(reference_index)
    verified = Dict{String,String}()
    for capture in 1:4
        name = "red_$(capture).mat"
        path = joinpath(data, name)
        isfile(path) || error("canonical Red data is missing $name under $data")
        actual = sha_file(path)
        actual == expected[capture] || error(
            "canonical Red data hash mismatch for $name: $actual != $(expected[capture])")
        verified[name] = actual
    end
    verified
end

function main(args=ARGS)
    options = parse_options(args)
    VERSION == v"1.12.6" || error("campaign requires Julia 1.12.6, found $VERSION")
    Threads.nthreads() == 1 || error("preparation requires one Julia thread")
    workers = parse_int(options, "workers")
    time_limit = parse_float(options, "time-limit")
    warmup_solver = get(options, "warmup-solver", "analytic_sp_newton")
    warmup_inner_limit = haskey(options, "warmup-inner-limit") ?
        parse_int(options, "warmup-inner-limit") : 80
    runtime = realpath(abspath(options["runtime"]))
    sonique = realpath(abspath(options["sonique"]))
    environment = realpath(abspath(options["environment"]))
    data = realpath(abspath(options["data"]))
    output = abspath(options["out"])
    ispath(output) && error("refusing to replace existing campaign root: $output")
    reference_index = realpath(abspath(options["reference-index"]))
    reference_receipt = realpath(abspath(options["reference-receipt"]))
    speed_receipt = realpath(abspath(options["speed-receipt"]))
    verify_reference(reference_index, reference_receipt)
    capture_hashes = verify_data_captures(data, reference_index)
    sonique_commit = require_clean_sonique(sonique)
    decoder_relative = normpath(options["decoder-file"])
    relatives = runtime_sources(runtime, options)
    live_src_julia = sort(filter(relative ->
        startswith(relative, "src$(Base.Filesystem.path_separator)") &&
        endswith(relative, ".jl"), relatives))
    isempty(live_src_julia) && error("runtime contains no src/**/*.jl source closure")
    discovered_src_julia = sort([
        relpath(joinpath(directory, name), runtime)
        for (directory, _, files) in walkdir(joinpath(runtime, "src"))
        for name in files if endswith(name, ".jl")
    ])
    live_src_julia == discovered_src_julia ||
        error("not every live runtime src/**/*.jl file is in the frozen closure")
    speed = verify_speed_receipt(speed_receipt, runtime, decoder_relative,
        options["decoder-attempt"])
    require_speed_source_closure(speed.source_hashes, live_src_julia)
    trace_contract = haskey(options, "trace-contract") ?
        TOML.parsefile(joinpath(runtime, normpath(options["trace-contract"]))) :
        Dict{String,Any}()

    mkpath(output)
    frozen = joinpath(output, "frozen")
    frozen_runtime = joinpath(frozen, "runtime")
    frozen_sonique = joinpath(frozen, "sonique")
    frozen_environment = joinpath(frozen, "environment")
    frozen_evidence = joinpath(frozen, "evidence")
    try
        copy_runtime(runtime, frozen_runtime, relatives)
        sonique_files = copy_sonique(sonique, frozen_sonique)
        environment_source = copy_environment(environment, frozen_environment)
        mkpath(frozen_evidence)
        copy_file_checked(reference_index, joinpath(frozen_evidence, "reference_index.csv"))
        copy_file_checked(reference_receipt, joinpath(frozen_evidence, "reference_receipt.toml"))
        copy_file_checked(speed_receipt, joinpath(frozen_evidence, "speed_receipt.toml"))

        entries = hash_tree(frozen)
        lock_path = joinpath(output, "frozen_sha256.csv")
        write_source_lock(lock_path, entries)
        campaign = Dict{String,Any}(
            "schema_version" => 1,
            "status" => "prepared",
            "prepared_utc" => string(now(UTC)),
            "population" => Dict(
                "configurations" => ["n1024-p025", "n1024-p05", "n1024-p15"],
                "captures" => collect(1:4),
                "hydrophone" => 1,
                "snr_db" => collect(0.0:2.0:30.0),
                "frames" => collect(1:47),
                "expected_cases" => EXPECTED_CASES,
            ),
            "decoder" => Dict(
                "attempt_id" => options["decoder-attempt"],
                "source_file" => decoder_relative,
                "source_sha256" => sha_file(joinpath(runtime, decoder_relative)),
                "module" => options["decoder-module"],
                "symbol" => options["decoder-symbol"],
                "warmup_symbol" => get(options, "warmup-symbol", ""),
                "low_level_warmup_enabled" => haskey(options, "warmup-symbol"),
                "warmup_solver" => warmup_solver,
                "warmup_inner_limit" => warmup_inner_limit,
                "time_limit_seconds" => time_limit,
                "max_bp_calls" => 0,
                "max_minsum_calls" => 0,
                "max_decoder_derivative_calls" => 0,
                "trace_contract" => trace_contract,
            ),
            "execution" => Dict(
                "workers" => workers,
                "julia_version" => string(VERSION),
                "julia_threads_per_worker" => 1,
                "blas_threads_per_worker" => 1,
                "fftw_threads_per_worker" => 1,
                "omp_threads_per_worker" => 1,
                "thread_environment" => Dict(
                    "JULIA_NUM_THREADS" => "1",
                    "OPENBLAS_NUM_THREADS" => "1",
                    "OMP_NUM_THREADS" => "1",
                    "MKL_NUM_THREADS" => "1",
                    "BLIS_NUM_THREADS" => "1",
                    "GOTO_NUM_THREADS" => "1",
                    "VECLIB_MAXIMUM_THREADS" => "1",
                    "NUMEXPR_NUM_THREADS" => "1",
                    "FFTW_NUM_THREADS" => "1",
                    "OMP_DYNAMIC" => "FALSE",
                    "MKL_DYNAMIC" => "FALSE",
                ),
                "truth_policy" => "decoder output and trace durable before truth scoring",
                "result_policy" => "atomic per-case directory; failed cases retained and excluded from complete BER cells",
            ),
            "paths" => Dict(
                "data_root" => data,
                "frozen_runtime" => "frozen/runtime",
                "frozen_sonique" => "frozen/sonique",
                "frozen_environment" => "frozen/environment",
                "reference_index" => "frozen/evidence/reference_index.csv",
                "reference_receipt" => "frozen/evidence/reference_receipt.toml",
                "speed_receipt" => "frozen/evidence/speed_receipt.toml",
                "source_lock" => "frozen_sha256.csv",
            ),
            "provenance" => Dict(
                "source_runtime" => runtime,
                "source_sonique" => sonique,
                "sonique_commit" => sonique_commit,
                "runtime_files" => length(relatives),
                "runtime_src_julia_files" => length(live_src_julia),
                "sonique_files" => length(sonique_files),
                "frozen_files" => length(entries),
                "frozen_lock_sha256" => sha_file(lock_path),
                "runtime_project_sha256" => sha_file(joinpath(frozen_runtime, "Project.toml")),
                "runtime_manifest_sha256" => sha_file(joinpath(frozen_runtime, "Manifest.toml")),
                "environment_project_sha256" => sha_file(joinpath(frozen_environment, "Project.toml")),
                "environment_manifest_sha256" => sha_file(joinpath(frozen_environment, "Manifest.toml")),
                "source_environment_project_sha256" => environment_source.source_project_sha256,
                "source_environment_manifest_sha256" => environment_source.source_manifest_sha256,
                "reference_index_sha256" => sha_file(joinpath(frozen_evidence, "reference_index.csv")),
                "reference_receipt_sha256" => sha_file(joinpath(frozen_evidence, "reference_receipt.toml")),
                "speed_receipt_sha256" => sha_file(joinpath(frozen_evidence, "speed_receipt.toml")),
                "speed_frame_seconds" => speed.frame_seconds,
                "speed_seconds_per_1000_payload_bits" => speed.normalized_seconds,
                "speed_source_hashes" => speed.source_hashes,
                "data_capture_sha256" => capture_hashes,
                "trace_contract_sha256" => haskey(options, "trace-contract") ?
                    sha_file(joinpath(runtime, normpath(options["trace-contract"]))) : "",
            ),
        )
        campaign_path = joinpath(output, "campaign.toml")
        save_toml(campaign_path, campaign)
        mkpath(joinpath(output, "cases"))
        mkpath(joinpath(output, "logs"))
        make_read_only(frozen)
        println("Prepared immutable REBECCA Red campaign: $output")
        println("cases=$(EXPECTED_CASES) workers=$workers decoder=$(options["decoder-attempt"])")
        println("No scientific case was run.")
        return 0
    catch
        # Keep a failed preparation for forensic inspection; never reuse it as a campaign.
        failure_path = joinpath(output, "PREPARATION_FAILED.txt")
        open(failure_path, "w") do io
            println(io, "Preparation failed at $(now(UTC)); this directory is not launchable.")
        end
        rethrow()
    end
end

end

if abspath(PROGRAM_FILE) == @__FILE__
    exit(PrepareRebeccaRedCampaign.main())
end

