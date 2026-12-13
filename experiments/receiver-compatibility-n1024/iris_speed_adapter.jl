isdefined(@__MODULE__, :CompatibleIRISKernels) || include("iris_speed_kernels.jl")
isdefined(@__MODULE__, :CompatibleIRISGeometry) || include("iris_speed_geometry.jl")

module CompatibleIRIS

using SHA
using ..CompatibleIRISKernels
using ..CompatibleIRISGeometry

export candidate, decode_waveform, install!, load_runtime, verify_sources,
       SOURCE_ROOT, SOURCE_HASHES

const SOURCE_ROOT = joinpath(@__DIR__, "sources", "iris")
const SOURCE_HASHES = (
    "common.jl" => "e19c242157070d88e1b64e841ac718a57f2b2759c40a97271244919780d19ba3",
    "baseline_likelihood.jl" => "920c8ce007e744e4538fbf11af60dfc1724b4af90fedaa5e3ca94c9ee6ad1b0f",
    "ofdm_bp_feedback.jl" => "bf3ea731116c2ceafb382a362ec6aff880876f0eac58085c5552d34004b27707",
    "ofdm_bp_feedback_conformance.jl" => "627378de3428f3ef0a5890a3adb2cc39280a64985db0ab2823be1019832f1622",
    "ofdm_bp_feedback_ici.jl" => "99cb502231d0203406f09c1b7abb10d28a9ee87cb2168afe93080e6c5dd5d51b",
)
const INSTALL_LOCK = ReentrantLock()
const INSTALLED = IdDict{Module,String}()
const RUNTIMES = IdDict{Module,Dict{String,Module}}()

function verify_sources(source_root=SOURCE_ROOT)
    for (name, expected) in SOURCE_HASHES
        path = joinpath(source_root, name)
        isfile(path) || error("materialize the pinned IRIS source cache first: $path")
        bytes2hex(sha256(read(path))) == expected || error("IRIS source digest changed: $path")
    end
    true
end

"""Load the pinned native runtime with the existing runner's LDPC/modulation dependencies.

`core` is the runner's existing ReceiverCore module. No original source file is
modified, and no decoder or waveform state is shared between runtimes.
"""
function load_runtime(core::Module; source_root=SOURCE_ROOT)
    verify_sources(source_root)
    lock(INSTALL_LOCK)
    try
        by_source = get!(() -> Dict{String,Module}(), RUNTIMES, core)
        get!(by_source, realpath(source_root)) do
            runtime = Module(gensym(:CompatibleIRISRuntime))
            Core.eval(runtime, :(using LinearAlgebra, Random, Statistics, SHA, TOML))
            for name in (:LDPC, :Modulations, :FFTW)
                Core.eval(runtime, Expr(:const, Expr(:(=), name, getfield(core, name))))
            end
            Core.eval(runtime, :(using .FFTW))
            for (name, _) in SOURCE_HASHES
                Base.include(runtime, joinpath(source_root, name))
            end
            install!(runtime; source_path=joinpath(source_root, "ofdm_bp_feedback_ici.jl"))
            runtime
        end
    finally
        unlock(INSTALL_LOCK)
    end
end

