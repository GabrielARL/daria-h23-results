using Test, LinearAlgebra, SparseArrays, Random
include(joinpath(@__DIR__,"bethe_cccp_coupled.jl"))
using .CoupledBetheCCCP
const B = CoupledBetheCCCP.BC

@testset "signed conditioned parity patterns" begin
    g = B.prepare_bethe_cccp([[1,2,3],[3,4]],4;parity_signs=[-1,1])
    @test all(prod(p)==-1 for p in eachcol(g.patterns[1]))
    @test all(prod(p)==1 for p in eachcol(g.patterns[2]))
    @test B.syndrome_weight(Bool[true,false,false,false],g)==0
    @test B.syndrome_weight(falses(4),g)==1
    state=initialize_state(g)
    @test B.belief_diagnostics(state.bit_probabilities,state.check_probabilities,g).residual==0
    @test_throws DimensionMismatch B.prepare_bethe_cccp([[1,2]],2;parity_signs=[1,1])
    @test_throws ArgumentError B.prepare_bethe_cccp([[1,2]],2;parity_signs=[0])
    @test_throws ArgumentError B.prepare_bethe_cccp([[1,2]],2;parity_signs=[true])
end

@testset "stable physical callback and equivalent bound gaps" begin
    g=B.prepare_bethe_cccp([[1,2,3],[3,4,5]],5)
    state=initialize_state(g)
    state.bit_probabilities=[.25 .75;.6 .4;.7 .3;.1 .9;.8 .2]
    state.log_probabilities=log.(state.bit_probabilities)
    state.means=state.bit_probabilities[:,1]-state.bit_probabilities[:,2]
    q=[.1,-.5,.8,.2,-.4]
    K=sparse([0.0 .2 0 0 0;.2 0 -.3 0 0;0 -.3 0 .4 0;0 0 .4 0 -.1;0 0 0 -.1 0])
    constant=3.7
    physical_value=m->constant+dot(q,m)+dot(m,K*m)/2
    @test objective(state,q,K;constant,physical_value) ≈ objective(state,q,K;constant)
    @test upper_bound(state,state.bit_probabilities,state.check_probabilities,q,K;
        constant,physical_value) == objective(state,q,K;constant,physical_value)
    rng=MersenneTwister(87)
    for _ in 1:40
        p=rand(rng,5)
        bits=hcat(p,1 .- p)
        means=2p .- 1
        bound=upper_bound(state,bits,state.check_probabilities,q,K;constant,physical_value)
        old_bound=upper_bound(state,bits,state.check_probabilities,q,K;constant)
        value=CoupledBetheCCCP.state_objective(bits,state.check_probabilities,means,g,
            state.beta,q,K,constant;physical_value)
        @test bound ≈ old_bound atol=3e-14 rtol=3e-14
        @test bound >= value-1e-13
        delta=means-state.means
        d=vec(sum(abs,K;dims=2))
        gap=CoupledBetheCCCP.quadratic_bound_gap(delta,K)
        @test gap >= 0
        @test gap ≈ dot(delta,(Diagonal(d)-K)*delta)/2 atol=1e-15 rtol=1e-14
        @test gap == CoupledBetheCCCP.quadratic_bound_gap(delta,Matrix(K))
    end
    @test_throws ArgumentError objective(state,q,K;physical_value=m->"invalid")
    fresh=initialize_state(g)
    prior=objective(fresh,q,K;constant,physical_value)
    result=step!(fresh,q,K;constant,physical_value)
    @test result.accepted
    @test result.objective <= prior
    @test result.objective == objective(fresh,q,K;constant,physical_value)
end

