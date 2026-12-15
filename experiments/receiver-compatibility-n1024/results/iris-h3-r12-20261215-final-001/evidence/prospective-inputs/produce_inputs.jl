#!/usr/bin/env julia
# Input-only producer: original canonical physical construction, prospective
# registration for previously unexecuted cases. This file runs no receiver.
module Final752Inputs
using SHA, TOML, Random, Statistics, LinearAlgebra, FFTW, Dates, Test
const FIVE = ("payload", "transmitted", "replayed", "noise", "received")
const SCRIPT_SHA = bytes2hex(open(sha256, @__FILE__))
sha(path) = bytes2hex(open(sha256, path))
need(ok, message) = ok || error(message)
utc() = string(now(UTC))
regular(path) = (need(isfile(path) && !islink(path), "Missing/linked file: $path"); path)
pinned(path, digest) = (need(sha(regular(path)) == digest, "Pinned bytes changed: $path"); path)
ids() = ["p15-snr$(lpad(string(s), 2, '0'))-red4-h3-f$(lpad(string(f), 2, '0'))" for s in 0:2:30 for f in 1:47]
function coordinates(id)
    m = match(r"^(p05|p15)-snr([0-9]{2})-red([34])-h3-f([0-9]{2})$", id)
    need(m !== nothing, "Invalid fixed-grid input ID")
    s, c, f = parse.(Int, (m[2], m[3], m[4]))
    need(s in 0:2:30 && f in 1:47, "Input outside approved grid")
    (; pilot=m[1], snr=s, capture=c, frame=f)
end
function durable(path, data)
    need(isdir(dirname(path)) && realpath(dirname(path)) == dirname(path), "Unsafe output directory")
    need(!ispath(path) && !islink(path) && !ispath(path * ".tmp"), "Refusing overwrite/partial output")
    tmp = path * ".tmp"
    io = Base.Filesystem.open(tmp, Base.Filesystem.JL_O_WRONLY | Base.Filesystem.JL_O_CREAT | Base.Filesystem.JL_O_EXCL, 0o600)
    try
        need(write(io, data) == length(data), "Short output write")
        flush(io); need(ccall(:fsync, Cint, (Cint,), Base.fd(io)) == 0, "File fsync failed")
    finally; close(io); end
    need(ccall(:link, Cint, (Cstring,Cstring), tmp, path) == 0, "Atomic no-overwrite publication failed")
    rm(tmp)
    fd = ccall(:open, Cint, (Cstring,Cint), dirname(path), 0)
    need(fd >= 0, "Cannot open output parent")
    try; need(ccall(:fsync, Cint, (Cint,), fd) == 0, "Parent fsync failed")
    finally; ccall(:close, Cint, (Cint,), fd); end
    need(read(path) == data, "Durable output readback differs")
    path
end
function persist(path, record)
    io=IOBuffer(); TOML.print(io, record; sorted=true); durable(path, take!(io))
end
function numerical_lock()
    path="/tmp/jadejcade-r3-exclusive.lock"
    need(isfile(path), "Machine-wide numerical lock missing")
    inode=string(stat(path).inode); pid=string(getpid())
    need(any(readlines("/proc/locks")) do line
        p=split(line); length(p)>=6 && p[2]=="FLOCK" && p[4]=="WRITE" && p[5]==pid && last(split(p[6],':'))==inode
    end, "Launch under flock --no-fork: Julia must own the numerical lock")
end
function disk_guard(plan, output)
    parent=dirname(output)
    available=parse(Int, split(last(split(readchomp(`df -Pk $parent`), '\n')))[4])*1024
    required=sum(plan[k] for k in ("reserve_bytes", "remaining_receiver_budget_bytes", "input_budget_bytes", "margin_bytes"))
    need(available >= required, "Input export plus remaining receiver budget would breach 10 GiB reserve")
    Dict("available_bytes"=>available, "required_bytes"=>required, "reserve_bytes"=>plan["reserve_bytes"])
