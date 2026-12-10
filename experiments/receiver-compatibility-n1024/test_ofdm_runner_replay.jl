# Sequential integration through the existing benchmark/fixture dispatch.
# Requires the original local recordings; no campaign is launched.
include("benchmark.jl")
include("daria_adapter.jl")
include("rebecca_adapter.jl")
include("iris_adapter.jl")

function replay_main()
    runtime=load_runtime()
    cases=(("daria","speed_s2"),("daria","normalized"),
           ("rebecca","rebecca_fast_full"),("rebecca","rebecca_point_nms2pass"),
           ("iris","iris_bp"))
    for (family,variant) in cases
        options=arguments(["--family",family,"--variant",variant,
            "--repetitions","2","--output",joinpath(@__DIR__,"validation",
                "ofdm_replay_"*family*"_"*variant*".toml")])
        Base.invokelatest(benchmark,options,runtime)
        GC.gc(true)
    end
end

replay_main()
