#!/usr/bin/env julia

# Exact-check-degree comparison for the Red-1/hydrophone-1 replay.  The
# historical configuration is validated unchanged, then only the LDPC graph
# construction is replaced in memory.  Within a degree arm, JADE and Jcade
# share the same code object, transmitted samples, replay, noise, and acquired
# waveform.

include(joinpath(@__DIR__, "run_paired.jl"))

const DEGREE_CORE = JadeJcade.ReceiverCore
const CHECK_DEGREES = (2, 3, 4, 5, 6, 7, 8, 10, 12)
const DEGREE_SNRS = collect(0.0:2.0:18.0)
const DEGREE_FRAMES = collect(1:47)
const JCADE_PARITY_SHAPE = Symbol(get(ENV,"JCADE_PARITY_SHAPE","product"))
const JCADE_ROOT_SMOOTHING = parse(Float64,
    get(ENV,"JCADE_ROOT_SMOOTHING","1e-6"))
const JCADE_PARITY_PRECONDITIONER = Symbol(get(
    ENV,"JCADE_PARITY_PRECONDITIONER","degree_bound"))
const JCADE_PARITY_GRADIENT_MODEL = Symbol(
    get(ENV,"JCADE_PARITY_GRADIENT_MODEL","power"))
const JCADE_PARITY_GRADIENT_REGULARIZATION = parse(Float64,
    get(ENV,"JCADE_PARITY_GRADIENT_REGULARIZATION","0.02"))
const JCADE_PARITY_GRADIENT_EXPONENT = parse(Float64,
    get(ENV,"JCADE_PARITY_GRADIENT_EXPONENT","1.0"))
const JCADE_PARITY_GRADIENT_MIX = parse(Float64,
    get(ENV,"JCADE_PARITY_GRADIENT_MIX","0.0"))
const JCADE_PARITY_GRADIENT_SCOPE = Symbol(
    get(ENV,"JCADE_PARITY_GRADIENT_SCOPE","all_checks"))
const JCADE_PARITY_GRADIENT_WARMUP_EXPONENT = parse(Float64,
    get(ENV,"JCADE_PARITY_GRADIENT_WARMUP_EXPONENT","1.0"))
const JCADE_PARITY_GRADIENT_WARMUP_STEPS = parse(Int,
    get(ENV,"JCADE_PARITY_GRADIENT_WARMUP_STEPS","0"))
const JCADE_PARITY_VERTEX_MARGIN_MIX = parse(Float64,
    get(ENV,"JCADE_PARITY_VERTEX_MARGIN_MIX","0.0"))
const JCADE_PARITY_WEIGHT = parse(Float64,
    get(ENV,"JCADE_PARITY_WEIGHT","8.0"))
const JCADE_PROJECTED_GRADIENT_STEPS = parse(Int,
    get(ENV,"JCADE_PROJECTED_GRADIENT_STEPS","200"))
function parse_boolean_environment(name, default=false)
    raw = lowercase(strip(get(ENV,name,string(default))))
    raw == "true" && return true
    raw == "false" && return false
    throw(ArgumentError("$name must be true or false"))
end
const EDGE_BELIEF_ENABLED = parse_boolean_environment(
    "EDGE_BELIEF_ENABLED",false)
function selected_edge_gradient_adapter()
    legacy_default = EDGE_BELIEF_ENABLED ? "edge_belief" : "none"
    selected = Symbol(lowercase(strip(get(
        ENV,"EDGE_GRADIENT_ADAPTER",legacy_default))))
    selected in (:none, :edge_belief, :edge_fixed_point) ||
        throw(ArgumentError(
            "EDGE_GRADIENT_ADAPTER must be none, edge_belief, or edge_fixed_point"))
    EDGE_BELIEF_ENABLED && selected !== :edge_belief &&
        throw(ArgumentError(
            "EDGE_BELIEF_ENABLED=true conflicts with EDGE_GRADIENT_ADAPTER=$selected"))
    selected
end
const EDGE_GRADIENT_ADAPTER = selected_edge_gradient_adapter()
const EDGE_BELIEF_SELECTED = EDGE_GRADIENT_ADAPTER === :edge_belief
const EDGE_FIXED_POINT_SELECTED = EDGE_GRADIENT_ADAPTER === :edge_fixed_point
const EDGE_GRADIENT_SELECTED = EDGE_GRADIENT_ADAPTER !== :none
const EDGE_BELIEF_SWEEPS = EDGE_BELIEF_SELECTED ?
    parse(Int,get(ENV,"EDGE_BELIEF_SWEEPS","32")) : 32
const EDGE_BELIEF_TEMPERATURE = EDGE_BELIEF_SELECTED ? parse(Float64,
    get(ENV,"EDGE_BELIEF_TEMPERATURE","1.0")) : 1.0
const EDGE_BELIEF_PRIMAL_STEP = EDGE_BELIEF_SELECTED ? parse(Float64,
    get(ENV,"EDGE_BELIEF_PRIMAL_STEP","0.04")) : 0.04
const EDGE_BELIEF_DUAL_STEP = EDGE_BELIEF_SELECTED ? parse(Float64,
    get(ENV,"EDGE_BELIEF_DUAL_STEP","0.08")) : 0.08
const EDGE_BELIEF_PENALTY = EDGE_BELIEF_SELECTED ? parse(Float64,
    get(ENV,"EDGE_BELIEF_PENALTY","1.0")) : 1.0
const EDGE_BELIEF_PROBABILITY_FLOOR = EDGE_BELIEF_SELECTED ? parse(Float64,
    get(ENV,"EDGE_BELIEF_PROBABILITY_FLOOR","1e-12")) : 1e-12
const EDGE_BELIEF_POSTERIOR_CLIP = EDGE_BELIEF_SELECTED ? parse(Float64,
    get(ENV,"EDGE_BELIEF_POSTERIOR_CLIP","20.0")) : 20.0
const EDGE_BELIEF_ALGORITHM = EDGE_BELIEF_SELECTED ? Symbol(get(
    ENV,"EDGE_BELIEF_ALGORITHM","mirror_prox")) : :simultaneous
const EDGE_BELIEF_PROFILE = EDGE_BELIEF_SELECTED ? Symbol(get(
    ENV,"EDGE_BELIEF_PROFILE",
    EDGE_BELIEF_ALGORITHM === :mirror_prox ? "bethe" :
    "convex_local_polytope")) : :convex_local_polytope
const EDGE_BELIEF_SOURCE = joinpath(@__DIR__,"edge_belief_gradient.jl")
if EDGE_BELIEF_SELECTED
    isfile(EDGE_BELIEF_SOURCE) || error(
        "edge-belief source not found: $EDGE_BELIEF_SOURCE")
    include(EDGE_BELIEF_SOURCE)
end
const EDGE_FIXED_POINT_ITERATIONS = EDGE_FIXED_POINT_SELECTED ? parse(Int,
    get(ENV,"EDGE_FIXED_POINT_ITERATIONS","64")) : 64
const EDGE_FIXED_POINT_INITIAL_STEP = EDGE_FIXED_POINT_SELECTED ? parse(Float64,
    get(ENV,"EDGE_FIXED_POINT_INITIAL_STEP","1.0")) : 1.0
const EDGE_FIXED_POINT_ARMIJO = EDGE_FIXED_POINT_SELECTED ? parse(Float64,
    get(ENV,"EDGE_FIXED_POINT_ARMIJO","1e-4")) : 1e-4
const EDGE_FIXED_POINT_BACKTRACKS = EDGE_FIXED_POINT_SELECTED ? parse(Int,
    get(ENV,"EDGE_FIXED_POINT_BACKTRACKS","16")) : 16
const EDGE_FIXED_POINT_RESIDUAL_TOLERANCE = EDGE_FIXED_POINT_SELECTED ?
    parse(Float64,get(ENV,"EDGE_FIXED_POINT_RESIDUAL_TOLERANCE","1e-8")) :
    1e-8
const EDGE_FIXED_POINT_GRADIENT_TOLERANCE = EDGE_FIXED_POINT_SELECTED ?
    parse(Float64,get(ENV,"EDGE_FIXED_POINT_GRADIENT_TOLERANCE","1e-8")) :
    1e-8
const EDGE_FIXED_POINT_DIAGONAL_FLOOR = EDGE_FIXED_POINT_SELECTED ?
    parse(Float64,get(ENV,"EDGE_FIXED_POINT_DIAGONAL_FLOOR","1e-8")) : 1e-8
const EDGE_FIXED_POINT_Q_CLIP = EDGE_FIXED_POINT_SELECTED ? parse(Float64,
    get(ENV,"EDGE_FIXED_POINT_Q_CLIP","20.0")) : 20.0
