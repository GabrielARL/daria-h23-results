# Load the retained physical-basis implementation with its one package-root
# dependency resolved inside this campaign directory.  The transformed source
# differs only in the include target; every numerical statement remains the
# retained implementation and both inputs are part of the frozen source lock.

const _CAMPAIGN_BASIS_SOURCE = normpath(joinpath(
    @__DIR__, "..", "rebecca_physical_basis_gaussian_sp_001",
    "physical_basis_gaussian_sp.jl"))
const _CAMPAIGN_FIXED_PATH_SOURCE = joinpath(@__DIR__, "fixed_path_channel.jl")

function _include_campaign_local_physical_basis!()
    basis_source = read(_CAMPAIGN_BASIS_SOURCE, String)
    retained_include = """include(joinpath(@__DIR__, "..", "..", "..", "vendor", "JunaCore",\n                 "src", "FixedPathChannel.jl"))"""
    local_include = "include($(repr(_CAMPAIGN_FIXED_PATH_SOURCE)))"
    length(findall(retained_include, basis_source)) == 1 || error(
        "retained physical-basis FixedPathChannel include changed")
    patched_source = replace(
        basis_source, retained_include => local_include; count=1)
    Base.include_string(
        @__MODULE__, patched_source,
        joinpath(@__DIR__, "campaign_local_physical_basis_gaussian_sp.jl"))
    isdefined(@__MODULE__, :PhysicalBasisGaussianSP) || error(
        "campaign-local physical-basis module was not defined")
    nothing
end

_include_campaign_local_physical_basis!()