end
function source_guard(plan, plan_path, plan_sha, original)
    pinned(@__FILE__, SCRIPT_SHA); pinned(plan_path, plan_sha)
    for name in ("old_source_provenance", "h1_reference", "h3_reference")
        pinned(plan["paths"][name], plan["pins"][name])
    end
    for row in original["source_files"]; pinned(row["path"], row["sha256"]); end
    for (path,digest) in original["runtime"]["numerical_libraries"]; pinned(path,digest); end
    for row in original["git_roots"]
        head=readchomp(`/usr/bin/git -C $(row["path"]) rev-parse HEAD`)
        dirty=readchomp(`/usr/bin/git -C $(row["path"]) status --porcelain --untracked-files=no`)
        need(head==row["head"] && isempty(dirty), "Frozen execution/evidence checkout changed")
    end
    for capture in (3,4)
        pinned(joinpath(plan["paths"]["data"], "red_$capture.mat"), plan["capture_sha256"]["red_$capture"])
    end
    for pilot in ("p05","p15")
        pinned(joinpath(plan["paths"]["configs"], "n1024-r05-$pilot.toml"), plan["config_sha256"][pilot])
    end
    pinned(joinpath(plan["paths"]["source"], "scripts", "run_paper_curve_completion.jl"), plan["runner_sha256"])
    need(original["source_commit"]==plan["source_commit"] && original["julia_version"]=="1.12.6" &&
        plan["case_start"]==8273 && plan["case_end"]==9024 && plan["case_count"]==752 &&
        plan["historical_reference"]===false && plan["production_receiver_solves"]==0 &&
        plan["reserve_bytes"]==10*1024^3, "Unapproved source/plan scope")
end
function physical(runtime, plan, pilot, capture, frame)
    P, backend, paper = runtime.P, runtime.backend, runtime.paper
    support, lfm = paper.support, paper.lfm
    state=get!(runtime.states, pilot) do
        value=P.receiver_state("n1024-r05-"*pilot, paper, backend)
        need(value.settings.seed==4 && value.settings.frames==47 && value.settings.fs==9600.0 && value.settings.fc==25000.0,
            "Canonical physical geometry changed")
        need(value.graph.parity_sha256==plan["graph_sha256"], "Canonical graph changed")
        value
    end
    capture_state=get!(runtime.captures, (pilot,capture)) do
        g=state.settings.config["lfm"]
        geometry=lfm.Geometry(fs=state.settings.fs, chirp_samples=Int(g["chirp_samples"]),
            guard_samples=Int(g["guard_samples"]), bandwidth=Float64(g["bandwidth_fraction"]))
        backend.R.acquisition_guard(state.receivers.jade,state.settings,lfm)
        entry=backend.R.selected_capture(plan["paths"]["data"],capture,support)
        need(entry.sha256==plan["capture_sha256"]["red_$capture"], "Capture identity changed")
        measured=support.capture_from_dict(support.capture_data(entry.path); receiver=3,name="red_$capture")
        probe=lfm.wrap(P.JadeJcade.modulate(state.receivers.jade, falses(state.settings.nbits),state.settings.fc,state.settings.fs),geometry)
        schedule=support.snapshots(measured,length(support.channel_input(probe,measured.fs,state.settings.fs)),state.settings.frames)
        (; measured,geometry,schedule)
    end
    get!(runtime.clean, (pilot,capture,frame)) do
        measured,geometry,schedule=capture_state.measured,capture_state.geometry,capture_state.schedule
        payload_seed=4+100000capture+frame
        noise_seed=4+10000000+100000capture+3000+frame
        bits=rand(MersenneTwister(payload_seed), Bool, state.settings.nbits)
        transmitted=lfm.wrap(P.JadeJcade.modulate(state.receivers.jade,bits,state.settings.fc,state.settings.fs),geometry)
        channel_input=support.channel_input(transmitted,measured.fs,state.settings.fs)
        guarded=support.apply_capture(measured,channel_input;snapshot=schedule.starts[frame])
        replayed=support.modem_output(guarded,measured.fs,state.settings.fs)
        unit_noise=randn(MersenneTwister(noise_seed),ComplexF64,length(replayed))
        reference_power=mean(abs2,replayed)
        need(isfinite(reference_power) && reference_power>0, "Invalid replayed signal power")
        (; bits,transmitted,replayed,unit_noise,reference_power,payload_seed,noise_seed,snapshot=schedule.starts[frame])
    end
end
function case_arrays(clean, snr)
    noise_power=clean.reference_power/10.0^(Float64(snr)/10.0)
    noise=sqrt(noise_power).*clean.unit_noise
    received=clean.replayed+noise
    (; arrays=(payload=clean.bits,transmitted=clean.transmitted,replayed=clean.replayed,noise,received),noise_power)
