using Profile,LinearAlgebra,Random,SHA

module SpeedReference
include(joinpath(@__DIR__,"..","provenance","baseline_before_rebecca_daria_julia_speed","src","SingleCarrierReceivers.jl"))
end
const Before=SpeedReference.SingleCarrierReceivers

function repeat_call(f::F,n) where F
    for _ in 1:n
        f()
    end
end

function main()
    BLAS.set_num_threads(1)
    plan=Before.prepare()
    frame=Before.encode(plan,bitrand(MersenneTwister(4),Before.payload_length(plan)))
    h=repeat(ComplexF64[.92+.12im,.20-.08im,.07+.04im],1,plan.config.blocks)
    for s in 1:plan.config.blocks
        h[:,s].*=cis(.04*(s-1))*(1+.015*(s-1))
    end
    sim=Before.simulate(plan,frame,h;snr_db=25,seed=10004)
    observation=Before.prepare_observation(plan,sim.samples)
    cases=[("daria_50_updates",()->Before.decode_daria(observation;iterations=50,early_stop=false),3),
           ("rebecca_3_plus_3",()->Before.decode_rebecca_fast_full(observation;early_stop=false),30)]
    Profile.init(n=2_000_000,delay=.001)
    output=joinpath(@__DIR__,"..","results","rebecca_daria_julia_profile_before.txt")
    open(output,"w") do io
        println(io,"Warmed CPU samples; Julia=",VERSION,"; one Julia/BLAS thread")
        println(io,"Input SHA256=",bytes2hex(sha256(reinterpret(UInt8,sim.samples))))
        for (name,f,n) in cases
            repeat_call(f,1)
            Profile.clear()
            elapsed=@elapsed Profile.@profile repeat_call(f,n)
            println(io,"\n",name,"; calls=",n,"; elapsed=",elapsed)
            Profile.print(io;format=:flat,sortedby=:count,mincount=20)
            flush(io)
        end
    end
    println("Saved ",output)
end
abspath(PROGRAM_FILE)==(@__FILE__) && main()
