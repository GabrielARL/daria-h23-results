#!/usr/bin/env julia

module RunRebeccaExactProfile

using Dates, FFTW, LinearAlgebra, Profile, Serialization, SHA, Statistics, TOML
include(joinpath(@__DIR__, "..", "rebecca_fast_exact_01", "run_paired_benchmark.jl"))
const P = RunRebeccaFastPairedBenchmark

const ATTEMPT_ID = "DIAG-REBECCA-ANALYTIC-WARMSTART-PROFILE-001"
const RECEIVER_ATTEMPT_ID = "R3-REBECCA-ANALYTIC-WARMSTART-SPEED-002"
const ROOT = P.ROOT
const PROFILE_DELAY = 0.001
const EXTRA_SOURCES = (
    "experiments/rebecca_exact_profile_001/EXPERIMENT_CARD.md",
    "experiments/rebecca_exact_profile_001/run_profile.jl",
)

sha_file(path) = bytes2hex(open(SHA.sha256, path))

function save_toml(path, value)
    open(path, "w") do io
        TOML.print(io, value; sorted=true)
    end
end

function source_files()
    files = collect(P.SOURCES)
    for (directory, _, names) in walkdir(joinpath(ROOT, "src"))
        for name in names
            endswith(name, ".jl") || continue
            push!(files, relpath(joinpath(directory, name), ROOT))
        end
    end
    append!(files, EXTRA_SOURCES)
    sort!(unique(files))
end

function archive_extra_sources(output, sources)
    archived = Set(P.SOURCES)
    for relative in sources
        relative in archived && continue
        source = joinpath(ROOT, relative)
        destination = joinpath(output, "source", "fast", relative)
        mkpath(dirname(destination))
        cp(source, destination)
        sha_file(source) == sha_file(destination) ||
            error("source copy changed: $relative")
    end
end

function validate_outcome(outcome)
    trace = outcome.trace
    trace.attempt_id == RECEIVER_ATTEMPT_ID || error("receiver identity changed")
    trace.inner_solver === :analytic_sp_newton || error("wrong inner solver")
    trace.analytic_warm_sweeps == 1 || error("warm-start schedule changed")
    trace.penalty_beta == 0.0 && trace.temperature == 1.0 &&
        trace.centered_dual === true || error("objective identity changed")
    trace.bp_calls == 0 && trace.minsum_calls == 0 &&
        trace.decoder_derivative_calls == 0 && trace.decoder_audit.bp_calls == 0 ||
        error("forbidden decoder work observed")
    outcome.usable_output && outcome.numerical_valid && outcome.payload !== nothing ||
        error("no usable profiled output: $(outcome.status)")
    outcome.status === :certified_exit && outcome.syndrome == 0 &&
        outcome.known_bits_valid && outcome.crc_valid ||
        error("profiled output failed its hard-word certificate")
    P.validate_trace(:candidate, outcome)
    all(record -> record.bit.warm_coordinate_sweeps == 1, trace.records) ||
        error("a bound omitted its registered warm-start sweep")
    nothing
end

mutable struct PhaseClock
    call_start_ns::UInt64
    initial_ns::UInt64
    finished_ns::UInt64
    before_bit_ns::UInt64
    after_bit_ns::UInt64
    bit_ns::Vector{UInt64}
    post_bit_ns::Vector{UInt64}
end

PhaseClock() = PhaseClock(0, 0, 0, 0, 0, UInt64[], UInt64[])

function phase_observer(clock::PhaseClock)
    function observer(event, data)
        stamp = time_ns()
        if event === :initial
            clock.initial_ns = stamp
        elseif event === :before_bit
            clock.before_bit_ns = stamp
        elseif event === :after_bit
            clock.after_bit_ns = stamp
            clock.before_bit_ns == 0 || push!(clock.bit_ns, stamp-clock.before_bit_ns)
        elseif event === :accepted
            clock.after_bit_ns == 0 || push!(clock.post_bit_ns, stamp-clock.after_bit_ns)
        elseif event === :finished
            clock.finished_ns = stamp
        end
        nothing
    end
