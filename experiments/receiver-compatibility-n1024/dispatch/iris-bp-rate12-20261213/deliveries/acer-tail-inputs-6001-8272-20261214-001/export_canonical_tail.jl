#!/usr/bin/env julia
# New, separately registered input-only scope. The canonical numerical
# construction and its source/runtime pins are unchanged from the first bundle.
# The recovered sparse evidence checkout extends provenance, not the algorithm.
module CanonicalTailExport
using SHA, TOML, Random, Statistics, LinearAlgebra, FFTW, Dates, Libdl, Test

const REQUEST_SHA = "cdbe1d07eac170b4f2555f3aaff5392f372ae9f1ee79d22f1c95985f13fee94f"
const REQUEST_COUNT = 2272
const RUNNER_SHA = "5e211e78631f2fd1c1e5a1f675643f69951d680eb6b2d5177de155ec86553611"
const ARCHIVE_SHA = "5e120630b4bb04b99869e7083c52428be14e262d34365d029a59b4c404758fc6"
const ORIGINAL_SHA = "ccfd0f6691aef8cd4fe56a1e4441767022372187b46454883b1855b2b4326791"
const SOURCE_COMMIT = "e3a994d5dcfdb78ba5eba14876b0e65b17f80735"
const PUB = "/home/gabiel/Documents/GitHub/daria-h23-results-s2log-h3-tail-publish"
const ORIGINAL = joinpath(PUB, "experiments/receiver-compatibility-n1024/requests/h3-r05-canonical-inputs-6000-20261213-001/export_h3_half_canonical_inputs.jl")
const ARCHIVE = joinpath(PUB, "paper_grid/source-e3a994d.tar.gz")
const FIVE = ("payload", "transmitted", "replayed", "noise", "received")
const PREFLIGHT = ("p05-snr30-red4-h3-f32", "p15-snr00-red1-h3-f01", "p15-snr30-red3-h3-f47")
const SCRIPT_SHA = bytes2hex(open(sha256, @__FILE__))
const CONFIG_SHA = Dict("n1024-r05-p025.toml"=>"9ca314e47d95a706076dfe0bfbd2a45442e62e338d9f7414eeab3edd3eb50b42",
    "n1024-r05-p05.toml"=>"1c27ca27f97da080493c9c6667d28b5a1ddb8c6b18f598d1ed03f6dc93802dc3",
    "n1024-r05-p15.toml"=>"47a8d49aefa7978815014058500a8d39d1692c65d6e5ea85522dd11b9db98960")
const RESERVE = 10 * 1024^3
# This is a conservative storage estimate, never an admitted array dimension.
const SIGNAL_ESTIMATE_ELEMENTS = 10240
sha(path) = bytes2hex(open(sha256, path))
need(ok, message) = ok || error(message)
utc() = string(now(UTC))
function regular(path)
    need(isfile(path) && !islink(path), "Expected nonsymlink regular file: $path"); path
end
function pinned(path, digest)
    need(sha(regular(path)) == digest, "Pinned file changed: $path"); path
end
function canonical_ids()
    all = ["$p-snr$(lpad(string(s),2,'0'))-red$c-h3-f$(lpad(string(f),2,'0'))" for p in ("p025","p05","p15") for c in 1:4 for s in 0:2:30 for f in 1:47]
    all[6001:8272]
end
function options(args)
    args == ["--self-test"] && return nothing
    need(length(args) >= 5, "SOURCE DATA CONFIGS REQUEST OUT [--preflight|--verify-only|--limit-cases N]")
    source, data, configs, request, output = abspath.(args[1:5])
    mode = "full"; limit = 0; extra = args[6:end]
    if extra == ["--preflight"]; mode = "preflight"
    elseif extra == ["--verify-only"]; mode = "verify"
    elseif length(extra) == 2 && extra[1] == "--limit-cases"
        limit = parse(Int, extra[2]); need(1 <= limit <= REQUEST_COUNT, "Invalid case limit")
    else; need(isempty(extra), "Unknown or combined option")
    end
    (; source, data, configs, request, output, control=output * "-control", mode, limit)
end
function fsync_dir(path)
    descriptor = ccall(:open, Cint, (Cstring,Cint), path, 0)
    need(descriptor >= 0, "Cannot open parent directory")
    try; need(ccall(:fsync,Cint,(Cint,),descriptor) == 0, "Directory fsync failed")
    finally; ccall(:close,Cint,(Cint,),descriptor); end
