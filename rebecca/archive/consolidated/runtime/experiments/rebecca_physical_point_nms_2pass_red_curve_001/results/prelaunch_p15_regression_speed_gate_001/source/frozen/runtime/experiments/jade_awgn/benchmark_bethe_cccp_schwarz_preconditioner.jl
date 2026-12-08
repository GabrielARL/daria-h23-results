#!/usr/bin/env julia

using LinearAlgebra
using Printf
using Statistics

include(joinpath(@__DIR__,"bethe_cccp.jl"))
Base.include(BetheCCCP,joinpath(@__DIR__,"bethe_cccp_schwarz_preconditioner.jl"))
using .BetheCCCP

function synthetic_protocol_graph()
    checks = Vector{Vector{Int}}(undef,7452)
    n = 9492
    # 6,204 degree-five and 1,248 degree-four checks give exactly 36,012
    # edges.  Coprime strides spread shared-bit incidence deterministically.
    for check in eachindex(checks)
        first = mod(4(check-1),n)+1
        variables = [first,mod(first+1582-1,n)+1,
                     mod(first+3161-1,n)+1,mod(first+4741-1,n)+1]
        check <= 6204 && push!(variables,mod(first+7909-1,n)+1)
        checks[check] = variables
    end
    prepare_bethe_cccp(checks,n)
end

function run_pcg(graph,hessian,gradient)
    direction = zeros(length(gradient))
    scratch = [similar(gradient) for _ in 1:4]
    result = BetheCCCP.pcg_newton_direction!(direction,gradient,graph,hessian,
                                             scratch...;deadline=time()+30)
    (;result,direction)
end

function measured_runs(graph,operator,gradient,repetitions)
    samples = Float64[]
    outcomes = NamedTuple[]
    run_pcg(graph,operator,gradient)
    GC.gc(true)
    allocation = @allocated run_pcg(graph,operator,gradient)
    for _ in 1:repetitions
        started = time_ns()
        outcome = run_pcg(graph,operator,gradient)
        push!(samples,(time_ns()-started)/1e6)
        push!(outcomes,outcome)
    end
    (;median_ms=median(samples),minimum_ms=minimum(samples),allocation,
      result=outcomes[end].result,direction=outcomes[end].direction)
end

function benchmark_state(graph,lambda,base,diagonal,label;gradient_scale=1.0)
    dimension = length(graph.edge_bits)
    workspace = BetheCCCP.DualWorkspace(graph;bit_diagonal=diagonal)
    coordinate = BetheCCCP.CoordinateWorkspace(graph,lambda)
    gradient = zeros(dimension)
    analytic_dual_value_gradient!(gradient,lambda,base,graph,workspace,coordinate)
    gradient .*= gradient_scale
    hessian = BetheCCCP.AnalyticDualHessianWorkspace(graph)
    BetheCCCP.update_analytic_dual_hessian!(hessian,workspace,graph,coordinate) ||
        error("analytic Hessian failed")
    schwarz = BetheCCCP.AnalyticAdditiveSchwarzWorkspace(graph,hessian)
    BetheCCCP.update_analytic_additive_schwarz!(schwarz,graph) ||
        error("Schwarz preconditioner failed")

    repetitions = 9
    baseline = measured_runs(graph,hessian,gradient,repetitions)
    candidate = measured_runs(graph,schwarz,gradient,repetitions)
    product = similar(gradient)
    BetheCCCP.dual_hessian_product!(product,candidate.direction,graph,hessian;shifted=true)
    candidate_residual = norm(product+gradient)
    BetheCCCP.dual_hessian_product!(product,baseline.direction,graph,hessian;shifted=true)
    baseline_residual = norm(product+gradient)
    direction_relative_difference = norm(candidate.direction-baseline.direction)/
        max(norm(baseline.direction),eps())

    @printf("scenario=%s\n",label)
    @printf("baseline status=%s products=%d residual=%.9e target=%.9e median_ms=%.6f min_ms=%.6f allocated=%d\n",
            string(baseline.result.status),baseline.result.products,baseline_residual,
            baseline.result.relative_tolerance*norm(gradient),baseline.median_ms,
            baseline.minimum_ms,baseline.allocation)
    @printf("schwarz status=%s products=%d residual=%.9e target=%.9e median_ms=%.6f min_ms=%.6f allocated=%d\n",
            string(candidate.result.status),candidate.result.products,candidate_residual,
            candidate.result.relative_tolerance*norm(gradient),candidate.median_ms,
            candidate.minimum_ms,candidate.allocation)
    @printf("product_ratio=%.6f time_ratio=%.6f direction_relative_difference=%.9e\n",
            baseline.result.products/candidate.result.products,
            baseline.median_ms/candidate.median_ms,direction_relative_difference)
end

function main()
    BLAS.set_num_threads(1)
    graph = synthetic_protocol_graph()
    dimension = length(graph.edge_bits)
    dimension == 36012 || error("synthetic edge count changed")
    lambda = [isodd(edge) ? -(0.4+mod(edge,101)/80) : 0.4+mod(edge,101)/80
              for edge in 1:dimension]
    diagonal = [0.05+0.5mod(bit,17)/16 for bit in 1:graph.n]
    ordinary_base = [0.2sin(bit/19)+0.1cos(bit/31) for bit in 1:graph.n]
    cancellation_base = zeros(graph.n)
    @inbounds for edge in eachindex(lambda)
        cancellation_base[graph.edge_bits[edge]] -= lambda[edge]
    end
    @inbounds for bit in eachindex(cancellation_base)
        cancellation_base[bit] += 0.05sin(bit/23)
    end
    @printf("bits=%d checks=%d edges=%d max_bit_degree=%d max_check_degree=%d\n",
            graph.n,length(graph.checks),dimension,maximum(graph.degrees),
            maximum(length,graph.checks))
    benchmark_state(graph,lambda,ordinary_base,diagonal,"ordinary deterministic fields")
    benchmark_state(graph,lambda,cancellation_base,diagonal,
                    "shared-bit-coupling stress")
    benchmark_state(graph,lambda,cancellation_base,diagonal,
                    "shared-bit stress, late-Newton tolerance";gradient_scale=1e-4)
end

main()
