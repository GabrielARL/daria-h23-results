isdefined(@__MODULE__, :CompatibleIRISKernels) || include("iris_speed_kernels.jl")

module CompatibleIRIS

using SHA
using ..CompatibleIRISKernels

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

Only the native candidate's two channel-kernel calls are replaced. The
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
        Core.eval(runtime, quote
            _iris_speed_kernel!(cache, problem) = get!(cache, problem) do
                _IRIS_SPEED_KERNELS.Kernel(problem, _validate_ofdm_bp_feedback_ici_parameters)
            end
            function _iris_speed_crossfit(cache, problem, initial_responses, soft;
                                          data_weight_cap, parameters)
                _IRIS_SPEED_KERNELS.crossfit!(_iris_speed_kernel!(cache, problem),
                    initial_responses, soft; data_weight_cap, parameters)
            end
            function _iris_speed_metrics(cache, m, code, problems, responses, softs; folds=3)
                kernels = [_iris_speed_kernel!(cache, problem) for problem in problems]
                _IRIS_SPEED_KERNELS.channel_metrics!(zeros(code.n), falses(code.n),
                    m, code, kernels, responses, softs; folds)
            end
        end)
        parsed = Meta.parseall(read(source_path, String))
        original = only(filter(parsed.args) do node
            node isa Expr && node.head == :function && node.args[1] isa Expr &&
                node.args[1].head == :call && node.args[1].args[1] == :_ofdm_bp_feedback_ici_candidate
        end)
        clone = deepcopy(original)
        clone.args[1].args[1] = :_ofdm_bp_feedback_ici_candidate_speed
        substitutions = Dict(:_ofdm_bp_feedback_ici_crossfit => :_iris_speed_crossfit,
            :_ofdm_bp_feedback_ici_channel_metrics => :_iris_speed_metrics)
        changed = Ref(0)
        function rewrite!(node)
            node isa Expr || return
            if node.head == :call && node.args[1] isa Symbol && haskey(substitutions, node.args[1])
                node.args[1] = substitutions[node.args[1]]
                position = length(node.args) >= 2 && node.args[2] isa Expr &&
                    node.args[2].head == :parameters ? 3 : 2
                insert!(node.args, position, :iris_speed_cache)
                changed[] += 1
            end
            foreach(rewrite!, node.args)
        end
        rewrite!(clone.args[2])
        changed[] == 2 || error("IRIS native channel-kernel call structure changed")
        pushfirst!(clone.args[2].args, :(iris_speed_cache = IdDict{Any,Any}()))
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