end

function snapshot_observer(snapshot::Base.RefValue{Any}, problem_ref::Base.RefValue{Any},
                           post_bit_ref::Base.RefValue{Any})
    function observer(event, outer)
        if event === :initial
            problem_ref[] = (;problem=outer.problem, conditioned=outer.conditioned)
        elseif event === :inner && outer.event === :inner_finished && snapshot[] === nothing
            inner = outer.data
            state = inner.state
            snapshot[] = (;
                graph=state.graph,
                state=deepcopy(state),
                initial_lambda=copy(state.multipliers),
                solution_lambda=copy(inner.lambda),
                base_field=copy(inner.base_field),
                diagonal=copy(inner.diagonal),
                reference=ifelse.(state.means .< 0, -1.0, 1.0),
            )
        elseif event === :after_bit && post_bit_ref[] === nothing && outer.result.accepted
            post_bit_ref[] = (;
                C=copy(outer.C),
                means=copy(outer.state.means),
                energy=outer.energy,
            )
        end
        nothing
    end
end

function save_receiver_output(directory, outcome)
    mkpath(directory)
    trace_path = joinpath(directory, "trace.bin")
    payload_path = joinpath(directory, "payload.bin")
    serialize(trace_path, outcome.trace)
    serialize(payload_path, outcome.payload)
    Dict(
        "status" => String(outcome.status),
        "trace_sha256" => sha_file(trace_path),
        "payload_artifact_sha256" => sha_file(payload_path),
        "payload_sha256" => P.sha_payload(outcome.payload),
        "accepted_outer" => outcome.trace.accepted_outer,
        "solve_seconds" => last(outcome.trace.records).elapsed_s,
    )
end

function phase_summary(clock::PhaseClock, end_ns::UInt64)
    to_seconds(x) = Float64(x)/1e9
    Dict(
        "acquisition_and_setup_seconds" => clock.initial_ns == 0 ? -1.0 :
            to_seconds(clock.initial_ns-clock.call_start_ns),
        "bit_blocks_seconds" => to_seconds(sum(clock.bit_ns; init=UInt64(0))),
        "post_bit_channel_oracle_seconds" =>
            to_seconds(sum(clock.post_bit_ns; init=UInt64(0))),
        "finish_and_payload_seconds" => clock.finished_ns == 0 ? -1.0 :
            to_seconds(end_ns-clock.finished_ns),
        "bit_block_count" => length(clock.bit_ns),
        "post_bit_block_count" => length(clock.post_bit_ns),
    )
end

function stack_functions(data, lidict)
    stripped = Profile.strip_meta(data)
    stacks = Vector{Vector{Base.StackTraces.StackFrame}}()
    current = Base.StackTraces.StackFrame[]
    for ip in stripped
        if iszero(ip)
            isempty(current) || push!(stacks, current)
            current = Base.StackTraces.StackFrame[]
            continue
        end
        for frame in get(lidict, ip, Base.StackTraces.StackFrame[])
            frame.from_c || push!(current, frame)
        end
    end
    isempty(current) || push!(stacks, current)
    stacks
end

