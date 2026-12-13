using LinearAlgebra, Statistics, SHA, TOML, InteractiveUtils
include("iris_speed_adapter.jl")
using .CompatibleIRISKernels

module IRISNativeKernelReference
using LinearAlgebra, Statistics
const Modulation = NamedTuple
const _Code = NamedTuple
const _Layout = NamedTuple
const _LLR_CLIP = 20.0
include(joinpath(parentmodule(@__MODULE__).CompatibleIRIS.SOURCE_ROOT,
    "ofdm_bp_feedback_ici.jl"))
end
const AllocationNative = IRISNativeKernelReference
include("iris_speed_fixtures.jl")

"""Audit allocated bytes after compilation; do not collect elapsed-time samples."""
function allocation_record(call::F; repetitions=5) where F
    call()
    call()
    GC.gc()
    samples = Vector{Int}(undef, repetitions)
    for index in eachindex(samples)
        samples[index] = @allocated call()
    end
    inferred = Core.Compiler.return_type(call, Tuple{})
    actual = call()
    io = IOBuffer()
    code_warntype(io, call, Tuple{}; debuginfo=:none)
    diagnostic = String(take!(io))
    body_lines = [strip(line) for line in split(diagnostic, '\n')
        if occursin("Body::", line)]
    Dict{String,Any}(
        "warmed_allocated_bytes_samples" => samples,
        "minimum_allocated_bytes" => minimum(samples),
        "median_allocated_bytes" => median(samples),
        "inferred_return_type" => string(inferred),
        "actual_return_type" => string(typeof(actual)),
        "actual_return_isbits" => isbitstype(typeof(actual)),
        "inferred_return_is_concrete" => isconcretetype(inferred),
        "inferred_return_equals_actual_type" => inferred === typeof(actual),
        "code_warntype_body" => body_lines,
        "code_warntype_sha256" => bytes2hex(sha256(diagnostic)))
end

function allocation_native_folds(layout, n)
    data_fold = zeros(Int, n)
    for k in layout.coded_idx
        data_fold[k] = AllocationNative._ofdm_bp_feedback_ici_fold(layout, k)
    end
    data_fold
end

function allocation_metrics_block!(metrics, assigned, m, code, kernel, responses, soft)
    fill!(assigned, false)
    CompatibleIRISKernels.metrics_block!(metrics, assigned, m, code, kernel, responses, soft)
end

function buffer_record(work)
    Dict(string(name) => Dict{String,Any}(
        "type" => string(typeof(getproperty(work, name))),
        "length" => length(getproperty(work, name)),
        "payload_bytes" => sizeof(getproperty(work, name)),
        "summary_bytes" => Base.summarysize(getproperty(work, name)))
        for name in fieldnames(typeof(work)))
end

function audit_fixture(n, likelihood)
    fixture = iris_fixture(; n, width=1, blocks=5, likelihood)
    problem = first(fixture.problems)
    soft = first(fixture.softs)
    kernel = first(fixture.kernels)
    work = CompatibleIRISKernels.fit_workspace!(kernel)
    ids_before = map(name -> objectid(getproperty(work, name)), fieldnames(typeof(work)))
    effective = CompatibleIRISKernels.effective_soft!(work, problem, soft;
        data_weight_cap=.5, held_fold=1, folds=3)
    C = first(first(fixture.responses))

    native_objective() = AllocationNative._ofdm_bp_feedback_ici_objective_gradient(
        problem, C, soft; data_weight_cap=.5, held_fold=1)
    derivative() = CompatibleIRISKernels.objective_gradient!(work.gradient,
        work.curvature, problem, C, effective, 4., .2, Val(true))
    gradient_only() = CompatibleIRISKernels.objective_gradient!(work.trial_gradient,
        work.curvature, problem, C, effective, 4., .2, Val(false))
    loss_only() = CompatibleIRISKernels.objective_gradient!(work.trial_gradient,
        work.curvature, problem, C, effective, 4., .2, Val(false), Val(false))
    expected = native_objective()
    derivative_result = derivative()
    isequal(expected.loss, derivative_result.loss) || error("objective loss differs")
    isequal(expected.terms, derivative_result.terms) || error("objective terms differ")
    isequal(expected.gradient, work.gradient) || error("objective gradient differs")
    isequal(expected.curvature, work.curvature) || error("objective curvature differs")
    isequal(expected.loss, loss_only().loss) || error("final objective loss differs")
    fill!(work.trial_gradient, 17.0-23.0im)
    fill!(work.curvature, -31.0)
    loss_only()
    all(==(17.0-23.0im), work.trial_gradient) || error("loss-only touched gradient")
    all(==(-31.0), work.curvature) || error("loss-only touched curvature")

    metrics = zeros(fixture.code.n)
    assigned = falses(fixture.code.n)
    native_metrics() = AllocationNative._ofdm_bp_feedback_ici_channel_metrics(
        fixture.m, fixture.code, fixture.problems, fixture.responses, fixture.softs)
    optimized_metrics() = CompatibleIRISKernels.channel_metrics!(metrics, assigned,
        fixture.m, fixture.code, fixture.kernels, fixture.responses, fixture.softs)
    isequal(native_metrics(), optimized_metrics()) || error("channel metrics differ")
    block_metrics() = allocation_metrics_block!(metrics, assigned, fixture.m,
        fixture.code, kernel, first(fixture.responses), soft)
    native_folds() = allocation_native_folds(problem.layout, n)
    optimized_folds() = CompatibleIRISGeometry.data_folds(problem.layout, n)
    isequal(native_folds(), optimized_folds()) || error("fold assignment differs")
    effective_call() = CompatibleIRISKernels.effective_soft!(work, problem, soft;
        data_weight_cap=.5, held_fold=1, folds=3)
    workspace_call() = CompatibleIRISKernels.fit_workspace!(kernel)
    native_loss_term_sum() = sum(values(expected.terms))

    measurements = Dict{String,Any}(
        "native_objective_gradient_allocating" => allocation_record(native_objective),
        "objective_gradient_derivative_and_curvature" => allocation_record(derivative),
        "objective_gradient_derivative_only" => allocation_record(gradient_only),
        "objective_gradient_final_loss_only" => allocation_record(loss_only),
        "native_channel_metrics_allocating" => allocation_record(native_metrics),
        "channel_metrics_reusing_output" => allocation_record(optimized_metrics),
        "metrics_block_reusing_output" => allocation_record(block_metrics),
        "native_data_folds" => allocation_record(native_folds),
        "one_pass_data_folds" => allocation_record(optimized_folds),
        "effective_soft_reusing_workspace" => allocation_record(effective_call),
        "fit_workspace_reusing_existing" => allocation_record(workspace_call),
        "native_three_term_tuple_sum" => allocation_record(native_loss_term_sum))
    ids_after = map(name -> objectid(getproperty(work, name)), fieldnames(typeof(work)))
    ids_before == ids_after || error("workspace arrays were replaced during audit")
    workspace_call() === work || error("workspace identity changed")

    incidence = kernel.incidence
    compact_bytes = sizeof(incidence.offsets) + sizeof(incidence.received) + sizeof(incidence.slots)
    int64_bytes = 8(length(incidence.offsets) + length(incidence.received) + length(incidence.slots))
    Dict{String,Any}(
        "fft_n" => n, "likelihood" => string(likelihood), "blocks" => 5,
        "coded_bit_coordinates" => fixture.code.n,
        "active_carriers_per_block" => length(problem.active),
        "objective_and_metric_results_exact" => true,
        "loss_only_derivative_buffers_untouched" => true,
        "workspace_array_identities_reused" => true,
        "workspace_buffers" => buffer_record(work),
        "workspace_summary_bytes" => Base.summarysize(work),
        "incidence" => Dict{String,Any}(
            "offset_type" => string(eltype(incidence.offsets)),
            "received_index_type" => string(eltype(incidence.received)),
            "slot_type" => string(eltype(incidence.slots)),
            "offset_count" => length(incidence.offsets),
            "entry_count" => length(incidence.received),
            "compact_array_payload_bytes" => compact_bytes,
            "all_Int64_array_payload_bytes" => int64_bytes,
            "payload_bytes_saved" => int64_bytes - compact_bytes),
        "measurements" => measurements)
