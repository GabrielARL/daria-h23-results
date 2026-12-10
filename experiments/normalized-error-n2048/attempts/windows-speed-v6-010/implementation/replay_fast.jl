module DARIAFastReplay
using Random, Statistics

function replay_lane!(out,x,h,second,lo,weights,phase,first,stop)
    ntaps,nsnapshots=size(h)
    @inbounds for row in first:stop
        column=Int(lo[row])
        base=row-ntaps
        begin_tap=max(1,1-base)
        end_tap=min(ntaps,length(x)-base)
        complement=weights[1,row]
        fraction=weights[2,row]
        second_lo_weight=weights[3,row]
        second_hi_weight=weights[4,row]
        acc=0.0+0.0im
        for tap in begin_tap:end_tap
            response=if column==nsnapshots
                h[tap,column]
            else
                complement*h[tap,column] + fraction*h[tap,column+1] +
                second_lo_weight*second[tap,column] + second_hi_weight*second[tap,column+1]
            end
            acc += response*x[base+tap]
        end
        out[row]=acc*phase[row]
    end
    nothing
end

function apply_capture(support_module,capture,input; snapshot=1,backend=:julia)
    backend===:julia || throw(ArgumentError("Only the validated Julia replay backend is enabled"))
    lane_module=support_module.ReplayLane
    support=lane_module.replay_support(capture,length(input);snapshot)
    x=ComplexF64.(input)
    ntaps,nsnapshots=size(capture.h)
    # These indices address channel snapshots, not samples or sparse nonzeros.
    # The Red recordings have 4,588 snapshots, safely inside Int16's range.
    nsnapshots<=typemax(Int16) || throw(ArgumentError("snapshot index exceeds Int16"))
    output=zeros(ComplexF64,length(x)+ntaps)
    n=length(output)-1
    lo=Vector{Int16}(undef,n)
    weights=Matrix{Float64}(undef,4,n)
    phase_track=capture.phase[support.phase_sample_start:support.phase_sample_stop]
    phase=Vector{ComplexF64}(undef,n)
    @inbounds for row in 1:n
        position=Int(snapshot)+(row-1)/capture.step
        last=position==nsnapshots
        column=last ? nsnapshots : floor(Int,position)
        fraction=last ? 0.0 : position-column
        complement=1-fraction
        lo[row]=column
        weights[1,row]=complement
        weights[2,row]=fraction
        weights[3,row]=(complement^3-complement)/6
        weights[4,row]=(fraction^3-fraction)/6
        phase[row]=cis(phase_track[row])
    end
    lanes=min(Threads.nthreads(),n)
    Threads.@threads :static for lane in 1:lanes
        first=fld((lane-1)*n,lanes)+1
        stop=fld(lane*n,lanes)
        replay_lane!(output,x,capture.h,capture.h_second,lo,weights,phase,first,stop)
    end
    capture.tracking===:phase && return output
    drift_samples=phase_track.*(capture.fs/(2pi*capture.fc))
    warped,plan=lane_module._guarded_cubic_time_warp(output,drift_samples)
    plan.pre_guard==support.pre_guard_samples && plan.post_guard==support.post_guard_samples &&
        length(warped)==support.guarded_output_samples || error("replay guard evidence changed")
    warped
end

mutable struct FrameCache{C,P}
    context::C
    capture::P
    backend::Symbol
    entries::Vector{Any}
end
FrameCache(context,capture;backend=:julia)=FrameCache(context,capture,backend,Any[nothing for _ in 1:context.settings.frames])

function prepare_frame(modules,paper,context,capture,frame,backend)
    replay=modules.replay
    support,lfm=paper.support,paper.lfm
    settings=context.settings
    payload_seed=replay.gate_payload_seed(settings.seed,capture.capture_id,frame)
    noise_seed=replay.gate_noise_seed(settings.seed,capture.capture_id,capture.hydrophone,frame)
    bits=rand(MersenneTwister(payload_seed),Bool,settings.nbits)
    payload=replay.JadeJcade.modulate(context.receivers.jade,bits,settings.fc,settings.fs)
    transmitted=lfm.wrap(payload,context.geometry)
    channel_input=support.channel_input(transmitted,capture.capture.fs,settings.fs)
    guarded=apply_capture(support,capture.capture,channel_input;snapshot=capture.schedule.starts[frame],backend)
    replayed=support.modem_output(guarded,capture.capture.fs,settings.fs)
    reference_power=mean(abs2,replayed)
    isfinite(reference_power) && reference_power>0 || error("invalid replay power")
    unit_noise=randn(MersenneTwister(noise_seed),ComplexF64,length(replayed))
    (;bits,payload_seed,noise_seed,replayed,reference_power,unit_noise,
      payload_sha256=support.sha_payload(bits),transmitted_sha256=support.sha_signal(transmitted),
      replayed_sha256=support.sha_signal(replayed))
end

end
