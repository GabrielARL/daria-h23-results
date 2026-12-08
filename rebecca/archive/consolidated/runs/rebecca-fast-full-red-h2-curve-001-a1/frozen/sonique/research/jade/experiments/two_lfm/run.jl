#!/usr/bin/env julia
module TwoLFMCampaign
using Dates, Random, Statistics, LinearAlgebra, FFTW
include(joinpath(@__DIR__, "red_replay_support.jl"))
include(joinpath(@__DIR__, "frontend.jl"))
const R=RedReplaySupport
const M=R.M
const LDPC_HASHES=Dict(
    (2550,10200)=>(;parity_sha256="0cc00137e77c1ec49a0326128a0c1fa80ad711b5554c185f4ea0415c69ab69de",
        generator_sha256="2128f35b71453e87c10dca73b6cdb4617c60863b3679eda6b9267733dd3941ac"),
    (3060,12240)=>(;parity_sha256="d8ff21a54e00db8c6908869ad263cc914014d5b3297791974fafc01a25b69ca5",
        generator_sha256="35545c69cd2a7d683fa97a5d57ffb37bce426566d8a0ad559b13dada643b041c"),
    (5100,10200)=>(;parity_sha256="03005ace5894a34be75ee032567624ce1c0484dd69158df2474a7fdf26462c2a",
        generator_sha256="3720c7954deb547ed734ba1468348721707df71b27d51a5fa6ecef459cc4fe6b"),
    (6120,12240)=>(;parity_sha256="5ccf981bfb5d391e227b40a2893d3ed092acced3ea64d71ebbe2ccfe3de1b718",
        generator_sha256="ab64633a51efa65aa78757bb938e7d9a606d615ac33b3e3f236bf6eb10e4e1fe"),
)

function check_ldpc_identity(code)
    expected=get(LDPC_HASHES,(code.k,code.n),nothing)
    expected !== nothing || error("unsupported shared LDPC dimensions")
    code.parity_sha256==expected.parity_sha256 || error("shared LDPC H hash differs")
    code.generator_sha256==expected.generator_sha256 || error("shared LDPC G hash differs")
end

function acquisition_guard(receiver,settings)
    layouts=R.JunaCore.Juna._frame_layouts(receiver,settings.fs)
    TwoLFM.pilot_candidate_guard(;nc=Int(settings.modem["nc"]),np=Int(settings.modem["np"]),
        pilot_carriers=[copy(l.pilot_idx) for l in layouts],
        pilot_symbols=[copy(l.pilot_syms) for l in layouts])
end

function observed_zero_ber(rows)
    !isempty(rows) && all(row -> row.evaluated && row.status == "decoded" &&
        row.decoded_bits == row.payload_bits && row.bit_errors == 0 && row.frame_success, rows)
end