end
function durable(path, bytes; replace=false)
    need(realpath(dirname(path)) == dirname(path) && !islink(path), "Unsafe output parent/target")
    need(replace || !ispath(path), "Refusing overwrite: $path")
    temporary = path * ".tmp"
    need(!ispath(temporary) && !islink(temporary), "Unresolved temporary file: $temporary")
    flags = Base.Filesystem.JL_O_WRONLY | Base.Filesystem.JL_O_CREAT | Base.Filesystem.JL_O_EXCL
    io = Base.Filesystem.open(temporary, flags, 0o600)
    try
        need(write(io, bytes) == length(bytes), "Short output write"); flush(io)
        need(ccall(:fsync,Cint,(Cint,),Base.fd(io)) == 0, "File fsync failed")
    finally; close(io); end
    if replace
        need(!islink(path), "Symlink replacement target"); mv(temporary, path; force=true)
    else
        need(ccall(:link,Cint,(Cstring,Cstring),temporary,path) == 0, "Atomic no-overwrite publication failed")
        rm(temporary)
    end
    fsync_dir(dirname(path)); need(read(regular(path)) == bytes, "Output readback differs"); path
end
function persist(path, record; replace=false)
    io=IOBuffer(); TOML.print(io,record;sorted=true); durable(path,take!(io);replace)
