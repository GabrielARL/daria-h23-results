#!/usr/bin/env julia
# Registered runner for R3-PARITY-ADMM-ROBUST-001: RED-001's joint C,b,z
# objective with the quadratic data fit replaced by a pseudo-Huber fit of each
# observation's expected residual energy (half-quadratic form).  The only
# admissible invocations (see the card) are, from the worktree root
# /home/gabiel/Documents/GitHub/JadeJcade-worktrees/r3-robust-fit-20261016:
#
#   OMP_NUM_THREADS=1 JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 \
#     SONIQUE_ROOT=/home/gabiel/Documents/GitHub/BP/sonique-worktrees/jcade-paper-590347-20261004 \
#     /home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia --startup-file=no \
#     --project=/tmp/jade-r3-parity-admm-robust-001-env \
#     experiments/current_routemap/run_joint_cbz_robust_001.jl ranking
#
# and the same command with `anchor`.  The frozen measured case, the archived
# words and the JADE control come from the RED-001 runner's library functions;
# its guarded entry points are never called.  Every call into code loaded at
# run time (the Sonique front end) goes through Base.invokelatest.

module ROBUST001Runner

using LinearAlgebra, Printf, Serialization, Statistics, TOML, SHA, Dates, Random
import FFTW

const HERE = @__DIR__
include(joinpath(HERE, "run_joint_cbz_red_001.jl"))
include(joinpath(HERE, "crc_parity_constraints.jl"))
include(joinpath(HERE, "joint_cbz_robust_admm.jl"))
const R = R3ParityADMMRed001Runner
const CRC = CRCParityConstraints
const JR = JointCBZRobustADMM
import JadeJcade
const CORE = JadeJcade.ReceiverCore

const ATTEMPT_ID = "R3-PARITY-ADMM-ROBUST-001"
const WORKTREE = "/home/gabiel/Documents/GitHub/JadeJcade-worktrees/r3-robust-fit-20261016"
const RESULT_ROOT = "/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-robust-001"
const ENVIRONMENT = "/tmp/jade-r3-parity-admm-robust-001-env"
const EXPECTED_HEAD = "57599f73ead8fa6d968ca1525d2866eb3fca5eea"
const CARD = joinpath(HERE, "R3-PARITY-ADMM-ROBUST-001.md")
const CARD_PROTOCOL_MARKER = "## Frozen execution identities"
# SHA-256 of the card text that precedes CARD_PROTOCOL_MARKER.
const CARD_PROTOCOL_SHA256 = "9feb22ed11812a15689cfabe26a7bbd60d7645c49eeb2f500667704177511484"
const RED001_CORE_SHA256 = "23115d0aef0ddb73a231e8428906f14c754e5790d04d1c1efcbd884b16d5ab84"
const RED001_RUNNER_SHA256 = "144dff1c7bd2ad4734b114e798a04a013f07e6e8ecaab8f110b539c0f4b23e3d"
const FBDF979_PARITY_SHA256 = "37e98816939f4d9724c9795c04bc148cc4fc17b343645fa9aa3e70c75f299d02"
const CRC_HELPER_SHA256 = "840121a2baf9b9dcab6eefe109802d79c13f753ad67a06fc7e8639ecbb33e0a9"
const FROZEN_FILES = [
    "joint_cbz_robust_admm.jl" => joinpath(HERE, "joint_cbz_robust_admm.jl"),
    "test_joint_cbz_robust_admm.jl" => joinpath(HERE, "test_joint_cbz_robust_admm.jl"),
    "test_run_joint_cbz_robust_001.jl" => joinpath(HERE, "test_run_joint_cbz_robust_001.jl"),
    "dryrun_joint_cbz_robust_001.jl" => joinpath(HERE, "dryrun_joint_cbz_robust_001.jl"),
    "run_joint_cbz_robust_001.jl" => joinpath(HERE, "run_joint_cbz_robust_001.jl"),
    "crc_parity_constraints.jl" => joinpath(HERE, "crc_parity_constraints.jl"),
    "joint_cbz_coordinate_admm.jl" => joinpath(HERE, "joint_cbz_coordinate_admm.jl"),
    "run_joint_cbz_red_001.jl" => joinpath(HERE, "run_joint_cbz_red_001.jl"),
    "jade_red12/joint_parity_admm.jl" =>
        joinpath(HERE, "..", "jade_red12", "joint_parity_admm.jl"),
    "environment/Project.toml" => joinpath(ENVIRONMENT, "Project.toml"),
    "environment/Manifest.toml" => joinpath(ENVIRONMENT, "Manifest.toml")]

# The pseudo-Huber scale on the standardized residual magnitude sqrt(E_k): the
# scale at which the registered loss has 95 % asymptotic efficiency, relative to
# least squares, for a complex location (regression) parameter when the residual
# is circular complex Gaussian with E|r|^2 = sigma_s^2, i.e. E_k ~ Exp(1), which
# is RED-001's likelihood.  The efficiency is ((E[w]+E[psi'])/2)^2 / E[psi^2]
# (card, "fixed objective"); its root, rounded to three decimals, is 0.926.  It
# is computed from the model alone (test_run_joint_cbz_robust_001.jl recomputes
# it); no data enters it.  No other scale is run.
const DELTA = 0.926
const TARGET_EFFICIENCY = 0.95
# Harness files may change only for the one pre-measured-work re-execution that
# the card's exception rule permits; every other frozen file is numerical.
const HARNESS_FILES = ("run_joint_cbz_robust_001.jl", "dryrun_joint_cbz_robust_001.jl",
    "test_run_joint_cbz_robust_001.jl")
const PAYLOAD_BITS = 1774
const FRAMED_OFFSET = 760
const MESSAGE_FIRST = 761
const MESSAGE_LAST = 2550
const NEIGHBOUR_COUNT = MESSAGE_LAST - MESSAGE_FIRST + 1
const SEARCH_M = 400
const SEARCH_K = 50
const TARGETED_BIT = 2264
const TARGETED_K = 10
const MAX_UPDATES = 200
const BIT_KKT_TOLERANCE = 1e-8
const BIT_MAX_SWEEPS = 50
const CHANNEL_KKT_TOLERANCE = 1e-10
const PROFILE_TOLERANCE = 1e-10
const PROFILE_MAX_ITERATIONS = 1000
const REPLICA_TOLERANCE = 1e-10
const REGISTERED_TRUTH_LOSS = 2352.3072162897183
const REGISTERED_WRONG_LOSS = 2351.323383140717
const WEIGHT_TABLE_ROWS = 40

"""RED-001's frozen coefficients, in the robust solver's type, with the registered scale."""
const CONFIG = JR.RobustConfig(JR.JC.Config(
    expected_variance_weight=R.CONFIG.expected_variance_weight,
    channel_anchor_weight=R.CONFIG.channel_anchor_weight,
    channel_smoothness_weight=R.CONFIG.channel_smoothness_weight,
    beta=R.CONFIG.beta, rho=R.CONFIG.rho), DELTA)
const QUADRATIC_CONFIG = JR.RobustConfig(CONFIG.jc, Inf)

config_matches() = all(getfield(CONFIG.jc, name) === getfield(R.CONFIG, name)
                       for name in fieldnames(typeof(R.CONFIG))) && CONFIG.delta == DELTA

sha_file(path) = bytes2hex(open(sha256, path))
utc() = string(Dates.now(Dates.UTC))

# ---------------------------------------------------------------- utilities

"""Coded bit -> (OFDM symbol, FFT bin, component 1=I/2=Q)."""
function bit_map(problem)
    symbol = zeros(Int, problem.nbits)
    bin = zeros(Int, problem.nbits)
    component = zeros(Int, problem.nbits)
    for (s, lp) in enumerate(problem.locals)
        for (tone, k) in enumerate(lp.data_idx), comp in 1:2
            bit = lp.bit_indices[comp, tone]
            bit == 0 && continue
            symbol[bit] == 0 || error("duplicate coded-bit mapping for bit $bit")
            symbol[bit] = s
            bin[bit] = k
            component[bit] = comp
        end
    end
    all(>(0), symbol) || error("incomplete coded-bit mapping")
    (; symbol, bin, component, active=[Set(lp.active) for lp in problem.locals])