function aggregate_profile(data, lidict)
    stacks = stack_functions(data, lidict)
    cumulative = Dict{String,Int}()
    self = Dict{String,Int}()
    location = Dict{String,String}()
    for frames in stacks
        isempty(frames) && continue
        leaf = first(frames)
        leaf_name = String(leaf.func)
        self[leaf_name] = get(self, leaf_name, 0)+1
        location[leaf_name] = "$(leaf.file):$(leaf.line)"
        seen = Set{String}()
        for frame in frames
            name = String(frame.func)
            name in seen && continue
            push!(seen, name)
            cumulative[name] = get(cumulative, name, 0)+1
            get!(location, name, "$(frame.file):$(frame.line)")
        end
    end
    total = length(stacks)
    function top_rows(counts; limit=30)
        pairs_sorted = sort!(collect(counts); by=last, rev=true)
        [Dict(
            "function" => name,
            "samples" => count,
            "share" => total == 0 ? 0.0 : count/total,
            "estimated_seconds" => count*PROFILE_DELAY,
            "location" => get(location, name, "unknown"),
        ) for (name, count) in first(pairs_sorted, min(limit, length(pairs_sorted)))]
    end
    categories = Dict(
        "coordinate_warm_sweep" => ["coordinate_sweep!"],
        "analytic_dual_evaluation" => ["_analytic_dual_value_gradient!"],
        "analytic_hessian_build" => ["update_analytic_dual_hessian!"],
        "pcg_total" => ["pcg_newton_direction!"],
        "hessian_product" => ["dual_hessian_product!"],
        "block_preconditioner" => ["apply_dual_preconditioner!"],
        "channel_step" => ["channel_step"],
        "physical_value_gradient" => ["physical_value_gradient"],
        "bit_quadratic_rebuild" => ["bit_quadratic"],
        "legacy_pattern_oracle" => ["dual_value_gradient!", "centered_dual_value_gradient!"],
        "objective_and_outer_oracle" => ["objective", "state_objective", "state_bound", "belief_diagnostics"],
        "acquisition_and_materialization" => ["_joint_cz_candidate_acquisition", "_joint_cz_materialize_candidate", "_frame_observations"],
    )
    category_rows = Dict{String,Any}()
    for (label, names) in categories
        count = count(frames -> any(frame -> String(frame.func) in names, frames), stacks)
        category_rows[label] = Dict(
            "samples" => count,
            "share" => total == 0 ? 0.0 : count/total,
            "estimated_seconds" => count*PROFILE_DELAY,
        )
    end
    Dict(
        "sample_delay_seconds" => PROFILE_DELAY,
        "samples" => total,
        "estimated_profiled_seconds" => total*PROFILE_DELAY,
        "top_cumulative" => top_rows(cumulative),
        "top_self" => top_rows(self),
        "categories" => category_rows,
    )
end

function measure(label, f; prepare=()->nothing, repetitions::Int=9)
    prepare(); Base.invokelatest(f)
    times = Float64[]
    bytes = Int[]
    gc = Float64[]
    for _ in 1:repetitions
        prepare()
        timed = @timed Base.invokelatest(f)
        push!(times, timed.time)
        push!(bytes, timed.bytes)
        push!(gc, timed.gctime)
    end
    Dict(
        "label" => label,
        "repetitions" => repetitions,
        "minimum_seconds" => minimum(times),
        "median_seconds" => median(times),
        "mean_seconds" => mean(times),
        "maximum_seconds" => maximum(times),
        "minimum_allocated_bytes" => minimum(bytes),
        "median_allocated_bytes" => median(bytes),
        "maximum_allocated_bytes" => maximum(bytes),
        "total_gc_seconds" => sum(gc),
    )
end

