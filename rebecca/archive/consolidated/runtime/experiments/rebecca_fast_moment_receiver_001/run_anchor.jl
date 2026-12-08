#!/usr/bin/env julia

module RunRebeccaFastMomentReceiverAnchor

using Dates
using FFTW
using LinearAlgebra
using Serialization
using SHA
using Statistics
using TOML

include(joinpath(@__DIR__,"..","rebecca_fast_exact_01",
                 "run_paired_benchmark.jl"))
const P = RunRebeccaFastPairedBenchmark

const ATTEMPT_ID = "R3-REBECCA-FAST-MOMENT-RECEIVER-001"
const CASE_ID = P.CASE_ID
const ROOT = P.ROOT
const EVIDENCE_ROOT = joinpath(P.PACKAGE_ROOT,"evidence","terminal")
const RETAINED_ROOT = joinpath(ROOT,"experiments","rebecca_speed_s2_002",
    "results","warmstart_anchor_20261124T151013Z")
const TIME_LIMIT_SECONDS = 120.0
const EARLY_STOP_SECONDS = 5.0
const REQUIRED_MEASURED_CALLS = 3

const REQUIRED_EXPERIMENT_SOURCES = (
    "experiments/jade_awgn/bethe_cccp.jl",
    "experiments/jade_awgn/bethe_cccp_newton.jl",
    "experiments/jade_awgn/bethe_cccp_coordinate.jl",
    "experiments/jade_awgn/bethe_cccp_analytic_newton.jl",
    "experiments/jade_awgn/bethe_cccp_fast_moments.jl",
    "experiments/jade_awgn/bethe_cccp_fast_lbfgs.jl",
    "experiments/jade_awgn/bethe_cccp_anderson.jl",
    "experiments/jade_awgn/bethe_cccp_analytic_flat_kernels.jl",
    "experiments/jade_awgn/bethe_cccp_flat_schwarz_preconditioner.jl",
    "experiments/jade_awgn/bethe_cccp_fast_moment_newton.jl",
    "experiments/jade_awgn/bethe_cccp_fast_moment_newton_bound.jl",
    "experiments/jade_awgn/test_bethe_cccp_fast_moments.jl",
    "experiments/jade_awgn/test_bethe_cccp_analytic_flat_kernels.jl",
    "experiments/jade_awgn/test_bethe_cccp_flat_schwarz_preconditioner.jl",
    "experiments/jade_awgn/test_bethe_cccp_fast_moment_newton.jl",
    "experiments/jade_awgn/test_bethe_cccp_fast_moment_newton_bound.jl",
    "experiments/jade_red12/bethe_cccp_conditioning.jl",
    "experiments/jade_red12/bethe_cccp_coupled.jl",
    "experiments/jade_red12/bethe_cccp_physical.jl",
    "experiments/jade_red12/bethe_cccp_receiver.jl",
    "experiments/rebecca_fast_exact_01/run_paired_benchmark.jl",
    "experiments/rebecca_fast_moment_receiver_001/EXPERIMENT_CARD.md",
    "experiments/rebecca_fast_moment_receiver_001/receiver_extension.jl",
    "experiments/rebecca_fast_moment_receiver_001/run_anchor.jl",
)

const EVIDENCE_FILES = (
    "config.toml","input_identity.toml",
    joinpath("inputs","acquired_samples.bin"),
    joinpath("truth","transmitted_bits.bin"),
)

const RETAINED_FILES = (
    "manifest.toml","completion.toml",
    joinpath("measured","trace.bin"),
    joinpath("measured","payload.bin"),
)

sha_file(path) = bytes2hex(open(SHA.sha256,path))
sha_payload(bits) = bytes2hex(SHA.sha256(UInt8.(bits)))
sha_multipliers(values) = bytes2hex(SHA.sha256(reinterpret(UInt8,values)))

function save_toml(path,value)
    mkpath(dirname(path))
    open(path,"w") do io
        TOML.print(io,value;sorted=true)
        flush(io)
    end
end

function discover_sources()
    names = Set{String}(("Project.toml","Manifest.toml",
                         REQUIRED_EXPERIMENT_SOURCES...))
    for (directory,_,files) in walkdir(joinpath(ROOT,"src")),name in files
        endswith(name,".jl") || continue
        push!(names,relpath(joinpath(directory,name),ROOT))
    end
    result = sort!(collect(names))
    for relative in result
        isfile(joinpath(ROOT,relative)) || error("missing source: $relative")
    end
    result
end

hashes(root,names) = Dict(name=>sha_file(joinpath(root,name)) for name in names)