end
git(root, args...) = readchomp(Cmd(["/usr/bin/git", "-c", "index.threads=1", "-C", root, String.(args)...]))
function source_provenance(o, P)
    records = Dict{String,Any}()
    add(path,label) = (records[abspath(path)] = Dict("path"=>abspath(path),"label"=>label,"sha256"=>sha(regular(path))))
    roots = [("canonical",o.source,SOURCE_COMMIT,false),
        ("cajode",joinpath(o.source,"vendor/CAJODE"),"37bec8a345896e5660b0d715f7465430402d7877",false),
        ("jadejcade",dirname(dirname(pathof(P.JadeJcade))),"57599f73ead8fa6d968ca1525d2866eb3fca5eea",true),
        ("sonique",P.Frozen.runtime_root(),"590347bb8fb09af2e8b4f8bd5d7322a411853a1e",true)]
    git_roots = Any[]
    for (label,path,head,allow_untracked) in roots
        need(git(path,"rev-parse","HEAD") == head && isempty(git(path,"status","--porcelain","--untracked-files=no")), "Changed source checkout: $path")
        allow_untracked || need(isempty(git(path,"status","--porcelain","--untracked-files=normal")), "Untracked execution source")
        push!(git_roots,Dict("path"=>path,"label"=>label,"head"=>head,"allow_untracked"=>allow_untracked))
        for name in split(git(path,"ls-files","-z"),'\0';keepempty=false)
            extension=lowercase(splitext(name)[2])
            # Report JSON stores previous measurements, not executed source.
            # All tracked Julia/TOML and non-report JSON remain in the closure.
            excluded_report_json=label=="sonique" && extension==".json" && startswith(name,"research/jade/reports/")
            extension in (".jl",".toml",".json") && !excluded_report_json && add(joinpath(path,name),label*"/"*name)
        end
    end
    # This baseline is evidence-only: its five packet-identity CSVs are the
    # exact files admitted by the unchanged backend. Do not inventory unrelated
    # report JSON or historical source trees which this checkout never executes.
    baseline_root=P.Frozen.baseline_root()
    baseline_head="860e09bef381aef6cd7a76b804c363f818874ad4"
    need(git(baseline_root,"rev-parse","HEAD")==baseline_head &&
        isempty(git(baseline_root,"status","--porcelain","--untracked-files=no")),
        "Baseline evidence checkout changed")
    push!(git_roots,Dict("path"=>baseline_root,"label"=>"baseline-evidence",
        "head"=>baseline_head,"allow_untracked"=>true))
    baseline_hashes=P.Frozen.EXPECTED_RED4_H3_BASELINE_SHA256
    need(Set(keys(baseline_hashes))==Set(("p025","p05","p075","p12","p15")),"Baseline evidence population changed")
    for pilot in sort!(collect(keys(baseline_hashes)))
        path=joinpath(baseline_root,"research","jade","reports","campaign","jobs","n1024-$pilot-red4-h3","frames.csv")
        pinned(path,baseline_hashes[pilot]);add(path,"baseline-evidence/"*pilot*"/frames.csv")
    end
    # This root is deliberately outside the generic tracked-source scan: it is
    # a clean sparse checkout containing only the backend's 20 evidence files.
    evidence_root=P.Frozen.canonical_red4_h3_root()
    evidence_head="e3b2406a8f37543041f04b412051a0a6978167cf"
    need(P.Frozen.CANONICAL_RED4_H3_COMMIT==evidence_head &&
        git(evidence_root,"rev-parse","HEAD")==evidence_head &&
        isempty(git(evidence_root,"status","--porcelain","--untracked-files=no")),
        "Canonical evidence checkout changed")
    push!(git_roots,Dict("path"=>evidence_root,"label"=>"canonical-evidence",
        "head"=>evidence_head,"allow_untracked"=>true))
    evidence_names=Dict("manifest"=>"manifest.json","config"=>"config.toml",
        "frames"=>"frames.csv","completion"=>"completion.json")
    for (pilot,job) in sort!(collect(P.Frozen.CANONICAL_RED4_H3_JOB);by=first)
        for name in sort!(collect(keys(evidence_names)))
            path=joinpath(evidence_root,job.directory,evidence_names[name])
            pinned(path,getproperty(job,Symbol(name)))
            add(path,"canonical-evidence/"*pilot*"/"*name)
        end
    end
    for commit in unique(row.source_commit for row in values(P.Frozen.CANONICAL_RED4_H3_JOB))
        for (path,digest) in P.Frozen.HISTORICAL_LINUX_SOURCE_SHA256
            bytes=read(Cmd(["/usr/bin/git","-c","index.threads=1","-C",evidence_root,"show","$commit:$path"]))
            need(bytes2hex(sha256(bytes))==digest,"Historical canonical source blob changed")
        end
    end
    stage=dirname(P.Frozen.source_root()); add(joinpath(stage,"manifest.toml"),"frozen/manifest.toml")
    for prefix in (joinpath(stage,"source"),joinpath(stage,"runtime/JadeJcade"))
        for (directory,dirs,files) in walkdir(prefix)
            need(all(d->!islink(joinpath(directory,d)),dirs),"Linked frozen source directory")
            for name in files; add(joinpath(directory,name),"frozen/"*relpath(joinpath(directory,name),stage)); end
        end
    end
    versions=Dict{String,String}()
    for (id,mod) in Base.loaded_modules
        root=Base.pkgdir(mod); root===nothing && continue
        version=Base.pkgversion(mod); version===nothing || (versions[id.name]=string(version))
        any(depot->startswith(root,joinpath(depot,"packages")*"/"),DEPOT_PATH) || continue
        for (directory,dirs,files) in walkdir(root)
            need(all(d->!islink(joinpath(directory,d)),dirs),"Linked package source directory")
            for name in files
                lowercase(splitext(name)[2]) in (".jl",".toml",".json") && add(joinpath(directory,name),"package/"*id.name*"/"*relpath(joinpath(directory,name),root))
            end
        end
    end
    for (path,label) in ((o.request,"request"),(@__FILE__,"exporter"),(ORIGINAL,"original-exporter"),(ARCHIVE,"source-archive"))
        add(path,label)
    end
    for name in keys(CONFIG_SHA); add(joinpath(o.configs,name),"request-config/"*name); end
    libraries=Dict(realpath(path)=>sha(regular(realpath(path))) for path in Libdl.dllist() if isfile(path) && occursin(r"fftw|blas|mkl|libjulia"i,path))
    julia=realpath(joinpath(Sys.BINDIR,Base.julia_exename())); add(julia,"julia-executable")
    Dict{String,Any}("schema_version"=>1,"request_sha256"=>REQUEST_SHA,"production_receiver_solves"=>0,
        "canonical_runner_sha256"=>RUNNER_SHA,"source_archive_sha256"=>ARCHIVE_SHA,"source_commit"=>SOURCE_COMMIT,
        "exporter_sha256"=>SCRIPT_SHA,"original_exporter_sha256"=>ORIGINAL_SHA,"julia_version"=>string(VERSION),
        "julia_threads"=>Threads.nthreads(),"blas_threads"=>BLAS.get_num_threads(),"fftw_threads"=>FFTW.get_num_threads(),
        "endianness"=>"little","case_start"=>6001,"case_end"=>8272,
        "source_inventory_policy"=>Dict(
            "sonique"=>"All tracked .jl/.toml and .json outside research/jade/reports/; non-executed report JSON excluded",
            "baseline"=>"Exactly five backend-pinned Red4/H3 packet-identity frames.csv evidence files; no executed baseline source",
            "other_execution_roots"=>"All tracked .jl/.toml/.json",
            "canonical_evidence"=>"Exactly 20 backend-pinned evidence files plus historical source-blob authentication"),
        "source_files"=>[records[k] for k in sort!(collect(keys(records)))],"git_roots"=>git_roots,
        "runtime"=>Dict("project_sha256"=>sha(joinpath(o.source,"Project.toml")),"manifest_sha256"=>sha(joinpath(o.source,"Manifest.toml")),
            "numerical_libraries"=>libraries,"package_versions"=>versions,"fftw_version"=>string(FFTW.version),
            "cpu_name"=>Sys.CPU_NAME,"kernel"=>string(Sys.KERNEL),"machine"=>Sys.MACHINE,"julia_executable"=>julia))
