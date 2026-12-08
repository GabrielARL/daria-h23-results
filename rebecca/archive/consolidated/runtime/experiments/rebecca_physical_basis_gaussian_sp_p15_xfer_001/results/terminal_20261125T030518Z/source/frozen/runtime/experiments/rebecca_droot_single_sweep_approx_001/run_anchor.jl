#!/usr/bin/env julia

module RunDRootSingleSweepApproxAnchor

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

const ATTEMPT_ID = "R3-REBECCA-DROOT-SINGLE-SWEEP-APPROX-001"
const CASE_ID = P.CASE_ID
const ROOT = P.ROOT
const EVIDENCE_ROOT = joinpath(P.PACKAGE_ROOT,"evidence","terminal")
const TIME_LIMIT_SECONDS = 120.0
const OUTER_LIMIT = 80
const REQUIRED_MEASURED_CALLS = 3
const CLEAR_MISS_SECONDS = 5.0

const REQUIRED_EXPERIMENT_SOURCES = (
    "experiments/jade_awgn/bethe_cccp.jl",
    "experiments/jade_awgn/bethe_cccp_newton.jl",
    "experiments/jade_awgn/bethe_cccp_coordinate.jl",
    "experiments/jade_awgn/bethe_cccp_analytic_newton.jl",
    "experiments/jade_awgn/bethe_cccp_fast_moments.jl",
    "experiments/jade_awgn/bethe_cccp_fast_lbfgs.jl",
    "experiments/jade_awgn/bethe_cccp_anderson.jl",
    "experiments/jade_red12/bethe_cccp_conditioning.jl",
    "experiments/jade_red12/bethe_cccp_physical.jl",
    "experiments/rebecca_fast_exact_01/run_paired_benchmark.jl",
    "experiments/rebecca_droot_single_sweep_approx_001/EXPERIMENT_CARD.md",
    "experiments/rebecca_droot_single_sweep_approx_001/droot_single_sweep_approx.jl",
    "experiments/rebecca_droot_single_sweep_approx_001/receiver_extension.jl",
    "experiments/rebecca_droot_single_sweep_approx_001/run_anchor.jl",
    "experiments/rebecca_droot_single_sweep_approx_001/test_droot_single_sweep_approx.jl",
    "experiments/rebecca_droot_single_sweep_approx_001/benchmark_droot_single_sweep_approx.jl",
    "experiments/rebecca_droot_single_sweep_approx_001/synthetic_protocol_graph.jl",
)

const EVIDENCE_FILES = (
    "config.toml","input_identity.toml",
    joinpath("inputs","acquired_samples.bin"),
    joinpath("truth","transmitted_bits.bin"),
)

sha_file(path)=bytes2hex(open(SHA.sha256,path))
sha_payload(bits)=bytes2hex(SHA.sha256(UInt8.(bits)))
sha_multipliers(values)=bytes2hex(SHA.sha256(reinterpret(UInt8,values)))

function save_toml(path,value)
    mkpath(dirname(path))
    open(path,"w") do io
        TOML.print(io,value;sorted=true)
        flush(io)
    end
end

function discover_sources()
    names=Set{String}(("Project.toml","Manifest.toml",
                       REQUIRED_EXPERIMENT_SOURCES...))
    for (directory,_,files) in walkdir(joinpath(ROOT,"src")),name in files
        endswith(name,".jl") || continue
        push!(names,relpath(joinpath(directory,name),ROOT))
    end
    result=sort!(collect(names))
    all(relative->isfile(joinpath(ROOT,relative)),result) ||
        error("required candidate source is missing")
    result
end

hashes(root,names)=Dict(name=>sha_file(joinpath(root,name)) for name in names)

function copy_checked(source,destination)
    isfile(source) || error("missing archive source: $source")
    mkpath(dirname(destination))
    cp(source,destination;force=false)
    sha_file(source)==sha_file(destination) || error("archive copy changed")
end

function archive_named(output,label,root,names)
    destination=joinpath(output,label)
    for relative in names
        copy_checked(joinpath(root,relative),joinpath(destination,relative))
    end
    destination
end

function load_candidate(source_root)
    file=joinpath(source_root,"experiments",
        "rebecca_droot_single_sweep_approx_001","receiver_extension.jl")
    container=Module(:DRootSingleSweepFrozenContainer)
    Base.include(container,file)
    Base.invokelatest(getfield,container,:DRootSingleSweepApproxReceiver)
end

function cpu_affinity()
    line=only(filter(line->startswith(line,"Cpus_allowed_list:"),
                     readlines("/proc/self/status")))
    strip(split(line,':';limit=2)[2])
end

function certificate(outcome)
    outcome.usable_output && outcome.numerical_valid && outcome.payload!==nothing &&
        outcome.status===:certified_exit && outcome.syndrome==0 &&
        outcome.known_bits_valid && outcome.crc_valid