function copy_checked(source,destination)
    isfile(source) || error("missing archive source: $source")
    mkpath(dirname(destination))
    cp(source,destination;force=false)
    sha_file(source)==sha_file(destination) ||
        error("archive copy changed: $source")
end

function archive_named(output,label,root,names)
    destination = joinpath(output,label)
    for relative in names
        copy_checked(joinpath(root,relative),joinpath(destination,relative))
    end
    destination
end

function load_candidate(source_root)
    file = joinpath(source_root,"experiments",
        "rebecca_fast_moment_receiver_001","receiver_extension.jl")
    container = Module(:RebeccaFastMomentFrozenContainer)
    Base.include(container,file)
    Base.invokelatest(getfield,container,:RebeccaFastMomentReceiver)
end

function cpu_affinity()
    line = only(filter(line->startswith(line,"Cpus_allowed_list:"),
                       readlines("/proc/self/status")))
    strip(split(line,':';limit=2)[2])
end

function bit_total(trace,field)
    sum(record->record.accepted && hasproperty(record.bit,field) ?
        Int(getproperty(record.bit,field)) : 0,trace.records;init=0)
end

function bit_max(trace,field;default=Inf)
    values = Float64[getproperty(record.bit,field) for record in trace.records
        if record.accepted && hasproperty(record.bit,field)]
    isempty(values) ? default : maximum(values)
end

function raw_row(timed,outcome,directory,label,measured,payload_bits)
    trace_path=joinpath(directory,"trace.bin")
    payload_path=joinpath(directory,"payload.bin")
    multiplier_path=joinpath(directory,"multipliers.bin")
    serialize(trace_path,outcome.trace)
    serialize(payload_path,outcome.payload)
    serialize(multiplier_path,outcome.final_multipliers)
    trace=outcome.trace
    row=Dict{String,Any}(
        "attempt_id"=>String(trace.attempt_id),"case_id"=>CASE_ID,
        "label"=>label,"measured"=>measured,
        "status"=>String(outcome.status),
        "usable_output"=>outcome.usable_output,
        "numerical_valid"=>outcome.numerical_valid,
        "syndrome"=>outcome.syndrome,
        "known_bits_valid"=>outcome.known_bits_valid,
        "crc_valid"=>outcome.crc_valid,
        "end_to_end_seconds"=>timed.time,
        "seconds_per_1000_payload_bits"=>timed.time*1000/payload_bits,
        "allocated_bytes"=>timed.bytes,"gc_seconds"=>timed.gctime,
        "compile_seconds"=>timed.compile_time,
        "solve_seconds"=>isempty(trace.records) ? 0.0 :
            Float64(last(trace.records).elapsed_s),
        "accepted_outer"=>trace.accepted_outer,
        "initial_objective"=>trace.initial_objective,
        "final_objective"=>trace.final_objective,
        "max_marginal_residual"=>bit_max(trace,:residual),
        "max_gradient_norm"=>bit_max(trace,:gradient_norm),
        "inner_iterations"=>bit_total(trace,:inner_iterations),
        "dual_evaluations"=>bit_total(trace,:dual_evaluations),
        "analytic_evaluations"=>bit_total(trace,:analytic_evaluations),
        "pattern_evaluations"=>bit_total(trace,:pattern_evaluations),
        "hessian_products"=>bit_total(trace,:hessian_products),
        "cg_iterations"=>bit_total(trace,:cg_iterations),
        "warm_coordinate_sweeps"=>bit_total(trace,:warm_coordinate_sweeps),
        "fast_moment_safe_checks"=>bit_total(trace,:fast_moment_safe_checks),
        "fast_moment_fallback_checks"=>bit_total(trace,:fast_moment_fallback_checks),
        "line_search_backtracks"=>bit_total(trace,:line_search_backtracks),
        "payload_output_sha256"=>outcome.payload===nothing ? "" :
            sha_payload(outcome.payload),
        "multiplier_output_sha256"=>sha_multipliers(outcome.final_multipliers),
        "trace_artifact_sha256"=>sha_file(trace_path),
        "payload_artifact_sha256"=>sha_file(payload_path),
        "multiplier_artifact_sha256"=>sha_file(multiplier_path),
    )
    save_toml(joinpath(directory,"raw_measurement.toml"),row)
    row
end