function acquire_problem(candidate, frozen)
    RC = getfield(candidate, :RC)
    received = Base.invokelatest(getfield(RC, :_require_finite_waveform),
        Base.invokelatest(getfield(RC, :_complex_waveform), frozen.waveform))
    modem = deepcopy(frozen.modem)
    code = Base.invokelatest(getfield(RC, :_code), modem)
    layouts = Base.invokelatest(getfield(RC, :_frame_layouts), modem, frozen.settings.fs)
    observations = Base.invokelatest(getfield(RC, :_frame_observations), modem, received,
        length(layouts))
    acquisition = Base.invokelatest(getfield(RC, :_joint_cz_candidate_acquisition),
        modem, code, layouts, observations, getfield(RC, :_joint_cz_problem), nothing)
    zero_index = findfirst(p -> iszero(p.cfo), acquisition)
    zero_index === nothing && error("missing zero residual-frequency candidate")
    order = sortperm(acquisition; by=p -> (p.pilot_score, abs(p.cfo), p.cfo))
    retained = [zero_index; filter(!=(zero_index), order)[1:min(length(order)-1,
        modem.residual_cfo_keep_count-1)]]
    reference = acquisition[zero_index].pilot_score
    eligible = filter(i -> Base.invokelatest(getfield(RC,
        :_joint_cz_pilot_screen_passes), acquisition[i].pilot_score, reference, reference),
        retained)
    selected = first(sort(eligible; by=i -> (acquisition[i].pilot_score,
        abs(acquisition[i].cfo), acquisition[i].cfo)))
    Base.invokelatest(getfield(RC, :_joint_cz_release_unretained_spectra!),
        acquisition, [selected])
    Base.invokelatest(getfield(RC, :_joint_cz_materialize_candidate),
        modem, code, layouts, observations, getfield(RC, :_joint_cz_problem),
        acquisition[selected])
end

