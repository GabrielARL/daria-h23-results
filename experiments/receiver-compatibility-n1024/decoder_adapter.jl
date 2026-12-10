module CompatibleDecoders

using LinearAlgebra, SHA, TOML

export decode_variant, prepare_variant!, decoder_ids, validate_context,
       verify_source_files, source_manifest, parity_project_fast!

const SOURCE_DIR = joinpath(@__DIR__, "sources", "decoder")
const CALL_LOCK = ReentrantLock()
const BACKENDS = Dict{Tuple{Int,Bool,Bool},Module}()
const PLAN_CACHE = Dict{Any,Any}()
const FROZEN_SCHEDULE = TOML.parsefile(joinpath(SOURCE_DIR, "frozen_schedule.toml"))

source_manifest() = joinpath(SOURCE_DIR, "manifest.json")

function verify_source_files()
    # Expected digests are checked against repository blob names when present;
    # the full manifest is generated from git blobs by extract_decoder_sources.py.
    expected = Dict(
        "CheckLocalParityAWGN.jl" => "86d5bfa765bfce98",
        "factorial_solver.jl" => "ebac5cb3e9e2e31d",
        "persistence_split_solver.jl" => "97186d13eaf6c79e",
        "smooth_product_solver.jl" => "d45f7c6e97026397",
        "smooth_exact_solver.jl" => "61ed27af9b72172b",
        "smooth_metric_solver.jl" => "c6fd30d302d483fd",
        "predictor_corrector_solver.jl" => "da6b4251b76391e1",
        "frozen_schedule.toml" => "8b18d95d1161cf3d",
        "parity_admm_decoder.jl" => "6623ab2690356af3f0a3dbfc9ed6bf69ac29769d4b91db66a6aca1f280b801b5",
        "affine_codeword_decoder.jl" => "e75c634d9a07dfe2db57fd42c3132f578292c8a81cb1fdde813504f57b5bed8c")
    for (name, prefix) in expected
        startswith(bytes2hex(sha256(read(joinpath(SOURCE_DIR, name)))), prefix) ||
            error("archived decoder source digest changed: $name")
    end
    true
end

getfield_or(ctx, key, fallback) = hasproperty(ctx, key) ? getproperty(ctx, key) : fallback

function validate_context(ctx; validate_graph=true)
    llr = getfield_or(ctx, :llr, getfield_or(ctx, :channel_llr, nothing))
    llr === nothing && throw(ArgumentError("context needs llr (positive means bit zero)"))
    all(isfinite, llr) || throw(ArgumentError("finite LLRs required"))
    n = length(llr)
    fixed = getfield_or(ctx, :fixedmask, getfield_or(ctx, :fixed, falses(n)))
    values = getfield_or(ctx, :fixed_bits, falses(n))
    length(fixed) == length(values) == n || throw(DimensionMismatch("fixed bits"))
    checks = ctx.check_vars
    isempty(checks) && throw(ArgumentError("at least one parity check required"))
    for check in (validate_graph ? checks : ())
        !isempty(check) && all(bit -> 1 <= bit <= n, check) ||
            throw(ArgumentError("invalid parity check"))
        for i in eachindex(check), j in firstindex(check):i-1
            check[i] != check[j] || throw(ArgumentError("duplicate check edge"))
        end
    end
    (; llr=Float64.(llr), fixed=BitVector(fixed), fixed_bits=BitVector(values), checks, n)
end