function strict_validate(outcome,frozen)
    trace=outcome.trace
    trace.attempt_id==ATTEMPT_ID || error("attempt identity changed")
    trace.inner_solver===:fast_moment_newton || error("wrong inner solver")
    trace.penalty_beta==0.0 && trace.temperature==1.0 &&
        trace.centered_dual===true || error("pure REBECCA objective changed")
    trace.analytic_warm_sweeps==1 || error("warm schedule changed")
    trace.schwarz_bit_weight==8.0 && trace.schwarz_check_weight==1.0 ||
        error("Schwarz weights changed")
    outcome.usable_output && outcome.numerical_valid &&
        outcome.payload!==nothing || error("no usable output: $(outcome.status)")
    outcome.status===:certified_exit && outcome.syndrome==0 &&
        outcome.known_bits_valid && outcome.crc_valid ||
        error("hard certificate failed")
    length(outcome.payload)==frozen.settings.nbits ||
        error("payload length changed")
    length(outcome.final_multipliers)==36012 &&
        all(isfinite,outcome.final_multipliers) ||
        error("invalid final multipliers")
    trace.bp_calls==0 && trace.minsum_calls==0 &&
        trace.decoder_derivative_calls==0 && trace.decoder_audit.bp_calls==0 &&
        all(iszero,values(trace.decoder_audit.work)) ||
        error("forbidden decoder work detected")
    P.validate_trace(:candidate,outcome)
    all(record->record.accepted &&
        record.bit.inner_solver===:fast_moment_newton &&
        record.bit.residual<=1e-7 && record.bit.pattern_evaluations>=1 &&
        record.bit.warm_coordinate_sweeps==1 &&
        record.bit.bp_calls==0 && record.bit.minsum_calls==0 &&
        record.bit.decoder_derivative_calls==0 &&
        record.bit.fallback_outputs==0,trace.records) ||
        error("belief-block exactness contract failed")
    nothing
end

function call_candidate(candidate,frozen,output,label;measured)
    decoder=Base.invokelatest(getfield,candidate,:decode_rebecca_fast_moment)
    directory=joinpath(output,measured ? "measured" : "warmup",label)
    mkpath(directory)
    GC.gc(true)
    before=copy(frozen.waveform)
    timed=@timed Base.invokelatest(decoder,frozen.modem,frozen.waveform,
        frozen.settings.nbits,frozen.settings.fc,frozen.settings.fs;
        time_limit=TIME_LIMIT_SECONDS)
    outcome=timed.value
    # Durability precedes input, certificate and truth checks.
    row=raw_row(timed,outcome,directory,label,measured,frozen.settings.nbits)
    frozen.waveform==before || error("candidate modified frozen waveform")
    strict_validate(outcome,frozen)
    validated=copy(row)
    validated["strict_validation_passed"]=true
    save_toml(joinpath(directory,"validated_measurement.toml"),validated)
    row,outcome
end

function retained_receipt(output)
    destination=archive_named(output,"retained_exact_receipt",RETAINED_ROOT,
                              collect(RETAINED_FILES))
    manifest=TOML.parsefile(joinpath(destination,"manifest.toml"))
    measured=manifest["result"]["measured"]
    trace=deserialize(joinpath(destination,"measured","trace.bin"))
    payload=deserialize(joinpath(destination,"measured","payload.bin"))
    Dict{String,Any}(
        "attempt_id"=>String(manifest["attempt_id"]),
        "end_to_end_seconds"=>Float64(measured["end_to_end_seconds"]),
        "final_objective"=>Float64(measured["final_objective"]),
        "accepted_outer"=>Int(measured["accepted_outer"]),
        "inner_iterations"=>Int(measured["inner_iterations"]),
        "analytic_evaluations"=>Int(measured["analytic_evaluations"]),
        "hessian_products"=>Int(measured["hessian_products"]),
        "payload_sha256"=>sha_payload(payload),
        "trace_sha256"=>sha_file(joinpath(destination,"measured","trace.bin")),
        "multiplier_comparison"=>"unavailable: retained receipt stores no multiplier vector",
        "trace_record_count"=>length(trace.records),
    )
end

function artifact_hashes(output)
    result=Dict{String,String}()
    for (directory,_,files) in walkdir(output),name in sort(files)
        relative=relpath(joinpath(directory,name),output)
        relative=="completion.toml" && continue
        result[relative]=sha_file(joinpath(directory,name))
    end
    result
end