@testset "high dynamic range residual evaluation avoids cancellation" begin
    g=B.prepare_bethe_cccp([[1,2,3]],3)
    state=initialize_state(g)
    amplitudes=fill(1e8,3)
    residual=[.25,-.125,.0625]
    received=amplitudes+residual
    q=-2 .* amplitudes .* received
    K=spzeros(3,3)
    constant=sum(abs2,received)+sum(abs2,amplitudes)
    physical_value=m->sum(abs2,received-amplitudes.*m)+
        dot(amplitudes.^2,(1 .- m).*(1 .+ m))
    bits=hcat(ones(3),zeros(3))
    checks=[[1.0,0,0,0]]
    means=ones(3)
    expected=sum(abs2,residual)
    stable=CoupledBetheCCCP.state_objective(bits,checks,means,g,state.beta,q,K,constant;
        physical_value)
    expanded=CoupledBetheCCCP.state_objective(bits,checks,means,g,state.beta,q,K,constant)
    @test stable == expected
    @test abs(expanded-expected)>1e-3
    bound=upper_bound(state,bits,checks,q,K;constant,physical_value)
    @test bound ≈ expected+3log(2)+3state.beta/4 atol=1e-14
    @test bound >= stable
    # Underflowed probabilities still have finite logarithms. Identical
    # saturated states must produce exactly zero tangent gap.
    state.bit_probabilities=bits
    state.check_probabilities=checks
    state.means=means
    state.log_probabilities=hcat(zeros(3),fill(-1000.0,3))
    @test CoupledBetheCCCP.stable_bound_gap(bits,means,state,K)==0
    @test objective(state,q,K;constant,physical_value)==expected
    @test upper_bound(state,bits,checks,q,K;constant,physical_value)==expected
    mixed=hcat([1.0,.5,0.0],[0.0,.5,1.0])
    @test isfinite(upper_bound(state,mixed,checks,q,K;constant,physical_value))
end

@testset "stable quadratic bit response" begin
    for f in (-1e6,-100.0,-1.0,-1e-12,0.0,1e-12,1.0,100.0,1e6),
        d in (0.0,1e-12,0.1,1.0,1e3,1e6,1e12)
        r=B.quadratic_bit_response(f,d)
        @test isfinite(r.z) && isfinite(r.mean)
        @test -1 <= r.mean <= 1
        @test r.mean == tanh(r.z)
        @test isapprox(r.z+d*r.mean,f;atol=2e-9,rtol=2e-12)
        d==0 && @test r.z == f
    end
    for (f,d) in ((NaN,1.0),(Inf,1.0),(1.0,Inf),(1.0,-1.0))
        @test_throws ArgumentError B.quadratic_bit_response(f,d)
    end
    for d in (1e12,1e100,1e300)
        r=B.quadratic_bit_response(d,d)
        @test r.z > log(d)/3
        @test isapprox(r.z,d*(2exp(-2r.z)/(1+exp(-2r.z)));rtol=2e-12)
    end
end

@testset "quadratic dual gradient and Hessian" begin
    g=B.prepare_bethe_cccp([[1,2,3],[3,4,5]],5;parity_signs=[-1,1])
    lambda=[.12,-.39,.09,.35,.08,-.16]
    field=[-.6,.8,.4,-.2,.7]
    d=[0.0,.1,.7,3.0,20.0]
    result=B.dual_value_gradient(lambda,field,g;bit_diagonal=d)
    epsilon=1e-5
    for e in eachindex(lambda)
        plus=copy(lambda);plus[e]+=epsilon
        minus=copy(lambda);minus[e]-=epsilon
        fd=(B.dual_value_gradient(plus,field,g;bit_diagonal=d).value-
            B.dual_value_gradient(minus,field,g;bit_diagonal=d).value)/(2epsilon)
        @test isapprox(fd,result.gradient[e];atol=3e-9,rtol=3e-7)
    end
    direction=[.3,-.5,.7,.2,-.4,.1]
    h=B.dual_hessian_product(lambda,field,direction,g;bit_diagonal=d)
    fd=(B.dual_value_gradient(lambda+epsilon*direction,field,g;bit_diagonal=d).gradient-
        B.dual_value_gradient(lambda-epsilon*direction,field,g;bit_diagonal=d).gradient)/(2epsilon)
    @test h ≈ fd atol=3e-9 rtol=3e-7
    @test dot(direction,h)>0
    @test_throws DimensionMismatch B.DualWorkspace(g;bit_diagonal=zeros(4))
    @test_throws ArgumentError B.DualWorkspace(g;bit_diagonal=[0,0,0,0,-1])
end

@testset "coupled convex upper bound" begin
    g=B.prepare_bethe_cccp([[1,2,3],[3,4,5]],5)
    state=initialize_state(g)
    q=[.1,-.5,.8,.2,-.4]
    K=sparse([0.0 .2 0 0 0;.2 0 -.3 0 0;0 -.3 0 .4 0;0 0 .4 0 -.1;0 0 0 -.1 0])
    state.bit_probabilities=[.25 .75;.6 .4;.7 .3;.1 .9;.8 .2]
    state.log_probabilities=log.(state.bit_probabilities)
    state.means=state.bit_probabilities[:,1]-state.bit_probabilities[:,2]
    @test upper_bound(state,state.bit_probabilities,state.check_probabilities,q,K) ≈ objective(state,q,K)
    rng=MersenneTwister(27)
    for _ in 1:50
        p=rand(rng,5)
        bits=hcat(p,1 .- p)
        means=2p .- 1
        value=CoupledBetheCCCP.state_objective(bits,state.check_probabilities,means,g,state.beta,q,K,0.0)
        @test upper_bound(state,bits,state.check_probabilities,q,K) >= value-1e-12
    end
    d=vec(sum(abs,K;dims=2))
    @test eigmin(Symmetric(Matrix(Diagonal(d)-K))) >= -1e-12