end

symbols_for(problem, word) = [CORE._joint_cz_symbols(lp, 1.0 .- 2.0 .* Float64.(word))
                              for lp in problem.locals]

"""Standardized residual energies of a hard word at channel C, by observation row."""
function energy_rows(problem, C, word)
    JR.observation_energies!(zeros(JR.rows_count(problem)), problem, C,
        1.0 .- 2.0 .* Float64.(word), CONFIG.jc.expected_variance_weight)
end

row_of(problem, s, k) = JR.JC._row_index(size(problem.y, 1), s, k)

"""Total robust fit (sum of 2 phi over active observations) and the quadratic fit, from energies."""
function fit_totals(problem, E, delta)
    robust = 0.0
    quadratic = 0.0
    for (s, lp) in enumerate(problem.locals), k in lp.active
        value = E[row_of(problem, s, k)]
        robust += JR.huber_fit(value, delta)
        quadratic += value
    end
    (; robust, quadratic)
end

"""
Exact change of the robust and quadratic fits at channel C when the coded bits
in `flips` are flipped relative to the base hard word with symbols X and
energies E.  Only observations whose prediction uses a changed symbol are
recomputed; the three-slot banded response of the registered case is required.
"""
function fit_delta(problem, layout, C, X, E, flips, delta)
    size(C, 1) == 3 || error("fit_delta assumes three response slots")
    changed = Dict{Tuple{Int,Int},ComplexF64}()
    for bit in flips
        problem.fixed[bit] && error("flip of fixed coordinate $bit")
        key = (layout.symbol[bit], layout.bin[bit])
        value = get(changed, key, X[key[1]][key[2]])
        changed[key] = layout.component[bit] == 1 ?
            complex(-real(value), imag(value)) : complex(real(value), -imag(value))
    end
    observations = Set{Tuple{Int,Int}}()
    for (s, k0) in keys(changed), k in (k0 - 1, k0, k0 + 1)
        k in layout.active[s] || continue
        problem.locals[s].neighbor_idx[k0 - k + 2, k] == k0 || continue
        push!(observations, (s, k))
    end
    robust = 0.0
    quadratic = 0.0
    w_ev = CONFIG.jc.expected_variance_weight
    for (s, k) in observations
        # The same arithmetic, in the same order, as JR.observation_energies!, so that
        # the change equals full evaluation including the ~2^-52 variance residue.
        lp = problem.locals[s]
        scale = 1.0 / problem.variances[s]
        prediction = zero(ComplexF64)
        variance_term = 0.0
        for d in axes(C, 1)
            nb = lp.neighbor_idx[d, k]
            nb == 0 && continue
            symbol = get(changed, (s, nb), X[s][nb])
            prediction += C[d, k, s] * symbol
            lp.symbol_slots[nb] == 0 && continue
            variance_term += w_ev * abs2(C[d, k, s]) * CORE._joint_cz_expected_qpsk_variance(symbol)
        end
        new_energy = scale * (abs2(prediction - problem.y[k, s]) + variance_term)
        old_energy = E[row_of(problem, s, k)]
        robust += JR.huber_fit(new_energy, delta) - JR.huber_fit(old_energy, delta)
        quadratic += new_energy - old_energy
    end
    (; robust, quadratic, observations=length(observations))
end

"""Checks containing each coded bit, and the identity-parity structure test."""
function check_structure(problem; message_last::Integer=MESSAGE_LAST)
    checks_of = [Int[] for _ in 1:problem.nbits]
    for (c, members) in enumerate(problem.code.check_vars), bit in members
        push!(checks_of[bit], c)
    end
    identity = all(count(>(message_last), members) == 1 &&
                   only(filter(>(message_last), members)) == message_last + c
                   for (c, members) in enumerate(problem.code.check_vars))
    (; checks_of, identity_parity=identity, message_last=Int(message_last))
end

"""Coded bits flipped by flipping the given message bits (identity parity part)."""
function codeword_flips(structure, message_bits)
    parity_count = Dict{Int,Int}()
    for j in message_bits, c in structure.checks_of[j]
        parity_count[c] = get(parity_count, c, 0) + 1
    end
    flips = collect(message_bits)
    for (c, n) in parity_count
        isodd(n) && push!(flips, structure.message_last + c)
    end
    sort!(flips)
end

"""All weight-four subsets of `positions` whose CRC syndromes XOR to zero."""
function zero_syndrome_quads(positions::AbstractVector{Int}, syndrome_of)
    M = length(positions)
    buckets = Dict{UInt16,Vector{Tuple{Int,Int}}}()
    for a in 1:M-1, b in a+1:M
        key = syndrome_of(positions[a]) ⊻ syndrome_of(positions[b])
        push!(get!(() -> Tuple{Int,Int}[], buckets, key), (a, b))
    end
    quads = Set{NTuple{4,Int}}()
    for pairs in values(buckets)
        length(pairs) < 2 && continue
        for i in 1:length(pairs)-1, j in i+1:length(pairs)
            a, b = pairs[i]
            c, d = pairs[j]
            length(unique((a, b, c, d))) == 4 || continue
            push!(quads, Tuple(sort!([positions[a], positions[b],
                                      positions[c], positions[d]])))
        end
    end
    sort!(collect(quads))
end

"""All weight-four zero-syndrome subsets of `positions` that contain `anchor`."""
function zero_syndrome_quads_containing(positions::AbstractVector{Int}, anchor::Int,
                                        syndrome_of)
    anchor in positions || error("anchor position is not a candidate position")
    lookup = Dict(syndrome_of(p) => p for p in positions)
    length(lookup) == length(positions) || error("candidate syndromes are not distinct")
    others = filter(!=(anchor), collect(positions))
    target = syndrome_of(anchor)
    quads = Set{NTuple{4,Int}}()
    for a in 1:length(others)-1, b in a+1:length(others)
        p, q = others[a], others[b]
        r = get(lookup, target ⊻ syndrome_of(p) ⊻ syndrome_of(q), 0)
        (r == 0 || r == anchor || r == p || r == q) && continue
        push!(quads, Tuple(sort!([anchor, p, q, r])))
    end
    sort!(collect(quads))
end

function finite_tree(value)
    value isa Number && return isfinite(value)
    value isa AbstractArray && return all(finite_tree, value)
    value isa NamedTuple && return all(finite_tree, values(value))
    value isa Tuple && return all(finite_tree, value)
    true
end

"""RED-001's feasibility record, over the robust module's copy of the parity plan."""
function word_feasibility(problem, plan, word)
    length(word) == problem.nbits || return (length_ok=false, fixed_bits_valid=false, syndrome=-1)
    (; length_ok=true,
       fixed_bits_valid=all(word[problem.fixed] .== problem.fixed_bits[problem.fixed]),
       syndrome=JR.JC.syndrome_weight(plan, word))
end

# --------------------------------------------------------------- provenance

function card_protocol_sha256()
    text = read(CARD, String)
    marker = findfirst(CARD_PROTOCOL_MARKER, text)
    marker === nothing && error("card lacks the frozen-identity section")
    bytes2hex(sha256(text[1:first(marker)-1]))
end

function card_identities()
    text = read(CARD, String)
    identities = Dict{String,String}()
    for m in eachmatch(r"`([A-Za-z0-9_./-]+)` SHA-256: `([0-9a-f]{64})`", text)
        identities[m.captures[1]] = m.captures[2]
    end
    identities
end

git(args...) = readchomp(Cmd(`git -C $WORKTREE $(collect(args))`))

function assert_invocation(stage::AbstractString)
    realpath(abspath(PROGRAM_FILE)) == realpath(joinpath(HERE, "run_joint_cbz_robust_001.jl")) ||
        error("the registered runner must be the program file")
    collect(ARGS) == [stage] || error("registered arguments are exactly [\"$stage\"]")
    realpath(pwd()) == realpath(WORKTREE) || error("working directory must be the worktree")
    for name in ("JULIA_NUM_THREADS", "OMP_NUM_THREADS", "OPENBLAS_NUM_THREADS")
        get(ENV, name, "") == "1" || error("$name must be 1")
    end
    get(ENV, "SONIQUE_ROOT", "") == R.EXPECTED_SONIQUE_ROOT || error("SONIQUE_ROOT differs")
    Base.JLOptions().startupfile == 2 || error("--startup-file=no is required")
    nothing