"""Exact piecewise-linear parity-polytope projection; O(d²), no heap scratch.

The objective is the same Euclidean projection as the archived 52-pass
bisection. Breakpoint arithmetic replaces its iterations, with bisection as
a numerical fallback. Tie selection is identical to the archived routine.
"""
function parity_project_fast!(out::Vector{Float64}, input::Vector{Float64}, signs::Vector{Int8})
    d = length(input)
    d == length(out) == length(signs) && d > 0 || throw(DimensionMismatch("projection"))
    all(isfinite, input) || throw(ArgumentError("finite projection input required"))
    d == 1 && (out[1] = 0.0; return out)
    positive = 0; closest = 1; distance = Inf
    @inbounds for i in 1:d
        x = clamp(input[i], 0.0, 1.0)
        out[i] = x
        signs[i] = x > 0.5 ? Int8(1) : Int8(-1)
        positive += signs[i] == 1
        if abs(x - 0.5) < distance
            closest = i; distance = abs(x - 0.5)
        end
    end
    if iseven(positive)
        signs[closest] = -signs[closest]
        positive += signs[closest] == 1 ? 1 : -1
    end
    bound = positive - 1
    residual(t) = sum(signs[i] * clamp(input[i] - t * signs[i], 0.0, 1.0) for i in 1:d) - bound
    residual(0.0) <= 0.0 && return out
    t = 0.0; solved = false
    for _ in 1:2d+1
        r = residual(t)
        r <= 0.0 && (solved = true; break)
        next = Inf; active = 0
        @inbounds for i in 1:d
            s = signs[i]; x = input[i] - t*s
            active += s == 1 ? (0.0 < x <= 1.0) : (0.0 <= x < 1.0)
            lo = s == 1 ? input[i] - 1.0 : -input[i]
            hi = s == 1 ? input[i] : 1.0 - input[i]
            t < lo < next && (next = lo)
            t < hi < next && (next = hi)
        end
        if active > 0 && t + r/active <= next
            t += r/active; solved = true; break
        end
        isfinite(next) || break
        t = next
    end
    if !solved || abs(residual(t)) > 128eps(Float64)*max(1.0, abs(t), maximum(abs,input))
        low = 0.0; high = maximum(abs, input) + 1.0
        for _ in 1:52
            mid = (low+high)/2
            residual(mid) > 0 ? (low=mid) : (high=mid)
        end
        t = (low+high)/2
    end
    @inbounds for i in 1:d
        out[i] = clamp(input[i] - t*signs[i], 0.0, 1.0)
    end
    out
end

function replace_required(text, old, new)
    occursin(old, text) || error("source adaptation anchor absent: $old")
    replace(text, old => new)
end

const CONSTRAINT_HOOKS = raw"""
const _CONSTRAINTS = parentmodule(@__MODULE__).CONSTRAINTS
const _ACTIVE_DEGREE = parentmodule(@__MODULE__).ACTIVE_DEGREE
const _MAX_DEGREE = parentmodule(@__MODULE__).MAX_DEGREE
@inline _degree() = _ACTIVE_DEGREE[]
@inline _patterns() = 1 << (_degree()-1)
@inline _fixed_b(x, bit) = _CONSTRAINTS[].mask[bit] ? Float64(_CONSTRAINTS[].bits[bit]) : x
@inline _shared_value(u, bit) = _CONSTRAINTS[].mask[bit] ? (_CONSTRAINTS[].bits[bit] ? -1.0 : 1.0) : tanh(u)
_shared_values(u) = [_shared_value(u[i], i) for i in eachindex(u)]
"""

