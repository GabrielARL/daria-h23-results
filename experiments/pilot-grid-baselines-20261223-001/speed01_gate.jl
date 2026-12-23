#!/usr/bin/env julia
using LinearAlgebra, Serialization, SHA, Statistics, TOML
include(joinpath(@__DIR__, "baseline_worker.jl"))
const W = PilotGridBaselineWorker

const SCIENTIFIC_RAW_FIELDS = (:metrics, :cfo, :trace, :word, :channel_llr, :posterior_llr)
scientific_raw(raw) = NamedTuple{SCIENTIFIC_RAW_FIELDS}(Tuple(getproperty(raw,k) for k in SCIENTIFIC_RAW_FIELDS))
function exact_raw(left, right)
    isequal(scientific_raw(left), scientific_raw(right)) || error("decoded scientific state differs")
    for key in (:metrics, :channel_llr, :posterior_llr)
        a, b = getproperty(left,key), getproperty(right,key)
        reinterpret(UInt8, a) == reinterpret(UInt8, b) || error("decoded floating-point bytes differ: $key")
    end
    W.bits_sha(left.word) == W.bits_sha(right.word) || error("decoded word bytes differ")
    nothing
end

function run_gate_loaded(rt, fixtures, registration, reference, cases, report_path, registration_path, reference_path)
    runsha, oldsha = W.sha_file(registration_path), W.sha_file(reference_path)
    root = dirname(report_path)
    rows = Dict{String,Any}[]
    mkpath(joinpath(root,"cases"))
    warmed = false
    for (index, spec) in enumerate(cases)
        W.verify_lock(registration)
        olddir = joinpath(reference["output_root"],"cases",spec.case_id)
        marker = W.validate_complete(olddir,oldsha,spec.case_id)
        saved = open(deserialize,joinpath(olddir,"state.jls"))
        saved.run_sha256 == oldsha && saved.case_id == spec.case_id &&
            saved.input_sha256 == marker["artifacts"]["input.toml"] || error("retained state identity differs")
        isequal(saved.input,TOML.parsefile(joinpath(olddir,"input.toml"))) || error("retained input readback differs")
        context = W.build_context(rt,joinpath(registration["config_root"],spec.configuration*".toml"),spec.pilot)
        cc = W.build_capture(rt,context,registration,spec.h,spec.red)
        clean = W.clean_frame(rt,context,cc,spec.h,spec.red,spec.frame)
        noise_power = clean.power / 10.0^(Float64(spec.snr)/10.0)
        noise = sqrt(noise_power) .* clean.unit
        received = clean.replayed + noise
        support, lfm = rt.paper.support, rt.paper.lfm
        identities = Dict("payload_sha256"=>W.call(support.sha_payload,clean.bits),
            "transmitted_sha256"=>W.call(support.sha_signal,clean.transmitted),
            "replayed_sha256"=>W.call(support.sha_signal,clean.replayed),
            "noise_sha256"=>W.call(support.sha_signal,noise),
            "received_sha256"=>W.call(support.sha_signal,received))
        all(saved.input[key] == val for (key,val) in identities) || error("physical reconstruction differs")
        isequal(clean.power,saved.input["reference_power"]) &&
            isequal(noise_power,saved.input["noise_power"]) &&
            context.graph.parity_sha256 == saved.input["graph_sha256"] || error("power/graph differs")
        native = () -> W.call(lfm.acquire,received,context.geometry;
            fc=context.settings.fc,pilot_guard=context.pilot_guard)
        optimized = () -> W.acquire_registered(lfm,received,context.geometry,registration;
            fc=context.settings.fc,pilot_guard=context.pilot_guard)
        if !warmed
            a, b = native(), optimized()
            isequal(a,b) || error("warm-up acquisition differs")
            warmed = true
        end
        # Alternate order after warm-up. These timings include complete acquisition,
        # not reconstruction, decoding, saved-state checks or process startup.
        if isodd(index)
            native_timed = @timed native()
            optimized_timed = @timed optimized()
        else
            optimized_timed = @timed optimized()
            native_timed = @timed native()
        end
        a, b = native_timed.value, optimized_timed.value
        isequal(a.waveform,b.waveform) &&
            W.call(support.sha_signal,a.waveform) == W.call(support.sha_signal,b.waveform) ==
            saved.input["corrected_sha256"] || error("corrected waveform bytes differ")
        isequal(a.diagnostics,b.diagnostics) &&
            isequal(W.toml_safe(a.diagnostics),saved.input["acquisition"]) || error("acquisition diagnostics differ")
        a.diagnostics.acquired || error("retained gate case no longer acquires")
        native_raw = Dict{String,Any}()
        optimized_raw = Dict{String,Any}()
        # Independent receiver scratch for each path, with unchanged native code.
        for (name, receiver) in zip(W.RECEIVERS,context.baselines)
            native_raw[name] = W.raw_decode(rt,context,deepcopy(receiver),name,a.waveform)
            optimized_raw[name] = W.raw_decode(rt,context,deepcopy(receiver),name,b.waveform)
            exact_raw(native_raw[name],optimized_raw[name])
            exact_raw(native_raw[name],saved.raw[name])
        end
        state = (;case_id=spec.case_id,registration_sha256=runsha,source_registration_sha256=oldsha,
            identities,native_acquisition=a,optimized_acquisition=b,native_raw,optimized_raw)
        casepath = joinpath(root,"cases",spec.case_id*".jls")
        W.atomic_new(io -> serialize(io,state),casepath)
        readback = open(deserialize,casepath)
        isequal(state,readback) || error("gate saved-state readback differs")
        fixture = (;runtime=rt,context,case=(;waveform=b.waveform,noise_power,case_id=spec.case_id),rate="1/4")
        score_context = W.call(fixtures.receiver_context,fixture)
        for name in W.RECEIVERS
            checked_a = W.validate_raw(readback.native_raw[name],context,score_context)
            checked_b = W.validate_raw(readback.optimized_raw[name],context,score_context)
            isequal(checked_a,checked_b) || error("decoded validation differs")
            errors = count(checked_b.payload .!= clean.bits)
            receipt = TOML.parsefile(joinpath(olddir,name*".toml"))
            errors == receipt["payload_errors"] && checked_b.syndrome == receipt["syndrome"] &&
                checked_b.crc == receipt["crc_valid"] && checked_b.known == receipt["known_bits_valid"] ||
                error("payload/parity/CRC score differs from retained state")
        end
        push!(rows,Dict("case_id"=>spec.case_id,"native_seconds"=>native_timed.time,
            "optimized_seconds"=>optimized_timed.time,"native_allocated_bytes"=>native_timed.bytes,
            "optimized_allocated_bytes"=>optimized_timed.bytes,"state_sha256"=>W.sha_file(casepath),
            "corrected_sha256"=>saved.input["corrected_sha256"],
            "selected_candidate"=>string(a.diagnostics.selected_candidate_id),
            "model_order"=>a.diagnostics.model_order))
        println("EXACT $(spec.case_id) native=$(native_timed.time) optimized=$(optimized_timed.time)");flush(stdout)
        GC.gc(false)
    end
    W.verify_files(registration["source_files"])
    W.verify_files(reference["source_files"])
    W.verify_lock(registration)
    W.sha_file(registration_path) == runsha && W.sha_file(reference_path) == oldsha || error("registration changed")
    W.write_toml(report_path,Dict("schema_version"=>1,"status"=>"passed",
        "registration_sha256"=>runsha,"source_registration_sha256"=>oldsha,
        "comparison_cases"=>length(rows),"comparison_case_ids"=>[x["case_id"] for x in rows],
        "input_hashes_equal"=>true,"acquisition_samples_equal"=>true,
        "acquisition_diagnostics_equal"=>true,"decoded_states_equal"=>true,"payload_scores_equal"=>true,
        "native_acquisition_seconds"=>sum(x["native_seconds"] for x in rows),
        "optimized_acquisition_seconds"=>sum(x["optimized_seconds"] for x in rows),
        "median_paired_acquisition_speedup"=>median(x["native_seconds"]/x["optimized_seconds"] for x in rows),
        "native_allocated_bytes"=>sum(x["native_allocated_bytes"] for x in rows),
        "optimized_allocated_bytes"=>sum(x["optimized_allocated_bytes"] for x in rows),
        "scope"=>"warmed paired acquisition; excludes startup/reconstruction/decoding; not a BER measurement",
        "excluded_raw_operational_fields"=>["seconds","allocated_bytes","gc_seconds"],
        "cases"=>rows,"completed_utc"=>W.utcnow()))
    println("SPEED01_EXACTNESS_PASSED cases=$(length(rows))");flush(stdout)