end

function preflight()
    VERSION == v"1.12.6" || error("Julia 1.12.6 required, found $VERSION")
    Threads.nthreads() == 1 || error("one Julia thread required")
    BLAS.set_num_threads(1)
    FFTW.set_num_threads(1)
    BLAS.get_num_threads() == 1 || error("one BLAS thread required")
    realpath(Base.active_project()) == realpath(joinpath(ENVIRONMENT, "Project.toml")) ||
        error("registered environment required")
    realpath(dirname(dirname(pathof(JadeJcade)))) == realpath(WORKTREE) ||
        error("JadeJcade must load from the registered worktree")
    R.PaperPlumbing.EDGE_GRADIENT_ADAPTER === :none || error("edge gradient adapter set")
    R.PaperPlumbing.EDGE_BELIEF_ENABLED === false || error("edge belief enabled")
    # The Sonique checkout must be clean and at its commit; checked here, before any
    # stage directory exists, as well as inside the case reconstruction.
    R.require_sonique()
    git("rev-parse", "HEAD") == EXPECTED_HEAD || error("worktree HEAD changed")
    isempty(git("diff", "--name-only", "HEAD")) || error("tracked files changed")
    card_protocol_sha256() == CARD_PROTOCOL_SHA256 || error("card protocol text changed")
    config_matches() || error("configuration differs from RED-001's coefficients or the registered scale")
    identities = card_identities()
    observed = Dict{String,String}()
    for (name, path) in FROZEN_FILES
        haskey(identities, name) || error("card lacks the frozen identity of $name")
        observed[name] = sha_file(path)
        observed[name] == identities[name] || error("$name differs from its frozen identity")
    end
    observed["joint_cbz_coordinate_admm.jl"] == RED001_CORE_SHA256 ||
        error("RED-001 core differs from its registration")
    observed["run_joint_cbz_red_001.jl"] == RED001_RUNNER_SHA256 ||
        error("RED-001 runner differs from its registration")
    observed["jade_red12/joint_parity_admm.jl"] == FBDF979_PARITY_SHA256 ||
        error("fbdf979 parity layer differs from RED-001's archive")
    observed["crc_parity_constraints.jl"] == CRC_HELPER_SHA256 ||
        error("CRC syndrome helper differs from RED-002's registration")
    (; julia=string(VERSION), head=EXPECTED_HEAD, card_sha256=sha_file(CARD),
       card_protocol_sha256=CARD_PROTOCOL_SHA256, identities=observed,
       execution=R.execution_record(ARGS))
end

function source_files()
    files = String[]
    for name in readdir(HERE)
        (endswith(name, ".jl") || endswith(name, ".md")) && push!(files,
            joinpath("experiments", "current_routemap", name))
    end
    for name in ("joint_parity_admm.jl", "joint_persistent_bethe.jl", "plan.toml",
                 "run_check_degree_curve.jl", "run_joint_persistent_bethe_gate.jl",
                 "run_paired.jl", "run_paper_graph.jl")
        push!(files, joinpath("experiments", "jade_red12", name))
    end
    for (root, _, names) in walkdir(joinpath(WORKTREE, "src")), name in names
        endswith(name, ".jl") && push!(files, relpath(joinpath(root, name), WORKTREE))
    end
    push!(files, "Project.toml")
    sort!(files)
end

function archive_sources(stage)
    entries = Dict{String,String}()
    for rel in source_files()
        source = joinpath(WORKTREE, rel)
        target = joinpath(stage, "source", rel)
        mkpath(dirname(target))
        cp(source, target)
        entries[rel] = sha_file(source)
    end
    mkpath(joinpath(stage, "environment"))
    for name in ("Project.toml", "Manifest.toml")
        cp(joinpath(ENVIRONMENT, name), joinpath(stage, "environment", name))
    end
    entries
end

function write_rows(path, rows)
    isempty(rows) && error("cannot write an empty table: $path")
    open(path, "w") do io
        names = propertynames(first(rows))
        println(io, join(string.(names), ','))
        for row in rows
            println(io, join((v isa AbstractFloat ? @sprintf("%.17g", v) :
                              v isa AbstractVector || v isa Tuple ? join(v, ';') :
                              string(v)
                              for v in (getproperty(row, n) for n in names)), ','))
        end
    end
end

function toml_safe(value)
    value === nothing && return "nothing"
    value isa Symbol && return string(value)
    value isa NamedTuple && return Dict(string(k) => toml_safe(v) for (k, v) in pairs(value))
    value isa AbstractDict && return Dict(string(k) => toml_safe(v) for (k, v) in value)
    value isa Tuple && return [toml_safe(v) for v in value]
    value isa AbstractVector && return [toml_safe(v) for v in value]
    value
end

write_toml(path, data) = (ispath(path) && error("refusing to overwrite $path");
    open(io -> TOML.print(io, toml_safe(data); sorted=true), path, "w"))

function hash_outputs(stage)
    Dict(name => sha_file(joinpath(stage, name)) for name in readdir(stage)
         if isfile(joinpath(stage, name)) && name != "completion.toml")
end

function case_record(case)
    Dict{String,Any}(
        "case_hashes" => Dict(string(k) => v for (k, v) in pairs(case.hashes)),
        "configuration_sha256" => R.EXPECTED_CONFIG_SHA256,
        "capture_sha256" => R.EXPECTED_CAPTURE_SHA256,
        "graph_sha256" => R.EXPECTED_GRAPH_SHA256,
        "sonique_root" => R.EXPECTED_SONIQUE_ROOT,
        "sonique_head" => R.EXPECTED_SONIQUE_HEAD,
        "selected_cfo" => case.problem.cfo,
        "variances" => collect(case.problem.variances),
        "construction_forbidden_call_audit_zero" =>
            case.construction_forbidden_call_audit.zero)
end

# The marker is written immediately before a stage's first measured computation:
# the first objective evaluation on the measured case in Stage 1, the candidate
# solve in Stage 2.  An exception with the marker absent is a pre-measured-work
# implementation failure (card, "exception rule").
const MEASURED_MARKER = "measured_work_started.toml"
mark_measured_work(stage, what) = write_toml(joinpath(stage, MEASURED_MARKER),
    Dict{String,Any}("started_utc" => utc(), "first_measured_computation" => what))
measured_work_started(stage) = ispath(joinpath(stage, MEASURED_MARKER))

"""
The stage directory `name` (or its one permitted re-execution `name-2`) under
`root`.  A re-execution is allowed only when the first directory holds a failed
stage (or one with no completion) whose measured-work marker is absent.
"""
function stage_path(root::AbstractString, name::AbstractString)
    first_path = joinpath(root, name)
    second_path = joinpath(root, name * "-2")
    ispath(second_path) && error("the $name stage has already been re-executed once")
    ispath(first_path) || return first_path
    completion = joinpath(first_path, "completion.toml")
    status = ispath(completion) ? TOML.parsefile(completion)["status"] : "failed"
    status == "failed" || error("the $name stage already completed")
    measured_work_started(first_path) &&
        error("the failed $name stage had started measured work: the stage is terminal")
    second_path
end

"""
Compare the frozen identities of this invocation with those of the ranking stage.
Numerical identities must be equal; harness identities may differ only for the
anchor's one permitted re-execution (`anchor-2`).
"""
function identity_comparison(ranking_identities, current_identities, reexecution::Bool)
    keys_equal = Set(keys(ranking_identities)) == Set(keys(current_identities))
    numerical_equal = keys_equal && all(ranking_identities[name] == current_identities[name]
        for name in keys(current_identities) if !(name in HARNESS_FILES))
    harness_changed = sort([name for name in HARNESS_FILES
        if get(ranking_identities, name, "") != get(current_identities, name, "")])
    (; passed=numerical_equal && (reexecution || isempty(harness_changed)),
       numerical_equal, harness_changed)
end

