module CompatibleN2048Fixtures
using LinearAlgebra, Random, SHA, Statistics, TOML
const BASE = normpath(joinpath(@__DIR__, "..", "..", "..", "..", "receiver-compatibility-n1024"))
include(joinpath(BASE, "fixtures.jl"))
const Legacy = CompatibleN1024Fixtures
const PAYLOAD_BITS = Dict("p025" => 2744, "p05" => 2432, "p15" => 1208)
const KNOWN_BITS = Dict("p025" => 300, "p05" => 612, "p15" => 1836)
const CONFIG_SHA = Dict("p025" => "4ed84a63c68184d71bc52432477829f230b21200dcaf6d012602f3eab500b7f6",
    "p05" => "c8e56dfab2d8fd0e13456542731c069e27ca4695d79e9f554bc9a50facf7e258",
    "p15" => "55c7f0ae0e532af2b78f12f5465c76f220405ffdcb3b5229151141f1925a4566")
const GRAPH_SHA = "49e4096f9b26e40f9510a9f72c3fa1c988c457f8001c28765cbc6f9f33672997"
sha_file(path) = bytes2hex(open(sha256, path))
load_runtime(; kwargs...) = Base.invokelatest(Legacy.load_runtime; kwargs...)
const receiver_context = Legacy.receiver_context

"""Direct frozen configuration path; never the N1024 Rebecca authenticated fixture."""
function configuration_context(runtime, pilot)
    haskey(PAYLOAD_BITS, pilot) || error("Unknown quarter-rate pilot")
    get!(runtime.contexts, "n2048/r14/" * pilot) do
        replay = runtime.modules.replay
        support, lfm = runtime.paper.support, runtime.paper.lfm
        configuration = "n2048-" * pilot
        path = joinpath(@__DIR__, "configs", configuration * ".toml")
        sha_file(path) == CONFIG_SHA[pilot] || error("Quarter-rate configuration changed")
        settings = Base.invokelatest(support.read_configuration, path)
        Base.invokelatest(replay.check_geometry, settings)
        receivers = Base.invokelatest(replay.build_paper_receivers, settings)
        code = receivers.code
        code.n == 12240 && code.k == 3060 || error("Quarter-rate LDPC geometry differs")
        settings.modem["nc"] == 2048 && settings.modem["np"] == 512 &&
            settings.nbits == PAYLOAD_BITS[pilot] || error("Quarter-rate modem geometry differs")
        graph = Base.invokelatest(replay.paper_graph_evidence, code)
        graph.parity_sha256 == GRAPH_SHA || error("Quarter-rate graph identity differs")
        layouts = Base.invokelatest(runtime.core._frame_layouts, receivers.jade, settings.fs)
        length(layouts) == 3 || error("Quarter-rate frame must have three symbols")
        plan = (; modem=receivers.jade, code, layouts, payload_length=settings.nbits,
            fc=settings.fc, fs=settings.fs)
        lfm_config = settings.config["lfm"]
        geometry = Base.invokelatest(lfm.Geometry; fs=settings.fs, chirp_samples=Int(lfm_config["chirp_samples"]),
            guard_samples=Int(lfm_config["guard_samples"]), bandwidth=Float64(lfm_config["bandwidth_fraction"]))
        pilot_guard = Base.invokelatest(replay.acquisition_guard, receivers.jade, settings, lfm)
        (; configuration, pilot, settings, receivers, code, graph, plan, geometry, pilot_guard)
    end
end

"""All source/configuration/type/graph guards precede the first physical array."""
function validate_all_contexts(runtime)
    jadejcade = Base.invokelatest(getproperty, runtime.modules.replay, :JadeJcade)
    receiver_core = Base.invokelatest(getproperty, jadejcade, :ReceiverCore)
    receiver_core === runtime.core || error("Mixed receiver type universes")
    modulation_type = Base.invokelatest(getproperty, runtime.core, :Modulation)
    for pilot in ("p025", "p05", "p15")
        context = configuration_context(runtime, pilot)
        isa(context.receivers.jade, modulation_type) || error("Foreign modem type")
        fixture = (; runtime, context, case=(; waveform=ComplexF64[], noise_power=0., case_id="geometry-only"))
        rc = receiver_context(fixture)
        count(rc.fixed) == KNOWN_BITS[pilot] || error("Quarter-rate known-bit coordinates differ")
        PAYLOAD_BITS[pilot] + count(rc.fixed) + 16 == 3060 || error("Quarter-rate information partition differs")
    end
    println("R14_INPUT_GEOMETRY_AND_TYPE_GATES_PASSED"); flush(stdout)
    nothing
end
end