function run(config_path,data_dir,output;capture_id=1,hydrophone=1,smoke=false,receiver_names=R.RECEIVERS)
    VERSION==v"1.12.6" || error("the shared LFM campaign requires Julia 1.12.6")
    Threads.nthreads()==1 || error("the shared LFM campaign requires one Julia thread")
    BLAS.set_num_threads(1); FFTW.set_num_threads(1)
    receiver_names=R.receiver_names(receiver_names)
    settings=R.read_configuration(config_path)
    settings.fs==9600 || error("unsupported LFM sample rate")
    geometry = (settings.modem["nc"],settings.modem["np"],settings.modem["frame_ofdm_symbols"])
    geometry_ok = geometry in ((1024,512,5),(1536,384,4),(2048,512,3))
    geometry_ok && settings.modem["frame_duration_s"]==1 ||
        error("LFM requires a supported one-second N1024, N1536, or N2048 frame")
    settings.modem["partial_fft_combiner"]=="anchored" || error("LFM campaign requires anchored PFFT")
    1<=capture_id<=4 && 1<=hydrophone<=3 || error("invalid Red path")
    inputs=R.check_inputs(data_dir)
    lfm=settings.config["lfm"]
    g=TwoLFM.Geometry(;fs=settings.fs,chirp_samples=Int(lfm["chirp_samples"]),
        guard_samples=Int(lfm["guard_samples"]),bandwidth=Float64(lfm["bandwidth_fraction"]))
    methods=R.receivers(settings; names=receiver_names)
    bits=rand(MersenneTwister(settings.seed),Bool,settings.nbits)
    payload=M.modulate(first(methods),bits,settings.fc,settings.fs)
    pilot_guard=acquisition_guard(first(methods),settings)
    tx=TwoLFM.wrap(payload,g)
    warm=TwoLFM.acquire([zeros(ComplexF64,40);tx;zeros(ComplexF64,256)],g;fc=settings.fc,
        pilot_guard=pilot_guard)
    warm.diagnostics.acquired || error("clean LFM acquisition failed")
    for (name,receiver) in zip(receiver_names,methods)
        M.modulate(receiver,bits,settings.fc,settings.fs)==payload || error("$name changes transmitted samples")
        result=R.decode(receiver,bits,copy(warm.waveform),settings)
        result.frame_success || error("$name fails clean two-LFM roundtrip")
    end
    println("Clean two-LFM payload-exact warmup passed for retained receivers"); flush(stdout)
    pilot=R.pilot_evidence(first(methods)); code=R.code_evidence(first(methods))
    check_ldpc_identity(code)
    data=R.capture_data(inputs[capture_id].path)
    capture=R.capture_from_dict(data;receiver=hydrophone,name="red_$capture_id")
    channel_samples=length(R.channel_input(tx,capture.fs,settings.fs))
    schedule=R.snapshots(capture,channel_samples,settings.frames)
    frames=smoke ? [1] : collect(1:settings.frames)
    snrs=smoke ? [0.0,10.0,30.0] : settings.snrs
    source=R.source_evidence(); environment=R.environment_evidence()
    source=merge(source,(;commit=get(ENV,"JUNA_TWO_LFM_SOURCE_COMMIT",source.commit),
        dirty_state=get(ENV,"JUNA_TWO_LFM_SOURCE_DIRTY",source.dirty_state)))
    own=[(;path=joinpath(@__DIR__,file),sha256=R.sha_file(joinpath(@__DIR__,file)),archive="source/two_lfm/"*file)
        for file in ("frontend.jl","run.jl","red_replay_support.jl","replay.jl")]
    for file in ("receiver_schema.jl", "receiver_schema.toml")
        path=joinpath(@__DIR__,"..",file)
        push!(own,(;path,sha256=R.sha_file(path),archive="source/experiment/"*file))
    end
    tracking=joinpath(@__DIR__,"..","receiver_diagnostics","tracking.jl")
    push!(own,(;path=tracking,sha256=R.sha_file(tracking),archive="source/receiver_diagnostics/tracking.jl"))
    output=R.make_output(output)
    R.archive_files(output,source.files); R.archive_files(output,environment.files); R.archive_files(output,own)
    cp(config_path,joinpath(output,"config.toml"))
    expected=length(frames)*length(snrs)*length(receiver_names)
    manifest=(;schema_version=1,receiver_schema_version=R.S.VERSION,
        input_receiver_schema_version=settings.receiver_schema_version,
        study="two_lfm",scope=smoke ? "smoke" : "full",
        created_utc=string(now(UTC)),machine=gethostname(),configuration=settings.config,
        configuration_sha256=settings.configuration_sha256,
        ignored_legacy_noop_options=settings.legacy_noop_options,
        source,frontend_source=own,environment,inputs,
        geometry=(;fs=g.fs,packet_samples=g.packet_samples,frame_seconds=1.0,
            chirp_samples_each=g.chirp_samples,guard_samples_each=g.guard_samples,
            payload_start=g.payload_start,payload_samples=g.payload_samples,tail_start=g.tail_start,
            lfm_bandwidth_hz=g.bandwidth*g.fs,chirps=["up","down"],envelope="Hann",
            lfm_mean_power="same as occupied OFDM payload",
            ofdm_symbols=settings.modem["frame_ofdm_symbols"],
            ofdm_pilot_fraction=pilot.coded_pilot_fraction,payload_bits=settings.nbits),
        pilot_layout=pilot,ldpc_code=code,
        matrix=(;capture=capture_id,hydrophone,frame_indices=frames,snr_db=snrs,receivers=collect(receiver_names),frame_rows=expected),
        schedule,acquisition=(;candidate_selector="excluded_frequency_pilots",
            relative_margin=0.0,uses_payload_decisions=false,uses_decoder_feedback=false),
        receiver_origin="complete guarded replay; LFM acquisition uses fixed pilot tones to choose among chirp candidates",
        noise_reference="mean noiseless complete guarded replay power including chirps, guards and channel tail",
        metrics="payload BER over returned bits; acquisition/decode failures are erasures; exact-payload goodput includes full one-second airtime; higher SNRs after each receiver's first all-frame zero-BER point are explicitly marked assumptions",
        early_stop=(;enabled=!smoke,criterion="all scheduled frames decoded with zero payload bit errors for one receiver",
            action="stop evaluating that receiver and assume zero BER at every higher configured SNR while retaining marked rows"),
        limitations="one constant scale and CFO per frame; fixed OFDM pilots only select among chirp-derived acquisition candidates; replay windows overlap; zero-BER early stopping assumes monotonic performance above each receiver's stopping SNR",
        command=copy(ARGS))
    R.write_json(joinpath(output,"manifest.json"),manifest)
    records=NamedTuple[]
    contexts=NamedTuple[]
    for frame in frames
        payload_seed=settings.seed+100_000*capture_id+frame
        noise_seed=settings.seed+10_000_000+100_000*capture_id+1000*hydrophone+frame
        bits=rand(MersenneTwister(payload_seed),Bool,settings.nbits)
        payload=M.modulate(first(methods),bits,settings.fc,settings.fs)
        for receiver in methods[2:end]
            M.modulate(receiver,bits,settings.fc,settings.fs)==payload || error("receiver waveform differs")
        end
        tx=TwoLFM.wrap(payload,g)
        input=R.channel_input(tx,capture.fs,settings.fs)
        guarded=R.apply_capture(capture,input;snapshot=schedule.starts[frame])
        clean=R.modem_output(guarded,capture.fs,settings.fs)
        power=mean(abs2,clean)
        power>0 && isfinite(power) || error("invalid replay energy")
        unit=randn(MersenneTwister(noise_seed),ComplexF64,length(clean))
        push!(contexts,(;frame,payload_seed,noise_seed,bits,tx,clean,power,unit,
            payload_sha256=R.sha_payload(bits),transmitted_sha256=R.sha_signal(tx),
            replayed_sha256=R.sha_signal(clean)))
    end
    zero_ber_snr=Dict{String,Union{Nothing,Float64}}(String(name)=>nothing for name in receiver_names)
    open(joinpath(output,"frames.csv"),"w") do io
        for snr in snrs
            snr_records=NamedTuple[]
            for context in contexts
                frame=context.frame
                trace_file="traces/f$(frame)_s$(Int(snr))_lfm.json"
                any_active=any(zero_ber_snr[String(name)] === nothing for name in receiver_names)
                noise=any_active ? sqrt(context.power/10^(snr/10))*context.unit : nothing
                received=any_active ? context.clean+noise : nothing
                acquired=nothing
                acquisition_seconds=0.0
                if any_active
                    started=time_ns(); acquired=TwoLFM.acquire(received,g;fc=settings.fc,
                        pilot_guard=pilot_guard); acquisition_seconds=(time_ns()-started)/1e9
                    R.write_json(joinpath(output,trace_file),acquired.diagnostics)
                else
                    R.write_json(joinpath(output,trace_file),(;status="assumed_zero_ber",evaluated=false,
                        target_snr_db=snr,receiver_zero_ber_snr=zero_ber_snr))
                end
                for (name,receiver) in zip(receiver_names,methods)
                    receiver_name=String(name)
                    assumed_from=zero_ber_snr[receiver_name]
                    receiver_trace="traces/f$(frame)_s$(Int(snr))_$(name).json"
                    if assumed_from !== nothing
                        assumption=(;status="assumed_zero_ber",evaluated=false,
                            assumed_from_snr_db=assumed_from,target_snr_db=snr,receiver=receiver_name)
                        R.write_json(joinpath(output,receiver_trace),assumption)
                        row=(;capture=capture_id,hydrophone,snr_db=snr,frame,receiver=name,
                            snapshot=schedule.starts[frame],payload_seed=context.payload_seed,
                            noise_seed=context.noise_seed,payload_bits=settings.nbits,
                            payload_sha256=context.payload_sha256,
                            transmitted_sha256=context.transmitted_sha256,
                            received_sha256=nothing,corrected_sha256=nothing,noise_sha256=nothing,
                            replayed_sha256=context.replayed_sha256,transmit_samples=length(context.tx),
                            transmit_seconds=length(context.tx)/settings.fs,
                            received_samples=length(context.clean),reference_power=context.power,
                            noise_power=context.power/10^(snr/10),acquisition_seconds=0.0,acquired=true,
                            timing_samples=nothing,time_scale=nothing,frequency_offset_hz=nothing,
                            selected_candidate_id="assumed_zero_ber",data_pilots_used=true,
                            trace_file,trace_sha256=R.sha_file(joinpath(output,trace_file)),receiver_trace,
                            receiver_trace_sha256=R.sha_file(joinpath(output,receiver_trace)),
                            evaluated=false,assumed_from_snr_db=assumed_from,status="decoded",
                            bit_errors=0,decoded_bits=settings.nbits,frame_success=true,
                            decode_seconds=0.0,cfo=nothing,error=nothing)
                    else
                        outcome=if acquired.diagnostics.acquired
                            R.decode(receiver,context.bits,copy(acquired.waveform),settings)
                        else
                            (;status="acquisition_error",bit_errors=nothing,decoded_bits=0,frame_success=false,
                                decode_seconds=0.0,cfo=nothing,error="two LFM scores below threshold or search bound reached")
                        end
                        if acquired.diagnostics.acquired
                            R.record_trace(receiver,name,outcome,joinpath(output,receiver_trace))
                        else
                            R.write_json(joinpath(output,receiver_trace),(;status="acquisition_error"))
                        end
                        row=(;capture=capture_id,hydrophone,snr_db=snr,frame,receiver=name,
                            snapshot=schedule.starts[frame],payload_seed=context.payload_seed,
                            noise_seed=context.noise_seed,payload_bits=settings.nbits,
                            payload_sha256=context.payload_sha256,
                            transmitted_sha256=context.transmitted_sha256,
                            received_sha256=R.sha_signal(received),corrected_sha256=R.sha_signal(acquired.waveform),
                            noise_sha256=R.sha_signal(noise),replayed_sha256=context.replayed_sha256,
                            transmit_samples=length(context.tx),transmit_seconds=length(context.tx)/settings.fs,
                            received_samples=length(received),reference_power=context.power,
                            noise_power=mean(abs2,noise),acquisition_seconds,
                            acquired=acquired.diagnostics.acquired,
                            timing_samples=acquired.diagnostics.timing_samples,
                            time_scale=acquired.diagnostics.time_scale,
                            frequency_offset_hz=acquired.diagnostics.frequency_offset_hz,
                            selected_candidate_id=acquired.diagnostics.selected_candidate_id,
                            data_pilots_used=acquired.diagnostics.data_pilots_used,
                            trace_file,trace_sha256=R.sha_file(joinpath(output,trace_file)),receiver_trace,
                            receiver_trace_sha256=R.sha_file(joinpath(output,receiver_trace)),
                            evaluated=true,assumed_from_snr_db=nothing,outcome...)
                    end
                    isempty(records) && R.write_row(io,keys(row))
                    R.write_row(io,values(row)); push!(records,row); push!(snr_records,row)
                end
                flush(io)
            end
            for name in receiver_names
                receiver_name=String(name)
                group=filter(row -> String(row.receiver)==receiver_name,snr_records)
                if !smoke && snr != last(snrs) && zero_ber_snr[receiver_name] === nothing && observed_zero_ber(group)
                    zero_ber_snr[receiver_name]=snr
                    println("$receiver_name: red$capture_id h$hydrophone reached zero BER at $(Int(snr)) dB; higher SNRs will be assumed zero")
                end
            end
            println("red$capture_id h$hydrophone SNR $(Int(snr)) dB; $(length(records))/$expected receiver rows"); flush(stdout)
        end
    end
    length(records)==expected || error("incomplete LFM run")
    for entry in [source.files;own;environment.files]
        R.sha_file(entry.path)==entry.sha256 || error("source changed during run")
    end
    for entry in inputs
        R.sha_file(entry.path)==entry.sha256 || error("input changed during run")
    end
    R.sha_file(config_path)==settings.configuration_sha256 || error("config changed during run")
    aggregate=[begin
        group=filter(r -> (r.capture,r.hydrophone,r.snr_db,r.receiver)==
            (row.capture,row.hydrophone,row.snr_db,row.receiver),records)
        merge(row,(;evaluated_frames=count(r -> r.evaluated,group),
            assumed_zero_ber_frames=count(r -> !r.evaluated,group)))
    end for row in R.aggregate(records)]
    open(joinpath(output,"aggregate.csv"),"w") do io
        R.write_row(io,keys(first(aggregate)))
        foreach(row->R.write_row(io,values(row)),aggregate)
    end
    R.write_json(joinpath(output,"completion.json"),(;status="complete",frame_rows=length(records),
        aggregate_rows=length(aggregate),
        acquisition_failures=length(unique((r.frame,r.snr_db) for r in records if r.evaluated && !r.acquired)),
        evaluated_rows=count(r -> r.evaluated,records),assumed_zero_ber_rows=count(r -> !r.evaluated,records),
        zero_ber_snr,
        finished_utc=string(now(UTC)),manifest_sha256=R.sha_file(joinpath(output,"manifest.json")),
        frames_sha256=R.sha_file(joinpath(output,"frames.csv")),aggregate_sha256=R.sha_file(joinpath(output,"aggregate.csv"))))
    println("Completed: $output")
end

function parse_receiver_argument(text)
    R.receiver_names(split(text, ','))
end

function main(args=ARGS)
    smoke=false
    receiver_text=get(ENV,"JUNA_TWO_LFM_RECEIVERS",join(R.RECEIVERS,','))
    values=String[]
    for arg in args
        if arg == "--smoke"
            smoke=true
        elseif startswith(arg,"--receivers=")
            receiver_text=last(split(arg,'=';limit=2))
        else
            push!(values,arg)
        end
    end
    length(values)==5 || error("usage: run.jl CONFIG DATA_DIR OUTPUT CAPTURE HYDROPHONE [--smoke] [--receivers=standard,partial_fft,jade]")
    run(values[1],values[2],values[3];capture_id=parse(Int,values[4]),hydrophone=parse(Int,values[5]),smoke,
        receiver_names=parse_receiver_argument(receiver_text))
end
if abspath(PROGRAM_FILE) == @__FILE__
    main()
end
end