"""Create a stage, archive sources, write its manifest, then run `body`."""
function run_stage(body, stage, provenance, extra_manifest)
    mkpath(stage)
    started = utc()
    try
        sources = archive_sources(stage)
        write_toml(joinpath(stage, "manifest.toml"), merge(Dict{String,Any}(
            "attempt_id" => ATTEMPT_ID, "stage" => basename(stage),
            "julia" => provenance.julia, "head" => provenance.head,
            "card_sha256" => provenance.card_sha256,
            "card_protocol_sha256" => provenance.card_protocol_sha256,
            "frozen_identities" => provenance.identities,
            "execution" => provenance.execution, "delta" => DELTA,
            "sources" => sources, "started_utc" => started), extra_manifest))
        completion = body(stage)
        completion["status"] = "complete"
        completion["attempt_id"] = ATTEMPT_ID
        completion["stage"] = basename(stage)
        completion["started_utc"] = started
        completion["finished_utc"] = utc()
        completion["runtime_is_diagnostic_only"] = true
        completion["delta"] = DELTA
        completion["output_sha256"] = hash_outputs(stage)
        write_toml(joinpath(stage, "completion.toml"), completion)
        return completion
    catch err
        message = sprint(showerror, err, catch_backtrace())
        failure = Dict{String,Any}("attempt_id" => ATTEMPT_ID, "stage" => basename(stage),
            "status" => "failed", "error" => first(message, 20_000),
            "gate_passed" => false, "ranking_gate_passed" => false,
            "anchor_authorized" => false,
            "measured_work_started" => measured_work_started(stage),
            "failure_class" => measured_work_started(stage) ?
                "exception after measured work started" :
                "implementation failure before measured work",
            "started_utc" => started, "finished_utc" => utc(),
            "output_sha256" => hash_outputs(stage))
        ispath(joinpath(stage, "completion.toml")) ||
            write_toml(joinpath(stage, "completion.toml"), failure)
        rethrow()
    end
end

# ------------------------------------------------------------- case checks

function layout_checks(case)
    code = case.code
    problem = case.problem
    message_first = all(code.invperm[(code.n - code.k) + p] == p for p in 1:code.k)
    fixed_layout = count(problem.fixed) == FRAMED_OFFSET &&
        all(problem.fixed[1:FRAMED_OFFSET])
    (; message_positions_first=message_first, fixed_coordinates_are_1_to_760=fixed_layout,
       message_length=code.k, coded_length=code.n,
       passed=message_first && fixed_layout && code.k == MESSAGE_LAST)
end

# ------------------------------------------------------------------ ranking

profile_numerical(p) = p.finite && p.converged && p.stationarity_passed &&
    p.reevaluation_passed && p.zero_terms_passed && p.nonincrease_passed

function profile_summary(p)
    Dict("loss" => p.after.loss, "robust_fit" => p.robust_fit, "quadratic_fit" => p.quadratic_fit,
        "anchor" => p.anchor, "smoothness" => p.smoothness,
        "iterations" => p.iterations, "converged" => p.converged,
        "maximum_relative_kkt" => p.maximum_relative_kkt,
        "finite" => p.finite, "stationarity_passed" => p.stationarity_passed,
        "reevaluation_error" => p.reproduction_error,
        "reevaluation_passed" => p.reevaluation_passed,
        "zero_terms" => p.zero_terms, "zero_terms_passed" => p.zero_terms_passed,
        "nonincrease_passed" => p.nonincrease_passed,
        "weight_mean" => p.weight_mean, "weight_min" => p.weight_min,
        "weights_below_half" => p.weights_below_half,
        "numerical_passed" => profile_numerical(p))
end

"""Profile a competitor word from the truth's robust channel; return its gate row."""
function profile_competitor(problem, plan, truth_profile, word, flips, family, rank,
                            gap_C0_robust, gap_C0_quadratic, crc_ok)
    feasibility = word_feasibility(problem, plan, word)
    feasible = feasibility.length_ok && feasibility.syndrome == 0 && feasibility.fixed_bits_valid
    base = (; family, rank, coded_weight=length(flips), gap_C0_robust, gap_C0_quadratic,
        ldpc_syndrome=feasibility.syndrome, fixed_bits_valid=feasibility.fixed_bits_valid,
        crc_valid=crc_ok)
    if !feasible
        return merge(base, (; profiled_loss=NaN, profiled_gap=NaN, gap_robust_fit=NaN,
            gap_anchor=NaN, gap_smoothness=NaN, iterations=-1, relative_kkt=NaN,
            weight_min=NaN, numerical_passed=false, strict_ordering_passed=false))
    end
    p = JR.profile(problem, plan, word, CONFIG; start_C=truth_profile.state.C,
        tolerance=PROFILE_TOLERANCE, max_iterations=PROFILE_MAX_ITERATIONS)
    numerical = profile_numerical(p)
    decision = R.ranking_decision(truth_profile.after.loss, p.after.loss;
        numerical_passed=numerical)
    merge(base, (; profiled_loss=p.after.loss,
        profiled_gap=p.after.loss - truth_profile.after.loss,
        gap_robust_fit=p.robust_fit - truth_profile.robust_fit,
        gap_anchor=p.anchor - truth_profile.anchor,
        gap_smoothness=p.smoothness - truth_profile.smoothness,
        iterations=p.iterations, relative_kkt=p.maximum_relative_kkt,
        weight_min=p.weight_min, numerical_passed=numerical,
        strict_ordering_passed=decision.strict_ordering_passed))
end

function flipped(truth, flips)
    word = copy(truth)
    for bit in flips
        word[bit] = !word[bit]
    end
    word
end