end
function identity(runtime, plan, pilot, clean, arrays)
    d=Dict{String,Any}("configuration"=>"n1024-r05-"*pilot,"configuration_sha256"=>plan["config_sha256"][pilot],
        "snapshot"=>clean.snapshot,"payload_seed"=>clean.payload_seed,"noise_seed"=>clean.noise_seed,
        "payload_bits"=>length(clean.bits))
    for name in FIVE
        values=getproperty(arrays,Symbol(name))
        d[name*"_sha256"]=name=="payload" ? runtime.paper.support.sha_payload(values) : runtime.paper.support.sha_signal(values)
    end
    d
end
function write_blob(output, values, stage)
    data=stage=="payload" ? UInt8.(values) : collect(reinterpret(UInt8,ComplexF64.(values)))
    need(stage=="payload" ? all(v->v<=1,data) : all(isfinite,values), "Invalid physical array")
    digest=bytes2hex(sha256(data)); relative="objects/"*digest*".bin"; path=joinpath(output,relative)
    ispath(path) ? need(sha(regular(path))==digest && read(path)==data,"Content-addressed object collision/change") : durable(path,data)
    Dict("path"=>relative,"sha256"=>digest,"bytes"=>length(data),"elements"=>length(values),
        "dtype"=>stage=="payload" ? "UInt8" : "ComplexF64", "endianness"=>"little",
        "storage_order"=>"column-major","shape"=>[length(values)])
