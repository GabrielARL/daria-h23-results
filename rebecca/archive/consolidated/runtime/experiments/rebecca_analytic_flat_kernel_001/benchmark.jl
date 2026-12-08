using Random
using LinearAlgebra
using Statistics

include(joinpath(@__DIR__,"..","jade_awgn","bethe_cccp.jl"))
Base.include(BetheCCCP,joinpath(@__DIR__,"..","jade_awgn",
                               "bethe_cccp_analytic_flat_kernels.jl"))
include(joinpath(@__DIR__,"synthetic_protocol_graph.jl"))

const B = BetheCCCP

function median_call_seconds(operation,repetitions::Int,samples::Int)
    operation()
    timings = Vector{Float64}(undef,samples)
    for sample in 1:samples
        GC.gc(false)
        start = time_ns()
        for _ in 1:repetitions
            operation()
        end
        timings[sample] = (time_ns()-start)*1e-9/repetitions
    end
    median(timings)
end

function repeat_operation!(operation,repetitions)
    for _ in 1:repetitions
        operation()
    end
    nothing
end

function nested_pcg!(vectors,gradient,graph,hessian)
    B.pcg_newton_direction!(vectors[1],gradient,graph,hessian,vectors[2],
        vectors[3],vectors[4],vectors[5];deadline=Inf)
end