const EDGE_FIXED_POINT_POSTERIOR_CLIP = EDGE_FIXED_POINT_SELECTED ?
    parse(Float64,get(ENV,"EDGE_FIXED_POINT_POSTERIOR_CLIP","20.0")) : 20.0
const EDGE_FIXED_POINT_SOURCE = joinpath(
    @__DIR__,"edge_fixed_point_gradient.jl")
if EDGE_FIXED_POINT_SELECTED
    isfile(EDGE_FIXED_POINT_SOURCE) || error(
        "edge fixed-point source not found: $EDGE_FIXED_POINT_SOURCE")
    include(EDGE_FIXED_POINT_SOURCE)
end
function optional_temperature_tuple()
    raw = strip(get(ENV,"JCADE_INITIALIZATION_TEMPERATURES",""))
    isempty(raw) && return nothing
    Tuple(parse.(Float64,split(raw,',')))
end
const JCADE_INITIALIZATION_TEMPERATURES = optional_temperature_tuple()
const JCADE_CRC_EARLY_EXIT = parse_boolean_environment(
    "JCADE_CRC_EARLY_EXIT",false)
const JCADE_LABEL = EDGE_BELIEF_SELECTED ?
    EDGE_BELIEF_ALGORITHM === :mirror_prox ?
        "jcade_edge_belief_mirror_prox" : "jcade_edge_belief" :
    EDGE_FIXED_POINT_SELECTED ? "jcade_edge_fixed_point" :
    JCADE_PARITY_GRADIENT_MODEL === :checkwise_normalized ?
    "jcade_checkwise_normalized" :
    JCADE_PARITY_GRADIENT_MODEL === :rational_softsign ?
    "jcade_rational_softsign" :
    JCADE_PARITY_GRADIENT_MODEL === :regularized_power ?
    "jcade_regularized_power" : JCADE_PARITY_GRADIENT_MIX > 0 ?
    JCADE_PARITY_GRADIENT_SCOPE === :violated_checks ?
    "jcade_violated_tempered_leave_one" :
    "jcade_tempered_leave_one" : JCADE_PARITY_SHAPE === :product ?
    "jcade_product" : JCADE_PARITY_SHAPE === :smoothed_signed_sqrt ?
    "jcade_signed_root_$(JCADE_PARITY_PRECONDITIONER)" :
    JCADE_PARITY_SHAPE === :violated_signed_sqrt ?
    "jcade_violated_signed_root" : "jcade_product_vertex_margin"
const DEGREE_RECEIVERS = ("jade_bp", JCADE_LABEL)
const DEGREE_VARIABLE = Dict(
    2 => 1, 3 => 2, 4 => 3, 5 => 4, 6 => 4, 7 => 5,
    8 => 6, 10 => 7, 12 => 9)
const DEGREE_COLUMN_DISTRIBUTION = Dict(
    2 => "1x1/1x2",
    3 => "3x2/1x3",
    4 => nothing,
    5 => "1x3/3x4",
    6 => "1x4/1x5",
    7 => "3x5/1x6",
    8 => "1x5/10198x6/1x7",
    10 => "1x7/1x8",
    12 => nothing,
)
const EXPECTED_EDGES = Dict(
    2 => 15_300, 3 => 22_950, 4 => 30_600, 5 => 38_250,
    6 => 45_900, 7 => 53_550,
    8 => 61_200, 10 => 76_500, 12 => 91_800)
const EXPECTED_CHECK_HISTOGRAMS = Dict(
    2 => Dict("2" => 7_650),
    3 => Dict("3" => 7_650),
    4 => Dict("4" => 7_650),
    5 => Dict("5" => 7_650),
    6 => Dict("6" => 7_650),
    7 => Dict("7" => 7_650),
    8 => Dict("8" => 7_650),
    10 => Dict("10" => 7_650),
    12 => Dict("12" => 7_650),
)
const EXPECTED_VARIABLE_HISTOGRAMS = Dict(
    2 => Dict("1" => 5_100, "2" => 5_100),
    3 => Dict("2" => 7_650, "3" => 2_550),
    4 => Dict("3" => 10_200),
    5 => Dict("3" => 2_550, "4" => 7_650),
    6 => Dict("4" => 5_100, "5" => 5_100),
    7 => Dict("5" => 7_650, "6" => 2_550),
    8 => Dict("5" => 1, "6" => 10_198, "7" => 1),
    10 => Dict("7" => 5_100, "8" => 5_100),
    12 => Dict("9" => 10_200),
)
const EXPECTED_FOUR_CYCLES = Dict(
    2 => 0, 3 => 0, 4 => 7, 5 => 29, 6 => 80, 7 => 168,
    8 => 311, 10 => 901,
    12 => 1_970)
const EXPECTED_MAX_CHECK_PAIR_OVERLAP = Dict(
    2 => 1, 3 => 1, 4 => 2, 5 => 2, 6 => 2, 7 => 2,
    8 => 2, 10 => 3, 12 => 3)
const EXPECTED_PCHK_HASHES = Dict(
    2 => "22269031b711cffbb9adbe9fe9e07570cf567f7ff13a3fd9beec136392dfc1ef",
    3 => "8f439c5c9b62081b71ee973019d728845be8075e59bba66847aac095a5760e16",
    5 => "f1d884afb2e90a3e2672a653a0c55d514211a46bf3186472c03ef9c8a241aa4c",
    6 => "8125d001dc71b4d112ceab113f7a5c6c6fb5cbad7f8354e2722c33bbe4c1a5f6",
    7 => "fea80ce3e4bfb252780e6ded249437a115a0f11fbadd0eda1622ac6a0bd05ed7",
    8 => "a1d63f571bede35bd4d1a2248fbd989e691c7464b9f30b9d7fdee968a225eb38",
    10 => "fb8e4599f9f3a0886f886e331ea1c1f66eebf62d15effc89f82259ee9e7be115",
)
const EXPECTED_LDPC_TOOL_HASHES = Dict(
    "make-ldpc" => (;
        linux="fa8b613a7297977858bdeaf44cc9c3fa9f49d90ed7c294b23330b36041716a23",
        windows="a29de9062691dd00064c7626f25d98c745b67730d707c8ae8cde0a7c34f99a11"),
    "make-gen" => (;
        linux="5af29a291985b334ac312a2b3314d02d3538e2de438b077ccf26858da4c78fa8",
        windows="2e722f955e40c77ac42a5c6126ceb9985677b6af871630bd9da81aa562b22087"),
    "print-pchk" => (;
        linux="1f573dab0d4de11ca77054700b32943ec389806929305836b223457620919d53",
        windows="7f3b1496f95ec4669e612ad0f7c0bf141517a00481dc5e5d7ae76a6dd0391df9"),
)
const DEGREE_CUSTOM_CODE_CACHE = Dict{Tuple,Any}()
const EXPECTED_GRAPH_HASHES = Dict(
    2 => (;
        parity="048312f3000d13f7d3e3b6fe28ce4d5c7a4b981f91340de916163b6c5fb1f5c6",
        generator="72e9adce2e941371e72f8b8cc1b1e96070ccb02a39d402f4f210c9f666ade59c",
        systematic="2f775d9e845293907dc58ceca4b642ab01d6fd231722d6c4c30c4183e9ca6766",
        inverse="0111a17a39252ae1c9bec3b7e66fc700e3c607a2024b4618a06f6982d09f48e0"),
    3 => (;
        parity="3792023d22c4d97b75d8e5acb312a18bcd79824dc629ac0af587b167c2b2971c",
        generator="e048afb21e361535038eb635bd4970d21789a81af6f0fc1ef9371af1625bfc3a",
        systematic="6de901447e00f25e7c8a090079cdeac9f8673077cca21c7539468cde7390d8b2",
        inverse="772d76392352e3f40d8180d82cb75b79bb2bdf9550e72677ef52de6e5c78f7c5"),
    4 => (;
        parity="248c57587919ff0211280d8e2150481706b27ae9c26b66365cd4cb06cf7c4624",
        generator="3797c9289b575814aa8d7d526fcb1fd32588cfd5abac0290d3a9dbee0256ccec",
        systematic="50d033e85312ebbe9b141cf65f4d8875008086f315e3d022e5a9472c4f3cbf62",
        inverse="bd0db1b90143c033e2a6ef42aa87811e309e339d4b5a11221ec16b87751b8644"),
    5 => (;
        parity="b14edeb35eb7c69899a1d3134ab94a7c07f512f65e3bae40a457d032304ac33e",
        generator="462ae4d29ff36479af259391a6805b0ecfefe46554ebf4842b9f3c217536e523",
        systematic="31e4b7bdaf65b8f80be510a071c4c13fa6ffb255df4b3ab53f51115915f0fb6a",
        inverse="b7d6ce07c3143f2a9ef142b07217305d7f2994979d8f0a55249b2df57f88bdaa"),
    6 => (;
        parity="6170cb3426ca3ea816f1ae6f07074b93792dc72b4ed895727fe32dcc2d3c1fa5",
        generator="dd41c1f1c7d1e7209f7bdcf7219cdd1c8cb1eee5f6b32189223d98a5c9509d9b",
        systematic="4e5a2086b949411a29260ff0478fc5b7a078bdf1ba5954343f124f77e0ee4a08",
        inverse="41d490a0818142b806d1c1b4b3f2bbaffa911a8d8c869e286872d0960c57ac6a"),
    7 => (;
        parity="3eda6c513f1ccf9633842df12abed7748ee7f56946105a9ca57b8505ae348f0f",
        generator="1a65219d30e2583fb98ba195522fd5ae53814951d78814a15632686205c9949d",
        systematic="9c5170deed44a7aa8eaa2e62f2ab21b485e38d1f315851ac5db5c50404c3eb9c",
        inverse="2cf992891dc864641d1d749eb63b8f6c2b0161f8ab3b164eb8a56485e1f2da2f"),
    8 => (;
        parity="8c031774ea834ca6fff688060f2eddbbed9db9719349de3f3c985ba7976db3aa",
        generator="f8596d6a298a99920c0bce834a97c51d129d7052078c10f6826dbd1a705c8cea",
        systematic="a3020350a176b7ea162420e59f837fdbbe3d73b0a2b3670a4a7519a8b9db9280",
        inverse="67d86fef1f962efbd9780469cbef9287f2c18cdd4fa2e45b63e62ff91c17708e"),
    10 => (;
        parity="79acf6e6e31712629f7724782132df130d34380d9b6ef387743d1602014b7996",
        generator="a622c1b37318e165351a3215635964c17245049c4a4318efdd0620472be72817",
        systematic="b702ce503c08944db131c2115c416d3cdf897829b11f26763ec09b268702994d",
        inverse="945ee26725ddae1b200b222900d3740091ded9e923bfd36f4413ecf2681e3c73"),
    12 => (;
        parity="496d013f492e6a102710c1e0def75bad008523fe2e74372532d4fe64e91188aa",
        generator="cead1314fe45e770c312c6bf85e7c8c4c845714a63bfccb8a85eb359f53640c1",
        systematic="194fe98610c559cfa4eda10fb8e1b04dfbb1b888d83dd5b875129c355debe917",
        inverse="89723ae5e974063207db6afadaef0443cbcb05821b7c654b44e36b5dab50ca36"),
)
const EXPECTED_SOURCE_BASE = strip(get(ENV,"JADEJCADE_SOURCE_BASE",""))
const EXPECTED_SONIQUE = "590347bb8fb09af2e8b4f8bd5d7322a411853a1e"
const EXPECTED_CONFIG_SHA256 =
    "fb7ebac0ec3c8dc4824538c03e0fe64ad7af4bdb6c7fc8588658bc9d290323cf"