function ragged_source(text, filename, maximum_degree)
    filename in ("parity_admm_decoder.jl", "affine_codeword_decoder.jl", "smooth_product_solver.jl") && return text
    text = replace(text, "CLP.CHECK_DEGREE" => "_degree()")
    text = replace(text, r"\bCHECK_DEGREE\b" => "_degree()")
    text = replace(text, "const _degree() = $maximum_degree" => "const CHECK_DEGREE = $maximum_degree",
        "const _degree() = ParityCore._degree()" => "const CHECK_DEGREE = $maximum_degree",
        "export _degree()," => "export CHECK_DEGREE,",
        "       _degree()," => "       CHECK_DEGREE,")
    text = replace(text, "length(check) == _degree()" => "1 <= length(check) <= CHECK_DEGREE",
        "length(unique(check)) == _degree()" => "length(unique(check)) == length(check)")
    text = replace(text, r"for check in 1:plan\.nchecks\n" => m -> m * "        _ACTIVE_DEGREE[] = plan.check_offsets[check+1] - plan.check_offsets[check]\n")
    # Scratch always covers the largest check; arithmetic only visits active edges.
    for typ in ("Float64", "Int8")
        text = replace(text, "Vector{$typ}(undef, _degree())" => "zeros($typ, _MAX_DEGREE)")
    end
    text = replace(text, "zeros(_degree())" => "zeros(_MAX_DEGREE)",
        "zeros(_degree() + 1)" => "zeros(_MAX_DEGREE + 1)")
    if filename == "CheckLocalParityAWGN.jl"
        text = replace_required(text, "length(out) == _degree() == length(input)", "length(out) >= _degree() && length(input) >= _degree()")
        text = replace(text, "all(isfinite, input)" => "all(isfinite, @view input[1:_degree()])",
            "maximum(abs, input)" => "maximum(abs, @view input[1:_degree()])",
            "length(value) == _degree()" => "length(value) >= _degree()")
        text = replace_required(text, "    _validate_projection_vectors(out, input)\n    tolerance =",
            "    _validate_projection_vectors(out, input)\n    if _degree() == 1\n        out[1] = 0.0\n        return ProjectionBranch(true, UInt8(1), UInt8(0), false)\n    end\n    tolerance =")
        # Original 6-bit branch masks are derivative bookkeeping, not solver
        # equations. Widen them so irregular checks retain distinct face codes.
        if maximum_degree > 6
            text = replace(text, "UInt16"=>"UInt64", "UInt8"=>"UInt32",
                "<< 7)"=>"<< (CHECK_DEGREE+1))")
        end
    elseif filename == "smooth_exact_solver.jl"
        text = replace(text, r"\bEVEN_PATTERN_COUNT\b" => "_patterns()")
        text = replace(text, "const _patterns() = 1 << (_degree() - 1)" => "const EVEN_PATTERN_COUNT = 1 << (CHECK_DEGREE - 1)",
            "       CHECK_DEGREE, _patterns()," => "       CHECK_DEGREE, EVEN_PATTERN_COUNT,",
            "zeros(_patterns())" => "zeros(EVEN_PATTERN_COUNT)",
            "parity_polytope_max_violation(workspace.local_z)" => "parity_polytope_max_violation(@view workspace.local_z[1:_degree()])")
    elseif filename == "predictor_corrector_solver.jl"
        text = replace(text, "all(==(3), plan.variable_degrees)" => "all(>(0), plan.variable_degrees)",
            "plan.edge_count == _degree() * plan.nchecks" => "plan.edge_count == sum(diff(plan.check_offsets))")
    end
    text
end

function adapted_source(filename, degree, optimized; ragged=false)
    text = read(joinpath(SOURCE_DIR, filename), String)
    text = replace(text, "const CHECK_DEGREE = 6" => "const CHECK_DEGREE = $degree")
    # A degree specialization changes the graph support only. Every arithmetic
    # equation, objective weight, learned schedule and stopping rule is retained.
    if filename in ("factorial_solver.jl", "persistence_split_solver.jl")
        dependency = filename == "factorial_solver.jl" ? "CheckLocalParityAWGN" : "CheckLocalFactorialAWGN"
        start = findfirst("const BP_GD_ROOT", text).start
        stop = findfirst("using .$dependency", text).stop
        text = text[1:start-1] * "const $dependency = parentmodule(@__MODULE__).$dependency\nusing .$dependency" * text[stop+1:end]
    elseif filename == "predictor_corrector_solver.jl"
        start = findfirst("module ParityCoreSource", text).start
        stop = findfirst("\nend\n", text[start:end]).stop + start - 1
        text = text[1:start-1] * "const ParityCoreSource = parentmodule(@__MODULE__)\n" * text[stop+1:end]
    end
    if filename == "CheckLocalParityAWGN.jl"
        text = replace_required(text, "bits[bit] = _sigmoid(-signal.llr[bit] / tau)", "bits[bit] = _fixed_b(_sigmoid(-signal.llr[bit] / tau), bit)")
        text = replace_required(text, "output[bit] = clamp(preclip, 0.0, 1.0)", "output[bit] = _fixed_b(clamp(preclip, 0.0, 1.0), bit)")
        text = replace_required(text, "bit_clip_codes[bit] = 0.0 < preclip < 1.0 ? UInt8(1) : UInt8(0)", "bit_clip_codes[bit] = !_CONSTRAINTS[].mask[bit] && 0.0 < preclip < 1.0 ? UInt8(1) : UInt8(0)")
        if optimized
            old = "distances = sort([abs(clamp(input[index], 0.0, 1.0) - 0.5)\n                              for index in 1:CHECK_DEGREE])\n            abs(distances[1] - distances[2]) <= threshold && return true"
            new = "first_distance = Inf; second_distance = Inf\n            for index in 1:CHECK_DEGREE\n                distance = abs(clamp(input[index], 0.0, 1.0) - 0.5)\n                if distance < first_distance\n                    second_distance = first_distance; first_distance = distance\n                elseif distance < second_distance\n                    second_distance = distance\n                end\n            end\n            abs(first_distance - second_distance) <= threshold && return true"
            text = replace_required(text, old, new)
        end
    elseif filename == "factorial_solver.jl"
        text = replace_required(text, "bits[bit] = _sigmoid(-llr[bit] / tau)", "bits[bit] = _fixed_b(_sigmoid(-llr[bit] / tau), bit)")
        text = replace_required(text, "output[bit] = clamp(numerator / denominator, 0.0, 1.0)", "output[bit] = _fixed_b(clamp(numerator / denominator, 0.0, 1.0), bit)")
    elseif startswith(filename, "smooth_")
        text = replace_required(text, "tanh(u[bit])", "_shared_value(u[bit], bit)")
        text = replace(text, "tanh.(u)" => "_shared_values(u)")
        if filename == "smooth_metric_solver.jl"
            text = replace_required(text, "workspace.shared_direction[bit] =\n            arm.shared_metric", "workspace.shared_direction[bit] = _CONSTRAINTS[].mask[bit] ? 0.0 :\n            arm.shared_metric")
        end
    elseif filename == "predictor_corrector_solver.jl"
        text = replace_required(text, "state.b[bit] = _sigmoid(-Float64(llr[bit]) / schedule.tau)", "state.b[bit] = _fixed_b(_sigmoid(-Float64(llr[bit]) / schedule.tau), bit)")
        text = replace_required(text, "output.b[bit] = clamp(base.b[bit] -\n                              direction.bit[bit] / denominator,\n                              0.0, 1.0)", "output.b[bit] = _fixed_b(clamp(base.b[bit] -\n                              direction.bit[bit] / denominator,\n                              0.0, 1.0), bit)")
    elseif filename == "parity_admm_decoder.jl" && optimized
        first = findfirst("function project_even!", text).start
        last = findfirst("function syndrome_weight", text).start
        text = text[1:first-1] * "const project_even! = parentmodule(@__MODULE__).parity_project_fast!\n\n" * text[last:end]
    end
    ragged && (text = ragged_source(text, filename, degree))
    first_newline = findfirst('\n', text)
    text[1:first_newline] * CONSTRAINT_HOOKS * "\n" * text[first_newline+1:end]