function coarse_measurements(candidate, frozen, snapshot, problem_info, post_bit)
    CB = getfield(candidate, :CB)
    BC = getfield(CB, :BC)
    physical = getfield(candidate, :BetheCCCPPhysical)
    conditioning = getfield(candidate, :BetheCCCPConditioning)
    graph = snapshot.graph
    lambda = copy(snapshot.initial_lambda)
    workspace = Base.invokelatest(getfield(BC, :DualWorkspace), graph;
        bit_diagonal=snapshot.diagonal)
    cache = Base.invokelatest(getfield(BC, :AnalyticSolverCache), graph, lambda)
    coordinate = cache.coordinate
    gradient = zeros(length(lambda))
    hessian = cache.hessian
    coordinate_sweep = getfield(BC, :coordinate_sweep!)
    reset_coordinate = getfield(BC, :reset_coordinate_workspace!)
    analytic = getfield(BC, :analytic_centered_dual_value_gradient!)
    update_hessian = getfield(BC, :update_analytic_dual_hessian!)
    hessian_product = getfield(BC, :dual_hessian_product!)
    precondition = getfield(BC, :apply_dual_preconditioner!)
    pcg = getfield(BC, :pcg_newton_direction!)

    prepare_coordinate() = begin
        copyto!(lambda, snapshot.initial_lambda)
        Base.invokelatest(reset_coordinate, coordinate, graph, lambda)
    end
    coordinate_call() = Base.invokelatest(coordinate_sweep, lambda,
        snapshot.base_field, graph, snapshot.diagonal, coordinate; deadline=Inf)
    coordinate_metric = measure("coordinate warm sweep", coordinate_call;
        prepare=prepare_coordinate, repetitions=7)

    prepare_coordinate(); coordinate_call()
    analytic_call() = Base.invokelatest(analytic, gradient, lambda,
        snapshot.base_field, graph, workspace, coordinate, snapshot.reference)
    analytic_metric = measure("analytic dual value and gradient", analytic_call;
        repetitions=9)
    analytic_call()

    hessian_call() = Base.invokelatest(update_hessian, hessian, workspace, graph,
        coordinate)
    hessian_metric = measure("analytic Hessian and preconditioner build", hessian_call;
        prepare=analytic_call, repetitions=7)
    hessian_call()

    direction = copy(gradient)
    result = similar(direction)
    hvp_call() = Base.invokelatest(hessian_product, result, direction, graph, hessian;
        shifted=true)
    hvp_metric = measure("one shifted Hessian product", hvp_call; repetitions=15)
    precondition_call() = Base.invokelatest(precondition, result, direction, graph,
        hessian)
    precondition_metric = measure("one block-preconditioner application",
        precondition_call; repetitions=15)

    pcg_vectors = ntuple(_ -> zeros(length(lambda)), 6)
    pcg_call() = Base.invokelatest(pcg, pcg_vectors[1], gradient, graph, hessian,
        pcg_vectors[2], pcg_vectors[3], pcg_vectors[4], pcg_vectors[5]; deadline=Inf)
    pcg_probe = pcg_call()
    pcg_metric = measure("complete PCG vector solve", pcg_call; repetitions=5)
    pcg_metric["iterations"] = pcg_probe.iterations
    pcg_metric["products"] = pcg_probe.products
    pcg_metric["status"] = String(pcg_probe.status)

    conditioned = problem_info.conditioned
    reconstruct = getfield(conditioning, :reconstruct_means)
    x = Base.invokelatest(reconstruct, conditioned, post_bit.means)
    problem = problem_info.problem
    physical_gradient = getfield(physical, :physical_value_gradient)
    channel_step = getfield(physical, :channel_step)
    bit_quadratic = getfield(physical, :bit_quadratic)
    physical_call() = Base.invokelatest(physical_gradient, problem, post_bit.C, x)
    physical_metric = measure("physical value and gradient", physical_call;
        repetitions=7)
    channel_call() = Base.invokelatest(channel_step, problem, post_bit.C, x;
        deadline=Inf)
    channel_metric = measure("complete channel step", channel_call; repetitions=5)
    fixed_x = Base.invokelatest(reconstruct, conditioned,
        zeros(length(conditioned.free_indices)))
    bit_quadratic_call() = Base.invokelatest(bit_quadratic, problem, post_bit.C,
        conditioned.free_indices, fixed_x)
    bit_quadratic_metric = measure("bit-quadratic rebuild", bit_quadratic_call;
        repetitions=5)

    energy = post_bit.energy
    physical_value = means -> Base.invokelatest(getfield(physical, :bit_energy_value),
        energy, means)
    objective_call() = Base.invokelatest(getfield(CB, :objective), snapshot.state,
        energy.q, energy.K; constant=energy.constant, physical_value)
    objective_metric = measure("coupled objective", objective_call; repetitions=9)

    pattern_workspace = Base.invokelatest(getfield(BC, :DualWorkspace), graph;
        bit_diagonal=snapshot.diagonal)
    pattern_gradient = zeros(length(lambda))
    centered_evaluator = Base.invokelatest(getfield(BC, :centered_dual_evaluator),
        graph, snapshot.reference)
    pattern_call() = Base.invokelatest(centered_evaluator, pattern_gradient,
        snapshot.solution_lambda, snapshot.base_field, graph, pattern_workspace)
    pattern_metric = measure("legacy pattern probability oracle", pattern_call;
        repetitions=5)

    function outer_oracle_call()
        bits = hcat(exp.(pattern_workspace.log_plus), exp.(pattern_workspace.log_minus))
        checks = Base.invokelatest(getfield(BC, :pattern_beliefs),
            pattern_workspace.probabilities, graph)
        diagnostics = Base.invokelatest(getfield(BC, :belief_diagnostics), bits, checks,
            graph)
        value = Base.invokelatest(getfield(CB, :state_objective), bits, checks,
            pattern_workspace.means, graph, snapshot.state.beta, energy.q, energy.K,
            energy.constant; physical_value)
        diagonal = snapshot.diagonal
        bound = Base.invokelatest(getfield(CB, :state_bound), bits, checks,
            pattern_workspace.means, snapshot.state, energy.q, energy.K, diagonal,
            energy.constant; physical_value)
        Base.invokelatest(getfield(BC, :outer_acceptance), diagnostics, value, bound,
            bound, value, 1e-7)
    end
    outer_metric = measure("outer objective and acceptance oracle", outer_oracle_call;
        prepare=pattern_call, repetitions=5)

    acquisition_call() = acquire_problem(candidate, frozen)
    acquisition_metric = measure("acquisition and problem materialization",
        acquisition_call; repetitions=3)

    [coordinate_metric, analytic_metric, hessian_metric, hvp_metric,
     precondition_metric, pcg_metric, physical_metric, channel_metric,
     bit_quadratic_metric, objective_metric, pattern_metric, outer_metric,
     acquisition_metric]