const EXPECTED_CAPTURE_SHA256 =
    "09556b49e453a351f72b5c71435aab0048f68a80ab3b926ca4353dab47e89c45"
const DEGREE_USAGE = "usage: run_check_degree_curve.jl CONFIG DATA_DIR OUTPUT " *
    "--check-degree {2|3|4|5|6|7|8|10|12} [--frame-shard INDEX/COUNT] " *
    "[--frames LIST] [--snrs LIST]"

function degree_spec(check_degree::Integer)
    dc = Int(check_degree)
    dc in CHECK_DEGREES || throw(ArgumentError(
        "check degree must be one of $(collect(CHECK_DEGREES)), got $dc"))
    (; check_degree=dc, variable_degree=DEGREE_VARIABLE[dc],
       column_degree_distribution=DEGREE_COLUMN_DISTRIBUTION[dc],
       edges=EXPECTED_EDGES[dc], method=:evenboth, no4cycle=false)
end

function degree_options(settings, check_degree::Integer)
    spec = degree_spec(check_degree)
    options = receiver_options(settings.modem)
    options[:ldpc_method] = spec.method
    options[:ldpc_npc] = spec.variable_degree
    options[:ldpc_no4cycle] = spec.no4cycle
    options
end

function degree_histogram(values)
    result = Dict{String,Int}()
    for value in values
        key = string(Int(value))
        result[key] = get(result, key, 0) + 1
    end
    result
end

function four_cycle_evidence(code)
    # A Tanner four-cycle is a pair of checks sharing a pair of variables.
    # Count shared variables for every check pair using the variable adjacency.
    overlaps = Dict{Tuple{Int,Int},Int}()
    for edges in code.var_edges
        checks = first.(edges)
        for left in 1:length(checks)-1, right in left+1:length(checks)
            pair = checks[left] < checks[right] ?
                (checks[left], checks[right]) : (checks[right], checks[left])
            overlaps[pair] = get(overlaps, pair, 0) + 1
        end
    end
    cycles = sum(value * (value - 1) ÷ 2 for value in values(overlaps))
    maximum_overlap = maximum(values(overlaps); init=0)
    (; count=cycles, maximum_check_pair_overlap=maximum_overlap)
end

function codeword_syndrome(code, word)
    count(check -> isodd(count(variable -> word[variable], check)),
          code.check_vars)
end

function graph_evidence(receiver, support, check_degree::Integer;
                        construction=nothing)
    spec = degree_spec(check_degree)
    code = DEGREE_CORE._code(receiver)
    check_degrees = length.(code.check_vars)
    variable_degrees = length.(code.var_edges)
    check_histogram = degree_histogram(check_degrees)
    variable_histogram = degree_histogram(variable_degrees)
    edges = sum(check_degrees)
    check_histogram == EXPECTED_CHECK_HISTOGRAMS[spec.check_degree] ||
        error("check-degree histogram changed: $check_histogram")
    variable_histogram == EXPECTED_VARIABLE_HISTOGRAMS[spec.check_degree] ||
        error("variable-degree histogram changed: $variable_histogram")
    edges == spec.edges || error("graph edge count changed: $edges")
    code.method == String(spec.method) || error("graph method changed")
    code.npc == spec.variable_degree || error("graph column degree changed")
    !code.no4cycle || error("exact regular graph unexpectedly requested relocation")
    cycles = four_cycle_evidence(code)
    cycles.count == EXPECTED_FOUR_CYCLES[spec.check_degree] ||
        error("four-cycle count changed: $(cycles.count)")
    cycles.maximum_check_pair_overlap ==
        EXPECTED_MAX_CHECK_PAIR_OVERLAP[spec.check_degree] ||
        error("maximum check-pair overlap changed")

    probe = rand(MersenneTwister(71_000 + spec.check_degree), Bool, code.k)
    encoded = DEGREE_CORE._encode(code, probe)
    codeword_syndrome(code, encoded) == 0 ||
        error("deterministic encoded probe violates a parity check")
    systematic = encoded[code.invperm[(code.n-code.k+1):code.n]]
    systematic == probe || error("systematic-coordinate recovery changed")

    identity = code_evidence(receiver, support)
    expected_hashes = EXPECTED_GRAPH_HASHES[spec.check_degree]
    identity.parity_sha256 == expected_hashes.parity ||
        error("parity-check matrix hash changed")
    identity.generator_sha256 == expected_hashes.generator ||
        error("generator matrix hash changed")
    identity.systematic_permutation_sha256 == expected_hashes.systematic ||
        error("systematic permutation hash changed")
    identity.inverse_systematic_permutation_sha256 == expected_hashes.inverse ||
        error("inverse systematic permutation hash changed")

    column_distribution = spec.column_degree_distribution
    if column_distribution === nothing
        construction === nothing || error("unexpected custom graph construction")
        pchk_sha256 = ""
        rank_certification = "legacy pinned scalar-degree construction"
        make_gen_stderr = ""
    else
        construction === nothing && error("missing custom graph construction evidence")
        construction.column_degree_distribution == column_distribution ||
            error("column-degree distribution changed")
        construction.pchk_sha256 == EXPECTED_PCHK_HASHES[spec.check_degree] ||
            error("parity-check artifact hash changed")
        construction.redundant_checks == 0 ||
            error("custom parity-check matrix is rank deficient")
        pchk_sha256 = construction.pchk_sha256
        rank_certification = construction.rank_certification
        make_gen_stderr = construction.make_gen_stderr
    end

    merge(identity, (;
        check_degree=spec.check_degree,
        variable_degree=spec.variable_degree,
        column_degree_distribution=something(column_distribution, "scalar $(spec.variable_degree)"),
        edges,
        check_degree_histogram=check_histogram,
        variable_degree_histogram=variable_histogram,
        check_degree_min=minimum(check_degrees),
        check_degree_max=maximum(check_degrees),
        check_degree_mean=sum(check_degrees)/length(check_degrees),
        variable_degree_min=minimum(variable_degrees),
        variable_degree_max=maximum(variable_degrees),
        variable_degree_mean=sum(variable_degrees)/length(variable_degrees),
        four_cycle_count=cycles.count,
        maximum_check_pair_overlap=cycles.maximum_check_pair_overlap,
        four_cycles_removed=false,
        check_regular=length(check_histogram) == 1,
        variable_regular=length(variable_histogram) == 1,
        graph_regular=length(check_histogram) == 1 && length(variable_histogram) == 1,
        pchk_sha256, rank_certification, make_gen_stderr,
        encoded_probe_seed=71_000 + spec.check_degree,
        encoded_probe_syndrome=0,
        systematic_probe_recovered=true,
        rank_evidence=:dense_systematic_generator_constructed))
