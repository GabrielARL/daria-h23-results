module JointGradientRed1H1Contract

function source_archive(relative)
    name = replace(String(relative), '\\' => '/')
    any(part -> part == "..", split(name, '/')) && throw(ArgumentError("source path escapes repository"))
    startswith(name, "JunaCore/") && return "source/" * name
    prefix = "experiments/red12_four_receivers/"
    startswith(name, prefix) && return "source/experiment/" * name[length(prefix)+1:end]
    throw(ArgumentError("unexpected replay source path: $name"))
end

function replay_fields_match(group)
    isempty(group) && throw(ArgumentError("frame must contain a reference case"))
    first_row = first(group)
    for field in ("snapshot", "payload_seed", "noise_seed", "payload_sha256", "transmitted_sha256", "replayed_sha256", "reference_power")
        all(row[field] == first_row[field] for row in group) ||
            throw(ArgumentError("reference $field changes within frame"))
    end
    true
end

end