function run_benchmark()
    checks,n = synthetic_protocol_checks()
    graph = B.prepare_bethe_cccp(checks,n)
    validate_synthetic_protocol_graph(graph)
    edge_count = length(graph.edge_bits)

    rng = MersenneTwister(20261125)
    lambda = [0.2+0.01sin(edge) for edge in 1:edge_count]
    base_field = 0.15randn(rng,n)
    bit_diagonal = 0.03 .+ 0.02rand(rng,n)
    workspace = B.DualWorkspace(graph;bit_diagonal)
    coordinate = B.CoordinateWorkspace(graph,lambda)
    gradient = zeros(edge_count)
    value = B._analytic_dual_value_gradient!(gradient,lambda,base_field,graph,
        workspace,coordinate,nothing)
    isfinite(value) || error("nonfinite synthetic analytic value")

    nested = B.AnalyticDualHessianWorkspace(graph)
    flat = B.FlatAnalyticDualHessianWorkspace(graph)
    B.update_analytic_dual_hessian!(nested,workspace,graph,coordinate) ||
        error("nested Hessian build failed")
    B.update_flat_analytic_dual_hessian!(flat,workspace,graph,coordinate) ||
        error("flat Hessian build failed")
    all(flat.structured) || error("synthetic hot-path check became unstructured")
    !any(flat.dense_preconditioner) ||
        error("synthetic hot-path check required dense preconditioning")

    direction = randn(rng,edge_count)
    residual = randn(rng,edge_count)
    nested_product = zeros(edge_count)
    flat_product = zeros(edge_count)
    nested_preconditioned = zeros(edge_count)
    flat_preconditioned = zeros(edge_count)

    nested_update = () -> B.update_analytic_dual_hessian!(
        nested,workspace,graph,coordinate)
    flat_update = () -> B.update_flat_analytic_dual_hessian!(
        flat,workspace,graph,coordinate)
    nested_hvp = () -> B.dual_hessian_product!(
        nested_product,direction,graph,nested;shifted=true)
    flat_hvp = () -> B.dual_hessian_product!(
        flat_product,direction,graph,flat;shifted=true)
    nested_preconditioner = () -> B.apply_dual_preconditioner!(
        nested_preconditioned,residual,graph,nested)
    flat_preconditioner = () -> B.apply_dual_preconditioner!(
        flat_preconditioned,residual,graph,flat)

    nested_hvp()
    flat_hvp()
    nested_preconditioner()
    flat_preconditioner()
    isapprox(flat_product,nested_product;atol=2e-12,rtol=2e-12) ||
        error("Hessian products disagree")
    isapprox(flat_preconditioned,nested_preconditioned;atol=3e-12,rtol=3e-12) ||
        error("preconditioners disagree")

    nested_vectors = [zeros(edge_count) for _ in 1:5]
    flat_pcg = B.FlatNewtonPCGWorkspace(graph)
    nested_pcg = () -> nested_pcg!(nested_vectors,gradient,graph,nested)
    flat_pcg_call = () -> B.flat_pcg_newton_direction!(
        flat_pcg,gradient,graph,flat;deadline=Inf)
    nested_pcg_result = nested_pcg()
    flat_pcg_result = flat_pcg_call()
    nested_pcg_result.status == flat_pcg_result.status ||
        error("PCG statuses disagree")
    nested_pcg_result.iterations == flat_pcg_result.iterations ||
        error("PCG iteration counts disagree")
    isapprox(flat_pcg.direction,nested_vectors[1];atol=2e-10,rtol=2e-10) ||
        error("PCG directions disagree")

    update_nested_seconds = median_call_seconds(nested_update,1,9)
    update_flat_seconds = median_call_seconds(flat_update,1,9)
    hvp_nested_seconds = median_call_seconds(nested_hvp,25,11)
    hvp_flat_seconds = median_call_seconds(flat_hvp,25,11)
    preconditioner_nested_seconds = median_call_seconds(
        nested_preconditioner,25,11)
    preconditioner_flat_seconds = median_call_seconds(flat_preconditioner,25,11)
    pcg_nested_seconds = median_call_seconds(nested_pcg,1,7)
    pcg_flat_seconds = median_call_seconds(flat_pcg_call,1,7)

    # Compile allocation probes before measuring the repeated calls.
    repeat_operation!(nested_hvp,1)
    repeat_operation!(flat_hvp,1)
    repeat_operation!(nested_preconditioner,1)
    repeat_operation!(flat_preconditioner,1)
    repeat_operation!(nested_update,1)
    repeat_operation!(flat_update,1)
    repeat_operation!(nested_pcg,1)
    repeat_operation!(flat_pcg_call,1)
    nested_hvp_bytes = @allocated repeat_operation!(nested_hvp,10)
    flat_hvp_bytes = @allocated repeat_operation!(flat_hvp,10)
    nested_preconditioner_bytes = @allocated repeat_operation!(
        nested_preconditioner,10)
    flat_preconditioner_bytes = @allocated repeat_operation!(
        flat_preconditioner,10)
    nested_update_bytes = @allocated repeat_operation!(nested_update,10)
    flat_update_bytes = @allocated repeat_operation!(flat_update,10)
    nested_pcg_bytes = @allocated repeat_operation!(nested_pcg,10)
    flat_pcg_bytes = @allocated repeat_operation!(flat_pcg_call,10)

    println("attempt_id=R3-REBECCA-ANALYTIC-FLAT-KERNEL-DIAGNOSTIC-001")
    println("julia_version=$(VERSION)")
    println("julia_threads=$(Threads.nthreads())")
    println("bits=$(graph.n)")
    println("checks=$(length(graph.checks))")
    println("edges=$edge_count")
    println("bit_degree_square_sum=$(sum(abs2,graph.degrees))")
    println("check_degree_square_sum=$(sum(abs2,length.(graph.checks)))")
    println("pcg_status=$(flat_pcg_result.status)")
    println("pcg_iterations=$(flat_pcg_result.iterations)")
    println("pcg_products=$(flat_pcg_result.products)")
    println("nested_update_seconds=$update_nested_seconds")
    println("flat_update_seconds=$update_flat_seconds")
    println("update_speedup=$(update_nested_seconds/update_flat_seconds)")
    println("nested_hvp_seconds=$hvp_nested_seconds")
    println("flat_hvp_seconds=$hvp_flat_seconds")
    println("hvp_speedup=$(hvp_nested_seconds/hvp_flat_seconds)")
    println("nested_preconditioner_seconds=$preconditioner_nested_seconds")
    println("flat_preconditioner_seconds=$preconditioner_flat_seconds")
    println("preconditioner_speedup=$(preconditioner_nested_seconds/preconditioner_flat_seconds)")
    println("nested_pcg_seconds=$pcg_nested_seconds")
    println("flat_pcg_seconds=$pcg_flat_seconds")
    println("pcg_speedup=$(pcg_nested_seconds/pcg_flat_seconds)")
    println("nested_hvp_bytes_per_10=$nested_hvp_bytes")
    println("flat_hvp_bytes_per_10=$flat_hvp_bytes")
    println("nested_preconditioner_bytes_per_10=$nested_preconditioner_bytes")
    println("flat_preconditioner_bytes_per_10=$flat_preconditioner_bytes")
    println("nested_update_bytes_per_10=$nested_update_bytes")
    println("flat_update_bytes_per_10=$flat_update_bytes")
    println("nested_pcg_bytes_per_10=$nested_pcg_bytes")
    println("flat_pcg_bytes_per_10=$flat_pcg_bytes")
end

run_benchmark()

