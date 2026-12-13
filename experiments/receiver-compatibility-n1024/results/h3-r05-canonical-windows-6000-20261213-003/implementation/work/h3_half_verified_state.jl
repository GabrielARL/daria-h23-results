using SHA,Serialization
"""Hash the same bytes that are deserialized; never admit a changed checkpoint."""
function read_verified_state(path, expected_sha256)
    bytes=read(path)
    bytes2hex(SHA.sha256(bytes))==expected_sha256 || error("Checkpoint SHA-256 mismatch: $path")
    deserialize(IOBuffer(bytes))
end