end
function source_guard(proof)
    need(sha(@__FILE__) == SCRIPT_SHA,"Exporter changed")
    need(proof["schema_version"]==1 && proof["request_sha256"]==REQUEST_SHA && proof["production_receiver_solves"]==0 &&
        proof["canonical_runner_sha256"]==RUNNER_SHA && proof["source_archive_sha256"]==ARCHIVE_SHA &&
        proof["source_commit"]==SOURCE_COMMIT && proof["exporter_sha256"]==SCRIPT_SHA && proof["julia_version"]=="1.12.6" &&
        proof["julia_threads"]==proof["blas_threads"]==proof["fftw_threads"]==1 && proof["endianness"]=="little" &&
        proof["case_start"]==6001 && proof["case_end"]==8272,"Foreign source provenance")
    for row in proof["source_files"]; pinned(row["path"],row["sha256"]); end
    for (path,digest) in proof["runtime"]["numerical_libraries"]; pinned(path,digest); end
    for row in proof["git_roots"]
        need(git(row["path"],"rev-parse","HEAD") == row["head"] && isempty(git(row["path"],"status","--porcelain","--untracked-files=no")),"Source checkout changed")
        row["allow_untracked"] || need(isempty(git(row["path"],"status","--porcelain","--untracked-files=normal")),"Execution source became untracked")
    end
end
function object_estimates(req)
    result=Dict{String,Int}(); types=Dict{String,String}()
    for id in req["case_ids"],name in FIVE
        expected=req["cases"][id]; bytes=name=="payload" ? expected["payload_bits"] : 16*(name=="transmitted" ? 9600 : SIGNAL_ESTIMATE_ELEMENTS)
        digest=expected[name*"_sha256"]; dtype=name=="payload" ? "UInt8" : "ComplexF64"
        need(occursin(r"^[0-9a-f]{64}$",digest),"Malformed expected digest")
        need(!haskey(types,digest) || types[digest]==dtype,"Conflicting approved object type")
        types[digest]=dtype;result[digest]=max(get(result,digest,0),bytes)
    end
    result
end
function disk_guard(o, estimates; extra_bytes=0)
    # A separate machine-exclusive launcher guards numerical concurrency. The
    # old, already completed quarter-rate campaign is not a tail dependency.
    already=isdir(joinpath(o.output,"objects")) ? sum((filesize(joinpath(o.output,"objects",n)) for n in readdir(joinpath(o.output,"objects")));init=0) : 0
    raw=sum(values(estimates)); remaining=max(0,raw-already)
    archive=cld(110raw,100)+128*1024^2
    available=parse(Int,split(last(split(readchomp(`df -Pk $(dirname(o.output))`),'\n')))[4])*1024
    required=RESERVE+remaining+archive+128*1024^2+extra_bytes
    need(available>=required,"Insufficient disk for tail inputs/archive/margin + 10GiB reserve")
    Dict("available_bytes"=>available,"required_bytes"=>required,"raw_export_estimate_bytes"=>raw,
        "remaining_raw_estimate_bytes"=>remaining,"archive_margin_bytes"=>archive,"reserve_bytes"=>RESERVE)
end
function validate_blob(out,info,expected,name)
    need(Set(keys(info))==Set(("path","sha256","bytes","elements","dtype","endianness","storage_order","shape")),"Foreign blob metadata")
    dtype=name=="payload" ? "UInt8" : "ComplexF64";n=info["elements"]
    need(n isa Integer && !(n isa Bool) && n>0 && info["shape"]==[n],"Invalid recorded dimensions")
    name=="payload" && need(n==expected["payload_bits"],"Payload geometry differs")
    name=="transmitted" && need(n==9600,"Transmitted geometry differs")
    need(info["sha256"]==expected[name*"_sha256"] && info["path"]=="objects/"*info["sha256"]*".bin" &&
        info["dtype"]==dtype && info["endianness"]=="little" && info["storage_order"]=="column-major" &&
        info["bytes"]==n*(dtype=="UInt8" ? 1 : 16),"Blob identity/geometry differs")
    path=joinpath(out,info["path"]);pinned(path,info["sha256"]);need(filesize(path)==info["bytes"],"Blob size differs")
    bytes=read(path);need(dtype=="UInt8" ? all(v->v<=1,bytes) : all(isfinite,reinterpret(ComplexF64,bytes)),"Invalid or nonfinite array")
    nothing