end

function main(args=ARGS)
    length(args)==4 || error("usage: speed01_gate.jl NEW_REG OLD_REG CASE_LIST REPORT_TOML")
    VERSION == v"1.12.6" && Threads.nthreads()==1 || error("single-thread Julia 1.12.6 required")
    registration_path, reference_path, list_path, report_path = abspath.(args)
    registration, reference = TOML.parsefile(registration_path), TOML.parsefile(reference_path)
    get(registration,"acquisition_mode","") == "speed01" || error("optimized registration required")
    get(reference,"acquisition_mode","native") == "native" || error("native reference required")
    W.verify_lock(registration)
    W.verify_files(registration["source_files"])
    W.verify_files(reference["source_files"])
    W.verify_files(registration["capture_files"])
    cases = W.safe_case.(TOML.parsefile(list_path)["cases"])
    length(cases)>=6 && allunique(x.case_id for x in cases) || error("insufficient/duplicate gate cases")
    BLAS.set_num_threads(1)
    Base.include(Main,joinpath(registration["source_root"],"fixtures.jl"))
    fixtures = W.call(getfield,Main,:CompatibleN1024Fixtures)
    rt = W.call(fixtures -> fixtures.load_runtime(;package_root=registration["package_root"]),fixtures)
    W.call(run_gate_loaded,rt,fixtures,registration,reference,cases,report_path,registration_path,reference_path)
end

if abspath(PROGRAM_FILE)==@__FILE__
    main()
end