end

function backend(degree::Int, optimized::Bool; ragged=false)
    get!(BACKENDS, (degree, optimized, ragged)) do
        verify_source_files()
        1 <= degree <= 20 || throw(ArgumentError("exact-support specialization supports maximum check degree 1:20"))
        holder = Module(gensym(:CompatibleDecoderBackend))
        Core.eval(holder, :(const CONSTRAINTS = Ref((mask=falses(0), bits=falses(0)))))
        Core.eval(holder, :(const ACTIVE_DEGREE = Ref($degree)))
        Core.eval(holder, :(const MAX_DEGREE = $degree))
        Core.eval(holder, :(const parity_project_fast! = $parity_project_fast!))
        for file in ("CheckLocalParityAWGN.jl", "factorial_solver.jl", "persistence_split_solver.jl",
                     "smooth_product_solver.jl", "smooth_exact_solver.jl", "smooth_metric_solver.jl",
                     "predictor_corrector_solver.jl", "parity_admm_decoder.jl", "affine_codeword_decoder.jl")
            Base.include_string(holder, adapted_source(file, degree, optimized; ragged), joinpath(SOURCE_DIR, file))
        end
        holder
    end
end

function graph_key(data)
    # Geometry is checked by content, never solely by length or an object id.
    io = IOBuffer()
    write(io, Int64(data.n))
    for check in data.checks
        write(io, Int64(length(check)))
        for bit in check
            write(io, Int64(bit))
        end
    end
    bytes2hex(sha256(take!(io)))
end

function prepare_variant!(variant_id, ctx; optimized=false)
    # Caller-owned adjacency arrays are mutable. Hash their current contents on
    # every call so in-place edits cannot silently reuse an old execution plan.
    data = validate_context(ctx)
    degrees = unique(length.(data.checks))
    digest = graph_key(data)
    holder = backend(maximum(degrees), optimized; ragged=length(degrees)>1 || only(degrees)<2 || maximum(degrees)>6)
    key = (digest, optimized)
    plans = get!(PLAN_CACHE, key) do
        Base.invokelatest(_make_plans, holder, data)
    end
    (; holder, plans, data, key)