end

function physical_layout_evidence(receiver, fs, support)
    [(
        symbol=index,
        active_sha256=sha_indices(layout.active),
        pilot_indices_sha256=sha_indices(layout.pilot_idx),
        data_indices_sha256=sha_indices(layout.data_idx),
        pilot_symbols_sha256=support.sha_signal(layout.pilot_syms),
        active_count=length(layout.active),
        pilot_count=length(layout.pilot_idx),
        data_count=length(layout.data_idx),
    ) for (index, layout) in enumerate(
        DEGREE_CORE._frame_layouts(receiver, fs))]
end

function degree_source_state(support)
    relative = String[
        "Project.toml",
        joinpath("experiments", "jade_red12", "plan.toml"),
        joinpath("experiments", "jade_red12", "run_paired.jl"),
        joinpath("experiments", "jade_red12", "run_check_degree_curve.jl"),
    ]
    EDGE_BELIEF_SELECTED && push!(relative,
        joinpath("experiments", "jade_red12", "edge_belief_gradient.jl"))
    EDGE_FIXED_POINT_SELECTED && push!(relative,
        joinpath("experiments", "jade_red12", "edge_fixed_point_gradient.jl"))
    degree_test = joinpath("experiments", "jade_red12",
                           "test_check_degree_curve.jl")
    isfile(joinpath(REPOSITORY_ROOT,degree_test)) && push!(relative,degree_test)
    summary = joinpath("experiments", "jade_red12",
                       "summarize_check_degree_curve.py")
    isfile(joinpath(REPOSITORY_ROOT, summary)) && push!(relative, summary)
    append!(relative, [
        joinpath("tools", "ldpc", "make-ldpc"),
        joinpath("tools", "ldpc", "make-gen"),
        joinpath("tools", "ldpc", "print-pchk"),
        joinpath("tools", "ldpc", "src", "make-ldpc.c"),
        joinpath("tools", "ldpc", "src", "make-gen.c"),
        joinpath("tools", "ldpc", "src", "print-pchk.c"),
    ])
    for name in keys(EXPECTED_LDPC_TOOL_HASHES)
        selected = relpath(JadeJcade.LDPC._tool(name), REPOSITORY_ROOT)
        selected in relative || push!(relative, selected)
    end
    for (root, _, names) in walkdir(joinpath(REPOSITORY_ROOT, "src"))
        for name in names
            endswith(name, ".jl") || continue
            push!(relative, relpath(joinpath(root, name), REPOSITORY_ROOT))
        end
    end
    files = [(; path=joinpath(REPOSITORY_ROOT, path), relative_path=path,
        sha256=support.sha_file(joinpath(REPOSITORY_ROOT, path)),
        archive=joinpath("source", "JadeJcade", path))
        for path in sort!(relative)]
    status = git_output(REPOSITORY_ROOT, "status", "--porcelain=v1",
                        "--untracked-files=all")
    (; head=git_output(REPOSITORY_ROOT, "rev-parse", "HEAD"),
       dirty=!isempty(status), status, files)
end

function degree_sha_file(path)
    open(path, "r") do io
        bytes2hex(SHA.sha256(io))
    end
end

function redundant_check_count(make_gen_stderr::AbstractString)
    result = match(r"Parity check matrix has ([0-9]+) redundant checks"i,
                   make_gen_stderr)
    result === nothing ? 0 : parse(Int, only(result.captures))
end

function exact_check_degree_code(options, spec)
    distribution = spec.column_degree_distribution
    distribution === nothing && error("custom degree distribution is required")
    for (name, expected_hashes) in EXPECTED_LDPC_TOOL_HASHES
        path = JadeJcade.LDPC._tool(name)
        expected = Sys.iswindows() ? expected_hashes.windows : expected_hashes.linux
        degree_sha_file(path) == expected || error("LDPC tool changed: $name")
    end
    k = Int(options[:ldpc_k])
    n = Int(options[:ldpc_n])
    seed = Int(options[:ldpc_seed])
    m = n - k
    method = String(spec.method)
    cache_key = (k, n, seed, method, distribution, spec.no4cycle)
    haskey(DEGREE_CUSTOM_CODE_CACHE, cache_key) &&
        return DEGREE_CUSTOM_CODE_CACHE[cache_key]
    built = mktempdir(prefix="jade-dc$(spec.check_degree)-") do directory
        pchk = joinpath(directory, "degree.pchk")
        gen = joinpath(directory, "degree.gen")
        htxt = joinpath(directory, "degree.H")
        Base.run(JadeJcade.LDPC._tool_command(
            "make-ldpc", pchk, string(m), string(n), string(seed),
            method, distribution))
        stderr_buffer = IOBuffer()
        Base.run(pipeline(JadeJcade.LDPC._tool_command(
            "make-gen", pchk, gen, "dense"); stderr=stderr_buffer))
        make_gen_stderr = String(take!(stderr_buffer))
        redundant_checks = redundant_check_count(make_gen_stderr)
        redundant_checks == 0 || error(
            "degree-$(spec.check_degree) graph has $redundant_checks redundant checks")
        open(htxt, "w") do io
            Base.run(pipeline(JadeJcade.LDPC._tool_command(
                "print-pchk", pchk); stdout=io))
        end
        pchk_sha256 = degree_sha_file(pchk)
        pchk_sha256 == EXPECTED_PCHK_HASHES[spec.check_degree] ||
            error("degree-$(spec.check_degree) pchk hash changed")
        icols, generator = JadeJcade.LDPC.generator(gen)
        H = BitMatrix(JadeJcade.LDPC.read_H(htxt, m, n))
        check_vars, var_edges = DEGREE_CORE._build_graph(H)
        code = DEGREE_CORE._Code(k, n, spec.variable_degree, method, seed,
            spec.no4cycle, icols, BitMatrix(generator), H, check_vars,
            var_edges, invperm(icols))
        construction = (;
            column_degree_distribution=distribution,
            pchk_sha256,
            redundant_checks,
            rank_certification="make-gen dense reported no redundant checks",
            make_gen_stderr=strip(make_gen_stderr),
        )
        code, construction
    end
    DEGREE_CUSTOM_CODE_CACHE[cache_key] = built
    built
end