end
function existing(o,req,P,estimates)
    need(Set(readdir(o.output)) <= Set(("cases","objects","source-provenance.toml","completion.toml")),"Foreign core bundle artifact")
    need(Set(readdir(o.control)) <= Set(("registration.toml","progress.toml","failure.toml","STOP")),"Foreign control artifact")
    for root in (o.output,o.control), (directory,dirs,files) in walkdir(root)
        need(all(n->!islink(joinpath(directory,n)),vcat(dirs,files)),"Symlink in output")
        need(all(n->!endswith(n,".tmp"),files),"Unresolved partial write")
    end
    allowed=Set(req["case_ids"]); result=Dict{String,String}()
    for file in readdir(joinpath(o.output,"cases"))
        need(endswith(file,".toml"),"Foreign case file");id=file[1:end-5];need(id in allowed,"Foreign case")
        path=joinpath(o.output,"cases",file);m=TOML.parsefile(path);e=req["cases"][id]
        capture=parse(Int,match(r"-red([1-4])-",id)[1]);pilot=first(split(id,'-'))
        need(m["case_id"]==id && m["request_sha256"]==REQUEST_SHA && m["canonical_identity"]==e &&
            m["configuration_sha256"]==e["configuration_sha256"] && m["capture_sha256"]==P.CAPTURE_SHA256[capture] &&
            m["graph_sha256"]==P.CONFIGS["n1024-r05-"*pilot].graph_sha256 && m["no_receiver_solve"]===true &&
            m["sample_rate_hz"]==9600.0 && Set(keys(m["arrays"]))==Set(FIVE) &&
            all(k->m[k] isa Float64 && isfinite(m[k]) && m[k]>0,("noise_power","reference_power")),"Completed case metadata differs")
        snr=parse(Int,match(r"-snr([0-9]{2})-",id)[1])
        need(m["noise_power"]==m["reference_power"]/10.0^(Float64(snr)/10.0),"Completed noise normalization differs")
        for name in FIVE;validate_blob(o.output,m["arrays"][name],e,name);end
        need(m["arrays"]["replayed"]["shape"]==m["arrays"]["noise"]["shape"]==m["arrays"]["received"]["shape"],"Replay/noise/received dimensions differ")
        result[id]=sha(path)
    end
    for file in readdir(joinpath(o.output,"objects"))
        need(occursin(r"^[0-9a-f]{64}\.bin$",file),"Foreign or partial object")
        digest=file[1:end-4];need(haskey(estimates,digest),"Unapproved orphan object")
        # Exact content digest admits an interrupted, already durable object;
        # its final type/actual shape is checked through the case metadata.
        pinned(joinpath(o.output,"objects",file),digest)
    end
    result
end
function blob(o,values,dtype,estimates)
    need(dtype=="UInt8" ? all(v->v==0 || v==1,values) : all(isfinite,values),"Invalid generated array")
    data=dtype=="UInt8" ? UInt8.(values) : collect(reinterpret(UInt8,ComplexF64.(values)))
    digest=bytes2hex(sha256(data));need(haskey(estimates,digest),"Generated unapproved object")
    relative="objects/"*digest*".bin";path=joinpath(o.output,relative)
    disk_guard(o,estimates;extra_bytes=max(0,length(data)-estimates[digest]))
    ispath(path) ? need(sha(regular(path))==digest && filesize(path)==length(data),"Stored blob changed") : durable(path,data)
    Dict("path"=>relative,"sha256"=>digest,"bytes"=>length(data),"elements"=>length(values),"dtype"=>dtype,
        "endianness"=>"little","storage_order"=>"column-major","shape"=>[length(values)])
end
function progress(o,hashes,status,new)
    persist(joinpath(o.control,"progress.toml"),Dict("status"=>status,"request_sha256"=>REQUEST_SHA,
        "completed_cases"=>length(hashes),"total_cases"=>REQUEST_COUNT,"new_cases_this_execution"=>new,
        "case_start"=>6001,"case_end"=>8272,"production_receiver_solves"=>0,"updated_utc"=>utc());replace=true)
