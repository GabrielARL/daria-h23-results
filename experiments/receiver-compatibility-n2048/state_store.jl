module N2048StateStore
using Serialization,SHA
const CODEC=joinpath(@__DIR__,"state_codec.py")
const PYTHON=get(ENV,"DARIA_PYTHON","python")
function read_state(path)
    bytes=read(Cmd([PYTHON,"-B",CODEC,"decode",path]))
    deserialize(IOBuffer(bytes))
end
function write_state(path,value)
    any(ispath,(path,path*".tmp",path*".serialization.tmp")) && error("Refusing to overwrite state evidence")
    mkpath(dirname(path));plain=path*".serialization.tmp"
    open(plain,"w") do io;serialize(io,value);flush(io);end
    run(Cmd([PYTHON,"-B",CODEC,"encode",plain,path*".tmp"]))
    isequal(read_state(path*".tmp"),value) || error("Lossless state readback differs")
    mv(path*".tmp",path;force=false)
    rm(plain)
    bytes2hex(open(sha256,path))
end
end