function build_degree_receivers(settings, check_degree::Integer)
    spec = degree_spec(check_degree)
    options = degree_options(settings, check_degree)
    jade = JadeJcade.Jade.Modulation(; options...)
    jcade = if EDGE_GRADIENT_SELECTED
        spec.check_degree == 4 || error(
            "edge-gradient comparison requires check degree 4")
        candidate = JadeJcade.Jade.Modulation(; options...)
        candidate.decoder_feedback_adapter = if EDGE_BELIEF_SELECTED
            EdgeBeliefGradient.make_adapter(;
                sweeps=EDGE_BELIEF_SWEEPS,
                temperature=EDGE_BELIEF_TEMPERATURE,
                primal_step=EDGE_BELIEF_PRIMAL_STEP,
                dual_step=EDGE_BELIEF_DUAL_STEP,
                penalty=EDGE_BELIEF_PENALTY,
                probability_floor=EDGE_BELIEF_PROBABILITY_FLOOR,
                posterior_clip=EDGE_BELIEF_POSTERIOR_CLIP,
                mode=EDGE_BELIEF_PROFILE,
                algorithm=EDGE_BELIEF_ALGORITHM)
        else
            EdgeFixedPointGradient.make_adapter(;
                iterations=EDGE_FIXED_POINT_ITERATIONS,
                initial_step=EDGE_FIXED_POINT_INITIAL_STEP,
                armijo=EDGE_FIXED_POINT_ARMIJO,
                backtracks=EDGE_FIXED_POINT_BACKTRACKS,
                residual_tolerance=EDGE_FIXED_POINT_RESIDUAL_TOLERANCE,
                gradient_tolerance=EDGE_FIXED_POINT_GRADIENT_TOLERANCE,
                diagonal_floor=EDGE_FIXED_POINT_DIAGONAL_FLOOR,
                q_clip=EDGE_FIXED_POINT_Q_CLIP,
                posterior_clip=EDGE_FIXED_POINT_POSTERIOR_CLIP)
        end
        candidate.terminal_bp_decode = false
        candidate
    else
        jcade_options = copy(options)
        jcade_options[:parity_penalty_shape] = JCADE_PARITY_SHAPE
        jcade_options[:parity_root_smoothing] = JCADE_ROOT_SMOOTHING
        jcade_options[:parity_preconditioner] = JCADE_PARITY_PRECONDITIONER
        jcade_options[:parity_gradient_model] = JCADE_PARITY_GRADIENT_MODEL
        jcade_options[:parity_gradient_regularization] =
            JCADE_PARITY_GRADIENT_REGULARIZATION
        jcade_options[:parity_gradient_exponent] = JCADE_PARITY_GRADIENT_EXPONENT
        jcade_options[:parity_gradient_mix] = JCADE_PARITY_GRADIENT_MIX
        jcade_options[:parity_gradient_scope] = JCADE_PARITY_GRADIENT_SCOPE
        jcade_options[:parity_gradient_warmup_exponent] =
            JCADE_PARITY_GRADIENT_WARMUP_EXPONENT
        jcade_options[:parity_gradient_warmup_steps] =
            JCADE_PARITY_GRADIENT_WARMUP_STEPS
        jcade_options[:parity_vertex_margin_mix] = JCADE_PARITY_VERTEX_MARGIN_MIX
        jcade_options[:parity_penalty_weight] = JCADE_PARITY_WEIGHT
        jcade_options[:projected_gradient_steps] = JCADE_PROJECTED_GRADIENT_STEPS
        JCADE_INITIALIZATION_TEMPERATURES === nothing ||
            (jcade_options[:relaxed_bit_initialization_temperatures] =
                JCADE_INITIALIZATION_TEMPERATURES)
        jcade_options[:jcade_crc_early_exit] = JCADE_CRC_EARLY_EXIT
        JadeJcade.Jcade.Modulation(; jcade_options...)
    end
    if spec.column_degree_distribution === nothing
        code = DEGREE_CORE._code(jade)
        construction = nothing
    else
        code, construction = exact_check_degree_code(options, spec)
        jade.code = code
    end
    jcade.code = code
    isvalid(jade, settings.fc, settings.fs) || error("invalid JADE geometry")
    isvalid(jcade, settings.fc, settings.fs) || error("invalid Jcade geometry")
    jade.decoding_route === :bp_feedback || error("JADE is not using BP feedback")
    if EDGE_GRADIENT_SELECTED
        jcade.decoding_route === :bp_feedback ||
            error("edge-gradient candidate is not using the adapted JADE route")
        jcade.decoder_feedback_adapter isa Function ||
            error("edge-gradient feedback adapter is missing")
        !jcade.terminal_bp_decode || error(
            "edge-gradient candidate enabled terminal BP")
        jcade.projected_gradient_steps == jade.projected_gradient_steps == 30 ||
            error("edge-gradient candidate changed JADE's 30-step channel solver")
    else
        jcade.decoding_route === :jcade || error("Jcade route changed")
    end
    DEGREE_CORE._code(jcade) === code || error("receivers do not share one code object")
    DEGREE_CORE._code(jade) === code || error("JADE did not retain the pinned code")
    (; jade, jcade, code, construction)
end

function degree_decode(name, receiver, bits, waveform, settings)
    receiver.receiver_trace = nothing
    working = copy(waveform)
    timed = @timed JadeJcade.demodulate(
        receiver, length(bits), working, settings.fc, settings.fs)
    working == waveform || error("$name modified its input waveform")
    metrics, cfo = timed.value
    length(metrics) == length(bits) || error("$name returned the wrong metric count")
    all(isfinite, metrics) && isfinite(cfo) || error("$name returned nonfinite output")
    trace = only(JadeJcade.receiver_trace(receiver))
    if name == "jade_bp"
        audit_trace("jade", trace)
        syndrome = trace.decoder_syndrome
        trace.decoder_valid == (syndrome == 0) ||
            error("JADE decoder validity disagrees with its syndrome")
        selected = Int(trace.selected_candidate)
        1 <= selected <= length(trace.candidates) ||
            error("JADE selected candidate is out of range")
        candidate = trace.candidates[selected]
        candidate.syndrome == syndrome ||
            error("JADE selected and terminal syndromes differ")
        known_bits_valid = candidate.known_bits_valid
        codeword_valid = trace.decoder_valid && known_bits_valid
    elseif EDGE_GRADIENT_SELECTED && name == JCADE_LABEL
        diagnostics = if EDGE_BELIEF_SELECTED
            EdgeBeliefGradient.adapter_diagnostics(
                receiver.decoder_feedback_adapter)
        else
            EdgeFixedPointGradient.adapter_diagnostics(
                receiver.decoder_feedback_adapter)
        end
        diagnostics !== nothing ||
            error("edge-gradient adapter emitted no diagnostics")
        if EDGE_BELIEF_SELECTED
            trace = merge(trace,(;edge_belief_diagnostics=diagnostics))
        else
            diagnostics_history =
                EdgeFixedPointGradient.adapter_diagnostics_history(
                    receiver.decoder_feedback_adapter)
            !isempty(diagnostics_history) ||
                error("edge fixed-point adapter emitted no diagnostics history")
            length(diagnostics_history) == trace.feedback_calls || error(
                "edge fixed-point diagnostics history differs from feedback calls")
            last(diagnostics_history) == diagnostics || error(
                "edge fixed-point diagnostics history does not end at the last call")
            trace = merge(trace,(;
                edge_fixed_point_diagnostics=diagnostics,
                edge_fixed_point_diagnostics_history=diagnostics_history))
        end
        receiver.receiver_trace[end] = trace
        trace.feedback === :adapted_damped_extrinsic_initialization ||
            error("edge-gradient trace changed feedback path")
        trace.feedback_calls > 0 ||
            error("edge-gradient trace reports no feedback calls")
        trace.feedback_method === diagnostics.method ||
            error("edge-gradient trace changed feedback method")
        trace.terminal_calls == 0 && trace.terminal_method === :none ||
            error("edge-gradient trace used a terminal decoder")
        trace.decoder_calls == 0 && trace.total_bp_calls == 0 &&
            trace.feedback_bp_calls == 0 && trace.terminal_bp_calls == 0 ||
            error("edge-gradient trace reports a BP call")
        trace.total_minsum_calls == 0 && trace.feedback_minsum_calls == 0 &&
            trace.terminal_minsum_calls == 0 ||
            error("edge-gradient trace reports a min-sum call")
        trace.decoder_syndrome === nothing && trace.decoder_valid === nothing ||
            error("edge-gradient trace reports terminal-decoder output")
        !trace.legacy_bp_fallback_used ||
            error("edge-gradient trace reports a legacy BP fallback")
        selected = Int(trace.selected_candidate)
        1 <= selected <= length(trace.candidates) ||
            error("edge-gradient selected candidate is out of range")
        candidate = trace.candidates[selected]
        candidate.feedback_method === diagnostics.method ||
            error("edge-gradient selected candidate changed method")
        candidate.syndrome == trace.output_codeword_syndrome ||
            error("edge-gradient selected and output syndromes differ")
        syndrome = trace.output_codeword_syndrome
        known_bits_valid = candidate.known_bits_valid
        codeword_valid = trace.output_codeword_valid && known_bits_valid
    elseif name == JCADE_LABEL
        audit_trace("jcade", trace)
        syndrome = trace.output_codeword_syndrome
        codeword_valid = trace.output_codeword_valid
        known_bits_valid = trace.output_known_bits_valid
    else
        error("unknown degree-comparison receiver: $name")
    end
    decoded = metrics .> 0
    errors = count(decoded .!= bits)
    crc_valid = Bool(trace.crc_valid)
    (; decoded, errors, crc_valid, syndrome=Int(syndrome),
       codeword_valid=Bool(codeword_valid),
       known_bits_valid=Bool(known_bits_valid), trace, cfo=Float64(cfo),
       seconds=timed.time, allocated_bytes=timed.bytes,
       strict_accepted=(errors == 0 && crc_valid && codeword_valid &&
                        known_bits_valid && syndrome == 0))
