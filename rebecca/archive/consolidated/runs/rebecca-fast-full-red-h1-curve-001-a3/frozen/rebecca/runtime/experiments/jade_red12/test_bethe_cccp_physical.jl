using Test, Random, LinearAlgebra, SparseArrays
include("bethe_cccp_physical.jl")
using .BetheCCCPPhysical

function small_physical_problem()
    rng = MersenneTwister(817)
    n = 8; tones = 4
    fixed = BitVector([true,true,false,false,false,false,false,false])
    fixed_bits = BitVector([false,true,false,false,false,false,false,false])
    neighbor = [0 1 2 3; 1 2 3 4; 2 3 4 0]
    p = (; fixed_symbols=zeros(ComplexF64,tones),data_idx=collect(1:tones),
        bit_indices=reshape(collect(1:n),2,tones),inner_mask=fixed,
        inner_bits=fixed_bits,active=collect(1:tones),neighbor_idx=neighbor,
        symbol_slots=collect(1:tones),smooth_edges=[(1,2),(2,3),(3,4)])
    C0 = randn(rng,ComplexF64,3,tones,2)
    C = C0+0.1randn(rng,ComplexF64,size(C0))
    problem = (; nbits=n,fixed,fixed_bits,locals=[p,p],C0,
        y=randn(rng,ComplexF64,tones,2),variances=[0.3,0.9],
        m=(; channel_anchor_weight=4.0,channel_smoothness_weight=0.2))
    x = [1.0,-1.0,0.2,-0.3,0.4,0.1,-0.2,0.6]
    (; rng,problem,C,x)
end

@testset "Hard symbols have exactly zero uncertainty" begin
    (;problem,C,x) = small_physical_problem()
    hard = ifelse.(x .>= 0,1.0,-1.0)
    @test physical_value_gradient(problem,C,hard).terms.uncertainty == 0.0
end

@testset "Expected likelihood and analytical channel derivatives" begin
    (; rng,problem,C,x) = small_physical_problem()
    r = physical_value_gradient(problem,C,x)
    for j in eachindex(C)
        for delta in (1.0,1.0im)
            h=1e-6; Cp=copy(C); Cm=copy(C)
            Cp[j]+=h*delta; Cm[j]-=h*delta
            fd=(physical_value_gradient(problem,Cp,x).value-
                physical_value_gradient(problem,Cm,x).value)/(2h)
            @test isapprox(fd,2real(conj(r.gradient_C[j])*delta);atol=2e-7,rtol=2e-7)
        end
    end
    # Independent exhaustive expectation over all six free bipolar bits.
    expected=0.0
    for word in 0:63
        hard=copy(x); probability=1.0
        for (j,i) in enumerate(3:8)
            hard[i]=iszero((word>>(j-1))&1) ? 1.0 : -1.0
            probability *= (1+hard[i]*x[i])/2
        end
        result=physical_value_gradient(problem,C,hard)
        expected += probability*result.value
    end
    @test isapprox(expected,r.value;atol=2e-12,rtol=2e-14)
    free=collect(3:8)
    e=bit_quadratic(problem,C,free,x)
    @test issymmetric(e.K)
    @test all(iszero,diag(e.K))
    for _ in 1:12
        z=2rand(rng,6).-1
        full=copy(x); full[free]=z
        @test isapprox(e.constant+dot(e.q,z)+dot(z,e.K*z)/2,
            physical_value_gradient(problem,C,full).value;atol=5e-12,rtol=2e-14)
        @test isapprox(bit_energy_value(e,z),
            physical_value_gradient(problem,C,full).value;atol=5e-12,rtol=2e-14)
        for i in 1:6
            h=1e-6; zp=copy(full); zm=copy(full)
            zp[free[i]]+=h; zm[free[i]]-=h
            fd=(physical_value_gradient(problem,C,zp).value-
                physical_value_gradient(problem,C,zm).value)/(2h)
            @test isapprox(fd,e.q[i]+(e.K*z)[i];atol=2e-7,rtol=2e-7)
        end
    end
    step=channel_step(problem,C,x)
    @test step.accepted
    @test step.after < step.before
    @test step.slope < 0
    @test step.after == physical_value_gradient(problem,step.C,x).value
    @test C == small_physical_problem().C
    @test channel_step(problem,C,x;deadline=time()-1).status==:time_limit
    @test_throws ArgumentError bit_quadratic(problem,C,[1,3],x)
    @test_throws ArgumentError bit_quadratic(problem,C,[3,3],x)
    @test_throws ArgumentError physical_value_gradient(problem,C,fill(NaN,8))
    @test_throws ArgumentError physical_value_gradient(problem,C,fill(2.0,8))
end

@testset "Stable expected residual at a high-confidence word" begin
    (;problem,C,x) = small_physical_problem()
    hard = ifelse.(x .>= 0,1.0,-1.0)
    y = zero(problem.y)
    for (t,p) in enumerate(problem.locals)
        symbols = BetheCCCPPhysical.RC._joint_cz_symbols(p,hard)
        for k in p.active, d in axes(C,1)
            j=p.neighbor_idx[d,k]
            j==0 || (y[k,t]+=C[d,k,t]*symbols[j])
        end
    end
    precise = merge(problem,(;C0=C,y,variances=fill(1e-10,2)))
    free=collect(3:8)
    e=bit_quadratic(precise,C,free,hard)
    @test e.constant > 1e10
    @test physical_value_gradient(precise,C,hard).value == 0.0
    @test bit_energy_value(e,hard[free]) < 1e-18
    for distance in (1e-3,1e-8,1e-12,0.0)
        means=(1-distance).*hard[free]
        full=copy(hard); full[free]=means
        @test isapprox(bit_energy_value(e,means),
            physical_value_gradient(precise,C,full).value;atol=1e-8,rtol=1e-12)
    end
    @test_throws ArgumentError bit_energy_value(e,fill(NaN,6))
    @test_throws DimensionMismatch bit_energy_value(e,zeros(5))
end