end

function _make_plans(holder, data)
    (; factorial=holder.CheckLocalParityAWGN.prepare_plan(data.checks, data.n),
       product=holder.SmoothProductGBPEAWGN.prepare_plan(data.checks, data.n; require_regular_3_6=false),
       exact=holder.SmoothExactGBPEAWGN.prepare_plan(data.checks, data.n; require_regular_3_6=false),
       metric=holder.SmoothMetricGBPEAWGN.prepare_plan(data.checks, data.n; require_regular_3_6=false),
       admm=holder.ParityADMMDecoder.prepare(data.checks, data.n))
end

function decoder_ids()
    vcat(["factorial-" * bitstring(UInt8(i))[end-2:end] for i in 0:7],
         ["persistence-" * label for label in ("Z0L0", "Z0L1", "Z1L1")],
         ["smooth-product-" * label for label in ("1000", "1010", "1100", "1110")],
         ["smooth-exact-" * label for label in ("1001", "1011", "1101", "1111")],
         ["smooth-metric-" * label for label in ("EE", "NE", "EN", "NN")],
         ["predictor-corrector", "terminal-nms8", "parity-admm", "affine-hard", "affine-nms"])
end

function factorial_schedule(holder, ctx, binary)
    scale = getfield_or(ctx, :schedule_scales, (rho=1.0, gamma=1.0, tau=1.0))
    values = getfield_or(ctx, :decoder_schedule, FROZEN_SCHEDULE)
    Base.invokelatest(holder.CheckLocalParityAWGN.FixedSchedule,
        Float64.(values["rho"]) .* scale.rho, Float64.(values["gamma"]) .* scale.gamma;
        tau=Float64(values["tau"])*scale.tau, alpha=binary ? 0.8 : 0.0)
end

function terminal_nms(ctx, data)
    # Keep the production check update and eight-sweep/syndrome stopping policy.
    # Extend its known-pilot handling to hard shared constraints: fixed variables
    # send their known likelihood at every sweep and never collect incoming
    # evidence into a different hard value. Free-variable equations are unchanged.
    hasproperty(ctx, :core) && hasproperty(ctx, :receiver) && hasproperty(ctx, :code) ||
        throw(ArgumentError("terminal NMS needs core, receiver, code"))
    update! = getproperty(ctx.core, :_bp_check_normalized_min_sum!)
    Base.invokelatest(_terminal_nms_impl, update!, ctx.code.var_edges, data)
end

function _terminal_nms_impl(check_update!, variable_edges, data)
    lch=copy(data.llr)
    for i in eachindex(lch)
        data.fixed[i] && (lch[i]=data.fixed_bits[i] ? -20.0 : 20.0)
    end
    q=[lch[check] for check in data.checks]
    r=[zeros(length(check)) for check in data.checks]
    lpost=copy(lch); word=falses(data.n)
    syndrome=typemax(Int); iterations=0
    for iteration in 1:8
        iterations=iteration
        for check in eachindex(q)
            check_update!(r[check],q[check])
        end
        @inbounds for bit in 1:data.n
            total=lch[bit]
            if !data.fixed[bit]
                for (check,position) in variable_edges[bit]
                    total+=r[check][position]
                end
            end
            lpost[bit]=total
            word[bit]=total<0.0
            for (check,position) in variable_edges[bit]
                q[check][position]=data.fixed[bit] ? lch[bit] : total-r[check][position]
            end
        end
        syndrome=count(check -> isodd(count(i -> word[i],check)),data.checks)
        syndrome==0 && break
    end
    (; word,raw=(lpost_metric=-lpost,valid=syndrome==0,syndrome,iterations,
                  known_bits_policy=:hard_coordinates_each_sweep))
end