end
function export_cases(o,req,P,backend,paper)
    estimates=object_estimates(req)
    fresh=!ispath(o.output) && !islink(o.output)
    if fresh
        need(!ispath(o.control) && !islink(o.control),"Unpaired existing control")
        proof=source_provenance(o,P);source_guard(proof);budget=disk_guard(o,estimates)
        mkdir(o.output);mkdir(joinpath(o.output,"objects"));mkdir(joinpath(o.output,"cases"));mkdir(o.control)
        persist(joinpath(o.output,"source-provenance.toml"),proof)
        persist(joinpath(o.control,"registration.toml"),Dict("schema_version"=>1,"request_sha256"=>REQUEST_SHA,
            "source_commit"=>SOURCE_COMMIT,"exporter_sha256"=>SCRIPT_SHA,"production_receiver_solves"=>0,
            "case_start"=>6001,"case_end"=>8272,"total_cases"=>REQUEST_COUNT,
            "provenance_sha256"=>sha(joinpath(o.output,"source-provenance.toml")),"source"=>o.source,"data"=>o.data,
            "configs"=>o.configs,"request"=>o.request,"output"=>o.output,"created_utc"=>utc(),"disk_estimate"=>budget))
    end
    need(isdir(o.output) && !islink(o.output) && isdir(o.control) && !islink(o.control),"Unsafe or unpaired output")
    registration=TOML.parsefile(regular(joinpath(o.control,"registration.toml")))
    need(registration["request_sha256"]==REQUEST_SHA && registration["exporter_sha256"]==SCRIPT_SHA &&
        registration["case_start"]==6001 && registration["case_end"]==8272 && registration["total_cases"]==REQUEST_COUNT &&
        all(registration[string(k)]==getproperty(o,k) for k in (:source,:data,:configs,:request,:output)),"Registration changed")
    pinned(joinpath(o.output,"source-provenance.toml"),registration["provenance_sha256"])
    proof=TOML.parsefile(joinpath(o.output,"source-provenance.toml"));source_guard(proof)
    need(!ispath(joinpath(o.control,"failure.toml")),"Preserved failure needs explicit review")
    hashes=existing(o,req,P,estimates)
    if isfile(joinpath(o.output,"completion.toml"))
        c=TOML.parsefile(joinpath(o.output,"completion.toml"))
        need(c["status"]=="complete" && c["case_ids"]==req["case_ids"] && c["cases"]==hashes && length(hashes)==REQUEST_COUNT &&
            c["request_sha256"]==REQUEST_SHA && c["provenance_sha256"]==registration["provenance_sha256"] && c["production_receiver_solves"]==0,"Invalid completion")
        println("CANONICAL_INPUT_ALREADY_COMPLETE cases=",REQUEST_COUNT);return
    end
    o.mode=="verify" && (println("CANONICAL_INPUT_VERIFIED cases=",length(hashes)," generation=0 solves=0");return)
    disk_guard(o,estimates);support,lfm=paper.support,paper.lfm
    state=nothing;measured=nothing;geometry=nothing;schedule=nothing
    lastconfig="";lastcapture=0;clean_cache=Dict{Int,Any}();new=0
    selected=o.mode=="preflight" ? collect(PREFLIGHT) : req["case_ids"]
    for id in selected
        haskey(hashes,id) && continue
        if isfile(joinpath(o.control,"STOP")) || (o.limit>0 && new>=o.limit);break;end
        m=match(r"^(p025|p05|p15)-snr([0-9]{2})-red([1-4])-h3-f([0-9]{2})$",id)
        m===nothing && error("Invalid case ID")
        pilot=m[1];snr=parse(Int,m[2]);capture=parse(Int,m[3]);frame=parse(Int,m[4]);config="n1024-r05-"*pilot
        expected=req["cases"][id]
        if config!=lastconfig
            source_guard(proof)
            state=P.receiver_state(config,paper,backend)
            spec=P.CONFIGS[config]
            spec.config_sha256==expected["configuration_sha256"] || error("Config changed")
            g=state.settings.config["lfm"]
            geometry=lfm.Geometry(fs=state.settings.fs,chirp_samples=Int(g["chirp_samples"]),guard_samples=Int(g["guard_samples"]),bandwidth=Float64(g["bandwidth_fraction"]))
            # Construction-only acquisition guard, as in the pinned producer.
            backend.R.acquisition_guard(state.receivers.jade,state.settings,lfm)
            lastconfig=config;lastcapture=0;empty!(clean_cache)
        end
        if capture!=lastcapture
            disk_guard(o,estimates)
            entry=backend.R.selected_capture(o.data,capture,support)
            entry.sha256==P.CAPTURE_SHA256[capture] || error("Capture changed")
            measured=support.capture_from_dict(support.capture_data(entry.path);receiver=3,name="red_$capture")
            probe=lfm.wrap(P.JadeJcade.modulate(state.receivers.jade,falses(state.settings.nbits),state.settings.fc,state.settings.fs),geometry)
            schedule=support.snapshots(measured,length(support.channel_input(probe,measured.fs,state.settings.fs)),state.settings.frames)
            lastcapture=capture;empty!(clean_cache);GC.gc(true)
        end
        if !haskey(clean_cache,frame)
            payload_seed=4+100000capture+frame;noise_seed=4+10000000+100000capture+3000+frame
            bits=rand(MersenneTwister(payload_seed),Bool,state.settings.nbits)
            transmitted=lfm.wrap(P.JadeJcade.modulate(state.receivers.jade,bits,state.settings.fc,state.settings.fs),geometry)
            channel_input=support.channel_input(transmitted,measured.fs,state.settings.fs)
            guarded=support.apply_capture(measured,channel_input;snapshot=schedule.starts[frame])
            replayed=support.modem_output(guarded,measured.fs,state.settings.fs)
            unit_noise=randn(MersenneTwister(noise_seed),ComplexF64,length(replayed))
            clean_cache[frame]=(;bits,transmitted,replayed,unit_noise,payload_seed,noise_seed,reference_power=mean(abs2,replayed))
        end
        clean=clean_cache[frame]
        noise_power=clean.reference_power/10.0^(Float64(snr)/10.0)
        noise=sqrt(noise_power).*clean.unit_noise;received=clean.replayed+noise
        arrays=(payload=clean.bits,transmitted=clean.transmitted,replayed=clean.replayed,noise,received)
        for name in FIVE
            actual=name=="payload" ? support.sha_payload(arrays.payload) : support.sha_signal(getproperty(arrays,Symbol(name)))
            actual==expected[name*"_sha256"] || error("Canonical identity failed: $id $name")
        end
        for (key,value) in (("snapshot",schedule.starts[frame]),("payload_seed",clean.payload_seed),("noise_seed",clean.noise_seed),("payload_bits",length(clean.bits)))
            value==expected[key] || error("Canonical metadata mismatch: $id $key")
        end
        objects=Dict(name=>blob(o,getproperty(arrays,Symbol(name)),name=="payload" ? "UInt8" : "ComplexF64",estimates) for name in FIVE)
        metadata=Dict("case_id"=>id,"request_sha256"=>REQUEST_SHA,"configuration_sha256"=>expected["configuration_sha256"],
            "capture_sha256"=>P.CAPTURE_SHA256[capture],"canonical_identity"=>expected,"arrays"=>objects,"noise_power"=>noise_power,
            "reference_power"=>clean.reference_power,"sample_rate_hz"=>state.settings.fs,"graph_sha256"=>state.graph.parity_sha256,"no_receiver_solve"=>true)
        path=joinpath(o.output,"cases",id*".toml");persist(path,metadata);hashes[id]=sha(path);new+=1
        progress(o,hashes,"running",new);println("CANONICAL_INPUT_EXPORTED ",length(hashes),"/",REQUEST_COUNT," ",id);flush(stdout)
    end
    source_guard(proof);pinned(o.request,REQUEST_SHA)
    if length(hashes)==REQUEST_COUNT
        # Re-read every completed case and object before durable completion.
        need(existing(o,req,P,estimates)==hashes,"Terminal object/metadata audit differs")
        persist(joinpath(o.output,"completion.toml"),Dict("status"=>"complete","schema_version"=>1,
            "request_sha256"=>REQUEST_SHA,"case_ids"=>req["case_ids"],"cases"=>hashes,"ofdm_n"=>1024,"code_rate"=>0.5,
            "hydrophone"=>3,"case_start"=>6001,"case_end"=>8272,"julia_version"=>string(VERSION),"fftw_version"=>string(FFTW.version),"cpu_name"=>Sys.CPU_NAME,
            "kernel"=>string(Sys.KERNEL),"exporter_sha256"=>SCRIPT_SHA,"canonical_runner_sha256"=>RUNNER_SHA,
            "production_receiver_solves"=>0,"provenance_sha256"=>registration["provenance_sha256"],"completed_utc"=>utc()))
        progress(o,hashes,"complete",new)
    else;progress(o,hashes,"paused",new);end