function ranking_body(stage, case; load_words=R.load_archived_words,
                      mark_profiling::Bool=true)
    problem = case.problem
    layout = layout_checks(case)
    constraints = CRC.crc_constraints(payload_bits=PAYLOAD_BITS, framed_offset=FRAMED_OFFSET)
    words = load_words()
    truth = words.truth
    truth_regenerated = R.full_codeword(case.candidate, case.code, case.payload).word == truth
    # RED-001's runner and the robust module each hold their own copy of the core, so
    # RED-001's library functions get RED-001's plan and the robust functions get ours.
    plan = JR.JC.prepare(problem)
    red001_plan = R.JC.prepare(problem)
    truth_feasibility = word_feasibility(problem, plan, truth)
    wrong_feasibility = word_feasibility(problem, plan, words.wrong)
    feasibility = (;
        truth_fixed_valid=truth_feasibility.fixed_bits_valid,
        truth_ldpc_syndrome=truth_feasibility.syndrome,
        truth_crc_valid=R.acceptance_predicate(case.candidate, case.code, truth, PAYLOAD_BITS),
        wrong_fixed_valid=wrong_feasibility.fixed_bits_valid,
        wrong_ldpc_syndrome=wrong_feasibility.syndrome,
        wrong_crc_valid=R.acceptance_predicate(case.candidate, case.code, words.wrong, PAYLOAD_BITS))
    feasibility_passed = feasibility.truth_fixed_valid && feasibility.truth_ldpc_syndrome == 0 &&
        feasibility.truth_crc_valid && feasibility.wrong_fixed_valid &&
        feasibility.wrong_ldpc_syndrome == 0 && !feasibility.wrong_crc_valid

    # Reduction: at delta = Inf the robust profile is RED-001's, bitwise.  This is the
    # first objective evaluation on the measured case.
    mark_profiling && mark_measured_work(stage, "Stage 1 reduction profile of the truth")
    red001_truth = R.profile_word(problem, red001_plan, truth, :truth)
    red001_wrong = R.profile_word(problem, red001_plan, words.wrong, :wrong)
    quad_truth = JR.profile(problem, plan, truth, QUADRATIC_CONFIG;
        tolerance=PROFILE_TOLERANCE, max_iterations=PROFILE_MAX_ITERATIONS)
    quad_wrong = JR.profile(problem, plan, words.wrong, QUADRATIC_CONFIG;
        tolerance=PROFILE_TOLERANCE, max_iterations=PROFILE_MAX_ITERATIONS)
    reduction = (;
        truth_loss=quad_truth.after.loss, wrong_loss=quad_wrong.after.loss,
        truth_registered=REGISTERED_TRUTH_LOSS, wrong_registered=REGISTERED_WRONG_LOSS,
        truth_bitwise=quad_truth.after.loss == REGISTERED_TRUTH_LOSS,
        wrong_bitwise=quad_wrong.after.loss == REGISTERED_WRONG_LOSS,
        truth_channel_bitwise=quad_truth.state.C == red001_truth.state.C,
        wrong_channel_bitwise=quad_wrong.state.C == red001_wrong.state.C,
        red001_truth_loss=red001_truth.after.loss, red001_wrong_loss=red001_wrong.after.loss,
        truth_iterations=quad_truth.iterations, wrong_iterations=quad_wrong.iterations,
        quadratic_gap=quad_wrong.after.loss - quad_truth.after.loss)
    reduction_passed = reduction.truth_bitwise && reduction.wrong_bitwise &&
        reduction.truth_channel_bitwise && reduction.wrong_channel_bitwise &&
        reduction.truth_iterations == 1 && reduction.wrong_iterations == 1 &&
        red001_truth.after.loss == REGISTERED_TRUTH_LOSS &&
        red001_wrong.after.loss == REGISTERED_WRONG_LOSS

    # The robust profiles of the truth and of the retained wrong word, both from C0.
    # The wrong word's neighbour row below starts from the truth's channel instead,
    # so their agreement checks start-independence on the measured frame.
    truth_profile = JR.profile(problem, plan, truth, CONFIG;
        tolerance=PROFILE_TOLERANCE, max_iterations=PROFILE_MAX_ITERATIONS)
    truth_numerical = profile_numerical(truth_profile)
    wrong_profile = JR.profile(problem, plan, words.wrong, CONFIG;
        tolerance=PROFILE_TOLERANCE, max_iterations=PROFILE_MAX_ITERATIONS)
    wrong_decision = R.ranking_decision(truth_profile.after.loss, wrong_profile.after.loss;
        numerical_passed=profile_numerical(wrong_profile))
    R.write_complex_array(joinpath(stage, "profiled_truth_channel.bin"), truth_profile.state.C)
    R.write_complex_array(joinpath(stage, "profiled_wrong_channel.bin"), wrong_profile.state.C)

    # The weights at the truth's robust profile: the most down-weighted observations.
    truth_weights = JR.weights(problem, truth_profile.state, CONFIG)
    N = size(problem.y, 1)
    weight_rows = NamedTuple[]
    for (s, lp) in enumerate(problem.locals), k in lp.active
        row = row_of(problem, s, k)
        push!(weight_rows, (; symbol=s, bin=k, energy=truth_weights.E[row],
            weight=truth_weights.w[row], is_pilot=k in Set(case.layouts[s].pilot_idx)))
    end
    sort!(weight_rows; by=r -> (r.weight, r.symbol, r.bin))
    write_rows(joinpath(stage, "truth_weights.csv"), weight_rows[1:WEIGHT_TABLE_ROWS])

    # Every minimum-weight neighbour: exact C0 changes, then its own robust profile.
    structure = check_structure(problem)
    bitmap = bit_map(problem)
    C0 = problem.C0
    Xt = symbols_for(problem, truth)
    E0 = energy_rows(problem, C0, truth)
    totals_C0 = fit_totals(problem, E0, DELTA)
    neighbours = NamedTuple[]
    started = time()
    for (index, j) in enumerate(MESSAGE_FIRST:MESSAGE_LAST)
        flips = codeword_flips(structure, (j,))
        word = flipped(truth, flips)
        delta = fit_delta(problem, bitmap, C0, Xt, E0, flips, DELTA)
        crc_ok = R.acceptance_predicate(case.candidate, case.code, word, PAYLOAD_BITS)
        row = profile_competitor(problem, plan, truth_profile, word, flips, "neighbour", index,
            delta.robust, delta.quadratic, crc_ok)
        push!(neighbours, merge((; message_bit=j, is_retained_wrong=word == words.wrong), row))
        if index % 100 == 0 || index == NEIGHBOUR_COUNT
            println("  neighbours profiled: $index of $NEIGHBOUR_COUNT (", round(time() - started; digits=1),
                " s, min gap so far ", minimum(r.profiled_gap for r in neighbours), ")")
            flush(stdout)
        end
    end
    write_rows(joinpath(stage, "neighbours.csv"), neighbours)
    neighbours_complete = length(neighbours) == NEIGHBOUR_COUNT &&
        all(r -> r.coded_weight == 15 && r.ldpc_syndrome == 0 && r.fixed_bits_valid, neighbours)
    neighbours_numerical = all(r -> r.numerical_passed, neighbours)
    neighbours_strict = all(r -> r.strict_ordering_passed, neighbours)
    retained_rows = filter(r -> r.is_retained_wrong, neighbours)
    retained_consistent = length(retained_rows) == 1 && retained_rows[1].message_bit == TARGETED_BIT &&
        abs(retained_rows[1].profiled_loss - wrong_profile.after.loss) <=
        1e-9 * max(1.0, abs(wrong_profile.after.loss))

    # Breadth: CRC-valid weight-four message patterns, scored exactly at C0, the lowest profiled.
    syndrome_of(bit) = constraints.syndromes[bit - FRAMED_OFFSET]
    by_robust = sort(neighbours; by=r -> (r.gap_C0_robust, r.message_bit))
    selected = [r.message_bit for r in by_robust[1:SEARCH_M]]
    function score(quads)
        rows = map(quads) do quad
            flips = codeword_flips(structure, quad)
            word = flipped(truth, flips)
            feasibility_row = word_feasibility(problem, plan, word)
            delta = fit_delta(problem, bitmap, C0, Xt, E0, flips, DELTA)
            (; quad, flips, feasible=feasibility_row.syndrome == 0 && feasibility_row.fixed_bits_valid &&
                R.acceptance_predicate(case.candidate, case.code, word, PAYLOAD_BITS),
               gap_C0_robust=delta.robust, gap_C0_quadratic=delta.quadratic)
        end
        sort!(rows; by=row -> (row.gap_C0_robust, row.quad))
    end
    general = score(zero_syndrome_quads(selected, syndrome_of))
    targeted = score(zero_syndrome_quads_containing(collect(MESSAGE_FIRST:MESSAGE_LAST),
        TARGETED_BIT, syndrome_of))
    competitors = NamedTuple[]
    for (family, rows, count_) in (("general", general, SEARCH_K), ("targeted_2264", targeted, TARGETED_K))
        for (rank, row) in enumerate(rows[1:min(count_, length(rows))])
            word = flipped(truth, row.flips)
            push!(competitors, merge((; message_bits=collect(row.quad)),
                profile_competitor(problem, plan, truth_profile, word, row.flips, family, rank,
                    row.gap_C0_robust, row.gap_C0_quadratic, row.feasible)))
        end
    end
    write_rows(joinpath(stage, "general_quads_C0.csv"),
        [(; message_bits=collect(r.quad), coded_weight=length(r.flips), feasible=r.feasible,
            gap_C0_robust=r.gap_C0_robust, gap_C0_quadratic=r.gap_C0_quadratic) for r in general])
    write_rows(joinpath(stage, "targeted_quads_C0.csv"),
        [(; message_bits=collect(r.quad), coded_weight=length(r.flips), feasible=r.feasible,
            gap_C0_robust=r.gap_C0_robust, gap_C0_quadratic=r.gap_C0_quadratic) for r in targeted])
    write_rows(joinpath(stage, "competitors.csv"), competitors)
    quads_feasible = all(r -> r.feasible, general) && all(r -> r.feasible, targeted)
    minimum_general_C0 = isempty(general) ? NaN : general[1].gap_C0_robust
    minimum_targeted_C0 = isempty(targeted) ? NaN : targeted[1].gap_C0_robust
    # Every weight-four pattern that beats the truth at C0 must be among the profiled ones.
    negative_general_C0 = count(r -> r.gap_C0_robust <= 0, general)
    negative_targeted_C0 = count(r -> r.gap_C0_robust <= 0, targeted)
    quads_negative_C0_profiled = negative_general_C0 <= SEARCH_K &&
        negative_targeted_C0 <= TARGETED_K
    competitors_complete = count(c -> c.family == "general", competitors) == SEARCH_K &&
        count(c -> c.family == "targeted_2264", competitors) == TARGETED_K
    competitors_numerical = all(c -> c.numerical_passed, competitors)
    competitors_strict = all(c -> c.strict_ordering_passed, competitors)

    ranking_gate_passed = layout.passed && truth_regenerated && feasibility_passed &&
        reduction_passed && truth_numerical && neighbours_complete && neighbours_numerical &&
        neighbours_strict && retained_consistent && quads_feasible &&
        quads_negative_C0_profiled && competitors_complete && competitors_numerical &&
        competitors_strict
    # The stop rule distinguishes an ordering defeat (a numerically valid profile at or
    # below the numerically valid truth) from every other reason for a failed gate.
    defeated(rows) = count(r -> r.numerical_passed && !r.strict_ordering_passed, rows)
    defeats = (; neighbours=defeated(neighbours), competitors=defeated(competitors),
        retained_wrong=profile_numerical(wrong_profile) &&
            !wrong_decision.strict_ordering_passed ? 1 : 0)
    ordering_failure = truth_numerical && (defeats.neighbours + defeats.competitors +
        defeats.retained_wrong > 0)
    failure_class = ranking_gate_passed ? "none" :
        ordering_failure ? "ordering" : "prerequisite_or_numerical"
    minimum_gap(rows) = isempty(rows) ? NaN : minimum(c.profiled_gap for c in rows)
    Dict{String,Any}(
        "layout" => layout, "truth_regenerated" => truth_regenerated,
        "feasibility" => feasibility, "feasibility_passed" => feasibility_passed,
        "reduction" => reduction, "reduction_passed" => reduction_passed,
        "truth_profile" => profile_summary(truth_profile),
        "wrong_profile" => merge(profile_summary(wrong_profile),
            Dict("profiled_gap" => wrong_decision.difference,
                 "strict_ordering_passed" => wrong_decision.strict_ordering_passed)),
        "truth_C0" => Dict("robust_fit" => totals_C0.robust, "quadratic_fit" => totals_C0.quadratic),
        "neighbours" => Dict("count" => length(neighbours), "complete" => neighbours_complete,
            "numerical_passed" => neighbours_numerical, "strict_ordering_passed" => neighbours_strict,
            "retained_wrong_consistent" => retained_consistent,
            "minimum_profiled_gap" => minimum_gap(neighbours),
            "minimum_gap_C0_robust" => minimum(r.gap_C0_robust for r in neighbours),
            "minimum_gap_C0_quadratic" => minimum(r.gap_C0_quadratic for r in neighbours),
            "negative_gap_C0_robust" => count(r -> r.gap_C0_robust < 0, neighbours),
            "negative_gap_C0_quadratic" => count(r -> r.gap_C0_quadratic < 0, neighbours),
            "negative_profiled_gap" => count(r -> r.profiled_gap < 0, neighbours),
            "maximum_iterations" => maximum(r.iterations for r in neighbours),
            "mean_iterations" => mean(r.iterations for r in neighbours)),
        "search" => Dict("M" => SEARCH_M, "K" => SEARCH_K, "general_patterns" => length(general),
            "targeted_bit" => TARGETED_BIT, "targeted_K" => TARGETED_K,
            "targeted_patterns" => length(targeted),
            "minimum_general_gap_C0_robust" => minimum_general_C0,
            "minimum_targeted_gap_C0_robust" => minimum_targeted_C0,
            "negative_general_gap_C0_robust" => negative_general_C0,
            "negative_targeted_gap_C0_robust" => negative_targeted_C0),
        "quads_feasible" => quads_feasible,
        "quads_negative_C0_profiled" => quads_negative_C0_profiled,
        "competitors_complete" => competitors_complete,
        "competitors_numerical_passed" => competitors_numerical,
        "competitors_strict_ordering_passed" => competitors_strict,
        "minimum_general_profiled_gap" => minimum_gap(filter(c -> c.family == "general", competitors)),
        "minimum_targeted_profiled_gap" =>
            minimum_gap(filter(c -> c.family == "targeted_2264", competitors)),
        "ordering_defeats" => defeats, "ordering_failure" => ordering_failure,
        "failure_class" => failure_class,
        "ranking_gate_passed" => ranking_gate_passed,
        "anchor_authorized" => ranking_gate_passed,
        "stopped_before_anchor" => !ranking_gate_passed,
        "gate_passed" => false,
        "gate_passed_note" => "Stage 1 alone never sets the attempt gate")
