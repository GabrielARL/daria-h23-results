module ReceiverSchema

using TOML

const SPEC = TOML.parsefile(joinpath(@__DIR__, "receiver_schema.toml"))
const VERSION = Int(SPEC["schema_version"])
const CANONICAL_RECEIVERS = Tuple(String.(SPEC["canonical_receivers"]))
const FACADES = Dict(String(key) => Symbol(value) for (key, value) in SPEC["facades"])
const RECEIVER_ALIASES = Dict(String(key) => String(value) for (key, value) in SPEC["receiver_aliases"])
const OPTION_ALIASES = Dict(String(key) => String(value) for (key, value) in SPEC["option_aliases"])
const CANONICAL_TO_LEGACY_OPTION = Dict(value => key for (key, value) in OPTION_ALIASES)

function canonical_receiver_name(name)
    text = strip(String(name))
    isempty(text) && throw(ArgumentError("receiver name must not be empty"))
    get(RECEIVER_ALIASES, text, text)
end

function receiver_names(names=CANONICAL_RECEIVERS; allowed=CANONICAL_RECEIVERS)
    permitted = Set(String.(allowed))
    selected = String[]
    sources = Dict{String,String}()
    for name in collect(names)
        raw = strip(String(name))
        canonical = canonical_receiver_name(raw)
        haskey(sources, canonical) && throw(ArgumentError(
            "receiver names $(repr(sources[canonical])) and $(repr(raw)) both select $(repr(canonical))"))
        canonical in permitted || throw(ArgumentError("unknown receiver: $raw"))
        sources[canonical] = raw
        push!(selected, canonical)
    end
    isempty(selected) && throw(ArgumentError("at least one receiver must be selected"))
    Tuple(selected)
end

canonical_option_name(name) = get(OPTION_ALIASES, String(name), String(name))

function normalize_options(options)
    options isa AbstractDict || throw(ArgumentError("receiver options must be a table"))
    normalized = Dict{String,Any}()
    sources = Dict{String,String}()
    for (name, value) in options
        raw = String(name)
        canonical = canonical_option_name(raw)
        haskey(sources, canonical) && throw(ArgumentError(
            "receiver option keys $(repr(sources[canonical])) and $(repr(raw)) both set $(repr(canonical))"))
        sources[canonical] = raw
        normalized[canonical] = value
    end
    normalized
end

function normalize_receiver_options(config)
    table = get(config, "receivers", Dict())
    table isa AbstractDict || throw(ArgumentError("receivers must be a table"))
    normalized = Dict{String,Dict{String,Any}}()
    sources = Dict{String,String}()
    for (name, options) in table
        raw = String(name)
        canonical = canonical_receiver_name(raw)
        canonical in CANONICAL_RECEIVERS || throw(ArgumentError("unknown receiver options: $raw"))
        haskey(sources, canonical) && throw(ArgumentError(
            "receiver option tables $(repr(sources[canonical])) and $(repr(raw)) both select $(repr(canonical))"))
        sources[canonical] = raw
        normalized[canonical] = normalize_options(options)
    end
    normalized
end

function schema_version(config)
    root = get(config, "receiver_schema_version", nothing)
    campaign = get(config, "campaign", Dict())
    nested = campaign isa AbstractDict ? get(campaign, "receiver_schema_version", nothing) : nothing
    root !== nothing && nested !== nothing && root != nested &&
        throw(ArgumentError("conflicting receiver_schema_version values"))
    version = root === nothing ? (nested === nothing ? 1 : nested) : root
    version isa Integer && !(version isa Bool) ||
        throw(ArgumentError("unsupported receiver_schema_version: $version"))
    version in (1, VERSION) || throw(ArgumentError("unsupported receiver_schema_version: $version"))
    Int(version)
end

end
