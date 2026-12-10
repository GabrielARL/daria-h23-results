using SingleCarrierReceivers
using LinearAlgebra
using TOML

BLAS.set_num_threads(1)
isempty(ARGS) && error("usage: julia --project=. scripts/decode.jl received.csv [--receiver all|daria|rebecca_fast_full|iris_bp] [--config configs/default.toml] [--out results/decoded]")
function option(name,default)
    i=findfirst(==(name),ARGS)
    i===nothing && return default
    i<length(ARGS) || error("missing value for $name")
    ARGS[i+1]
end
config_path=option("--config",joinpath(@__DIR__,"..","configs","default.toml"))
config=SCConfig(;(Symbol(k)=>v for (k,v) in TOML.parsefile(config_path))...)
plan=prepare(config)
samples=load_samples(ARGS[1])
receiver=option("--receiver","all")
receiver in ("all","daria","rebecca_fast_full","iris_bp") || error("unknown receiver $receiver")
observation=prepare_observation(plan,samples)
results=Pair{String,Any}[]
receiver in ("all","daria") && push!(results,"daria"=>decode_daria(observation))
receiver in ("all","rebecca_fast_full") && push!(results,"rebecca_fast_full"=>decode_rebecca_fast_full(observation))
receiver in ("all","iris_bp") && push!(results,"iris_bp"=>decode_iris_bp(observation))
outdir=abspath(option("--out",joinpath(@__DIR__,"..","results","decoded")))
mkpath(outdir)
report=Dict{String,Any}("scope"=>"received samples; transmitted payload unknown",
    "config"=>abspath(config_path),"input"=>abspath(ARGS[1]))
for (name,r) in results
    open(joinpath(outdir,name*"_payload.txt"),"w") do io
        println(io,join(Int.(r.payload)))
    end
    open(joinpath(outdir,name*"_channel.csv"),"w") do io
        println(io,"block,received_symbol,delay,real,imag")
        for s in 1:config.blocks,k in 1:plan.observations_per_block,l in 1:config.taps
            q=k-l+1;1<=q<=plan.data_symbols_per_block || continue
            z=r.channel[l,k,s]
            println(io,s,',',k,',',l-1,',',real(z),',',imag(z))
        end
    end
    report[name]=Dict{String,Any}("syndrome"=>r.syndrome,"crc_valid"=>r.crc_valid,
        "known_bits_valid"=>r.known_bits_valid,"accepted"=>r.accepted,
        "numerical_valid"=>r.numerical_valid)
    if name=="iris_bp"
        report[name]["channel_fits"]=r.audit.channel_fits
        report[name]["decoder_calls"]=r.audit.decoder_calls
        report[name]["decoder_iterations"]=r.audit.decoder_iterations
        report[name]["selected_round"]=r.audit.selected_round
        report[name]["channel_representation"]=string(r.channel_representation)
        open(joinpath(outdir,name*"_channel_folds.csv"),"w") do io
            println(io,"block,fold,received_symbol,delay,real,imag")
            for s in 1:config.blocks,fold in 1:3,k in 1:plan.observations_per_block,l in 1:config.taps
                q=k-l+1;1<=q<=plan.data_symbols_per_block || continue
                z=r.channel_folds[s][fold][l,k]
                println(io,s,',',fold,',',k,',',l-1,',',real(z),',',imag(z))
            end
        end
    else
        report[name]["channel_solves"]=r.audit.channel.linear_solves
    end
    println(name,": accepted=",r.accepted,"; syndrome=",r.syndrome,"; CRC=",r.crc_valid)
end
open(joinpath(outdir,"summary.toml"),"w") do io
    TOML.print(io,report;sorted=true)
end
println("Saved decisions and channel estimates to ",outdir)