end

function run_ranking()
    provenance = preflight()
    if ispath(RESULT_ROOT)
        entries = sort(readdir(RESULT_ROOT))
        entries == ["ranking"] || error("result root holds unexpected entries: $entries")
    end
    stage = stage_path(RESULT_ROOT, "ranking")
    completion = run_stage(stage, provenance, Dict{String,Any}(
            "external_word_archives" => R.EXTERNAL_RANKING_INPUTS,
            "re_execution" => basename(stage) != "ranking")) do stage
        case = R.reconstruct_frozen_case(R.EXPECTED_CONFIG_PATH, R.EXPECTED_DATA_DIR)
        record = Base.invokelatest(ranking_body, stage, case)
        record["case"] = case_record(case)
        record
    end
    println("ranking complete: ranking_gate_passed=", completion["ranking_gate_passed"])
    completion
end

# ------------------------------------------------------------------- anchor

const RANKING_GATE_FIELDS = ("truth_regenerated", "feasibility_passed", "reduction_passed",
    "quads_feasible", "quads_negative_C0_profiled", "competitors_complete",
    "competitors_numerical_passed", "competitors_strict_ordering_passed")

"""The completed ranking stage: `ranking-2` when the ranking was re-executed, else `ranking`."""
function ranking_stage_path(root::AbstractString=RESULT_ROOT)
    entries = sort(readdir(root))
    issubset(entries, ["anchor", "anchor-2", "ranking", "ranking-2"]) ||
        error("result root holds unexpected entries: $entries")
    "ranking-2" in entries ? joinpath(root, "ranking-2") : joinpath(root, "ranking")
end

"""
The ranking record that authorizes Stage 2, after verifying its hashes, its protocol,
the numerical identities (and, unless this is the anchor's re-execution, the harness
identities), and recomputing its gate from its tables.
"""
function verified_ranking(provenance, anchor_stage)
    stage = ranking_stage_path()
    record = TOML.parsefile(joinpath(stage, "completion.toml"))
    record["attempt_id"] == ATTEMPT_ID && record["stage"] == basename(stage) &&
        record["status"] == "complete" || error("ranking completion is not complete")
    for (name, digest) in record["output_sha256"]
        sha_file(joinpath(stage, name)) == digest || error("ranking output $name changed")
    end
    manifest = TOML.parsefile(joinpath(stage, "manifest.toml"))
    manifest["card_protocol_sha256"] == provenance.card_protocol_sha256 ||
        error("card protocol differs from the ranking stage")
    comparison = identity_comparison(manifest["frozen_identities"], provenance.identities,
        basename(anchor_stage) == "anchor-2")
    comparison.passed || error("frozen identities differ from the ranking stage: " *
        "numerical_equal=$(comparison.numerical_equal), harness_changed=$(comparison.harness_changed)")
    record["identity_comparison"] = Dict("numerical_equal" => comparison.numerical_equal,
        "harness_changed" => comparison.harness_changed, "ranking_stage" => basename(stage))
    function table_all_true(name, expected_rows)
        lines = readlines(joinpath(stage, name))
        header = split(lines[1], ',')
        column(field) = findfirst(==(field), header)
        rows = [split(line, ',') for line in lines[2:end]]
        length(rows) == expected_rows &&
            all(row -> row[column("numerical_passed")] == "true" &&
                       row[column("strict_ordering_passed")] == "true", rows)
    end
    recomputed = table_all_true("neighbours.csv", NEIGHBOUR_COUNT) &&
        table_all_true("competitors.csv", SEARCH_K + TARGETED_K)
    recomputed &= all(record[field] === true for field in RANKING_GATE_FIELDS) &&
        record["layout"]["passed"] === true &&
        record["truth_profile"]["numerical_passed"] === true &&
        record["neighbours"]["complete"] === true &&
        record["neighbours"]["numerical_passed"] === true &&
        record["neighbours"]["strict_ordering_passed"] === true &&
        record["neighbours"]["retained_wrong_consistent"] === true
    recomputed && record["ranking_gate_passed"] === true ||
        error("ranking gate did not pass on recomputation")
    record