end

function main(args=ARGS)
    length(args) == 2 && args[1] == "--out" ||
        error("usage: run_profile.jl --out NEW_OUTPUT_DIRECTORY")
    VERSION == v"1.12.6" && Threads.nthreads() == 1 ||
        error("Julia 1.12.6 and one Julia thread required")
    BLAS.set_num_threads(1)
    FFTW.set_num_threads(1)
    get(ENV, "OMP_NUM_THREADS", "") == "1" || error("OMP_NUM_THREADS=1 required")
    affinity = strip(split(only(filter(line -> startswith(line, "Cpus_allowed_list:"),
        readlines("/proc/self/status"))), ':'; limit=2)[2])
    occursin(r"^\d+$", affinity) || error("diagnostic must be pinned to one logical CPU")
    output = abspath(args[2])
    ispath(output) && error("refusing to replace existing output: $output")
    mkpath(output)
    sources = source_files()
    before_hashes = Dict(name => sha_file(joinpath(ROOT, name)) for name in sources)
    status = "execution_failed"
    failure = ""
    result = Dict{String,Any}()
    started = now(UTC)
    try
        P.archive_sources(output, P.DEFAULT_BASELINE_ROOT)
        archive_extra_sources(output, sources)
        _, candidate = P.load_modules(output)
        frozen = P.load_frozen_case((;
            evidence=abspath(joinpath(P.PACKAGE_ROOT, "evidence", "terminal")),
            baseline=abspath(P.DEFAULT_BASELINE_ROOT), pairs=2, contention=true,
            out=output))
        decoder = Base.invokelatest(getfield, candidate, :decode_rebecca_speed_s2)
        Base.invokelatest(getfield(candidate, :warmup_cccp); penalty_beta=0.0,
            belief_solver=:analytic_sp_newton, belief_inner_limit=80)

        snapshot = Ref{Any}(nothing)
        problem_ref = Ref{Any}(nothing)
        post_bit_ref = Ref{Any}(nothing)
        warm_observer = snapshot_observer(snapshot, problem_ref, post_bit_ref)
        GC.gc(true)
        warm_timed = @timed Base.invokelatest(decoder, frozen.modem, frozen.waveform,
            frozen.settings.nbits, frozen.settings.fc, frozen.settings.fs;
            time_limit=120.0, observer=warm_observer)
        warm_outcome = warm_timed.value
        validate_outcome(warm_outcome)
        warm_row = save_receiver_output(joinpath(output, "warmup"), warm_outcome)
        warm_row["end_to_end_seconds"] = warm_timed.time
        warm_row["allocated_bytes"] = warm_timed.bytes
        warm_row["gc_seconds"] = warm_timed.gctime
        warm_row["compile_seconds"] = warm_timed.compile_time
        snapshot[] === nothing && error("first-bound diagnostic snapshot missing")
        problem_ref[] === nothing && error("problem diagnostic snapshot missing")
        post_bit_ref[] === nothing && error("post-bit diagnostic snapshot missing")

        clock = PhaseClock()
        observer = phase_observer(clock)
        Profile.clear()
        Profile.init(n=10_000_000, delay=PROFILE_DELAY)
        GC.gc(true)
        clock.call_start_ns = time_ns()
        profiled = @timed Profile.@profile Base.invokelatest(decoder, frozen.modem,
            frozen.waveform, frozen.settings.nbits, frozen.settings.fc,
            frozen.settings.fs; time_limit=120.0, observer=observer)
        end_ns = time_ns()
        outcome = profiled.value
        data, lidict = Profile.retrieve()
        validate_outcome(outcome)
        measured_row = save_receiver_output(joinpath(output, "profiled"), outcome)
        measured_row["end_to_end_seconds"] = profiled.time
        measured_row["allocated_bytes"] = profiled.bytes
        measured_row["gc_seconds"] = profiled.gctime
        measured_row["compile_seconds"] = profiled.compile_time
        measured_row["seconds_per_1000_payload_bits"] =
            profiled.time*1000/frozen.settings.nbits
        serialize(joinpath(output, "profiled", "profile.bin"), (data, lidict))
        open(joinpath(output, "profiled", "profile_flat.txt"), "w") do io
            Profile.print(io, data, lidict; format=:flat, sortedby=:count,
                mincount=1, C=false)
        end
        open(joinpath(output, "profiled", "profile_tree.txt"), "w") do io
            Profile.print(io, data, lidict; format=:tree, mincount=5,
                maxdepth=50, C=false)
        end
        profile_summary = aggregate_profile(data, lidict)
        save_toml(joinpath(output, "profiled", "profile_summary.toml"),
            profile_summary)
        phases = phase_summary(clock, end_ns)
        save_toml(joinpath(output, "profiled", "phase_timings.toml"), phases)

        # The transmitted payload is first opened only after the profiled output,
        # trace, raw sample buffer, reports, and phase timings are durable.
        truth = deserialize(frozen.truth_file)
        P.sha_payload(truth) == P.PAYLOAD_SHA256 || error("truth identity changed")
        errors = count(outcome.payload .!= truth)
        errors == 0 || error("profiled receiver returned $errors payload errors")

        coarse = coarse_measurements(candidate, frozen, snapshot[], problem_ref[],
            post_bit_ref[])
        save_toml(joinpath(output, "coarse_measurements.toml"),
            Dict("measurements" => coarse))
        result = Dict(
            "warmup" => warm_row,
            "profiled" => measured_row,
            "payload_errors" => errors,
            "phase_timings" => phases,
            "profile_samples" => profile_summary["samples"],
            "profile_summary_sha256" =>
                sha_file(joinpath(output, "profiled", "profile_summary.toml")),
            "coarse_measurements_sha256" =>
                sha_file(joinpath(output, "coarse_measurements.toml")),
            "diagnostic_only" => true,
            "campaign_launched" => false,
        )
        status = "passed"
    catch err
        failure = sprint(showerror, err, catch_backtrace())
    end
    after_hashes = Dict(name => sha_file(joinpath(ROOT, name)) for name in sources)
    source_unchanged = after_hashes == before_hashes
    source_unchanged || (status = "source_changed")
    manifest = Dict(
        "attempt_id" => ATTEMPT_ID,
        "receiver_attempt_id" => RECEIVER_ATTEMPT_ID,
        "status" => status,
        "failure" => failure,
        "source_unchanged" => source_unchanged,
        "started_utc" => string(started),
        "finished_utc" => string(now(UTC)),
        "julia_version" => string(VERSION),
        "julia_threads" => Threads.nthreads(),
        "blas_threads" => BLAS.get_num_threads(),
        "omp_threads" => get(ENV, "OMP_NUM_THREADS", "unset"),
        "cpu_affinity" => affinity,
        "contention_disclosed" => true,
        "contention_note" => "unrelated Red-curve production worker and other diagnostics may be active",
        "source_hashes" => before_hashes,
        "result" => result,
    )
    save_toml(joinpath(output, "manifest.toml"), manifest)
    completion = Dict(
        "attempt_id" => ATTEMPT_ID,
        "status" => status,
        "failure" => failure,
        "source_unchanged" => source_unchanged,
        "manifest_sha256" => sha_file(joinpath(output, "manifest.toml")),
    )
    save_toml(joinpath(output, "completion.toml"), completion)
    println("exact REBECCA profile: $status; $output")
    isempty(failure) || println(stderr, failure)
    status == "passed" ? 0 : 2
end

end

if abspath(PROGRAM_FILE) == @__FILE__
    exit(RunRebeccaExactProfile.main())
end