end

@testset "zero coupling reproduces AWGN outer updates" begin
    g=B.prepare_bethe_cccp([[1,2,3],[3,4,5]],5)
    llr=[.6,-.4,.7,.3,-.5]
    for beta in (0.0,0.8)
        reference=B.decode_bethe_cccp(llr,g;inner_solver=:newton_cg,
            penalty_beta=beta,acceptance_mode=:feasible_decrease,max_outer=5,
            max_inner=80,stop_on_valid=false,store_states=true)
        state=initialize_state(g;beta)
        K=spzeros(5,5)
        for index in 1:reference.accepted_outer
            result=step!(state,-llr/2,K)
            @test result.accepted
            old=reference.states[index+1]
            @test state.means == old.means
            @test state.bit_probabilities == old.bit_probabilities
            @test state.check_probabilities == old.check_probabilities
            @test state.multipliers == old.multipliers
            @test result.objective == reference.trace[index+1].objective
            @test result.inner_iterations == reference.trace[index+1].inner_iterations
            @test result.hessian_products == reference.trace[index+1].hessian_products
        end
        @test reference.accepted_outer==5
    end
end

@testset "analytic sum-product Newton preserves the coupled CCCP step" begin
    g=B.prepare_bethe_cccp([[1,2,3],[3,4,5]],5;parity_signs=[-1,1])
    q=[.1,-.5,.8,.2,-.4]
    coupled=sparse([0.0 .2 0 0 0;.2 0 -.3 0 0;0 -.3 0 .4 0;
                    0 0 .4 0 -.1;0 0 0 -.1 0])
    for K in (spzeros(5,5),coupled)
        retained=initialize_state(g;beta=0.0)
        analytic=deepcopy(retained)
        old=step!(retained,q,K;centered_dual=true,inner_solver=:newton_cg)
        fast=step!(analytic,q,K;centered_dual=true,
                   inner_solver=:analytic_sp_newton)
        @test old.accepted && fast.accepted
        @test old.inner_iterations == fast.inner_iterations
        @test old.cg_iterations == fast.cg_iterations
        @test isapprox(analytic.means,retained.means;atol=2e-13,rtol=2e-13)
        @test isapprox(fast.objective,old.objective;atol=2e-13,rtol=2e-13)
        @test fast.pattern_evaluations == 1
        @test fast.analytic_evaluations > 0
        @test fast.coordinate_sweeps == fast.coordinate_root_iterations ==
            fast.coordinate_check_messages == 0
        @test fast.bp_calls == fast.minsum_calls == 0
    end
end

@testset "one coordinate warm sweep preserves the coupled CCCP step" begin
    g=B.prepare_bethe_cccp([[1,2,3],[3,4,5]],5;parity_signs=[-1,1])
    q=[.1,-.5,.8,.2,-.4]
    K=sparse([0.0 .2 0 0 0;.2 0 -.3 0 0;0 -.3 0 .4 0;
              0 0 .4 0 -.1;0 0 0 -.1 0])
    plain=initialize_state(g;beta=0.0)
    warm=deepcopy(plain)
    plain_result=step!(plain,q,K;centered_dual=true,
        inner_solver=:analytic_sp_newton)
    warm_result=step!(warm,q,K;centered_dual=true,
        inner_solver=:analytic_sp_newton,analytic_warm_sweeps=1)
    @test plain_result.accepted && warm_result.accepted
    @test warm_result.warm_coordinate_sweeps == 1
    @test warm_result.warm_coordinate_check_messages == length(g.edge_bits)
    # Both solves stop at the production 1e-7 KKT tolerance; different
    # starting points can therefore leave sub-nanounit primal differences.
    @test isapprox(warm.means,plain.means;atol=2e-9,rtol=2e-9)
    @test isapprox(warm_result.objective,plain_result.objective;
                   atol=2e-9,rtol=2e-12)
    @test warm_result.residual <= 1e-7
    @test_throws ArgumentError step!(initialize_state(g),q,K;
        analytic_warm_sweeps=1)
end

