using Pkg
Pkg.activate(@__DIR__)
cd(@__DIR__) do
    Pkg.develop(path=joinpath("vendor", "JadeJcade"))
end
Pkg.instantiate()