end
function generate(plan, plan_path, plan_sha, output, original, runtime)
    h1=TOML.parsefile(plan["paths"]["h1_reference"])["cases"]
    h3=TOML.parsefile(plan["paths"]["h3_reference"])["cases"]
    need(length(h1)==9024 && length(h3)==8272 && all(id->!haskey(h3,id),ids()), "Historical reference coverage changed")
    canaries=Dict{String,Any}()
    for id in plan["overlap_case_ids"]
        s=coordinates(id); clean=physical(runtime,plan,s.pilot,s.capture,s.frame); generated=case_arrays(clean,s.snr)
        actual=identity(runtime,plan,s.pilot,clean,generated.arrays); expected=h3[id]
        need(all(actual[k]==expected[k] for k in keys(actual)), "Historical overlap identity mismatch: $id")
        s_capture=plan["capture_sha256"]["red_$(s.capture)"]
        canaries[id]=merge(copy(actual),Dict("graph_sha256"=>plan["graph_sha256"],"capture_sha256"=>s_capture))
    end
    persist(joinpath(output,"overlap-audit.toml"),Dict("status"=>"passed","cases"=>canaries,"historical_h3_reference_sha256"=>plan["pins"]["h3_reference"],"production_receiver_solves"=>0))
    # Historical transmitter-side evidence is hydrophone independent. Check
    # every one of the 47 new payloads and transmitted signals before export.
    for frame in 1:47
        clean=physical(runtime,plan,"p15",4,frame)
        h1id="p15-snr00-red4-h1-f$(lpad(string(frame),2,'0'))"; expected=h1[h1id]
        need(runtime.paper.support.sha_payload(clean.bits)==expected["payload_sha256"] &&
            runtime.paper.support.sha_signal(clean.transmitted)==expected["transmitted_sha256"] &&
            clean.payload_seed==expected["payload_seed"] && length(clean.bits)==3554,
            "H1 independent transmitter-side check failed at frame $frame")
    end
    source_guard(plan,plan_path,plan_sha,original)
    records=Dict{String,Any}(); metadata=Dict{String,Any}()
    for (index,id) in enumerate(ids())
        need(!ispath(joinpath(dirname(output),"STOP")), "Input producer stopped; retain partial evidence")
        disk_guard(plan,output)
        s=coordinates(id); clean=physical(runtime,plan,s.pilot,s.capture,s.frame); generated=case_arrays(clean,s.snr)
        actual=identity(runtime,plan,s.pilot,clean,generated.arrays)
        actual["capture_sha256"]=plan["capture_sha256"]["red_4"]
        actual["graph_sha256"]=plan["graph_sha256"]
        records[id]=actual
        objects=Dict(name=>write_blob(output,getproperty(generated.arrays,Symbol(name)),name) for name in FIVE)
        metadata[id]=Dict("case_id"=>id,"configuration_sha256"=>actual["configuration_sha256"],
            "population_case_index"=>8272+index,"N"=>1024,"rate"=>"1/2","hydrophone"=>3,
            "capture"=>4,"pilot"=>"p15","snr_db"=>s.snr,"frame"=>s.frame,
            "capture_sha256"=>plan["capture_sha256"]["red_4"],"graph_sha256"=>plan["graph_sha256"],
            "sample_rate_hz"=>9600.0,"no_receiver_solve"=>true,"canonical_identity"=>actual,
            "arrays"=>objects,"noise_power"=>generated.noise_power,"reference_power"=>clean.reference_power)
        println("NEW_H3_INPUT ",index,"/752 ",id); flush(stdout)
    end
    request=Dict("schema_version"=>1,"registration_id"=>plan["registration_id"],"ofdm_n"=>1024,
        "rate_numerator"=>1,"rate_denominator"=>2,"hydrophone"=>3,"case_start"=>8273,"case_end"=>9024,
        "case_ids"=>ids(),"cases"=>records,"historical_reference"=>false,"production_receiver_solves"=>0,
        "frozen_plan_sha256"=>plan_sha)
    request_path=joinpath(output,"canonical-input-request.toml"); persist(request_path,request); request_sha=sha(request_path)
    refs=Dict(id=>merge(copy(records[id]),Dict("configuration"=>"n1024-r05-p15","source_commit"=>plan["source_commit"],"source_runner_sha256"=>plan["runner_sha256"])) for id in ids())
    persist(joinpath(output,"reference.toml"),Dict("metadata"=>Dict("N"=>1024,"rate"=>"1/2","hydrophone"=>3,
        "case_start"=>8273,"case_end"=>9024,"population_total_cases"=>9024,"reference_case_count"=>752,
        "total_cases"=>752,"code_n"=>10200,"code_k"=>5100,"payload_bits"=>3554,
        "newly_registered"=>true,"historical_reference"=>false,"request_sha256"=>request_sha),"cases"=>refs))
    proof=Dict("schema_version"=>1,"production_receiver_solves"=>0,"source_commit"=>plan["source_commit"],
        "canonical_runner_sha256"=>plan["runner_sha256"],"frozen_plan_path"=>plan_path,"frozen_plan_sha256"=>plan_sha,
        "graph_sha256"=>plan["graph_sha256"],"configuration_sha256"=>plan["config_sha256"]["p15"],
        "capture_sha256"=>plan["capture_sha256"]["red_4"],
        "exporter_path"=>@__FILE__,"exporter_sha256"=>SCRIPT_SHA,"request_sha256"=>request_sha,
        "julia_version"=>string(VERSION),"endianness"=>"little","julia_threads"=>Threads.nthreads(),
        "blas_threads"=>BLAS.get_num_threads(),"fftw_threads"=>FFTW.get_num_threads(),
        "old_source_provenance_path"=>plan["paths"]["old_source_provenance"],"old_source_provenance_sha256"=>plan["pins"]["old_source_provenance"],
        "source_files"=>original["source_files"],"git_roots"=>original["git_roots"],"runtime"=>original["runtime"],
        "newly_registered"=>true,"historical_reference"=>false,"created_utc"=>utc())
    persist(joinpath(output,"source-provenance.toml"),proof); provenance_sha=sha(joinpath(output,"source-provenance.toml"))
    hashes=Dict{String,String}()
    for id in ids()
        metadata[id]["request_sha256"]=request_sha
        path=joinpath(output,"cases",id*".toml"); persist(path,metadata[id]); hashes[id]=sha(path)
        for (stage,info) in metadata[id]["arrays"]
            path=joinpath(output,info["path"]); pinned(path,info["sha256"])
            need(filesize(path)==info["bytes"], "Terminal object geometry changed")
        end
    end
    source_guard(plan,plan_path,plan_sha,original)
    persist(joinpath(output,"completion.toml"),Dict("schema_version"=>1,"status"=>"complete","ofdm_n"=>1024,
        "code_rate"=>0.5,"hydrophone"=>3,"case_start"=>8273,"case_end"=>9024,"case_ids"=>ids(),"cases"=>hashes,
        "request_sha256"=>request_sha,"provenance_sha256"=>provenance_sha,"production_receiver_solves"=>0,
        "reference_sha256"=>sha(joinpath(output,"reference.toml")),"overlap_audit_sha256"=>sha(joinpath(output,"overlap-audit.toml")),
        "newly_registered"=>true,"historical_reference"=>false,"completed_utc"=>utc()))
    println("NEW_H3_INPUTS_COMPLETE cases=752 receiver_solves=0 historical_reference=false")