@testset "safeguarded Anderson preserves the exact coupled CCCP step" begin
    g=B.prepare_bethe_cccp([[1,2,3],[3,4,5]],5;parity_signs=[-1,1])
    q=[.1,-.5,.8,.2,-.4]
    K=sparse([0.0 .2 0 0 0;.2 0 -.3 0 0;0 -.3 0 .4 0;
              0 0 .4 0 -.1;0 0 0 -.1 0])
    plain=initialize_state(g;beta=0.0)
    accelerated=deepcopy(plain)
    plain_result=step!(plain,q,K;centered_dual=true,
        inner_solver=:analytic_sp_newton)
    cache=B.AndersonKKTWorkspace(accelerated.graph,accelerated.multipliers)
    aa_result=step!(accelerated,q,K;centered_dual=true,
        inner_solver=:anderson_kkt,anderson_cache=cache,max_inner=80)
    @test plain_result.accepted && aa_result.accepted
    @test aa_result.inner_solver == :anderson_kkt
    @test aa_result.kkt_maps > 0
    @test aa_result.residual <= 1e-7
    @test aa_result.product_check_messages > 0
    @test aa_result.direct_check_fallbacks == 0
    @test isapprox(accelerated.means,plain.means;atol=2e-7,rtol=2e-7)
    @test isapprox(aa_result.objective,plain_result.objective;
                   atol=2e-7,rtol=2e-9)
end

@testset "fast-moment L-BFGS preserves the exact coupled CCCP step" begin
    g=B.prepare_bethe_cccp([[1,2,3],[3,4,5]],5;parity_signs=[-1,1])
    q=[.1,-.5,.8,.2,-.4]
    K=sparse([0.0 .2 0 0 0;.2 0 -.3 0 0;0 -.3 0 .4 0;
              0 0 .4 0 -.1;0 0 0 -.1 0])
    plain=initialize_state(g;beta=0.0)
    accelerated=deepcopy(plain)
    plain_result=step!(plain,q,K;centered_dual=true,
        inner_solver=:analytic_sp_newton)
    cache=B.FastLBFGSWorkspace(accelerated.graph,accelerated.multipliers)
    fast_result=step!(accelerated,q,K;centered_dual=true,
        inner_solver=:fast_lbfgs,fast_lbfgs_cache=cache,
        analytic_warm_sweeps=1,max_inner=80)
    @test plain_result.accepted && fast_result.accepted
    @test fast_result.inner_solver==:fast_lbfgs
    @test fast_result.warm_coordinate_sweeps==1
    @test fast_result.residual<=1e-7
    @test fast_result.lbfgs_stored_pairs>0
    @test isapprox(accelerated.means,plain.means;atol=2e-7,rtol=2e-7)
    @test isapprox(fast_result.objective,plain_result.objective;
                   atol=2e-7,rtol=2e-9)
end

@testset "coupled descent and rollback" begin
    g=B.prepare_bethe_cccp([[1,2,3],[3,4,5]],5;parity_signs=[-1,1])
    q=[.1,-.5,.8,.2,-.4]
    K=sparse([0.0 .2 0 0 0;.2 0 -.3 0 0;0 -.3 0 .4 0;0 0 .4 0 -.1;0 0 0 -.1 0])
    state=initialize_state(g)
    for _ in 1:6
        before=objective(state,q,K;constant=3.0)
        result=step!(state,q,K;constant=3.0)
        @test result.accepted
        @test result.residual <= 1e-7
        @test objective(state,q,K;constant=3.0) <= before+1e-10
        @test result.objective <= result.upper_bound+1e-10
        @test result.upper_bound <= result.prior_upper_bound+1e-10
        @test result.bp_calls==0 && result.minsum_calls==0
    end
    for kwargs in ((;deadline=time()-1),(;max_inner=0))
        state=initialize_state(g)
        before=deepcopy(state)
        result=step!(state,q,K;kwargs...)
        @test !result.accepted
        for name in fieldnames(typeof(state))
            name==:graph && continue
            @test getfield(state,name)==getfield(before,name)
        end
    end
    @test_throws DimensionMismatch step!(state,q[1:4],K)
    @test_throws ArgumentError step!(state,q,Matrix(K)+I)
    nonsymmetric=Matrix(K);nonsymmetric[1,2]+=1
    @test_throws ArgumentError step!(state,q,nonsymmetric)
    @test_throws ArgumentError step!(state,q,K;max_inner=81)
    @test_throws ArgumentError step!(state,q,K;deadline=NaN)
    @test_throws ArgumentError step!(state,q,K;gradient_tol=NaN)
    @test_throws ArgumentError step!(state,q,K;constant=Inf)
end