end

"""One complete robust update and one JADE decode on a generated clean frame."""
function warmup(case)
    seed = case.settings.seed + 90_304
    payload = rand(MersenneTwister(seed), Bool, case.settings.nbits)
    waveform = JadeJcade.modulate(case.jade, payload, case.settings.fc, case.settings.fs)
    wrapped = Base.invokelatest(case.lfm.wrap, waveform, case.geometry)
    acquired = Base.invokelatest(case.lfm.acquire,
        [zeros(ComplexF64, 40); wrapped; zeros(ComplexF64, 256)],
        case.geometry; fc=case.settings.fc, case.pilot_guard)
    acquired.diagnostics.acquired || error("clean warm-up acquisition failed")
    jade = Base.invokelatest(R.degree_decode, "jade_bp", case.jade, payload,
        acquired.waveform, case.settings)
    jade.errors == 0 && jade.crc_valid && jade.syndrome == 0 ||
        error("JADE clean warm-up failed")
    observations = CORE._frame_observations(case.candidate, acquired.waveform,
        length(case.layouts))
    acquisition = CORE._joint_cz_acquisition_candidates(case.candidate, case.layouts,
        observations)
    selected = acquisition[argmin([(item.pilot_score, abs(item.cfo), item.cfo)
                                   for item in acquisition])]
    problem = CORE._joint_cz_materialize_candidate(case.candidate, case.code,
        case.layouts, observations, CORE._joint_cz_problem, selected)
    plan = JR.JC.prepare(problem)
    initialized = R.candidate_initialization(problem; materialize_state=false)
    result = JR.solve(problem, problem.C0, Float64.(initialized.b); plan, config=CONFIG,
        iterations=1, bit_kkt_tolerance=BIT_KKT_TOLERANCE, bit_max_sweeps=BIT_MAX_SWEEPS,
        channel_kkt_tolerance=CHANNEL_KKT_TOLERANCE, accept_word=word -> false)
    result.numerical_status == :passed || error("candidate clean warm-up did not certify")
    # One short robust profile of the clean frame's own codeword compiles the
    # profiling path used by the post-run diagnostics.
    clean_word = R.full_codeword(case.candidate, case.code, payload).word
    JR.profile(problem, plan, clean_word, CONFIG; tolerance=PROFILE_TOLERANCE, max_iterations=3)
    (; seed, jade_invocations=1, candidate_updates=1,
       measured_payload_used=false, measured_samples_used=false)
end

function candidate_solve(case, plan)
    problem = case.problem
    modem = case.candidate
    problem.m === modem || error("candidate modem differs from problem modem")
    audit = CORE._SolverDecoderAudit(strategy=:r3_parity_admm_robust_001)
    modem.decoder_audit === nothing || error("candidate decoder audit is already active")
    modem.decoder_audit = audit
    timed = try
        initialized = R.candidate_initialization(problem; materialize_state=false)
        @timed JR.solve(problem, problem.C0, Float64.(initialized.b); plan, config=CONFIG,
            iterations=MAX_UPDATES, bit_kkt_tolerance=BIT_KKT_TOLERANCE,
            bit_max_sweeps=BIT_MAX_SWEEPS, channel_kkt_tolerance=CHANNEL_KKT_TOLERANCE,
            accept_word=word -> R.acceptance_predicate(modem, case.code, word, PAYLOAD_BITS),
            early_stop_on_accepted=true)
    finally
        modem.decoder_audit = nothing
    end
    (; result=timed.value, seconds=timed.time, bytes=timed.bytes, audit=R.audit_zero(audit))
end

weights_ok(minimum_weight, mean_weight) = 0 < minimum_weight <= 1 && 0 < mean_weight <= 1 &&
    minimum_weight <= mean_weight + 1e-9

function replica_violations(plan, state)
    parity = plan.parity
    worst = 0.0
    for check in 1:length(parity.offsets)-1
        segment = parity.offsets[check]:parity.offsets[check + 1]-1
        worst = max(worst, JR.even_polytope_violation(state.parity.z[segment]))
    end
    worst
end