end

function degree_aggregate(rows)
    result = NamedTuple[]
    for snr in sort(unique(row.snr_db for row in rows)),
        receiver in DEGREE_RECEIVERS
        group = filter(row -> row.snr_db == snr && row.receiver == receiver, rows)
        isempty(group) && continue
        decoded_bits = sum(row.decoded_bits for row in group)
        bit_errors = sum(row.bit_errors for row in group)
        times = [row.decode_seconds for row in group]
        allocations = [row.allocated_bytes for row in group]
        push!(result, (; check_degree=only(unique(row.check_degree for row in group)),
            variable_degree=only(unique(row.variable_degree for row in group)),
            snr_db=snr, receiver, frames=length(group), bit_errors,
            decoded_bits, payload_ber=bit_errors/decoded_bits,
            exact_frames=count(row.frame_success for row in group),
            packet_success_rate=count(row.frame_success for row in group)/length(group),
            crc_valid_frames=count(row.crc_valid for row in group),
            syndrome_valid_frames=count(row.syndrome_valid for row in group),
            strict_accepted_frames=count(row.strict_accepted for row in group),
            strict_packet_success_rate=count(row.strict_accepted for row in group)/length(group),
            decode_seconds_mean=mean(times), decode_seconds_median=median(times),
            allocated_bytes_mean=mean(allocations),
            allocated_bytes_median=median(allocations)))
    end
    result
end

function run_degree_curve(config_path, data_dir, output_path, check_degree;
                          frame_shard=(1, 1), frames=DEGREE_FRAMES,
                          snrs=DEGREE_SNRS, capture_id=1, hydrophone=1)
    expected_julia = VersionNumber(PLAN["julia_version"])
    VERSION == expected_julia ||
        error("degree comparison requires Julia $expected_julia, found $VERSION")
    Threads.nthreads() == 1 || error("degree comparison requires one Julia thread")
    BLAS.set_num_threads(1)
    FFTW.set_num_threads(1)
    runtime_root = realpath(dirname(dirname(pathof(JadeJcade))))
    runtime_root == realpath(REPOSITORY_ROOT) || error(
        "loaded JadeJcade from $runtime_root, expected $(realpath(REPOSITORY_ROOT))")
    repository_commit = require_clean_revision(
        REPOSITORY_ROOT; label="JadeJcade")
    isempty(EXPECTED_SOURCE_BASE) && error(
        "set JADEJCADE_SOURCE_BASE to the exact clean JadeJcade commit")
    repository_commit == EXPECTED_SOURCE_BASE ||
        error("source base differs from $EXPECTED_SOURCE_BASE")
    sonique_value = get(ENV, "SONIQUE_ROOT", "")
    isempty(sonique_value) &&
        error("set SONIQUE_ROOT to the pinned Sonique checkout")
    sonique_root = abspath(sonique_value)
    sonique_commit = require_clean_revision(
        sonique_root, EXPECTED_SONIQUE; label="Sonique")
    paper = load_paper_support(sonique_root)
    Base.invokelatest(run_degree_curve_loaded, config_path, data_dir,
        output_path, check_degree, paper, sonique_root, sonique_commit;
        frame_shard, frames, snrs, capture_id, hydrophone)
end

