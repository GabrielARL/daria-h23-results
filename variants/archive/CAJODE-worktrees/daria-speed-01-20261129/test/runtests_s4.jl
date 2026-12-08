using Pkg

const CAJODE_TEST_ROOT = normpath(joinpath(@__DIR__, ".."))
const DEFAULT_JADEJCADE_ROOT = normpath(joinpath(
    CAJODE_TEST_ROOT, "..", "..", "JadeJcade"))
const JADEJCADE_ROOT = normpath(get(
    ENV, "JADEJCADE_ROOT", DEFAULT_JADEJCADE_ROOT))

isfile(joinpath(JADEJCADE_ROOT, "Project.toml")) || error(
    "JadeJcade project not found at $JADEJCADE_ROOT; set JADEJCADE_ROOT")

# CAJODE is a source-only snapshot whose parity module imports JadeJcade.
# Activate that registered dependency before including the candidate source.
Pkg.activate(JADEJCADE_ROOT; io=devnull)

using Random
using Test

include(joinpath(CAJODE_TEST_ROOT, "src", "jade_red12",
    "joint_parity_admm.jl"))

include("projector_equivalence.jl")