function anchor_body(stage, case, ranking, warm; load_words=R.load_archived_words,
                     mark_started::Bool=true)
    problem = case.problem
    layout = layout_checks(case)
    layout.passed || error("anchor case structure check failed")
    plan = JR.JC.prepare(problem)
    mark_started && mark_measured_work(stage, "Stage 2 candidate solve")
    candidate = candidate_solve(case, plan)
    result = candidate.result
    # Preserve the candidate's output before any other computation can raise.
    state = result.state
    history = result.hard_word_history
    open(io -> serialize(io, (; word=result.word, trace=result.trace, C=state.C, b=state.b,
        z=state.parity.z, dual=state.parity.dual, hard_word_history=history,
        seconds=candidate.seconds, bytes=candidate.bytes, audit=candidate.audit)),
        joinpath(stage, "candidate.bin"), "w")
    jade = Base.invokelatest(R.degree_decode, "jade_bp", case.jade, case.payload,
        copy(case.corrected), case.settings)

    # Truth and the retained wrong word are opened only after the candidate.
    words = load_words()
    truth = words.truth
    truth_regenerated = R.full_codeword(case.candidate, case.code, case.payload).word == truth
    word = result.word
    framed = R.payload_and_framed(case.candidate, case.code, word, PAYLOAD_BITS).framed
    truth_framed = R.payload_and_framed(case.candidate, case.code, truth, PAYLOAD_BITS).framed
    evaluation = (;
        payload_errors=count(framed[1:PAYLOAD_BITS] .!= truth_framed[1:PAYLOAD_BITS]),
        framed_errors=count(framed .!= truth_framed),
        coded_errors=count(word .!= truth),
        ldpc_syndrome=result.syndrome,
        crc_valid=R.acceptance_predicate(case.candidate, case.code, word, PAYLOAD_BITS),
        fixed_bits_valid=result.known_bits_valid,
        equals_retained_wrong_word=word == words.wrong)

    updates = result.trace.updates
    completed = count(u -> u.completed, updates)
    fixed = problem.fixed
    checks = (;
        numerical_status_passed=result.numerical_status == :passed,
        blocks_certified=all(u -> u.completed && u.bit_kkt_converged &&
            u.bit_monotonicity_passed && u.channel_monotonicity_passed &&
            u.stationarity_passed, updates),
        states_finite=finite_tree((state.C, state.b, state.x, state.parity.q,
            state.parity.z, state.parity.dual)),
        trace_finite=all(finite_tree, updates),
        fixed_coordinates_exact=all(state.b[fixed] .== Float64.(problem.fixed_bits[fixed])) &&
            all(state.x[fixed] .== 1.0 .- 2.0 .* Float64.(problem.fixed_bits[fixed])) &&
            all(u -> !u.consensus_ran || u.fixed_bits_valid, updates),
        persistent_parity_state=state.parity.total_updates == state.steps == completed &&
            result.trace.update_attempts == length(updates),
        replicas_in_polytopes=replica_violations(plan, state) <= REPLICA_TOLERANCE,
        live_decoder_audit_zero=candidate.audit.zero,
        construction_decoder_audit_zero=case.construction_forbidden_call_audit.zero,
        within_update_budget=result.trace.iterations_run <= MAX_UPDATES,
        # The mean is a rounded sum over 5,100 rows, so it may fall a few 1e-13 below the minimum
        # when every weight is nearly one; the range test allows that rounding.
        weights_in_range=all(u -> weights_ok(u.bit_weight_min, u.bit_weight_mean) &&
            (!u.channel_ran || weights_ok(u.channel_weight_min, u.channel_weight_mean)), updates))
    numerical_gate_passed = all(values(checks))
    accepted_as_returned = result.termination_reason === :crc_accepted &&
        result.trace.first_accepted_iteration == result.trace.iterations_run
    correctness_gate_passed = result.accepted && accepted_as_returned && truth_regenerated &&
        evaluation.payload_errors == 0 && evaluation.framed_errors == 0 &&
        evaluation.coded_errors == 0 && evaluation.ldpc_syndrome == 0 &&
        evaluation.crc_valid && evaluation.fixed_bits_valid
    clean_first_word = result.trace.first_valid_iteration !== nothing &&
        result.trace.first_valid_iteration == result.trace.first_accepted_iteration
    gate_passed = ranking["ranking_gate_passed"] === true && numerical_gate_passed &&
        correctness_gate_passed

    # Registered non-gating diagnostics (truth allowed after the candidate).
    rows = map(enumerate(updates)) do (i, u)
        hard = i <= length(history) ? history[i] : nothing
        (; update=i, completed=u.completed, after_update=get(u, :after_update, NaN),
           after_b=u.after_b, after_C=get(u, :after_C, NaN),
           robust_fit=get(u, :after_update_terms, (; robust_fit=NaN)).robust_fit,
           quadratic_fit=get(u, :after_update_terms, (; quadratic_fit=NaN)).quadratic_fit,
           bit_weight_mean=u.bit_weight_mean, bit_weight_min=u.bit_weight_min,
           bit_weights_below_half=u.bit_weights_below_half,
           channel_weight_mean=get(u, :channel_weight_mean, NaN),
           channel_weight_min=get(u, :channel_weight_min, NaN),
           bit_sweeps=u.bit_sweeps, bit_kkt=u.bit_final_kkt.maximum_projected_residual,
           channel_relative_kkt=get(u, :maximum_relative_kkt, NaN),
           primal_rms=get(u, :primal_rms, NaN), dual_rms=get(u, :dual_rms, NaN),
           integrality_max=get(u, :integrality_max, NaN),
           maximum_abs_b_minus_z=get(u, :maximum_abs_b_minus_z, NaN),
           hard_ldpc_syndrome=hard === nothing ? -1 : JR.JC.syndrome_weight(plan, hard),
           hard_crc_valid=hard === nothing ? false :
               R.acceptance_predicate(case.candidate, case.code, hard, PAYLOAD_BITS),
           distance_to_truth=hard === nothing ? -1 : count(hard .!= truth),
           distance_to_retained_wrong=hard === nothing ? -1 : count(hard .!= words.wrong))
    end
    write_rows(joinpath(stage, "updates.csv"), rows)
    first_ldpc_valid_crc_invalid = something(findfirst(r -> r.hard_ldpc_syndrome == 0 &&
        !r.hard_crc_valid, rows), -1)
    profiles = Dict{String,Any}()
    if !(evaluation.coded_errors == 0)
        truth_profile = JR.profile(problem, plan, truth, CONFIG;
            tolerance=PROFILE_TOLERANCE, max_iterations=PROFILE_MAX_ITERATIONS)
        for (label, candidate_word) in (("returned", word),
                                        ("terminal", isempty(history) ? word : last(history)))
            feasibility = word_feasibility(problem, plan, candidate_word)
            if feasibility.syndrome == 0 && feasibility.fixed_bits_valid
                p = JR.profile(problem, plan, candidate_word, CONFIG;
                    start_C=truth_profile.state.C, tolerance=PROFILE_TOLERANCE,
                    max_iterations=PROFILE_MAX_ITERATIONS)
                profiles[label] = merge(profile_summary(p),
                    Dict("profiled_gap" => p.after.loss - truth_profile.after.loss,
                         "gap_robust_fit" => p.robust_fit - truth_profile.robust_fit,
                         "gap_anchor" => p.anchor - truth_profile.anchor,
                         "gap_smoothness" => p.smoothness - truth_profile.smoothness,
                         "truth_profile_numerical_passed" => profile_numerical(truth_profile),
                         "coded_errors" => count(candidate_word .!= truth)))
            else
                profiles[label] = Dict("ldpc_syndrome" => feasibility.syndrome,
                    "profiled" => false, "coded_errors" => count(candidate_word .!= truth))
            end
        end
    end
    write_toml(joinpath(stage, "jade_trace.toml"), Dict{String,Any}(
        "corrected_sample_sha256" => case.hashes.corrected,
        "payload_errors" => jade.errors, "crc_valid" => jade.crc_valid,
        "syndrome" => jade.syndrome, "known_bits_valid" => jade.known_bits_valid,
        "codeword_valid" => jade.codeword_valid, "strict_accepted" => jade.strict_accepted,
        "cfo" => jade.cfo, "elapsed_seconds" => jade.seconds,
        "allocated_bytes" => jade.allocated_bytes, "gating" => false))
    Dict{String,Any}(
        "gate_passed" => gate_passed,
        "ranking_gate_passed" => ranking["ranking_gate_passed"],
        "numerical_gate_passed" => numerical_gate_passed,
        "numerical_checks" => checks,
        "correctness_gate_passed" => correctness_gate_passed,
        "accepted_as_returned" => accepted_as_returned,
        "clean_first_word" => clean_first_word,
        "truth_regenerated" => truth_regenerated,
        "accepted" => result.accepted,
        "first_valid_update" => something(result.trace.first_valid_iteration, -1),
        "first_accepted_update" => something(result.trace.first_accepted_iteration, -1),
        "acceptance_checks" => result.trace.acceptance_checks,
        "updates_run" => result.trace.iterations_run,
        "termination_reason" => string(result.termination_reason),
        "numerical_status" => string(result.numerical_status),
        "numerical_reason" => string(result.numerical_reason),
        "evaluation" => evaluation,
        "final_primal_rms" => something(result.trace.final_primal_rms, NaN),
        "final_dual_rms" => something(result.trace.final_dual_rms, NaN),
        "final_integrality_rms" => something(result.trace.final_integrality_rms, NaN),
        "final_integrality_max" => something(result.trace.final_integrality_max, NaN),
        "final_maximum_abs_b_minus_z" =>
            something(result.trace.final_maximum_abs_b_minus_z, NaN),
        "first_update_ldpc_valid_crc_invalid" => first_ldpc_valid_crc_invalid,
        "post_run_profiles" => profiles,
        "candidate_elapsed_seconds" => candidate.seconds,
        "candidate_allocated_bytes" => candidate.bytes,
        "measured_work_started" => true,
        "jade_reporting_control" => Dict("payload_errors" => jade.errors,
            "crc_valid" => jade.crc_valid, "syndrome" => jade.syndrome,
            "strict_accepted" => jade.strict_accepted, "elapsed_seconds" => jade.seconds,
            "gating" => false),
        "warmup" => warm,
        "archived_words_opened_before_candidate" => false)
end

function run_anchor()
    provenance = preflight()
    stage = stage_path(RESULT_ROOT, "anchor")
    ranking = verified_ranking(provenance, stage)
    completion = run_stage(stage, provenance, Dict{String,Any}(
            "ranking_stage" => ranking["identity_comparison"]["ranking_stage"],
            "ranking_completion_sha256" =>
                sha_file(joinpath(ranking_stage_path(), "completion.toml")),
            "identity_comparison" => ranking["identity_comparison"],
            "re_execution" => basename(stage) != "anchor")) do stage
        case = R.reconstruct_frozen_case(R.EXPECTED_CONFIG_PATH, R.EXPECTED_DATA_DIR)
        warm = Base.invokelatest(warmup, case)
        record = Base.invokelatest(anchor_body, stage, case, ranking, warm)
        record["case"] = case_record(case)
        record
    end
    println("anchor complete: gate_passed=", completion["gate_passed"],
        " accepted=", completion["accepted"],
        " coded_errors=", completion["evaluation"].coded_errors,
        " updates=", completion["updates_run"])
    completion
end

function main(args)
    length(args) == 1 && args[1] in ("ranking", "anchor") ||
        error("usage: run_joint_cbz_robust_001.jl ranking|anchor")
    assert_invocation(args[1])
    args[1] == "ranking" ? run_ranking() : run_anchor()
end

end # module

if abspath(PROGRAM_FILE) == @__FILE__
    ROBUST001Runner.main(ARGS)
end
