#!/usr/bin/env julia

using FFTW
using LinearAlgebra

BLAS.set_num_threads(1)
FFTW.set_num_threads(1)

const SOURCE = joinpath(@__DIR__, "robust_screen_phase_b.jl")
const PHASE_A_ROOT = "/home/gabiel/Documents/GitHub/JadeJcade-runs/" *
    "r3-pilot-temporal-robust-major-red-h1-001/execution-001/diagnostics/" *
    "screen-endpoint-execution-002/phase-a"

include(SOURCE)
const PhaseB = RobustPilotTemporalScreenPhaseB

function loaded_preflight(phase_a, solver, BitChecks)
    cache = phase_a.cache
    problem = PhaseB.problem_from_cache(cache)
    terminal = PhaseB.dget(cache, "terminal")
    truth_data = PhaseB.dget(cache, "truth")
    b = Float64.(PhaseB.dget(terminal, "b"))
    C = ComplexF64.(PhaseB.dget(terminal, "C"))
    returned = BitVector(PhaseB.dget(terminal, "hard_word"))
    truth = BitVector(PhaseB.dget(truth_data, "word"))
    config = solver.Config(lambda=4.0, beta=0.8,
        expected_variance_weight=1.0, rho=3.0,
        temporal_weight=1.0, delta=PhaseB.DELTA)
    plan = solver.prepare(problem)
    context = solver.pilot_temporal_context(problem, config)
    state = PhaseB.state_for(solver, problem, plan, C, b)
    topology = PhaseB.terminal_topology(
        cache, problem, b, returned, truth)
    roles = String.(PhaseB.dget(PhaseB.dget(cache, "code"),
        "codeword_roles"))
    independent = BitChecks.parity_mismatch_topology(
        problem, b, truth; roles)
    fixture = BitChecks.run_fixture_tests()
    topology.mismatches == independent.mismatch_indices || error(
        "preflight helper mismatch indices differ")
    topology.unsatisfied == independent.unsatisfied_checks || error(
        "preflight helper unsatisfied checks differ")
    independent.syndrome == 8 || error("preflight syndrome changed")
    fixture.passed || error("preflight bit fixture failed")
    size(state.C) == size(C) || error("preflight state channel shape differs")
    length(state.b) == length(b) || error("preflight state bit shape differs")
    length(context.records) == length(problem.locals) - 1 || error(
        "preflight temporal context record count differs")
    PhaseB.verify_frozen_sources_after()
    println("PHASE_B_PREFLIGHT_PASS")
    println("problem_symbols=$(length(problem.locals)) nbits=$(problem.nbits)")
    println("checks=$(length(problem.code.check_vars)) syndrome=$(independent.syndrome)")
    println("mismatches=$(join(topology.mismatches, ','))")
    println("temporal_records=$(length(context.records))")
    println("bit_fixture_passed=$(fixture.passed)")
end

function main()
    PhaseB.verify_runtime()
    phase_a = PhaseB.authenticate_phase_a(PHASE_A_ROOT)
    solver = PhaseB.load_frozen_solver()
    BitChecks = PhaseB.load_bit_checks()
    Base.invokelatest(loaded_preflight, phase_a, solver, BitChecks)
end

main()