end
function self_test()
    @test length(ids())==length(unique(ids()))==752
    @test first(ids())=="p15-snr00-red4-h3-f01" && last(ids())=="p15-snr30-red4-h3-f47"
    @test coordinates(first(ids())).frame==1
    @test_throws ErrorException coordinates("p15-snr00-red4-h2-f01")
    clean=(bits=Bool[false,true],transmitted=ComplexF64[1,2],replayed=ComplexF64[1,2],unit_noise=ComplexF64[1,-1],reference_power=2.5)
    x=case_arrays(clean,0); y=case_arrays(clean,20)
    @test x.noise_power==2.5 && y.noise_power==0.025
    @test x.arrays.received==clean.replayed+x.arrays.noise
    mktempdir() do root
        mkdir(joinpath(root,"objects")); a=write_blob(root,ComplexF64[1,2],"received")
        @test read(joinpath(root,a["path"]))==collect(reinterpret(UInt8,ComplexF64[1,2]))
        @test_throws ErrorException durable(joinpath(root,a["path"]),UInt8[0])
    end
    println("INPUT_PRODUCER_SELF_TEST_PASSED receiver_solves=0")
end
function main()
    ARGS==["--self-test"] && return self_test()
    need(length(ARGS)==3,"Usage: produce_inputs.jl PLAN PLAN_SHA256 FRESH_OUTPUT")
    plan_path=abspath(ARGS[1]); plan_sha=ARGS[2]; output=abspath(ARGS[3])
    pinned(plan_path,plan_sha); plan=TOML.parsefile(plan_path)
    numerical_lock()
    need(VERSION==v"1.12.6" && Threads.nthreads()==BLAS.get_num_threads()==FFTW.get_num_threads()==1 && Base.ENDIAN_BOM==0x04030201,
        "Use pinned Julia 1.12.6, little endian, one numerical thread")
    need(!ispath(output) && !islink(output) && isdir(dirname(output)) && realpath(dirname(output))==dirname(output),"Output must be fresh and canonical")
    original=TOML.parsefile(pinned(plan["paths"]["old_source_provenance"],plan["pins"]["old_source_provenance"]))
    old_runtime=original["runtime"]
    need(string(FFTW.version)==old_runtime["fftw_version"] && Sys.CPU_NAME==old_runtime["cpu_name"] &&
        string(Sys.KERNEL)==old_runtime["kernel"] && Sys.MACHINE==old_runtime["machine"] &&
        realpath(joinpath(Sys.BINDIR,Base.julia_exename()))==old_runtime["julia_executable"],
        "Actual Julia/FFTW/CPU runtime differs from frozen canonical producer")
    source_guard(plan,plan_path,plan_sha,original); budget=disk_guard(plan,output)
    mkdir(output); mkdir(joinpath(output,"objects")); mkdir(joinpath(output,"cases"))
    persist(joinpath(output,"generation-registration.toml"),Dict("status"=>"registered_before_generation",
        "plan_sha256"=>plan_sha,"exporter_sha256"=>SCRIPT_SHA,"created_utc"=>utc(),"budget"=>budget,
        "source_provenance_sha256"=>plan["pins"]["old_source_provenance"],"production_receiver_solves"=>0))
    try
        ENV["PAPER_FILL_CONFIG_ROOT"]=plan["paths"]["configs"]
        ENV["CAJODE_SIM_CANONICAL_RED4_H3_ROOT"]=plan["paths"]["canonical_evidence"]
        ENV["CAJODE_SIM_BASELINE_ROOT"]=plan["paths"]["baseline_evidence"]
        ENV["CAJODE_SIM_SONIQUE_ROOT"]=plan["paths"]["sonique"]
        holder=Module(gensym(:CanonicalInputProducer))
        Base.include(holder,joinpath(plan["paths"]["source"],"scripts","run_paper_curve_completion.jl"))
        P=Base.invokelatest(getfield,holder,:PaperCurveCompletion)
        frozen=Base.invokelatest(getfield,P,:Frozen)
        backend=Base.invokelatest(Base.invokelatest(getfield,frozen,:load_backend))
        paper=Base.invokelatest(Base.invokelatest(getfield,frozen,:load_paper_support_latest))
        runtime=(;P,backend,paper,states=Dict{String,Any}(),captures=Dict{Tuple{String,Int},Any}(),clean=Dict{Tuple{String,Int,Int},Any}())
        Base.invokelatest(generate,plan,plan_path,plan_sha,output,original,runtime)
    catch err
        path=joinpath(output,"failure.toml")
        ispath(path) || persist(path,Dict("status"=>"failed","error"=>sprint(showerror,err),"failed_utc"=>utc(),"production_receiver_solves"=>0))
        rethrow()
    end
end
end
if abspath(PROGRAM_FILE)==@__FILE__; Final752Inputs.main(); end