end
function self_test()
    @test options(["--self-test"])===nothing
    @test options(["/s","/d","/c","/r","/o","--preflight"]).mode=="preflight"
    @test options(["/s","/d","/c","/r","/o","--limit-cases","1"]).limit==1
    @test_throws ErrorException options(["/s","/d","/c","/r","/o","--limit-cases","0"])
    @test_throws ErrorException options(["/s","/d","/c","/r","/o","--limit-cases","2273"])
    @test_throws ErrorException options(["/s","/d","/c","/r","/o","--preflight","--verify-only"])
    @test length(canonical_ids())==REQUEST_COUNT && length(unique(canonical_ids()))==REQUEST_COUNT
    @test all(id->id in canonical_ids(),PREFLIGHT)
    mktempdir() do folder
        bytes=UInt8[0,1,2,255];path=joinpath(folder,"blob.bin")
        @test durable(path,bytes)==path
        @test read(path)==bytes
        @test_throws ErrorException durable(path,bytes)
        document=joinpath(folder,"metadata.toml");persist(document,Dict("value"=>1))
        @test TOML.parsefile(document)["value"]==1
        @test_throws ErrorException persist(document,Dict("value"=>2))
        linked=joinpath(folder,"linked.bin");symlink(joinpath(folder,"absent"),linked)
        @test_throws ErrorException durable(linked,bytes)
        @test_throws ErrorException durable(linked,bytes;replace=true)
        partial=joinpath(folder,"partial.bin");write(partial*".tmp",UInt8[7])
        @test_throws ErrorException durable(partial,bytes)
        mkdir(joinpath(folder,"objects"))
        for n in (9985,9986,10027)
            values=fill(ComplexF64(1,2),n);data=collect(reinterpret(UInt8,values));digest=bytes2hex(sha256(data))
            durable(joinpath(folder,"objects",digest*".bin"),data)
            info=Dict("path"=>"objects/"*digest*".bin","sha256"=>digest,"bytes"=>length(data),"elements"=>n,"dtype"=>"ComplexF64","endianness"=>"little","storage_order"=>"column-major","shape"=>[n])
            @test validate_blob(folder,info,Dict("received_sha256"=>digest),"received")===nothing
            bad=copy(info);bad["bytes"]-=16
            @test_throws ErrorException validate_blob(folder,bad,Dict("received_sha256"=>digest),"received")
            @test_throws ErrorException validate_blob(folder,info,Dict("received_sha256"=>repeat("0",64)),"received")
        end
    end
    println("CANONICAL_TAIL_SELF_TEST_PASSED no_canonical_runtime_no_campaign_output_no_solve")