function run_degree_curve_loaded(config_path, data_dir, output_path,
        check_degree, paper, sonique_root, sonique_commit;
        frame_shard, frames, snrs, capture_id=1, hydrophone=1)
    # Capture and hydrophone options added 9 Oct 2026 for the twelve-path replay; seeds
    # follow the support code's rules (payload 100000 per capture; noise 100000 per
    # capture and 1000 per hydrophone), so capture 1 with hydrophone 1 is unchanged.
    capture_id in (1, 2, 3, 4) || error("capture must be 1, 2, 3 or 4")
    hydrophone in (1, 2, 3) || error("hydrophone must be 1, 2 or 3")
    support, lfm = paper.support, paper.lfm
    spec = degree_spec(check_degree)
    config_path = abspath(config_path)
    settings = support.read_configuration(config_path)
    check_geometry(settings)
    basename(config_path) == "n1024-p05.toml" ||
        error("degree comparison is fixed to n1024-p05")
    support.sha_file(config_path) == EXPECTED_CONFIG_SHA256 ||
        error("configuration hash changed")
    settings.nbits == 2024 || error("payload size changed")
    capture_entry = selected_capture(data_dir, capture_id, support)
    capture_id != 1 || capture_entry.sha256 == EXPECTED_CAPTURE_SHA256 || error("wrong Red-1 capture")

    requested_frames = sort!(unique(Int.(collect(frames))))
    requested_snrs = sort!(unique(Float64.(collect(snrs))))
    !isempty(requested_frames) && all(frame -> frame in DEGREE_FRAMES,
        requested_frames) || error("frames must be a nonempty subset of 1:47")
    !isempty(requested_snrs) && all(snr -> snr in DEGREE_SNRS,
        requested_snrs) || error("SNRs must be a nonempty subset of 0:2:18")
    shard_index, shard_count = frame_shard
    1 <= shard_index <= shard_count || error("invalid frame shard")
    shard_frames = requested_frames[shard_index:shard_count:end]
    !isempty(shard_frames) || error("frame shard is empty")

    source = degree_source_state(support)
    receivers = build_degree_receivers(settings, spec.check_degree)
    jade, jcade, code = receivers.jade, receivers.jcade, receivers.code
    graph = graph_evidence(jade, support, spec.check_degree;
                           construction=receivers.construction)
    graph_evidence(jcade, support, spec.check_degree;
                   construction=receivers.construction) == graph ||
        error("receiver graph evidence differs")
    jade_layout = layout_evidence(jade, settings.fs, support)
    jcade_layout = layout_evidence(jcade, settings.fs, support)
    jade_layout == jcade_layout || error("paired bit layouts differ")
    physical_layout = physical_layout_evidence(jade, settings.fs, support)

    lfm_config = settings.config["lfm"]
    geometry = lfm.Geometry(fs=settings.fs,
        chirp_samples=Int(lfm_config["chirp_samples"]),
        guard_samples=Int(lfm_config["guard_samples"]),
        bandwidth=Float64(lfm_config["bandwidth_fraction"]))
    pilot_guard = acquisition_guard(jade, settings, lfm)
    warmup_seed = settings.seed + 17_200 + spec.check_degree
    warm_bits = rand(MersenneTwister(warmup_seed), Bool, settings.nbits)
    warm_payload = JadeJcade.modulate(jade, warm_bits, settings.fc, settings.fs)
    JadeJcade.modulate(jcade, warm_bits, settings.fc, settings.fs) == warm_payload ||
        error("paired receivers changed the clean transmitted waveform")
    length(warm_payload) == 9_600 || error("modem waveform length changed")
    warm_tx = lfm.wrap(warm_payload, geometry)
    warm = lfm.acquire([zeros(ComplexF64, 40); warm_tx;
        zeros(ComplexF64, 256)], geometry; fc=settings.fc, pilot_guard)
    warm.diagnostics.acquired || error("clean two-LFM acquisition failed")
    for (name, receiver) in zip(DEGREE_RECEIVERS, (jade, jcade))
        outcome = degree_decode(name, receiver, warm_bits, warm.waveform, settings)
        if !(outcome.errors == 0 && outcome.crc_valid && outcome.syndrome == 0 &&
             outcome.codeword_valid)
            error("$name clean roundtrip failed: errors=$(outcome.errors), " *
                "crc_valid=$(outcome.crc_valid), syndrome=$(outcome.syndrome), " *
                "codeword_valid=$(outcome.codeword_valid), " *
                "known_bits_valid=$(outcome.known_bits_valid), " *
                "seconds=$(outcome.seconds), " *
                "allocated_bytes=$(outcome.allocated_bytes)")
        end
    end

    data = support.capture_data(capture_entry.path)
    capture = support.capture_from_dict(data; receiver=hydrophone, name="red_$(capture_id)")
    channel_samples = length(support.channel_input(warm_tx, capture.fs, settings.fs))
    schedule = support.snapshots(capture, channel_samples, settings.frames)
    contexts = NamedTuple[]
    for frame in shard_frames
        payload_seed = settings.seed + 100_000 * capture_id + frame
        noise_seed = settings.seed + 10_000_000 + 100_000 * capture_id + 1_000 * hydrophone + frame
        bits = rand(MersenneTwister(payload_seed), Bool, settings.nbits)
        payload = JadeJcade.modulate(jade, bits, settings.fc, settings.fs)
        JadeJcade.modulate(jcade, bits, settings.fc, settings.fs) == payload ||
            error("paired receivers changed the waveform on frame $frame")
        transmitted = lfm.wrap(payload, geometry)
        channel_input = support.channel_input(transmitted, capture.fs, settings.fs)
        guarded = support.apply_capture(
            capture, channel_input; snapshot=schedule.starts[frame])
        replayed = support.modem_output(guarded, capture.fs, settings.fs)
        reference_power = mean(abs2, replayed)
        isfinite(reference_power) && reference_power > 0 ||
            error("invalid replay power")
        unit_noise = randn(MersenneTwister(noise_seed), ComplexF64,
                           length(replayed))
        push!(contexts, (; frame, payload_seed, noise_seed, bits,
            transmitted, replayed, reference_power, unit_noise,
            payload_sha256=support.sha_payload(bits),
            transmitted_sha256=support.sha_signal(transmitted),
            replayed_sha256=support.sha_signal(replayed)))
    end

    output = make_output(output_path, (REPOSITORY_ROOT, sonique_root))
    support.archive_files(output, source.files)
    environment = support.environment_evidence()
    support.archive_files(output, environment.files)
    cp(config_path, joinpath(output, "config.toml"))
    edge_adapter_override = if EDGE_BELIEF_SELECTED
        (;
        edge_gradient_adapter=EDGE_GRADIENT_ADAPTER,
        edge_belief_enabled=true,
        edge_belief_method=EDGE_BELIEF_ALGORITHM === :mirror_prox ?
            :edge_belief_mirror_prox : :edge_belief_gradient,
        edge_belief_sweeps=EDGE_BELIEF_SWEEPS,
        edge_belief_temperature=EDGE_BELIEF_TEMPERATURE,
        edge_belief_primal_step=EDGE_BELIEF_PRIMAL_STEP,
        edge_belief_dual_step=EDGE_BELIEF_DUAL_STEP,
        edge_belief_penalty=EDGE_BELIEF_PENALTY,
        edge_belief_probability_floor=EDGE_BELIEF_PROBABILITY_FLOOR,
        edge_belief_posterior_clip=EDGE_BELIEF_POSTERIOR_CLIP,
        edge_belief_profile=EDGE_BELIEF_PROFILE,
        edge_belief_algorithm=EDGE_BELIEF_ALGORITHM,
        edge_belief_terminal_bp=false,
        edge_belief_source=relpath(EDGE_BELIEF_SOURCE,REPOSITORY_ROOT))
    elseif EDGE_FIXED_POINT_SELECTED
        (;
        edge_gradient_adapter=EDGE_GRADIENT_ADAPTER,
        edge_fixed_point_enabled=true,
        edge_fixed_point_method=:edge_fixed_point_gradient,
        edge_fixed_point_iterations=EDGE_FIXED_POINT_ITERATIONS,
        edge_fixed_point_initial_step=EDGE_FIXED_POINT_INITIAL_STEP,
        edge_fixed_point_armijo=EDGE_FIXED_POINT_ARMIJO,
        edge_fixed_point_backtracks=EDGE_FIXED_POINT_BACKTRACKS,
        edge_fixed_point_residual_tolerance=
            EDGE_FIXED_POINT_RESIDUAL_TOLERANCE,
        edge_fixed_point_gradient_tolerance=
            EDGE_FIXED_POINT_GRADIENT_TOLERANCE,
        edge_fixed_point_diagonal_floor=EDGE_FIXED_POINT_DIAGONAL_FLOOR,
        edge_fixed_point_q_clip=EDGE_FIXED_POINT_Q_CLIP,
        edge_fixed_point_posterior_clip=EDGE_FIXED_POINT_POSTERIOR_CLIP,
        edge_fixed_point_terminal_bp=false,
        edge_fixed_point_source=relpath(
            EDGE_FIXED_POINT_SOURCE,REPOSITORY_ROOT))
    else
        (;)
    end
    jcade_profile = EDGE_GRADIENT_SELECTED ? merge(receiver_profile(jcade),
        edge_adapter_override) : receiver_profile(jcade)
    manifest = (; schema_version=2,
        study=EDGE_BELIEF_SELECTED ?
            EDGE_BELIEF_ALGORITHM === :mirror_prox ?
                "pinned-exact-check-degree-jade-edge-belief-mirror-prox-red$(capture_id)-h$(hydrophone)" :
                "pinned-exact-check-degree-jade-edge-belief-red$(capture_id)-h$(hydrophone)" :
            EDGE_FIXED_POINT_SELECTED ?
            "pinned-exact-check-degree-jade-edge-fixed-point-red$(capture_id)-h$(hydrophone)" :
            "pinned-exact-check-degree-jade-jcade-red$(capture_id)-h$(hydrophone)",
        created_utc=string(now(UTC)), source,
        paper_source_commit=sonique_commit, input=capture_entry,
        base_configuration=basename(config_path),
        base_configuration_sha256=support.sha_file(config_path),
        declared_override=(; ldpc_method=:evenboth,
            compatibility_npc=spec.variable_degree,
            column_degree_distribution=something(
                spec.column_degree_distribution,
                "scalar $(spec.variable_degree)"),
            ldpc_no4cycle=false,
            jcade_parity_penalty_shape=jcade.parity_penalty_shape,
            jcade_parity_root_smoothing=jcade.parity_root_smoothing,
            jcade_parity_preconditioner=jcade.parity_preconditioner,
            jcade_parity_gradient_model=jcade.parity_gradient_model,
            jcade_parity_gradient_regularization=
                jcade.parity_gradient_regularization,
            jcade_parity_gradient_exponent=jcade.parity_gradient_exponent,
            jcade_parity_gradient_mix=jcade.parity_gradient_mix,
            jcade_parity_gradient_scope=jcade.parity_gradient_scope,
            jcade_parity_gradient_warmup_exponent=
                jcade.parity_gradient_warmup_exponent,
            jcade_parity_gradient_warmup_steps=
                jcade.parity_gradient_warmup_steps,
            jcade_parity_vertex_margin_mix=jcade.parity_vertex_margin_mix,
            jcade_parity_penalty_weight=jcade.parity_penalty_weight,
            jcade_projected_gradient_steps=jcade.projected_gradient_steps,
            jcade_initialization_temperatures=
                collect(jcade.relaxed_bit_initialization_temperatures),
            jcade_crc_early_exit=jcade.jcade_crc_early_exit,
            edge_adapter_override...),
        matrix=(; check_degree=spec.check_degree,
            variable_degree=spec.variable_degree, capture=capture_id, hydrophone,
            frames=shard_frames, population_frames=requested_frames,
            snr_db=requested_snrs, receivers=collect(DEGREE_RECEIVERS),
            expected_rows=length(shard_frames)*length(requested_snrs)*2,
            frame_shard=(; index=shard_index, count=shard_count),
            payload_bits=settings.nbits),
        graph,
        receiver_profiles=Dict("jade_bp" => receiver_profile(jade),
            JCADE_LABEL => jcade_profile),
        frame_layout=jade_layout, physical_layout,
        replay=(; channel="Red measured replay", capture_fs=capture.fs,
            modem_fs=settings.fs, carrier_frequency_hz=settings.fc,
            schedule_starts=schedule.starts,
            paired_received_waveform_within_degree=true,
            shared_unit_noise_across_snr=true,
            same_payload_snapshot_noise_seeds_across_degree_arms=true,
            waveform_identity_across_degree_arms=false,
            early_stop=jcade.jcade_crc_early_exit,
            early_stop_certificate=jcade.jcade_crc_early_exit ?
                "zero syndrome, valid fixed bits, and valid CRC-16" : "none"),
        seeds=(; warmup=warmup_seed,
            payload="seed + 100000 + frame",
            noise="seed + 10000000 + 100000 + 1000 + frame"),
        comparison_boundary=(;
            within_degree="identical transmitted, replayed, noisy, and acquired samples",
            across_degrees="matched payload, snapshot, unit-noise, and SNR seeds; codeword waveforms differ",
            previous_baseline="irregular frame_sparse graph; check degrees 1:15, mean 5.666666666666667"),
        runtime=(; julia_version=string(VERSION),
            julia_executable=joinpath(Sys.BINDIR, Base.julia_exename()),
            active_project=Base.active_project(), julia_threads=Threads.nthreads()),
        environment, command=copy(ARGS))
    manifest_path = joinpath(output, "manifest.json")
    support.write_json(manifest_path, manifest)

    columns = (
        :check_degree, :variable_degree, :compatibility_npc,
        :column_degree_distribution, :variable_degree_min,
        :variable_degree_max, :variable_degree_mean,
        :configuration, :capture, :hydrophone,
        :snr_db, :frame, :receiver, :snapshot, :payload_seed, :noise_seed,
        :payload_bits, :payload_sha256, :transmitted_sha256, :replayed_sha256,
        :noise_sha256, :received_sha256, :corrected_sha256, :transmit_samples,
        :transmit_seconds, :received_samples, :reference_power, :noise_power,
        :acquired, :timing_samples, :time_scale, :frequency_offset_hz,
        :selected_candidate_id, :data_pilots_used, :status, :bit_errors,
        :decoded_bits, :frame_success, :crc_valid, :syndrome_valid,
        :output_syndrome, :codeword_valid, :known_bits_valid,
        :strict_accepted, :decode_seconds, :allocated_bytes, :cfo,
        :decoder_trace, :decoder_trace_sha256, :lfm_trace,
        :lfm_trace_sha256, :error)
    rows = NamedTuple[]
    frames_path = joinpath(output, "frames.csv")
    expected = manifest.matrix.expected_rows
    open(frames_path, "w") do io
        support.write_row(io, columns)
        for snr in requested_snrs, context in contexts
            noise_power = context.reference_power / 10^(snr/10)
            noise = sqrt(noise_power) .* context.unit_noise
            received = context.replayed + noise
            acquired = lfm.acquire(received, geometry; fc=settings.fc, pilot_guard)
            acquired.diagnostics.acquired || error(
                "two-LFM acquisition failed on frame $(context.frame), SNR $snr")
            lfm_trace = "traces/f$(context.frame)_s$(Int(snr))_lfm.json"
            support.write_json(joinpath(output, lfm_trace), acquired.diagnostics)
            common = (; check_degree=spec.check_degree,
                variable_degree=spec.variable_degree,
                compatibility_npc=spec.variable_degree,
                column_degree_distribution=graph.column_degree_distribution,
                variable_degree_min=graph.variable_degree_min,
                variable_degree_max=graph.variable_degree_max,
                variable_degree_mean=graph.variable_degree_mean,
                configuration="n1024-p05", capture=capture_id, hydrophone,
                snr_db=snr, frame=context.frame,
                snapshot=schedule.starts[context.frame],
                payload_seed=context.payload_seed, noise_seed=context.noise_seed,
                payload_bits=settings.nbits,
                payload_sha256=context.payload_sha256,
                transmitted_sha256=context.transmitted_sha256,
                replayed_sha256=context.replayed_sha256,
                noise_sha256=support.sha_signal(noise),
                received_sha256=support.sha_signal(received),
                corrected_sha256=support.sha_signal(acquired.waveform),
                transmit_samples=length(context.transmitted),
                transmit_seconds=length(context.transmitted)/settings.fs,
                received_samples=length(received),
                reference_power=context.reference_power, noise_power,
                acquired=true,
                timing_samples=property_or(acquired.diagnostics, :timing_samples),
                time_scale=property_or(acquired.diagnostics, :time_scale),
                frequency_offset_hz=property_or(
                    acquired.diagnostics, :frequency_offset_hz),
                selected_candidate_id=property_or(
                    acquired.diagnostics, :selected_candidate_id),
                data_pilots_used=property_or(
                    acquired.diagnostics, :data_pilots_used, false))
            order = isodd(context.frame + Int(snr/2) + spec.check_degree) ?
                ((JCADE_LABEL, jcade), ("jade_bp", jade)) :
                (("jade_bp", jade), (JCADE_LABEL, jcade))
            outcomes = Dict{String,Any}()
            for (name, receiver) in order
                outcomes[name] = degree_decode(
                    name, receiver, context.bits, acquired.waveform, settings)
            end
            for name in DEGREE_RECEIVERS
                outcome = outcomes[name]
                trace_path = "traces/f$(context.frame)_s$(Int(snr))_$(name).json"
                support.write_json(joinpath(output, trace_path), outcome.trace)
                row = (; common..., receiver=name, status="decoded",
                    bit_errors=outcome.errors, decoded_bits=length(context.bits),
                    frame_success=outcome.errors == 0,
                    crc_valid=outcome.crc_valid,
                    syndrome_valid=outcome.syndrome == 0,
                    output_syndrome=outcome.syndrome,
                    codeword_valid=outcome.codeword_valid,
                    known_bits_valid=outcome.known_bits_valid,
                    strict_accepted=outcome.strict_accepted,
                    decode_seconds=outcome.seconds,
                    allocated_bytes=outcome.allocated_bytes,
                    cfo=outcome.cfo, decoder_trace=trace_path,
                    decoder_trace_sha256=support.sha_file(
                        joinpath(output, trace_path)), lfm_trace,
                    lfm_trace_sha256=support.sha_file(joinpath(output, lfm_trace)),
                    error="")
                support.write_row(io,
                    Tuple(getproperty(row, column) for column in columns))
                push!(rows, row)
            end
            println("dc=$(spec.check_degree) frame=$(context.frame) " *
                "SNR=$(Int(snr)) dB; $(length(rows))/$expected rows")
            flush(stdout)
        end
    end
    length(rows) == expected || error("incomplete degree-comparison shard")
    aggregates = degree_aggregate(rows)
    aggregate_path = joinpath(output, "aggregate.csv")
    open(aggregate_path, "w") do io
        support.write_row(io, keys(first(aggregates)))
        foreach(row -> support.write_row(io, values(row)), aggregates)
    end

    final_source = degree_source_state(support)
    final_source == source || error("numerical source changed during the run")
    require_clean_revision(sonique_root, sonique_commit; label="Sonique")
    support.sha_file(config_path) == EXPECTED_CONFIG_SHA256 ||
        error("configuration changed during the run")
    support.sha_file(capture_entry.path) == capture_entry.sha256 ||
        error("capture changed during the run")
    completion = (; status="complete", finished_utc=string(now(UTC)),
        check_degree=spec.check_degree, variable_degree=spec.variable_degree,
        rows=length(rows), aggregate_rows=length(aggregates),
        frames=shard_frames, snr_db=requested_snrs,
        graph_sha256=graph.parity_sha256,
        manifest_sha256=support.sha_file(manifest_path),
        frames_sha256=support.sha_file(frames_path),
        aggregate_sha256=support.sha_file(aggregate_path), source=final_source)
    support.write_json(joinpath(output, "completion.json"), completion)
    println("Completed dc=$(spec.check_degree) shard: $output")
    output