function _decode(variant_id::AbstractString, ctx, optimized, prepared)
    h, p, d = prepared.holder, prepared.plans, prepared.data
    h.CONSTRAINTS[] = (mask=d.fixed, bits=d.fixed_bits)
    h.ACTIVE_DEGREE[] = maximum(length, d.checks)
    result = nothing; soft = nothing; iterations = 100
    if startswith(variant_id, "factorial-")
        arm = h.CheckLocalFactorialAWGN.arm_from_label(last(split(variant_id, '-')))
        schedule = factorial_schedule(h, ctx, arm.binary_attraction)
        result = h.CheckLocalFactorialAWGN.decode(p.factorial, d.llr, schedule, arm)
        soft = result.values; word = BitVector(soft .> 0.5)
        iterations = length(schedule.rho)
    elseif startswith(variant_id, "persistence-")
        arm = h.CheckLocalPersistenceSplitAWGN.arm_from_label(last(split(variant_id, '-')))
        schedule = factorial_schedule(h, ctx, true)
        result = h.CheckLocalPersistenceSplitAWGN.decode(p.factorial, d.llr, schedule, arm)
        soft = result.values; word = BitVector(soft .> 0.5)
        iterations = length(schedule.rho)
    elseif startswith(variant_id, "smooth-")
        group = split(variant_id, '-')[2]
        mod = group == "product" ? h.SmoothProductGBPEAWGN : group == "exact" ? h.SmoothExactGBPEAWGN : h.SmoothMetricGBPEAWGN
        plan = group == "product" ? p.product : group == "exact" ? p.exact : p.metric
        arm = mod.arm_from_label(last(split(variant_id, '-')))
        result = mod.decode(plan, d.llr, arm)
        soft = result.soft_output; word = BitVector(soft .< 0.0)
    elseif variant_id == "predictor-corrector"
        schedule = h.CheckLocalPredictorCorrectorAWGN.PredictorCorrectorSchedule(FROZEN_SCHEDULE["rho"], FROZEN_SCHEDULE["gamma"]; tau=FROZEN_SCHEDULE["tau"])
        result = h.CheckLocalPredictorCorrectorAWGN.decode(p.factorial, d.llr, schedule)
        soft = result.b; word = copy(result.hard)
    elseif startswith(variant_id, "parity-admm")
        options = getfield_or(ctx, :decoder_options, (;))
        accept = getfield_or(ctx, :accept_word, word -> true)
        result = h.ParityADMMDecoder.decode(p.admm, d.llr;
            fixed_mask=d.fixed, fixed_bits=d.fixed_bits, accept_word=accept, options...)
        soft = result.relaxed; word = copy(result.word)
        iterations = result.iterations_run
    elseif variant_id == "terminal-nms8"
        result = terminal_nms(ctx, d); word = result.word
        iterations = getfield_or(result.raw, :iterations, 8)
    elseif variant_id in ("affine-hard", "affine-nms")
        affine_key = (prepared.key, :affine, ctx.payload_length, objectid(ctx.code), objectid(ctx.receiver))
        affine = get!(PLAN_CACHE, affine_key) do
            h.AffineCodewordDecoder.prepare(ctx.receiver, ctx.code, ctx.payload_length)
        end
        initial = variant_id == "affine-hard" ? nothing : ctx.payload_from_word(terminal_nms(ctx, d).word)
        result = h.AffineCodewordDecoder.greedy_decode(affine, d.llr; initial_payload=initial)
        word = copy(result.word); iterations = result.flips
    else
        throw(ArgumentError("unknown standalone decoder: $variant_id"))
    end
    length(word) == d.n || error("decoder returned wrong codeword length")
    all(word[d.fixed] .== d.fixed_bits[d.fixed]) || error("decoder violated fixed pilots")
    soft === nothing || all(isfinite, soft) || error("nonfinite decoder state")
    syndrome = count(check -> isodd(count(i -> word[i], check)), d.checks)
    payload = hasproperty(ctx, :payload_from_word) ? BitVector(ctx.payload_from_word(word)) : BitVector()
    (; word, payload, soft, syndrome, fixed_bits_valid=true, iterations, raw=result,
       variant_id=String(variant_id), optimized, llr_polarity=:positive_bit_zero,
       geometry=(coded_bits=d.n, checks=length(d.checks), check_degrees=sort!(unique(length.(d.checks)))),
       constraint_policy=:hard_shared_coordinates_each_update,
       cost_function_changed=false)
end

"""Decode one truth-free common terminal context. Calls are serialized because
archived modules retain module-local constraint bindings; contexts never share
dynamic solver states. Preparation and immutable geometry may be cached.
"""
function decode_variant(variant_id, ctx; optimized=false)
    lock(CALL_LOCK) do
        # Newly loaded source methods need a world-age boundary.
        prepared = prepare_variant!(String(variant_id), ctx; optimized)
        Base.invokelatest(_decode, String(variant_id), ctx, optimized, prepared)
    end
end

end # module