end

function raw_row(timed,outcome,directory,label,measured,payload_bits)
    trace_path=joinpath(directory,"trace.bin")
    payload_path=joinpath(directory,"payload.bin")
    multiplier_path=joinpath(directory,"multipliers.bin")
    serialize(trace_path,outcome.trace)
    serialize(payload_path,outcome.payload)
    serialize(multiplier_path,outcome.final_multipliers)
    row=Dict{String,Any}(
        "attempt_id"=>String(outcome.trace.attempt_id),"case_id"=>CASE_ID,
        "label"=>label,"measured"=>measured,"status"=>String(outcome.status),
        "usable_output"=>outcome.usable_output,
        "numerical_valid"=>outcome.numerical_valid,
        "certificate_passed"=>certificate(outcome),
        "syndrome"=>outcome.syndrome,
        "known_bits_valid"=>outcome.known_bits_valid,
        "crc_valid"=>outcome.crc_valid,
        "end_to_end_seconds"=>timed.time,
        "seconds_per_1000_payload_bits"=>timed.time*1000/payload_bits,
        "allocated_bytes"=>timed.bytes,"gc_seconds"=>timed.gctime,
        "compile_seconds"=>timed.compile_time,
        "solve_seconds"=>isempty(outcome.trace.records) ? 0.0 :
            Float64(last(outcome.trace.records).elapsed_s),
        "accepted_outer"=>outcome.trace.accepted_outer,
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

function validate_structure(outcome,frozen)
    trace=outcome.trace
    trace.attempt_id==ATTEMPT_ID || error("attempt identity changed")
    trace.outer_limit==OUTER_LIMIT && trace.sweeps_per_outer==1 &&
        trace.channel_steps_per_outer==1 || error("frozen schedule changed")
    trace.update_operator===:droot_single_sweep_approx ||
        error("wrong update operator")
    !trace.exact_inner_consistency_required &&
        !trace.monotone_bethe_bound_required &&
        trace.post_sweep_residual_passes==0 ||
        error("approximation boundary changed")
    trace.checks==7452 && trace.edges==36012 ||
        error("conditioned graph changed")
    trace.multiplier_initializations==1 && trace.multiplier_resets==0 ||
        error("multiplier persistence changed")
    length(outcome.final_multipliers)==36012 &&
        all(isfinite,outcome.final_multipliers) || error("invalid multipliers")
    trace.bp_calls==0 && trace.minsum_calls==0 &&
        trace.decoder_derivative_calls==0 && trace.fallback_outputs==0 &&
        trace.decoder_audit.bp_calls==0 &&
        all(iszero,values(trace.decoder_audit.work)) ||
        error("forbidden decoder work detected")
    length(trace.records)<=OUTER_LIMIT || error("outer cap exceeded")
    for record in trace.records
        record.accepted || continue
        record.update.sweep.completed &&
            record.update.sweep.check_messages==trace.edges ||
            error("an accepted update did not contain exactly one edge sweep")
        record.update.channel.accepted || error("channel update failed")
    end
    outcome.payload===nothing || length(outcome.payload)==frozen.settings.nbits ||
        error("payload length changed")
    nothing
end

function call_candidate(candidate,frozen,output,label;measured)
    decoder=Base.invokelatest(getfield,candidate,
        :decode_droot_single_sweep_approx)
    directory=joinpath(output,measured ? "measured" : "warmup",label)
    mkpath(directory)
    GC.gc(true)
    before=copy(frozen.waveform)
    timed=@timed Base.invokelatest(decoder,frozen.modem,frozen.waveform,
        frozen.settings.nbits,frozen.settings.fc,frozen.settings.fs;
        time_limit=TIME_LIMIT_SECONDS)
    outcome=timed.value
    # Raw artifacts and timing are durable before validation or truth access.
    row=raw_row(timed,outcome,directory,label,measured,frozen.settings.nbits)
    frozen.waveform==before || error("candidate modified frozen waveform")
    validate_structure(outcome,frozen)
    validated=copy(row)
    validated["structural_validation_passed"]=true
    save_toml(joinpath(directory,"validated_measurement.toml"),validated)
    row,outcome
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
    BLAS.set_num_threads(1)
    FFTW.set_num_threads(1)
    affinity=cpu_affinity()
    occursin(r"^\d+$",affinity) || error("one pinned logical CPU required")
    output=abspath(args[2])
    ispath(output) && error("refusing to replace existing output: $output")

    source_names=discover_sources()
    before_source_hashes=hashes(ROOT,source_names)
    before_evidence_hashes=hashes(EVIDENCE_ROOT,collect(EVIDENCE_FILES))
    mkpath(output)
    status="execution_failed"
    failure=""
    result=Dict{String,Any}()
    started=now(UTC)
    try
        frozen_source=archive_named(output,joinpath("source","runtime"),ROOT,
                                    source_names)
        frozen_evidence=archive_named(output,"evidence",EVIDENCE_ROOT,
                                      collect(EVIDENCE_FILES))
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
        stopped_after_clear_miss=false
        for index in 1:REQUIRED_MEASURED_CALLS
            label="call-$(lpad(index,2,'0'))"
            row,outcome=call_candidate(candidate,frozen,output,label;measured=true)
            push!(measured_rows,row)
            push!(measured_outcomes,outcome)
            if index==1 && row["end_to_end_seconds"]>=CLEAR_MISS_SECONDS
                stopped_after_clear_miss=true
                break
            end
        end

        # Truth is first deserialized after every selected measured artifact,
        # multiplier vector, trace and raw timing has become durable.
        truth=deserialize(frozen.truth_file)
        P.sha_payload(truth)==P.PAYLOAD_SHA256 || error("truth identity changed")
        scored=Dict{String,Any}[]
        payload_errors=Int[]
        for (row,outcome) in zip(measured_rows,measured_outcomes)
            errors=outcome.payload===nothing ? frozen.settings.nbits :
                count(outcome.payload .!= truth)
            push!(payload_errors,errors)
            scored_row=copy(row)
            scored_row["payload_errors"]=errors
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
        certificate_gate=completed_three &&
            all(Bool(row["certificate_passed"]) for row in measured_rows)
        zero_error_gate=completed_three && all(iszero,payload_errors)
        frame_gate=completed_three && median_seconds<2.0
        normalized_gate=completed_three && median_normalized<1.0
        launch_eligible=certificate_gate && zero_error_gate &&
            (frame_gate || normalized_gate)
        result=Dict(
            "attempt_id"=>ATTEMPT_ID,"case_id"=>CASE_ID,
            "warmup"=>warm,"measured_calls"=>scored,
            "measured_call_count"=>length(measured_rows),
            "stopped_after_first_clear_miss"=>stopped_after_clear_miss,
            "median_end_to_end_seconds"=>median_seconds,
            "median_seconds_per_1000_payload_bits"=>median_normalized,
            "certificate_gate_passed"=>certificate_gate,
            "zero_error_gate_passed"=>zero_error_gate,
            "frame_gate_passed"=>frame_gate,
            "normalized_gate_passed"=>normalized_gate,
            "launch_eligible"=>launch_eligible,
            "claim_boundary"=>
                "one authenticated approximate Route-3 anchor; no campaign launched by this runner",
        )
        status="passed"
    catch err
        failure=sprint(showerror,err,catch_backtrace())
    end

    source_unchanged=try hashes(ROOT,source_names)==before_source_hashes catch; false end
    evidence_unchanged=try hashes(EVIDENCE_ROOT,collect(EVIDENCE_FILES))==
        before_evidence_hashes catch; false end
    if !(source_unchanged && evidence_unchanged)
        status="source_changed"
        isempty(failure) && (failure="source or evidence changed")
    end
    manifest=Dict{String,Any}(
        "schema_version"=>1,"attempt_id"=>ATTEMPT_ID,"case_id"=>CASE_ID,
        "status"=>status,"failure"=>failure,"started_utc"=>string(started),
        "finished_utc"=>string(now(UTC)),"source_root"=>ROOT,
        "source_hashes"=>before_source_hashes,"source_unchanged"=>source_unchanged,
        "evidence_hashes"=>before_evidence_hashes,
        "evidence_unchanged"=>evidence_unchanged,
        "configuration_sha256"=>P.CONFIG_SHA256,
        "graph_sha256"=>P.GRAPH_SHA256,
        "corrected_waveform_sha256"=>P.CORRECTED_WAVEFORM_SHA256,
        "truth_payload_sha256"=>P.PAYLOAD_SHA256,
        "julia_version"=>string(VERSION),"julia_threads"=>Threads.nthreads(),
        "blas_threads"=>BLAS.get_num_threads(),"fftw_threads"=>1,
        "omp_threads"=>get(ENV,"OMP_NUM_THREADS","unset"),
        "cpu_affinity"=>affinity,"outer_limit"=>OUTER_LIMIT,
        "sweeps_per_outer"=>1,"channel_steps_per_outer"=>1,
        "time_limit_seconds_per_call"=>TIME_LIMIT_SECONDS,
        "clear_miss_seconds"=>CLEAR_MISS_SECONDS,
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
        "manifest_sha256"=>sha_file(joinpath(output,"manifest.toml")),
        "artifact_hashes"=>artifact_hashes(output),
    )
    save_toml(joinpath(output,"completion.toml"),completion)
    println("D-root single-sweep authenticated anchor: $status; $output")
    isempty(failure) || println(stderr,failure)
    status=="passed" ? 0 : 2
end

end # module

if abspath(PROGRAM_FILE)==@__FILE__
    exit(RunDRootSingleSweepApproxAnchor.main())
end