end

function parse_degree_args(args)
    args in (["--help"], ["-h"]) && return (; help=true)
    values = String[]
    check_degree = nothing
    frame_shard = (1, 1)
    frames = DEGREE_FRAMES
    snrs = DEGREE_SNRS
    capture_id = 1
    hydrophone = 1
    index = 1
    while index <= length(args)
        argument = args[index]
        if argument == "--check-degree"
            index < length(args) || error("--check-degree requires a value")
            check_degree = parse(Int, args[index+1])
            index += 2
        elseif argument == "--frame-shard"
            index < length(args) || error("--frame-shard requires INDEX/COUNT")
            parts = split(args[index+1], '/')
            length(parts) == 2 || error("--frame-shard requires INDEX/COUNT")
            frame_shard = (parse(Int, parts[1]), parse(Int, parts[2]))
            index += 2
        elseif argument == "--frames"
            index < length(args) || error("--frames requires a comma-separated list")
            frames = parse.(Int, split(args[index+1], ','))
            index += 2
        elseif argument == "--snrs"
            index < length(args) || error("--snrs requires a comma-separated list")
            snrs = parse.(Float64, split(args[index+1], ','))
            index += 2
        elseif argument == "--capture"
            index < length(args) || error("--capture requires a value")
            capture_id = parse(Int, args[index+1])
            index += 2
        elseif argument == "--hydrophone"
            index < length(args) || error("--hydrophone requires a value")
            hydrophone = parse(Int, args[index+1])
            index += 2
        else
            push!(values, argument)
            index += 1
        end
    end
    length(values) == 3 || error(DEGREE_USAGE)
    check_degree === nothing && error("--check-degree is required")
    degree_spec(check_degree)
    (; help=false, config=values[1], data_dir=values[2], output=values[3],
       check_degree, frame_shard, frames, snrs, capture_id, hydrophone)
end

if abspath(PROGRAM_FILE) == @__FILE__
    parsed = parse_degree_args(ARGS)
    if parsed.help
        println(DEGREE_USAGE)
    else
        run_degree_curve(parsed.config, parsed.data_dir, parsed.output,
            parsed.check_degree; frame_shard=parsed.frame_shard,
            frames=parsed.frames, snrs=parsed.snrs,
            capture_id=parsed.capture_id, hydrophone=parsed.hydrophone)
    end
end
