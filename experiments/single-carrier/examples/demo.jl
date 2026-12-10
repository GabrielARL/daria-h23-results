using SingleCarrierReceivers
using Random
using LinearAlgebra
using SHA
using TOML

BLAS.set_num_threads(1)
small="--small" in ARGS
function option(name,default)
    i=findfirst(==(name),ARGS)
    i===nothing && return default
    i<length(ARGS) || error("missing value for $name")
    ARGS[i+1]
end
snr=parse(Float64,option("--snr","25"))
seed=parse(Int,option("--seed","4"))
outdir=abspath(option("--out",joinpath(@__DIR__,"..","results",small ? "demo_small" : "demo")))
config=small ? SCConfig(code_n=512,code_k=128,blocks=2,pilot_symbols=8) : SCConfig()
plan=prepare(config)
payload=bitrand(MersenneTwister(seed),payload_length(plan))
frame=encode(plan,payload)
taps=ComplexF64[0.92+0.12im,0.20-0.08im,0.07+0.04im]
channel=repeat(taps,1,config.blocks)
for s in 1:config.blocks
    channel[:,s].*=cis(0.04*(s-1))*(1+0.015*(s-1))
end
sim=simulate(plan,frame,channel;snr_db=snr,seed=seed+10_000)
# No truth-derived channel enters the receiver. Training residuals supply its
# variance estimate; the true noise variance is reported for the simulation.
measured=@timed compare_receivers(plan,sim.samples)
result=measured.value
mkpath(outdir)
save_samples(joinpath(outdir,"received.csv"),sim.samples)
save_samples(joinpath(outdir,"transmitted.csv"),frame.samples)
open(joinpath(outdir,"transmitted_payload.txt"),"w") do io
    println(io,join(Int.(payload)))
end
report=Dict{String,Any}("scope"=>"one simulated frame; no BER curve",
    "waveform"=>"single_carrier_symbol_rate_qpsk_zero_guard",
    "snr_db"=>snr,"seed"=>seed,"noise_seed"=>seed+10_000,
    "code_n"=>config.code_n,"code_k"=>config.code_k,
    "payload_bits"=>length(payload),"blocks"=>config.blocks,
    "pilot_symbols_per_block"=>config.pilot_symbols,"channel_taps"=>config.taps,
    "samples"=>length(sim.samples),"noise_variance"=>sim.noise_variance,
    "received_sha256"=>bytes2hex(sha256(reinterpret(UInt8,sim.samples))),
    "graph_sha256"=>bytes2hex(sha256(UInt8.(vec(plan.code.H)))),
    "initial_tap_mse"=>sum(abs2,result.observation.initial_taps-channel)/length(channel),
    "elapsed_seconds_including_first_call_compilation"=>measured.time,
    "allocated_bytes"=>measured.bytes,"julia_version"=>string(VERSION))
for (name,r) in [("daria",result.daria),("rebecca_fast_full",result.rebecca),("iris_bp",result.iris)]
    errors=count(r.payload.!=payload)
    mse=0.0;counted=0
    for s in 1:config.blocks,k in 1:plan.observations_per_block,l in 1:config.taps
        q=k-l+1;1<=q<=plan.data_symbols_per_block || continue
        mse+=abs2(r.channel[l,k,s]-sim.channel[l,k,s]);counted+=1
    end
    report[name]=Dict{String,Any}("payload_errors"=>errors,"payload_bits"=>length(payload),
        "payload_error_fraction"=>errors/length(payload),"syndrome"=>r.syndrome,
        "crc_valid"=>r.crc_valid,"known_bits_valid"=>r.known_bits_valid,
        "accepted"=>r.accepted,"numerical_valid"=>r.numerical_valid,
        "final_channel_mse_valid_coefficients"=>mse/counted)
    report[name]["parity_updates"]=r.audit.parity_updates
    if name=="iris_bp"
        report[name]["channel_fits"]=r.audit.channel_fits
        report[name]["decoder_calls"]=r.audit.decoder_calls
        report[name]["decoder_iterations"]=r.audit.decoder_iterations
        report[name]["selected_round"]=r.audit.selected_round
        report[name]["channel_representation"]=string(r.channel_representation)
    elseif name=="daria"
        report[name]["channel_solves"]=r.audit.channel.linear_solves
        report[name]["outer_iterations"]=r.audit.outer_iterations
    else
        report[name]["channel_solves"]=r.audit.channel.linear_solves
        report[name]["message_iterations"]=r.audit.normalized_minsum_iterations
        report[name]["message_initializations"]=r.audit.message_initializations
        report[name]["message_replacements"]=r.audit.message_replacements
    end
    println(name,": ",errors,"/",length(payload)," payload errors; syndrome=",r.syndrome,
        "; CRC=",r.crc_valid,"; accepted=",r.accepted,
        "; channel ",name=="iris_bp" ? "fits=" : "solves=",
        name=="iris_bp" ? r.audit.channel_fits : r.audit.channel.linear_solves)
end
open(joinpath(outdir,"summary.toml"),"w") do io
    TOML.print(io,report;sorted=true)
end
println("Saved samples and verification summary to ",outdir)