"""Install an opt-in candidate beside the existing native function.

Only fold construction and the native candidate's channel-kernel calls are replaced. The
controller, persistent BP, stopping, budgets, selection and traces stay in the
hash-checked native AST. The cache belongs to a single decode invocation.
"""
function install!(runtime::Module; source_path=joinpath(SOURCE_ROOT, "ofdm_bp_feedback_ici.jl"))
    lock(INSTALL_LOCK)
    try
        expected = last(SOURCE_HASHES).second
        bytes2hex(sha256(read(source_path))) == expected || error("IRIS candidate source digest changed")
        if haskey(INSTALLED, runtime)
            INSTALLED[runtime] == expected || error("IRIS runtime was installed from another source")
            return runtime
        end
        for name in (:_ofdm_bp_feedback_ici_candidate, :_validate_ofdm_bp_feedback_ici_parameters)
            Base.invokelatest(isdefined, runtime, name) || error("existing runtime lacks $name")
        end
        Core.eval(runtime, :(const _IRIS_SPEED_KERNELS = $CompatibleIRISKernels))
        Core.eval(runtime, :(const _IRIS_SPEED_GEOMETRY = $CompatibleIRISGeometry))
        Core.eval(runtime, quote
            function _iris_speed_crossfit(kernel, initial_responses, soft;
                                          data_weight_cap, parameters)
                _IRIS_SPEED_KERNELS.crossfit!(kernel, initial_responses, soft; data_weight_cap, parameters)
            end
            function _iris_speed_metrics(m, code, kernels, responses, softs; folds=3)
                _IRIS_SPEED_KERNELS.channel_metrics!(zeros(code.n), falses(code.n),
                    m, code, kernels, responses, softs; folds)
            end
        end)
        parsed = Meta.parseall(read(source_path, String))
        function native_function(name)
            only(filter(parsed.args) do node
                node isa Expr && node.head == :function && node.args[1] isa Expr &&
                    node.args[1].head == :call && node.args[1].args[1] == name
            end)
        end
        function contains_call(node, name)
            node isa Expr || return false
            (node.head == :call && first(node.args) == name) ||
                any(child -> contains_call(child, name), node.args)
        end
        problem_clone = deepcopy(native_function(:_ofdm_bp_feedback_ici_problem))
        problem_clone.args[1].args[1] = :_iris_speed_problem
        fold_assignments = Ref(0)
        fold_loops = Ref(0)
        function rewrite_folds(node)
            node isa Expr || return node
            if node.head == :(=) && first(node.args) == :data_fold
                node.args[2] == :(zeros(Int, N)) || error("IRIS native fold allocation changed")
                fold_assignments[] += 1
                return :(data_fold = _IRIS_SPEED_GEOMETRY.data_folds(layout, N))
            elseif node.head == :for && contains_call(node, :_ofdm_bp_feedback_ici_fold)
                fold_loops[] += 1
                return nothing
            end
            Expr(node.head, map(rewrite_folds, node.args)...)
        end
        problem_clone = rewrite_folds(problem_clone)
        fold_assignments[] == fold_loops[] == 1 || error("IRIS native fold construction changed")
        Core.eval(runtime, problem_clone)
        problems_clone = deepcopy(native_function(:_ofdm_bp_feedback_ici_problems))
        problems_clone.args[1].args[1] = :_iris_speed_problems
        problem_calls = Ref(0)
        function rewrite_problem_calls!(node)
            node isa Expr || return
            if node.head == :call && first(node.args) == :_ofdm_bp_feedback_ici_problem
                node.args[1] = :_iris_speed_problem
                problem_calls[] += 1
            end
            foreach(rewrite_problem_calls!, node.args)
        end
        rewrite_problem_calls!(problems_clone.args[2])
        problem_calls[] == 1 || error("IRIS native per-symbol problem construction changed")
        Core.eval(runtime, problems_clone)
        clone = deepcopy(native_function(:_ofdm_bp_feedback_ici_candidate))
        clone.args[1].args[1] = :_ofdm_bp_feedback_ici_candidate_speed
        substitutions = Dict(:_ofdm_bp_feedback_ici_crossfit => :_iris_speed_crossfit,
            :_ofdm_bp_feedback_ici_channel_metrics => :_iris_speed_metrics,
            :_ofdm_bp_feedback_ici_problems => :_iris_speed_problems)
        changed = Ref(0)
        kernel_blocks = Ref(0)
        function rewrite!(node)
            node isa Expr || return
            if node.head == :if && node.args[1] == :(!rounds[1].strict)
                pushfirst!(node.args[2].args, quote
                    iris_speed_kernels = map(problems) do problem
                        _IRIS_SPEED_KERNELS.Kernel(problem, _validate_ofdm_bp_feedback_ici_parameters)
                    end
                end)
                kernel_blocks[] += 1
            end
            if node.head == :call && node.args[1] isa Symbol && haskey(substitutions, node.args[1])
                original_name = node.args[1]
                node.args[1] = substitutions[original_name]
                position = length(node.args) >= 2 && node.args[2] isa Expr &&
                    node.args[2].head == :parameters ? 3 : 2
                if original_name == :_ofdm_bp_feedback_ici_crossfit
                    node.args[position] == :(problems[symbol]) || error("IRIS native crossfit input changed")
                    node.args[position] = :(iris_speed_kernels[symbol])
                elseif original_name == :_ofdm_bp_feedback_ici_channel_metrics
                    node.args[position+2] == :problems || error("IRIS native likelihood input changed")
                    node.args[position+2] = :iris_speed_kernels
                end
                changed[] += 1
            end
            foreach(rewrite!, node.args)
        end
        rewrite!(clone.args[2])
        changed[] == 3 && kernel_blocks[] == 1 || error("IRIS native channel-kernel call structure changed")
        Core.eval(runtime, clone)
        INSTALLED[runtime] = expected
        runtime
    finally
        unlock(INSTALL_LOCK)
    end
end

"""Run the existing candidate; `optimized=false` retains the native baseline."""
function candidate(runtime::Module, m, code, layouts, observations; optimized::Bool=false, kwargs...)
    name = optimized ? :_ofdm_bp_feedback_ici_candidate_speed : :_ofdm_bp_feedback_ici_candidate
    optimized && !Base.invokelatest(isdefined, runtime, name) && install!(runtime)
    Base.invokelatest(Base.invokelatest(getfield, runtime, name), m, code, layouts, observations; kwargs...)
end

"""Existing corrected-waveform runner boundary, including the native OFDM front end.

This matches the persistent arm of the archived IRIS runner. Acquisition has
already corrected the supplied samples, so its native `sync=false` requirement
is retained. Returned candidate fields and all histories are unmodified.
"""
function decode_waveform(runtime::Module, m, waveform; fs, payload_nbits,
                         optimized::Bool=false, parameters=nothing)
    m.sync && error("the paired replay expects corrected samples and sync=false")
    m.receiver_trace = NamedTuple[]
    code = Base.invokelatest(Base.invokelatest(getfield, runtime, :_code), m)
    layouts = Base.invokelatest(Base.invokelatest(getfield, runtime, :_frame_layouts), m, fs)
    observations = Base.invokelatest(Base.invokelatest(getfield, runtime, :_frame_observations), m, waveform, length(layouts))
    parameters === nothing && (parameters = Base.invokelatest(
        Base.invokelatest(getfield, runtime, :_ofdm_bp_feedback_ici_parameters)))
    candidate(runtime, m, code, layouts, observations; payload_nbits, parameters, optimized)
end

end
