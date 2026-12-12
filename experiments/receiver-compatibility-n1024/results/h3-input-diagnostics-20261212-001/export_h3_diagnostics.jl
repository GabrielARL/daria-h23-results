using TOML, Serialization, SHA, LinearAlgebra, FFTW, InteractiveUtils, Libdl
const ROOT=normpath(joinpath(@__DIR__,".."))
const REPO=joinpath(ROOT,"work","daria-h23-results")
const OUT=joinpath(ROOT,"outputs","h3-input-diagnostics-20261212-001")
include(joinpath(REPO,"experiments","receiver-compatibility-n1024","s2_log_campaign.jl"))
const S=S2LogCampaign
const BASE=joinpath(ROOT,"outputs","daria-s2log-h3-campaign-20261211-001")
const REPAIR=joinpath(ROOT,"outputs","daria-s2log-h3-reference-repair-20261212-001")
const LABEL=isempty(ARGS) ? "acer" : ARGS[1]
const IDS=length(ARGS)>1 ? ARGS[2:end] : vcat(
    ["p025-snr00-red1-h3-f01","p05-snr00-red2-h3-f01","p05-snr00-red4-h3-f01",
     "p05-snr00-red4-h3-f20"],
    ["p05-snr$(lpad(s,2,'0'))-red4-h3-f21" for s in 0:2:30])
const DEST=joinpath(OUT,LABEL)
mkpath(DEST)
const RT=S.F.load_runtime()

function export_array(folder,name,a;origin)
    a=collect(a)
    eltype(a) in (Float64,ComplexF64) || error("Unexpected dtype: $(eltype(a))")
    all(isfinite,a) || error("Nonfinite diagnostic array")
    bytes=collect(reinterpret(UInt8,vec(a)))
    file=name*".bin"
    path=joinpath(folder,file)
    ispath(path) && error("Refusing to overwrite $path")
    write(path,bytes)
    read(path)==bytes || error("Array readback failed")
    Dict("path"=>file,"dtype"=>string(eltype(a)),"endianness"=>
        (Base.ENDIAN_BOM==0x04030201 ? "little" : "big"),
        "shape"=>collect(size(a)),"storage_order"=>"column-major",
        "complex_layout"=>eltype(a)==ComplexF64 ? "interleaved real,imag Float64" : "real Float64",
        "elements"=>length(a),"bytes"=>length(bytes),"sha256"=>S.sha_file(path),"origin"=>origin)
end

function main(rt)
    Threads.nthreads()==BLAS.get_num_threads()==1 || error("Numerical threads changed")
    original_source=joinpath(rt.runtime,"experiments","rebecca_fast_full_red_curve_001","run_worker.jl")
    source=read(original_source,String)
    start=findfirst("function reconstruct_frame(",source)
    stop=findfirst("\nfunction warm_authenticated_case",source)
    code=source[first(start):prevind(source,first(stop))]
    code=replace(code,"function reconstruct_frame("=>"function reconstruct_frame_export(")
    needle="(; case_id, bits, waveform=acquired.waveform,"
    count(needle,code)==1 || error("Unexpected frozen reconstruction source")
    code=replace(code,needle=>"(; staged=(;transmitted,replayed,noise,received,corrected=acquired.waveform), case_id, bits, waveform=acquired.waveform,")
    # Only expose already-created local arrays; retain every original gate and operation.
    Base.include_string(rt.worker,code,"diagnostic_exposure_of_frozen_reconstruct_frame.jl")
    write(joinpath(DEST,"instrumented-reconstruction.jl"),code)
    reference=joinpath(REPAIR,"reference_index.corrected.csv")
    rt.references[3]=rt.generic.load_reference(reference)
    runtime=Dict("julia_version"=>string(VERSION),"kernel"=>string(Sys.KERNEL),
        "machine"=>Sys.MACHINE,"cpu_name"=>Sys.CPU_NAME,"cpu_threads"=>Sys.CPU_THREADS,
        "julia_threads"=>Threads.nthreads(),"blas_threads"=>BLAS.get_num_threads(),
        "fftw_threads"=>FFTW.get_num_threads(),"fftw_provider"=>string(FFTW.get_provider()),
        "fftw_version"=>string(FFTW.version),"blas_configuration"=>string(BLAS.get_config()),
        "julia_cpu_target"=>get(ENV,"JULIA_CPU_TARGET","default"),
        "exporter_sha256"=>S.sha_file(@__FILE__),"frozen_reconstruction_sha256"=>S.sha_file(original_source),
        "instrumented_reconstruction_sha256"=>S.sha_file(joinpath(DEST,"instrumented-reconstruction.jl")),
        "project_manifest_sha256"=>S.sha_file(joinpath(REPO,"experiments","receiver-compatibility-n1024","Manifest.toml")))
    libraries=Dict{String,Any}()
    for path in Libdl.dllist()
        isfile(path) || continue
        occursin(r"fftw|blas|mkl"i,path) || continue
        libraries[basename(path)]=Dict("sha256"=>S.sha_file(path),"bytes"=>filesize(path))
    end
    runtime["numerical_libraries"]=libraries
    for (id,m) in Base.loaded_modules
        id.name in ("FFTW","AbstractFFTs","DSP","SignalAnalysis") || continue
        runtime[id.name*"_package_version"]=string(Base.pkgversion(m))
    end
    S.write_toml(joinpath(DEST,"runtime.toml"),runtime)
    open(joinpath(DEST,"versioninfo.txt"),"w") do io; versioninfo(io); end
    Base.invokelatest(export_cases,rt)