function main(args=ARGS)
    length(args)==2 && args[1]=="--out" ||
        error("usage: run_anchor.jl --out NEW_OUTPUT_DIRECTORY")
    VERSION==v"1.12.6" || error("Julia 1.12.6 required")
    Threads.nthreads()==1 || error("one Julia thread required")
    get(ENV,"OMP_NUM_THREADS","")=="1" || error("OMP_NUM_THREADS=1 required")
    get(ENV,"OPENBLAS_NUM_THREADS","")=="1" ||
        error("OPENBLAS_NUM_THREADS=1 required")
    BLAS.set_num_threads(1); FFTW.set_num_threads(1)
    BLAS.get_num_threads()==1 && FFTW.get_num_threads()==1 ||
        error("one BLAS/FFTW thread required")
    affinity=cpu_affinity()
    occursin(r"^\d+$",affinity) || error("one pinned logical CPU required")
    output=abspath(args[2])
    ispath(output) && error("refusing to replace existing output: $output")

    source_names=discover_sources()
    before_source_hashes=hashes(ROOT,source_names)
    before_evidence_hashes=hashes(EVIDENCE_ROOT,collect(EVIDENCE_FILES))
    before_retained_hashes=hashes(RETAINED_ROOT,collect(RETAINED_FILES))
    mkpath(output)
    status="execution_failed"; failure=""; result=Dict{String,Any}()
    started=now(UTC)
    try
        frozen_source=archive_named(output,joinpath("source","runtime"),ROOT,
                                    source_names)
        frozen_evidence=archive_named(output,"evidence",EVIDENCE_ROOT,
                                      collect(EVIDENCE_FILES))
        retained=retained_receipt(output)
        candidate=load_candidate(frozen_source)
        options=(;out=output,evidence=frozen_evidence,
            baseline=abspath(P.DEFAULT_BASELINE_ROOT),pairs=2,contention=true)
        frozen=P.load_frozen_case(options)
        P.sha_signal(frozen.waveform)==P.CORRECTED_WAVEFORM_SHA256 ||
            error("corrected waveform changed")

        warm,warm_outcome=call_candidate(candidate,frozen,output,"full-path";
                                          measured=false)
        measured_rows=Dict{String,Any}[]
        measured_outcomes=Any[]
        stopped_early=false
        for index in 1:REQUIRED_MEASURED_CALLS
            label="call-$(lpad(index,2,'0'))"
            row,outcome=call_candidate(candidate,frozen,output,label;measured=true)
            push!(measured_rows,row); push!(measured_outcomes,outcome)
            if row["end_to_end_seconds"]>=EARLY_STOP_SECONDS
                stopped_early=true
                break
            end
        end

        payload_hashes=String[warm["payload_output_sha256"]]
        append!(payload_hashes,getindex.(measured_rows,"payload_output_sha256"))
        length(unique(payload_hashes))==1 || error("candidate payloads differ")
        first(payload_hashes)==retained["payload_sha256"] ||
            error("candidate payload differs from retained exact receipt")
        for row in measured_rows
            tolerance=1e-7*(1+abs(retained["final_objective"]))
            abs(row["final_objective"]-retained["final_objective"])<=tolerance ||
                error("terminal objective differs from retained exact receipt")
            row["accepted_outer"]==retained["accepted_outer"] ||
                error("accepted outer count differs from retained receipt")
        end

        # Truth is first deserialized here, after all selected measured calls,
        # payloads, traces, multipliers and raw timing receipts are durable.
        truth=deserialize(frozen.truth_file)
        P.sha_payload(truth)==P.PAYLOAD_SHA256 || error("truth identity changed")
        scored=Dict{String,Any}[]
        for (row,outcome) in zip(measured_rows,measured_outcomes)
            errors=count(outcome.payload .!= truth)
            errors==0 || error("$(row["label"]) returned $errors payload errors")
            scored_row=copy(row); scored_row["payload_errors"]=errors
            push!(scored,scored_row)
        end
        save_toml(joinpath(output,"scoring.toml"),Dict(
            "truth_payload_sha256"=>P.sha_payload(truth),"calls"=>scored))

        completed_three=length(measured_rows)==REQUIRED_MEASURED_CALLS
        times=Float64[row["end_to_end_seconds"] for row in measured_rows]
        normalized=Float64[row["seconds_per_1000_payload_bits"]
                           for row in measured_rows]
        median_seconds=median(times)
        median_normalized=median(normalized)
        frame_gate=completed_three && median_seconds<2.0
        normalized_gate=completed_three && median_normalized<1.0
        candidate_work=Dict(
            "inner_iterations"=>measured_rows[end]["inner_iterations"],
            "analytic_evaluations"=>measured_rows[end]["analytic_evaluations"],
            "hessian_products"=>measured_rows[end]["hessian_products"],
            "accepted_outer"=>measured_rows[end]["accepted_outer"],
        )
        comparison=Dict(
            "retained"=>retained,"candidate_last"=>candidate_work,
            "objective_absolute_difference"=>abs(
                measured_rows[end]["final_objective"]-retained["final_objective"]),
            "payloads_identical"=>true,
            "multiplier_note"=>retained["multiplier_comparison"],
        )
        result=Dict(
            "attempt_id"=>ATTEMPT_ID,"case_id"=>CASE_ID,
            "warmup"=>warm,"measured_calls"=>measured_rows,
            "measured_call_count"=>length(measured_rows),
            "stopped_early_at_five_seconds"=>stopped_early,
            "median_end_to_end_seconds"=>median_seconds,
            "median_seconds_per_1000_payload_bits"=>median_normalized,
            "frame_gate_passed"=>frame_gate,
            "normalized_gate_passed"=>normalized_gate,
            "launch_eligible"=>frame_gate || normalized_gate,
            "retained_comparison"=>comparison,
            "claim_boundary"=>
                "one authenticated Red anchor; this runner does not launch a campaign",
        )
        status="passed"
    catch err
        failure=sprint(showerror,err,catch_backtrace())
    end

    source_unchanged = try hashes(ROOT,source_names)==before_source_hashes catch; false end
    evidence_unchanged = try hashes(EVIDENCE_ROOT,collect(EVIDENCE_FILES))==
        before_evidence_hashes catch; false end
    retained_unchanged = try hashes(RETAINED_ROOT,collect(RETAINED_FILES))==
        before_retained_hashes catch; false end
    if !(source_unchanged && evidence_unchanged && retained_unchanged)
        status="source_changed"
        isempty(failure) && (failure="source, evidence, or retained receipt changed")
    end
    manifest=Dict{String,Any}(
        "schema_version"=>1,"attempt_id"=>ATTEMPT_ID,"case_id"=>CASE_ID,
        "status"=>status,"failure"=>failure,"started_utc"=>string(started),
        "finished_utc"=>string(now(UTC)),"source_root"=>ROOT,
        "source_file_count"=>length(source_names),
        "source_hashes"=>before_source_hashes,
        "source_unchanged"=>source_unchanged,
        "evidence_hashes"=>before_evidence_hashes,
        "evidence_unchanged"=>evidence_unchanged,
        "retained_receipt_hashes"=>before_retained_hashes,
        "retained_receipt_unchanged"=>retained_unchanged,
        "configuration_sha256"=>P.CONFIG_SHA256,
        "graph_sha256"=>P.GRAPH_SHA256,
        "corrected_waveform_sha256"=>P.CORRECTED_WAVEFORM_SHA256,
        "truth_payload_sha256"=>P.PAYLOAD_SHA256,
        "julia_version"=>string(VERSION),
        "julia_threads"=>Threads.nthreads(),
        "blas_threads"=>BLAS.get_num_threads(),"fftw_threads"=>1,
        "omp_threads"=>get(ENV,"OMP_NUM_THREADS","unset"),
        "cpu_affinity"=>affinity,
        "time_limit_seconds_per_call"=>TIME_LIMIT_SECONDS,
        "early_stop_seconds"=>EARLY_STOP_SECONDS,
        "required_measured_calls"=>REQUIRED_MEASURED_CALLS,
        "truth_policy"=>
            "truth deserialized only after all selected measured artifacts and raw timings were durable",
        "contention_disclosed"=>true,
        "contention_note"=>
            "unrelated one-thread JunaV2 OFDM/BP feedback production worker remained active",
        "result"=>result,
    )
    save_toml(joinpath(output,"manifest.toml"),manifest)
    completion=Dict{String,Any}(
        "schema_version"=>1,"attempt_id"=>ATTEMPT_ID,"case_id"=>CASE_ID,
        "status"=>status,"failure"=>failure,
        "source_unchanged"=>source_unchanged,
        "evidence_unchanged"=>evidence_unchanged,
        "retained_receipt_unchanged"=>retained_unchanged,
        "manifest_sha256"=>sha_file(joinpath(output,"manifest.toml")),
        "artifact_hashes"=>artifact_hashes(output),
    )
    save_toml(joinpath(output,"completion.toml"),completion)
    println("REBECCA fast-moment authenticated anchor: $status; $output")
    isempty(failure) || println(stderr,failure)
    status=="passed" ? 0 : 2
end

end

if abspath(PROGRAM_FILE)==@__FILE__
    exit(RunRebeccaFastMomentReceiverAnchor.main())
end
