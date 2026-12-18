module R14InputBundle
using TOML, SHA, Statistics
using ..CompatibleN2048Fixtures
const F = CompatibleN2048Fixtures
const GRAPH = "49e4096f9b26e40f9510a9f72c3fa1c988c457f8001c28765cbc6f9f33672997"
const FIVE = ("payload", "transmitted", "replayed", "noise", "received")
const CACHE = Dict{Tuple{String, Int}, Any}()
require(ok, message) = ok || error(message)
population(h) = ["$p-snr$(lpad(s, 2, '0'))-red$c-h$h-f$(lpad(f, 2, '0'))"
    for p in ("p025", "p05", "p15") for c in 1:4 for s in 0:2:30 for f in 1:47]
function pinned(path, digest)
    require(isfile(path) && !islink(path), "Missing or symlinked input: $path")
    data = read(path); require(bytes2hex(sha256(data)) == digest, "Input hash differs: $path"); data
end
function bind(root, h, completion_sha256, provenance_sha256, reference_sha256)
    h in (1, 2, 3) || error("Unknown hydrophone assignment")
    pins = (String(completion_sha256), String(provenance_sha256), String(reference_sha256))
    all(x -> occursin(r"^[a-f0-9]{64}$", x), pins) || error("External input pins are required")
    root = realpath(root)
    donebytes = pinned(joinpath(root, "completion.toml"), pins[1])
    pinned(joinpath(root, "provenance.json"), pins[2])
    refbytes = pinned(joinpath(root, "reference.toml"), pins[3])
    get!(CACHE, (root, h)) do
        done = TOML.parse(String(donebytes)); ref = TOML.parse(String(refbytes)); m = done["metadata"]
        require(done["status"] == "complete" && done["production_receiver_solves"] == 0, "Incomplete inputs")
        require((m["N"], m["rate"], m["code_n"], m["code_k"], m["frame_ofdm_symbols"], m["hydrophone"]) ==
                (2048, "1/4", 12240, 3060, 3, h), "Foreign rate-1/4 input geometry")
        ids = population(h)
        require(m["population_complete"] && m["case_indices"] == collect(1:9024) &&
                m["case_ids"] == ids && Set(keys(done["cases"])) == Set(ids), "Input population differs")
        require(m == ref["metadata"] && Set(keys(ref["cases"])) == Set(ids) &&
                m["provenance_sha256"] == pins[2] && done["reference_sha256"] == pins[3], "Input binding differs")
        (; root, h, done, ref, pins)
    end
end
function read_array(b, info, name, identity)
    digest = identity[name * "_sha256"]
    require(occursin(r"^[a-f0-9]{64}$", digest) && info["path"] == "objects/" * digest * ".bin" && info["sha256"] == digest, "Unsafe object path")
    n = info["elements"]; width = name == "payload" ? 1 : 16
    require(n > 0 && info["shape"] == [n] && info["bytes"] == width * n && info["endianness"] == "little" &&
            info["storage_order"] == "column-major" && info["dtype"] == (name == "payload" ? "UInt8" : "ComplexF64"), "Array representation differs")
    data = pinned(joinpath(b.root, info["path"]), digest); require(length(data) == width * n, "Array length differs")
    name == "payload" && (require(all(x -> x <= 1, data), "Nonbinary payload"); return BitVector(data .== 1))
    values = copy(reinterpret(ComplexF64, data)); require(all(isfinite, values), "Nonfinite input"); values
end
function materialize(runtime, root, h, index, completion_sha256, provenance_sha256, reference_sha256)
    b = bind(root, h, completion_sha256, provenance_sha256, reference_sha256); require(index in 1:9024, "Case outside population")
    id = b.done["metadata"]["case_ids"][index]; row = TOML.parse(String(pinned(joinpath(b.root, "cases", id * ".toml"), b.done["cases"][id])))
    identity = b.ref["cases"][id]; pilot = row["pilot"]; capture = row["capture"]; frame = row["frame"]; snr = row["snr_db"]
    require(row["case_id"] == id && row["population_case_index"] == index && row["N"] == 2048 && row["rate"] == "1/4" &&
            row["hydrophone"] == h && row["no_receiver_solve"] && row["canonical_identity"] == identity && row["provenance_sha256"] == b.pins[2], "Case identity differs")
    require(identity["configuration_sha256"] == F.CONFIG_SHA[pilot] && identity["graph_sha256"] == GRAPH &&
            identity["payload_bits"] == F.PAYLOAD_BITS[pilot] && identity["payload_seed"] == 4 + 100000 * capture + frame &&
            identity["noise_seed"] == 4 + 10000000 + 100000 * capture + 1000 * h + frame, "Input pins/seeds differ")
    context = get!(runtime.contexts, "n2048/r14/" * pilot) do
        F.configuration_context(runtime, pilot)
    end
    require(context.graph.parity_sha256 == GRAPH && context.code.n == 12240 && context.code.k == 3060 && length(context.plan.layouts) == 3 && context.settings.fs == row["sample_rate_hz"], "Receiver geometry differs")
    a = Dict(name => read_array(b, row["arrays"][name], name, identity) for name in FIVE)
    require(length(a["payload"]) == F.PAYLOAD_BITS[pilot] && length(a["transmitted"]) == 9600 && length(a["received"]) == length(a["replayed"]) == length(a["noise"]), "Input lengths differ")
    require(a["replayed"] + a["noise"] == a["received"] && isapprox(mean(abs2, a["replayed"]), row["reference_power"]; rtol=1e-12) &&
            isapprox(row["noise_power"], row["reference_power"] / 10.0^(snr / 10); rtol=1e-12), "Signal construction differs")
    received = a["received"]
    acquired = Base.invokelatest(runtime.paper.lfm.acquire, received, context.geometry; fc=context.settings.fc, pilot_guard=context.pilot_guard)
    require(acquired.diagnostics.acquired, "Received-array acquisition failed")
    require(Base.invokelatest(runtime.paper.support.sha_signal, received) == identity["received_sha256"], "Acquisition mutated input")
    identity = merge(copy(identity), Dict("snr_db" => Float64(snr), "pilot_id" => pilot, "hydrophone" => h, "capture" => capture, "frame" => frame,
        "population_case_index" => index, "corrected_sha256" => Base.invokelatest(runtime.paper.support.sha_signal, acquired.waveform),
        "completion_sha256" => b.pins[1], "provenance_sha256" => b.pins[2], "reference_sha256" => b.pins[3]))
    case = (; case_id=id, bits=a["payload"], waveform=acquired.waveform, diagnostics=acquired.diagnostics, noise_power=Float64(row["noise_power"]))
    (; runtime, context, case, identity, truth=copy(a["payload"]), rate="1/4")
end
end