end

function export_cases(rt)
    for id in IDS
        println("EXPORT_BEGIN ",id);flush(stdout)
        spec=S.case_spec(id)
        folder=isfile(joinpath(BASE,"cases",id*".toml")) ? BASE : REPAIR
        receipt_path=joinpath(folder,"cases",id*".toml")
        receipt=TOML.parsefile(receipt_path)
        marker_path=joinpath(folder,"case_completion",id*".toml")
        marker=TOML.parsefile(marker_path)
        S.sha_file(receipt_path)==marker["receipt_sha256"] || error("Receipt changed")
        state_path=joinpath(folder,receipt["state_path"])
        S.sha_file(state_path)==receipt["state_sha256"]==marker["state_sha256"] || error("State changed")
        saved=open(deserialize,state_path)
        S.sha_file(joinpath(folder,"run.toml"))==saved.run_sha256==receipt["run_sha256"] || error("Run changed")
        fixture=S.F.authenticated_fixture(rt;pilot=spec.pilot,hydrophone=3,capture=spec.capture,snr_db=spec.snr,frame=spec.frame)
        S.scientific_equal(saved.input_identity,fixture.identity) || error("Recorded input identity differs")
        capture=rt.captures[(spec.pilot,3,spec.capture)]
        exposed=rt.worker.reconstruct_frame_export(rt.modules,rt.paper,fixture.context,capture,
            rt.references[3],spec.snr,spec.frame)
        isequal(exposed.waveform,fixture.case.waveform) || error("Exposed corrected array differs")
        isequal(exposed.input_record,fixture.identity) || error("Exposed identity differs")
        ctx=S.F.decoder_context(fixture;iterations=50)
        S.F.input_digest(ctx)==saved.input_sha256==receipt["input_sha256"] || error("Decoder input differs")
        isequal(ctx.initial_b,saved.initial_b0) || error("Initial b0 differs")
        isequal(ctx.problem.C0,saved.initial_C0) || error("Initial C0 differs")
        destination=joinpath(DEST,id);mkpath(destination)
        arrays=Dict{String,Any}()
        for name in keys(exposed.staged)
            key=String(name)
            arrays[key]=export_array(destination,key,getproperty(exposed.staged,name);
                origin="reconstructed by frozen function; exact receipt hash verified")
            arrays[key]["sha256"]==receipt["input_identity"][key*"_sha256"] || error("Raw stage hash differs")
        end
        arrays["initial_b0"]=export_array(destination,"initial_b0",saved.initial_b0;
            origin="saved solver state; regenerated initialization exactly equal")
        arrays["initial_C0"]=export_array(destination,"initial_C0",saved.initial_C0;
            origin="saved solver state; regenerated initialization exactly equal")
        cp(receipt_path,joinpath(destination,"receipt.toml"));cp(marker_path,joinpath(destination,"completion-marker.toml"))
        context=fixture.context
        metadata=Dict("schema_version"=>1,"case_id"=>id,"host_label"=>"Acer Windows",
            "export_label"=>LABEL,"source_commit"=>receipt["source_commit"],"run_sha256"=>saved.run_sha256,
            "receipt_sha256"=>S.sha_file(receipt_path),"completion_marker_sha256"=>S.sha_file(marker_path),
            "state_sha256"=>receipt["state_sha256"],"decoder_input_sha256"=>receipt["input_sha256"],
            "state_array_readback_verified"=>true,"regenerated_initialization_exact"=>true,
            "reconstruction_hashes_equal_receipt"=>true,"production_solver_executed"=>false,
            "runtime_sha256"=>S.sha_file(joinpath(DEST,"runtime.toml")),"arrays"=>arrays,
            "input_identity"=>fixture.identity,"configuration"=>receipt["configuration"],
            "settings"=>context.settings.config,"sample_rate_hz"=>context.settings.fs,
            "capture_sample_rate_hz"=>capture.capture.fs,"carrier_hz"=>context.settings.fc,
            "ldpc_n"=>context.code.n,"ldpc_k"=>context.code.k,"graph_sha256"=>context.graph.parity_sha256,
            "pilot_counts_per_symbol"=>[length(l.pilot_idx) for l in context.plan.layouts],
            "exported_utc"=>S.utc())
        S.write_toml(joinpath(destination,"metadata.toml"),metadata)
        println("EXPORT_VERIFIED ",id," arrays=7");flush(stdout)
        empty!(rt.captures);GC.gc(true)
    end
    S.write_toml(joinpath(DEST,"completion.toml"),Dict("status"=>"passed","case_ids"=>IDS,
        "cases"=>length(IDS),"arrays"=>7length(IDS),"production_receiver_reruns"=>0,"completed_utc"=>S.utc()))
end
Base.invokelatest(main,RT)
