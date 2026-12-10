"""Write portable CSV samples: real,imag, with no serialization dependency."""
function save_samples(path::AbstractString,samples::AbstractVector)
    open(path,"w") do io
        println(io,"real,imag")
        for x in samples
            isfinite(x) || throw(ArgumentError("samples must be finite"))
            println(io,real(x),',',imag(x))
        end
    end
    path
end

function load_samples(path::AbstractString)
    lines=readlines(path)
    !isempty(lines)&&strip(lines[1])=="real,imag" || throw(ArgumentError("expected CSV header real,imag"))
    result=ComplexF64[]
    for (i,line) in enumerate(lines[2:end])
        cells=split(line,',')
        length(cells)==2 || throw(ArgumentError("invalid sample row $(i+1)"))
        x=complex(parse(Float64,cells[1]),parse(Float64,cells[2]))
        isfinite(x) || throw(ArgumentError("nonfinite sample at row $(i+1)"))
        push!(result,x)
    end
    result
end

"""Verify every vendored source against the retained source hashes."""
function verify_upstream()
    root=normpath(joinpath(@__DIR__,".."))
    manifest=TOML.parsefile(joinpath(root,"provenance","upstream_sources.toml"))
    for record in manifest["sources"]
        path=joinpath(root,record["local"])
        bytes2hex(sha256(read(path)))==record["sha256"] || error("source hash mismatch: $path")
    end
    true
end