end

function iris_speed_allocation_audit()
    output = get(ENV, "IRIS_SPEED_ALLOCATION_RECEIPT", "")
    isempty(output) && error("set IRIS_SPEED_ALLOCATION_RECEIPT to a fresh receipt path")
    ispath(output) && error("refusing to overwrite allocation receipt: $output")
    Threads.nthreads() == 1 || error("allocation audit requires one Julia thread")
    BLAS.set_num_threads(1)
    CompatibleIRIS.verify_sources()
    tracked_helpers = ("iris_speed_allocation_audit.jl", "iris_speed_fixtures.jl",
        "iris_speed_adapter.jl", "iris_speed_kernels.jl", "iris_speed_geometry.jl")
    helper_hashes = Dict(name => bytes2hex(sha256(read(joinpath(@__DIR__, name))))
        for name in tracked_helpers)
    records = Dict{String,Any}()
    for n in (80, 1024), likelihood in (:legacy, :pilot_variance)
        key = "n$(n)_$(likelihood)"
        records[key] = audit_fixture(n, likelihood)
        println(key, ": allocation and type-inference audit complete")
        flush(stdout)
    end
    for (name, expected) in helper_hashes
        bytes2hex(sha256(read(joinpath(@__DIR__, name)))) == expected ||
            error("helper changed during audit: $name")
    end
    report = Dict{String,Any}(
        "schema_version" => 1,
        "julia_version" => string(VERSION), "cpu" => Sys.CPU_NAME,
        "julia_threads" => Threads.nthreads(), "blas_threads" => BLAS.get_num_threads(),
        "scope" => "deterministic synthetic kernel allocations and inferred return types; no BER or latency measurement",
        "protocol" => "compile and warm every closure twice; GC once before five allocated-byte samples; no elapsed-time collection",
        "allocation_scope" => "Base.@allocated records heap bytes allocated by the warmed call, not stack use or retained memory",
        "workspace_scope" => "ordinary mutable Julia arrays retained and reused; zero per-call allocation does not claim stack allocation",
        "native_final_loss_note" => "native source has no loss-only API and computes effective soft arrays, gradient and curvature for its final loss",
        "sum_note" => "three Float64 loss terms retain native sum(values(terms)); no arithmetic reassociation",
        "source_pin_inventory" => Dict("helpers" => helper_hashes,
            "native" => Dict(CompatibleIRIS.SOURCE_HASHES)),
        "fixtures" => records)
    mkpath(dirname(output))
    ispath(output) && error("refusing to overwrite allocation receipt: $output")
    serialized = sprint(io -> TOML.print(io, report; sorted=true))
    io = Base.Filesystem.open(output,
        Base.Filesystem.JL_O_WRONLY | Base.Filesystem.JL_O_CREAT | Base.Filesystem.JL_O_EXCL, 0o644)
    try
        write(io, serialized)
    finally
        close(io)
    end
    println("IRIS allocation audit receipt: ", output)
end

iris_speed_allocation_audit()
