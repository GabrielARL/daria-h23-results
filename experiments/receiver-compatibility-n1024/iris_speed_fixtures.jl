using Random
function iris_fixture(;n=64,width=1,blocks=2,likelihood=:pilot_variance,unsorted=false,seed=1210)
    rng=MersenneTwister(seed)
    active=[k for k in 2:n-1 if k!=n÷2 && k!=n÷2+1]
    unsorted && shuffle!(rng,active)
    tones=length(active);code_n=2tones*blocks
    permutation=randperm(rng,code_n)
    problems=NamedTuple[];softs=NamedTuple[];responses=Vector{Matrix{ComplexF64}}[]
    for block in 1:blocks
        coded=copy(active);pilots=coded[1:8:end]
        ids=reshape(permutation[(block-1)*2tones+1:block*2tones],2,tones)
        pilot_syms=ComplexF64[complex(isodd(k) ? 1.0 : -1.0,isodd(k÷2) ? 1.0 : -1.0)/sqrt(2) for k in pilots]
        layout=(;active=copy(active),pilot_idx=copy(pilots),pilot_syms,coded_idx=coded,bit_indices=ids)
        h0=ComplexF64[(1+.002k)*cis(.01k) for k in 1:n]
        problem=IRISNativeKernelReference._ofdm_bp_feedback_ici_problem(layout,zeros(ComplexF64,n),h0;
            likelihood,noise_scale=.08,ici_half_width=width)
        symbols=zeros(ComplexF64,n)
        means=zeros(ComplexF64,n);uncertainty=ones(n);source=falses(n);pilot=falses(n)
        for k in active
            symbols[k]=complex(rand(rng,Bool) ? 1.0 : -1.0,rand(rng,Bool) ? 1.0 : -1.0)/sqrt(2)
            means[k]=complex(tanh(2randn(rng)),tanh(2randn(rng)))/sqrt(2)
            uncertainty[k]=clamp(1-abs2(means[k]),0.,1.);source[k]=true
        end
        for (k,value) in zip(pilots,pilot_syms)
            symbols[k]=value;pilot[k]=true
        end
        C=problem.C0+.03 .* randn(rng,ComplexF64,size(problem.C0))
        received=zeros(ComplexF64,n)
        for k in active,d in axes(C,1)
            q=problem.neighbor_idx[d,k]
            q==0 && continue
            received[k]+=C[d,k]*symbols[q]
        end
        received .+= .03 .* randn(rng,ComplexF64,n)
        problem=merge(problem,(;received))
        soft=(;mean=means,uncertainty,source,pilot)
        hypotheses=[problem.C0+.01 .* randn(rng,ComplexF64,size(problem.C0)) for _ in 1:3]
        hypotheses[1][1,first(active)]=0.0-0.0im
        push!(problems,problem);push!(softs,soft);push!(responses,hypotheses)
    end
    # Match the native production comprehensions' concrete element types.
    # Abstract NamedTuple vectors would introduce artificial dynamic dispatch
    # into the native benchmark's innermost carrier search.
    concrete_problems=Vector{typeof(first(problems))}(problems)
    concrete_softs=Vector{typeof(first(softs))}(softs)
    (;m=(;ldpc_scope=:frame),code=(;n=code_n),problems=concrete_problems,
      softs=concrete_softs,responses,kernels=[CompatibleIRISKernels.Kernel(problem,IRISNativeKernelReference._validate_ofdm_bp_feedback_ici_parameters) for problem in concrete_problems])
end
