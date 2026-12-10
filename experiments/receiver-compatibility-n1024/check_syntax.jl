using SHA, TOML
badsyntax(x)=x isa Expr && (x.head in (:error,:incomplete) || any(badsyntax,x.args))
files=filter(f -> endswith(f,".jl"),readdir(@__DIR__;join=true))
digests=Dict{String,String}()
for file in files
    content=read(file,String)
    badsyntax(Meta.parseall(content;filename=file)) && error("Parse failed: $file")
    digests[basename(file)]=bytes2hex(sha256(content))
end
open(joinpath(@__DIR__,"syntax_validation.toml"),"w") do io
    TOML.print(io,Dict("status"=>"pass","julia_version"=>string(VERSION),"files"=>digests);sorted=true)
end
println("Parsed ",length(files)," Julia source files successfully")