end
function main()
    o=options(ARGS);o===nothing && return self_test()
    need(VERSION==v"1.12.6" && Threads.nthreads()==BLAS.get_num_threads()==FFTW.get_num_threads()==1 && Base.ENDIAN_BOM==0x04030201,"Use Julia1.12.6/single-thread/little-endian")
    need(realpath(dirname(o.output))==dirname(o.output) && !islink(o.source) && !islink(o.data) && !islink(o.configs),"Noncanonical source/output parent")
    runner=pinned(joinpath(o.source,"scripts/run_paper_curve_completion.jl"),RUNNER_SHA)
    pinned(ORIGINAL,ORIGINAL_SHA);pinned(ARCHIVE,ARCHIVE_SHA);pinned(o.request,REQUEST_SHA)
    for (name,digest) in CONFIG_SHA;pinned(joinpath(o.configs,name),digest);end
    req=TOML.parsefile(o.request)
    need(req["ofdm_n"]==1024 && req["rate_numerator"]==1 && req["rate_denominator"]==2 && req["hydrophone"]==3 &&
        req["case_ids"]==canonical_ids() && length(req["case_ids"])==length(unique(req["case_ids"]))==length(req["cases"])==REQUEST_COUNT &&
        Set(req["case_ids"])==Set(keys(req["cases"])) && all(id->id in req["case_ids"],PREFLIGHT),"Wrong fixed tail request")
    ENV["PAPER_FILL_CONFIG_ROOT"]=o.configs
    holder=Module(gensym(:CanonicalSource));Base.include(holder,runner)
    P=Base.invokelatest(getfield,holder,:PaperCurveCompletion)
    frozen=Base.invokelatest(getfield,P,:Frozen)
    backend=Base.invokelatest(Base.invokelatest(getfield,frozen,:load_backend))
    paper=Base.invokelatest(Base.invokelatest(getfield,frozen,:load_paper_support_latest))
    try
        Base.invokelatest(export_cases,o,req,P,backend,paper)
    catch err
        if isdir(o.control) && !islink(o.control) && !ispath(joinpath(o.control,"failure.toml"))
            try;persist(joinpath(o.control,"failure.toml"),Dict("status"=>"failed","error"=>sprint(showerror,err),
                "request_sha256"=>REQUEST_SHA,"exporter_sha256"=>SCRIPT_SHA,"production_receiver_solves"=>0,"failed_utc"=>utc()))
            catch secondary;println(stderr,"FAILURE_RECORD_WRITE_ERROR ",sprint(showerror,secondary));end
        end
        rethrow()
    end
end
end
if abspath(PROGRAM_FILE)==@__FILE__
    CanonicalTailExport.main()
end
