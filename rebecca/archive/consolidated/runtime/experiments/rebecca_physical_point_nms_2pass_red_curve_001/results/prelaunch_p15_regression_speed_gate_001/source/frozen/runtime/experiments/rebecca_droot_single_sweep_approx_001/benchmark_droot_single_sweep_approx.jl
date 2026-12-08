#!/usr/bin/env julia

using Printf
using SparseArrays
using Statistics

include("droot_single_sweep_approx.jl")
include("synthetic_protocol_graph.jl")
using .DRootSingleSweepApprox
const BC = DRootSingleSweepApprox.BC

function protocol_physical_energy(n)
    q = [0.11sin(i/37)+0.07cos(i/53) for i in 1:n]
    rows = Int[]
    columns = Int[]
    values = Float64[]
    sizehint!(rows,4n)
    sizehint!(columns,4n)
    sizehint!(values,4n)
    for i in 1:n
        for (offset,weight) in ((1,0.025),(17,-0.014))
            j = mod1(i+offset,n)
            push!(rows,i); push!(columns,j); push!(values,weight)
            push!(rows,j); push!(columns,i); push!(values,weight)
        end
    end
    K = sparse(rows,columns,values,n,n)
    dropzeros!(K)
    q,K
end

function measure_ns!(operation,repetitions)
    samples = Vector{Float64}(undef,repetitions)
    for repetition in 1:repetitions
        started = time_ns()
        operation()
        samples[repetition] = time_ns()-started
    end
    median(samples),minimum(samples),maximum(samples)
end

function main()
    checks,n = droot_synthetic_protocol_checks()
    signs = [isodd(c) ? Int8(1) : Int8(-1) for c in eachindex(checks)]
    graph = BC.prepare_bethe_cccp(checks,n;parity_signs=signs)
    validate_droot_synthetic_protocol_graph(graph)
    q,K = protocol_physical_energy(n)

    sweep_state = initialize_droot_state(graph)
    prepare_droot_field!(sweep_state,q,K)
    droot_coordinate_sweep!(sweep_state)
    GC.gc(true)
    sweep_ns = measure_ns!(() -> droot_coordinate_sweep!(sweep_state),21)
    sweep_allocated = @allocated droot_coordinate_sweep!(sweep_state)

    outer_state = initialize_droot_state(graph)
    for _ in 1:3
        droot_outer_update!(outer_state,q,K)
    end
    GC.gc(true)
    outer_ns = measure_ns!(() -> droot_outer_update!(outer_state,q,K),21)
    outer_allocated = @allocated droot_outer_update!(outer_state,q,K)
    residual = tangent_consistency_residual!(outer_state)

    @printf("attempt_id=%s\n",ATTEMPT_ID)
    @printf("bits=%d checks=%d edges=%d\n",graph.n,length(graph.checks),
        length(graph.edge_bits))
    @printf("sweep_median_ms=%.6f sweep_min_ms=%.6f sweep_max_ms=%.6f sweep_allocated_bytes=%d\n",
        sweep_ns[1]/1e6,sweep_ns[2]/1e6,sweep_ns[3]/1e6,sweep_allocated)
    @printf("outer_median_ms=%.6f outer_min_ms=%.6f outer_max_ms=%.6f outer_allocated_bytes=%d\n",
        outer_ns[1]/1e6,outer_ns[2]/1e6,outer_ns[3]/1e6,outer_allocated)
    @printf("completed_outer_updates=%d multiplier_initializations=%d multiplier_resets=%d\n",
        outer_state.completed_sweeps,outer_state.multiplier_initializations,
        outer_state.multiplier_resets)
    @printf("diagnostic_tangent_residual=%.12g\n",residual)
end

main()

