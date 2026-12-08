#!/usr/bin/env julia

"""
Authenticated SPEED-S3 adapter for the missing paper-curve CAJODE jobs.

SPEED-S3 delegates every numerical update to SPEED-S2 and changes only the
maximum-update schedule: the finite SNR specified by this offline campaign
selects 10 updates at or below 2 dB and 50 updates otherwise. Strict
parity/fixed-coordinate/CRC acceptance remains enabled after every completed
update. This campaign-specified SNR is not a receiver-side SNR estimate.
The generated preflight opens no Red capture.  The plan command snapshots the
V7 Standard/Partial-FFT packet used as the scenario and payload reference for
each new curve. Linux packets retain available byte-level equality through the
received samples; front-end-specific corrected samples remain audit metadata.
Historical Windows and compact-wrapper signal hashes are also audit metadata.
"""
module PaperCurveCompletion

using Dates
using FFTW
using LinearAlgebra
using Random
using SHA
using Statistics
using TOML
import JadeJcade

include(joinpath(@__DIR__, "run_sapphire_rate_half.jl"))
const Support = SapphireRateHalf
const Frozen = Support.Frozen

const ROOT = normpath(joinpath(@__DIR__, ".."))
const ATTEMPT_R14 = "R3-CAJODE-PAPER-R14-FILL-005"
const ATTEMPT_R12 = "R3-CAJODE-PAPER-R12-FILL-005"
const STOPPING_POLICY_INPUT = "specified_snr_db"
const LOW_SNR_THRESHOLD_DB = 2.0
const LOW_SNR_MAXIMUM_UPDATES = 10
const NORMAL_MAXIMUM_UPDATES = 50
const MAXIMUM_UPDATE_CEILING = NORMAL_MAXIMUM_UPDATES
const PREFLIGHT_SPECIFIED_SNR_DB = 0.0
const EXPECTED_JULIA = v"1.12.6"
const BASE_RUNNER = joinpath(@__DIR__, "run_cajode_red4_h3_ber_002.jl")
const BASE_RUNNER_SHA256 =
    "5d3aaf471457dd319c4acdc9bb92b90daa5c88475bd0dab56a2a856e92614708"
const DEFAULT_CONFIG_ROOT =
    "/home/gabiel/Documents/GitHub/JunaV2/experiments/two_lfm/configs"
const DEFAULT_V7_ROOT = "/home/gabiel/Documents/GitHub/JunaV2"
const V7_SOURCE_COMMIT = "697142caa85be20ce890c818cc87f0096285ba07"
const BASELINE_CATALOG_SHA256 =
    "d5cbf5d1f6965266df8a972ed358954c91eebd1f840ae682070ae4138a7ebb47"
const CAJODE_COMMIT = "486eb2e89cf2f2a9ea5b3f59cbbab8d46d2d47af"
const CAJODE_FACADE_SHA256 =
    "93cc1ce046a32c02ff8fd5a2c671fe21714fed4bd5837b038447ea773a24eb26"
const SPEED_S1_SHA256 =
    "eae91e2f745e8b443a90774d00566898b078a59c84576aac1a431a860b147caa"
const SPEED_S2_SHA256 =
    "f936ab65bffb2e6ad70f0713fbb61a3be72db9715a8c8965e0bcf0ffabd33cdd"
const SPEED_S3_SHA256 =
    "228455661aabb7db5c954d3b1436d2d08efe9d57c122ec98e7d1d8cc70ebaa52"
const SPEED_S3_ATTEMPT_ID = "R3-PARITY-ADMM-TEMPORAL-SPEED-S3-001"
const PREDECESSOR_PLAN_SHA256 =
    "b5906d6887d54cc3b07292b62c267b8f652e3e2601607d1b143036917ae555ce"
const RECONSTRUCTION_RUNNER_SHA256 =
    "cd2cc7dfd9bd4fea565d93e18b5b8b004bce1e66f02a73a3907c6556e3e499b8"
const ROUTE3_LOCK_PATH = "/tmp/jadejcade-r3-exclusive.lock"
const HASH_FIELDS = ("payload_sha256", "transmitted_sha256", "replayed_sha256",
    "noise_sha256", "received_sha256", "corrected_sha256")
const PHYSICAL_INPUT_HASH_FIELDS = HASH_FIELDS[2:5]
const SIGNAL_POLICY_EXACT = "exact_linux_received"
const SIGNAL_POLICY_AUDIT = "historical_audit"

module SpeedS3Backend end
const SPEED_S3_BACKEND = Ref{Any}(nothing)
const CAPTURE_SHA256 = Dict(
    1 => "09556b49e453a351f72b5c71435aab0048f68a80ab3b926ca4353dab47e89c45",
    2 => "0e42027cd51137e0c4519c7a9c109568ab513a5eece1abfc60b0073fe605f6eb",
    3 => "e3e4e53e96ec361e3df492616ae3f024727f039b5e5b1405dd709c8265798179",
    4 => "115ac3d1ae8b067858192f32a3fcfd073ee0220b3e2d0f5a6dc1dc7460bd27aa",
)

const CONFIGS = Dict(
    "n1024-p20" => (file="n1024-p20.toml", rate="1/4", fft=1024,
        symbols=5, n=10200, k=2550, payload=494, known=2040, tones=1020,
        config_sha256="d67d77d761f91a9c2bda281d8a0c23d555a3e4a61586f28c73278c219e866dd7",
        graph_sha256="fd8a50fb12c3206cbed2df604168bc2aa7d338b5a4317efdc4974a7c913bf9e7",
        bits="87e3b6c27173f2512b64cb3505f39ecdf47cff352abacea7f850a710a1d1388c",
        message="f8c107868a95dab49a6e7eb6b879de2e41117c58f55672cc7e6f3afc8a182ab3",
        codeword="e4df93cdad7b78200ddc404e6f7fc17a26d7f70db135b8afbd278f055420965d"),
    "n2048-p025" => (file="n2048-p025.toml", rate="1/4", fft=2048,
        symbols=3, n=12240, k=3060, payload=2744, known=300, tones=150,
        config_sha256="995474f5badf50819151ee7fde13c561ffb31871c350db34b94e5083ef198335",
        graph_sha256="49e4096f9b26e40f9510a9f72c3fa1c988c457f8001c28765cbc6f9f33672997",
        bits="3b9efee6589301bd905e872804e4a160e56f91bdfe8e35c23d26b95d6543a7d1",
        message="d862a67585e61a462a48c88e450408ddcfb3610bb24d766e6ed9f45278cdb545",
        codeword="080c05b0e49c143cfcb9f39e19e2d26d99f2c86bce8cf72d7f9b78aeac23c959"),
    "n2048-p05" => (file="n2048-p05.toml", rate="1/4", fft=2048,
        symbols=3, n=12240, k=3060, payload=2432, known=612, tones=306,
        config_sha256="137b4f523242f85a97010ac27f3bc2821bbc7111c38df5111f28fa8ca26201a4",
        graph_sha256="49e4096f9b26e40f9510a9f72c3fa1c988c457f8001c28765cbc6f9f33672997",
        bits="24aacd0db815c4f539b97706964509551043bda72337e28fa78c9cbd71c15eae",
        message="5b48c75bf6e872e58dfc2cc2279be648338ec5e92c4553ddbc783a6d6157781b",
        codeword="d0b14f72928224838f2b0f01cfe708dad9f741117a062fc27819b370f3321f0b"),
    "n2048-p075" => (file="n2048-p075.toml", rate="1/4", fft=2048,
        symbols=3, n=12240, k=3060, payload=2132, known=912, tones=456,
        config_sha256="6c5e80ab20759262b19481e7beb8316ae01e20b9911781a2f64981791e8187ec",
        graph_sha256="49e4096f9b26e40f9510a9f72c3fa1c988c457f8001c28765cbc6f9f33672997",
        bits="8136a38907c7967375b4ca4f2eed082d5c14762702f84cfde977caa01920b962",
        message="6d58de3226fe6a18c3fbf9b7f0be66b49758cf7c1b7395fde2ca6b283e12e780",
        codeword="eb939a2c9a30e78b197cdd41513265b6a563cc52cf0564dd407a3ab3345e5c7d"),
    "n2048-p12" => (file="n2048-p12.toml", rate="1/4", fft=2048,
        symbols=3, n=12240, k=3060, payload=1580, known=1464, tones=732,
        config_sha256="2d0058c3c18fdde1b101a8fc5bd5b254dc2ee8862b9153c19382f80a2e96806e",
        graph_sha256="49e4096f9b26e40f9510a9f72c3fa1c988c457f8001c28765cbc6f9f33672997",
        bits="b966e9c952268e506e1c474b8cea0bf83c3703477ccdbf149f8d9c74db8dfeb6",
        message="16e0738419fb0e8d361fdd51575ac0b6a2abe8463700c946c850ed475ec17e49",
        codeword="453c3a0ed76152bbafb529201cfb4107dd4e7e1cc576d702eb58a42a96977599"),
    "n2048-p15" => (file="n2048-p15.toml", rate="1/4", fft=2048,
        symbols=3, n=12240, k=3060, payload=1208, known=1836, tones=918,
        config_sha256="78e2cf4523bace2636c25029000f2f9e92da489914836b2032a1c3c8701f9c38",
        graph_sha256="49e4096f9b26e40f9510a9f72c3fa1c988c457f8001c28765cbc6f9f33672997",
        bits="30d0246df037f2f3adc66db13170e63fdd20c33a3db80788e752f92acea1873b",
        message="c3d486d4ce3e96f8cc4a5fcf403200c38868e22fad1e39c981cb870252f1506e",
        codeword="20b90014536cfb4ab1d392aff28e768b1727875e1455c8e9194ff0b27a6877ec"),
    "n2048-p20" => (file="n2048-p20.toml", rate="1/4", fft=2048,
        symbols=3, n=12240, k=3060, payload=596, known=2448, tones=1224,
        config_sha256="e9543338393a8b72ea8f7908b561b14db8fed281f49b794014d612d520fb55b6",
        graph_sha256="49e4096f9b26e40f9510a9f72c3fa1c988c457f8001c28765cbc6f9f33672997",
        bits="9d81a5c93ac817a61c85ce86930764d055602c7fd13491acf4eeff944066639b",
        message="7b75b3f136a9a8118c049e5497f113ca2fc7e8d0427bb56994f57488e9a3b868",
        codeword="cbd32926649a69546ce1a0073dc8e3a39cc6dd44c57e9caa00598a74c17e3bbd"),
    "n1024-r05-p20" => (file="n1024-r05-p20.toml", rate="1/2", fft=1024,
        symbols=5, n=10200, k=5100, payload=3044, known=2040, tones=1020,
        config_sha256="c9ae27b7c1b9f9d7698bc63557251987f08cfb17b9f058ebc089a4cf51f53274",
        graph_sha256="a49e36c5a206667dc92b1a920eacdd04ad28789aa831b40d4a3467f5b7b20a34",
        bits="87e3b6c27173f2512b64cb3505f39ecdf47cff352abacea7f850a710a1d1388c",
        message="dd895951f2104c63d157f27c6a3d8aa5236c15127819303a4772254e4a7b2a9b",
        codeword="e4df93cdad7b78200ddc404e6f7fc17a26d7f70db135b8afbd278f055420965d"),
    "n1024-r05-p025" => (file="n1024-r05-p025.toml", rate="1/2", fft=1024,
        symbols=5, n=10200, k=5100, payload=4834, known=250, tones=125,
        config_sha256="9ca314e47d95a706076dfe0bfbd2a45442e62e338d9f7414eeab3edd3eb50b42",
        graph_sha256="a49e36c5a206667dc92b1a920eacdd04ad28789aa831b40d4a3467f5b7b20a34",
        bits="621999bfc4099a4c3421452b6ea6fe24283be178fad82fd8002bd7e1fdb08fab",
        message="47dcada28893477d45c1fdd429134171dc66469d6fdae6c373536aaa96ee041c",
        codeword="ff6da454f53e1ff1c9b81e2ae048ad0a383a6da0393ea028b920b1cce62f4026"),
    "n1024-r05-p05" => (file="n1024-r05-p05.toml", rate="1/2", fft=1024,
        symbols=5, n=10200, k=5100, payload=4574, known=510, tones=255,
        config_sha256="1c27ca27f97da080493c9c6667d28b5a1ddb8c6b18f598d1ed03f6dc93802dc3",
        graph_sha256="a49e36c5a206667dc92b1a920eacdd04ad28789aa831b40d4a3467f5b7b20a34",
        bits="157cdb7f82e6713ce40f8848dbc5d6b3c3b646ec685685e710451341cfa6fcbd",
        message="b8981f3dc53c6bd6aecf8b5c78c94e0205394677067835e54879f15c8b0a9b4b",
        codeword="a7b685ec2ea971e08289977b6d67396a2f8c133b4e1d25ea76e2985d0621f7a7"),
    "n1024-r05-p075" => (file="n1024-r05-p075.toml", rate="1/2", fft=1024,
        symbols=5, n=10200, k=5100, payload=4324, known=760, tones=380,
        config_sha256="86fecb7003e894caabee67aac27d12ff2923842de7507a24e0e40b8255efcbfd",
        graph_sha256="a49e36c5a206667dc92b1a920eacdd04ad28789aa831b40d4a3467f5b7b20a34",
        bits="ca5538e67f9a57a25a01d9499e89b70c13d5172b45497cac2b22e470fa95729e",
        message="d30b613cffda19eed81d8ea5691db96e56a6ab8a68ac264406ffe0e847f5e1d8",
        codeword="47a61216c9225e03a57a40923b9f6dd2e883a6ed944b5d7f12cee808dcc3c193"),
    "n1024-r05-p12" => (file="n1024-r05-p12.toml", rate="1/2", fft=1024,
        symbols=5, n=10200, k=5100, payload=3864, known=1220, tones=610,
        config_sha256="0b865aa8a79d6133246e4664e797cbadfc83661221714f8e9a9ef827eb18eca8",
        graph_sha256="a49e36c5a206667dc92b1a920eacdd04ad28789aa831b40d4a3467f5b7b20a34",
        bits="d2687fc591b71d263acc2d6b5c16f2dd488793e259b69f54c59c01d07ce5b6c0",
        message="45188e8170483f8de7056c67f2e848458942ff5762a754cc2e88e6c003312331",
        codeword="f487bec57da83a6138b2421883ecb0776f9add8238f88c6ba1647a1cebe44e00"),
    "n1024-r05-p15" => (file="n1024-r05-p15.toml", rate="1/2", fft=1024,
        symbols=5, n=10200, k=5100, payload=3554, known=1530, tones=765,
        config_sha256="47a8d49aefa7978815014058500a8d39d1692c65d6e5ea85522dd11b9db98960",
        graph_sha256="a49e36c5a206667dc92b1a920eacdd04ad28789aa831b40d4a3467f5b7b20a34",
        bits="4d4166cb106bec303b8be02c69f8b6f3c8bafab50a5f2ddfcc76e565b7c7ac16",
        message="301b47440cbf322171920c640f4b15f97f46ddf4a3cf3e17d13b7ac1e10b4c3c",
        codeword="920b3a61a5d545c6baa72dc3c6def303506df2a23590e59a3ba1768fb21f7208"),
)

const N2048_R12 = Dict(
    "n2048-r05-p025" => (5804, 300, 150, "b78f55e6c52405f5753ad8ec81f9504dc4a9356d73d6e486582fb443b6105569", "3b9efee6589301bd905e872804e4a160e56f91bdfe8e35c23d26b95d6543a7d1", "a3da0d4a77011134303f9d635f5802720a64c3bcc1e55a7b54e6be6c3b08ad6e", "080c05b0e49c143cfcb9f39e19e2d26d99f2c86bce8cf72d7f9b78aeac23c959"),
    "n2048-r05-p05" => (5492, 612, 306, "0cf2a3f051025fb150ce0120478f5727aff0f377466e13e614c7e7ede160ed35", "24aacd0db815c4f539b97706964509551043bda72337e28fa78c9cbd71c15eae", "c59508346c7ad09edfeed8a863e1202fa35aaef4bbe4c751c91a9760dd5557d8", "d0b14f72928224838f2b0f01cfe708dad9f741117a062fc27819b370f3321f0b"),
    "n2048-r05-p075" => (5192, 912, 456, "b900864316e7c351679cff8ea45f481dc07b4364421d0fe582351ca685b46abe", "8136a38907c7967375b4ca4f2eed082d5c14762702f84cfde977caa01920b962", "6faa008edbf2fb14d13405fb817cd7145889a41b551aaa533b2839a8933d0c24", "eb939a2c9a30e78b197cdd41513265b6a563cc52cf0564dd407a3ab3345e5c7d"),
    "n2048-r05-p12" => (4640, 1464, 732, "9da2e5f2ffc705d37d17c39d119a3991460524312c664916277c1edc43751b94", "b966e9c952268e506e1c474b8cea0bf83c3703477ccdbf149f8d9c74db8dfeb6", "aedd48a94e7d59871870459bc6ee9b2848a04c69b238902db111fd1aa77c7216", "453c3a0ed76152bbafb529201cfb4107dd4e7e1cc576d702eb58a42a96977599"),
    "n2048-r05-p15" => (4268, 1836, 918, "2acedd8615fd184f5925cc157b57081d34771a6f95f281af167a90c9514e3e39", "30d0246df037f2f3adc66db13170e63fdd20c33a3db80788e752f92acea1873b", "265c1309598fe42066dc35a93805a5d4f88748477373c1e96386652f054591da", "20b90014536cfb4ab1d392aff28e768b1727875e1455c8e9194ff0b27a6877ec"),
)
for (id, (payload, known, tones, config, bits, message, codeword)) in N2048_R12
    CONFIGS[id] = (file=id * ".toml", rate="1/2", fft=2048, symbols=3,
        n=12240, k=6120, payload, known, tones, config_sha256=config,
        graph_sha256="8207aabba0f06c1ad458f5e89b9bb7054866807bd329279774bb910d04b53d39",
        bits, message, codeword)
end

sha_file(path) = bytes2hex(open(SHA.sha256, path))
utc() = string(now(UTC))
git_output(args...) = strip(read(Cmd(["git", "-C", ROOT, String.(args)...]), String))
git_output_at(path, args...) =
    strip(read(Cmd(["git", "-C", String(path), String.(args)...]), String))
config_root() = get(ENV, "PAPER_FILL_CONFIG_ROOT", DEFAULT_CONFIG_ROOT)
v7_root() = get(ENV, "PAPER_FILL_V7_ROOT", DEFAULT_V7_ROOT)
source_dict(source) = Dict(string(key) => value for (key, value) in pairs(source))

"""Return the frozen SPEED-S3 cap for a finite campaign-specified SNR."""
function policy_maximum_updates(specified_snr_db::Real)
    snr = Float64(specified_snr_db)
    isfinite(snr) || throw(ArgumentError("specified SNR must be finite"))
    snr <= LOW_SNR_THRESHOLD_DB ?
        LOW_SNR_MAXIMUM_UPDATES : NORMAL_MAXIMUM_UPDATES
end

function stopping_policy_record()
    Dict{String,Any}(
        "stopping_policy_input" => STOPPING_POLICY_INPUT,
        "low_snr_threshold_db" => LOW_SNR_THRESHOLD_DB,
        "low_snr_maximum_updates" => LOW_SNR_MAXIMUM_UPDATES,
        "normal_maximum_updates" => NORMAL_MAXIMUM_UPDATES,
        "maximum_updates_ceiling" => MAXIMUM_UPDATE_CEILING,
        "strict_acceptance_early_stopping" => true,
    )
end

function assert_stopping_policy(record, label)
    for (key, expected) in stopping_policy_record()
        get(record, key, nothing) == expected || error(
            "$label SPEED-S3 stopping policy changed at $key")
    end
    true
end

function fsync_file(io::IOStream, label)
    flush(io)
    ccall(:fsync, Cint, (Cint,), fd(io)) == 0 || error("fsync failed for $label")
end

function fsync_directory(path)
    directory_fd = ccall(:open, Cint, (Cstring, Cint), path, 0)
    directory_fd >= 0 || error("cannot open directory for fsync: $path")
    try
        ccall(:fsync, Cint, (Cint,), directory_fd) == 0 ||
            error("directory fsync failed: $path")
    finally
        ccall(:close, Cint, (Cint,), directory_fd)
    end
end

"""Publish a terminal TOML receipt only after its complete bytes are durable."""
function atomic_terminal_toml(path, value)
    target = abspath(path)
    parent = dirname(target)
    isdir(parent) || error("terminal receipt parent is absent: $parent")
    (ispath(target) || islink(target)) && error("refusing to overwrite $target")
    temporary = ""
    io = nothing
    try
        # mktemp performs the exclusive creation that Julia's string open modes
        # do not expose, while keeping the temporary inode in the target folder.
        temporary, io = mktemp(parent; cleanup=false)
        TOML.print(io, value; sorted=true)
        fsync_file(io, temporary)
        close(io)
        io = nothing
        # link(2) supplies a no-overwrite atomic commit.  The temporary name is
        # removed only after the terminal name exists, and the parent directory
        # is then fsynced so a power loss cannot expose a torn terminal receipt.
        ccall(:link, Cint, (Cstring, Cstring), temporary, target) == 0 ||
            error("cannot publish terminal receipt without overwrite: $target")
        rm(temporary)
        fsync_directory(parent)
    catch
        io !== nothing && isopen(io) && close(io)
        !isempty(temporary) && ispath(temporary) && rm(temporary; force=true)
        rethrow()
    end
    target
end

function source_record()
    VERSION == EXPECTED_JULIA || error("Julia $EXPECTED_JULIA required")
    Base.JLOptions().startupfile == 2 || error("--startup-file=no required")
    Threads.nthreads() == 1 || error("one Julia thread required")
    BLAS.set_num_threads(1); FFTW.set_num_threads(1)
    sha_file(BASE_RUNNER) == BASE_RUNNER_SHA256 || error("frozen base runner changed")
    isempty(git_output("status", "--porcelain", "--untracked-files=normal")) ||
        error("paper-fill source checkout is dirty")
    commit = git_output("rev-parse", "HEAD")
    expected = get(ENV, "PAPER_FILL_SOURCE_BASE", "")
    isempty(expected) && error("PAPER_FILL_SOURCE_BASE is required")
    commit == expected || error("paper-fill source differs from $expected")
    cajode = joinpath(ROOT, "vendor", "CAJODE")
    git_output_at(cajode, "rev-parse", "HEAD") == CAJODE_COMMIT ||
        error("SPEED-S3 CAJODE commit changed")
    isempty(git_output_at(cajode, "status", "--porcelain", "--untracked-files=normal")) ||
        error("SPEED-S3 CAJODE checkout is dirty")
    sha_file(joinpath(cajode, "src", "CAJODE.jl")) == CAJODE_FACADE_SHA256 ||
        error("SPEED-S3 CAJODE facade changed")
    sha_file(joinpath(cajode, "src", "current_routemap",
        "joint_cbz_temporal_speed_s1.jl")) == SPEED_S1_SHA256 ||
        error("retained SPEED-S1 core changed")
    sha_file(joinpath(cajode, "src", "current_routemap",
        "joint_cbz_temporal_speed_s2.jl")) == SPEED_S2_SHA256 ||
        error("retained SPEED-S2 core changed")
    sha_file(joinpath(cajode, "src", "current_routemap",
        "joint_cbz_temporal_speed_s3.jl")) == SPEED_S3_SHA256 ||
        error("SPEED-S3 policy wrapper changed")
    (; commit, runner_sha256=sha_file(@__FILE__),
       base_runner_sha256=BASE_RUNNER_SHA256,
       cajode_commit=CAJODE_COMMIT,
       cajode_facade_sha256=CAJODE_FACADE_SHA256,
       speed_s1_sha256=SPEED_S1_SHA256,
       speed_s2_sha256=SPEED_S2_SHA256,
       speed_s3_sha256=SPEED_S3_SHA256,
       implementation_attempt_id=SPEED_S3_ATTEMPT_ID)
end

"""Load SPEED-S1, SPEED-S2, then SPEED-S3 on one frozen receiver type stack."""
function load_speed_s3_backend()
    SPEED_S3_BACKEND[] !== nothing && return SPEED_S3_BACKEND[]
    reconstruction = joinpath(Frozen.source_root(), "EVAL-001", "experiments",
        "current_routemap", "run_joint_cbz_temporal_receiver_eval_001.jl")
    isfile(reconstruction) && sha_file(reconstruction) == RECONSTRUCTION_RUNNER_SHA256 ||
        error("frozen receiver reconstruction changed")
    Base.include(SpeedS3Backend, reconstruction)
    Core.eval(SpeedS3Backend, :(const RX = TEMPORALRXEVAL001Runner.RX))
    source = joinpath(ROOT, "vendor", "CAJODE", "src", "current_routemap")
    Base.include(SpeedS3Backend, joinpath(source, "joint_cbz_temporal_speed_s1.jl"))
    Base.include(SpeedS3Backend, joinpath(source, "joint_cbz_temporal_speed_s2.jl"))
    Base.include(SpeedS3Backend, joinpath(source, "joint_cbz_temporal_speed_s3.jl"))
    factory = Core.eval(SpeedS3Backend, :(()->begin
        evaluation = TEMPORALRXEVAL001Runner
        s1 = JointCBZTemporalSpeedS1
        s2 = JointCBZTemporalSpeedS2
        s3 = JointCBZTemporalSpeedS3
        (; R=evaluation.R, EVAL=evaluation, C=s3, S1=s1, S2=s2,
           shared=(s1.RX === evaluation.RX && s1.JT === evaluation.JT &&
                   s1.JC === evaluation.JC && s2.RX === evaluation.RX &&
                   s2.JT === evaluation.JT && s2.JC === evaluation.JC &&
                   s3.RX === evaluation.RX && s3.JT === evaluation.JT &&
                   s3.JC === evaluation.JC))
    end))
    loaded = Base.invokelatest(factory)
    loaded.shared || error("SPEED-S3 did not reuse the frozen receiver type stack")
    backend_threshold = Base.invokelatest(
        getproperty, loaded.C, :LOW_SNR_THRESHOLD_DB)
    backend_low_updates = Base.invokelatest(
        getproperty, loaded.C, :LOW_SNR_MAXIMUM_UPDATES)
    backend_normal_updates = Base.invokelatest(
        getproperty, loaded.C, :NORMAL_MAXIMUM_UPDATES)
    backend_maximum_updates = Base.invokelatest(
        getproperty, loaded.C, :maximum_updates)
    backend_threshold == LOW_SNR_THRESHOLD_DB &&
        backend_low_updates == LOW_SNR_MAXIMUM_UPDATES &&
        backend_normal_updates == NORMAL_MAXIMUM_UPDATES ||
        error("SPEED-S3 policy constants differ from the campaign")
    for snr in (-20.0, 0.0, 2.0, 4.0, 30.0)
        Base.invokelatest(backend_maximum_updates, snr) ==
            policy_maximum_updates(snr) || error(
                "SPEED-S3 backend policy differs at specified SNR $snr")
    end
    SPEED_S3_BACKEND[] = loaded
    loaded
end

function load_paper_support(backend)
    paper_loader = Base.invokelatest(getproperty, backend.R, :load_paper_support)
    Base.invokelatest(paper_loader, Frozen.runtime_root())
end

function assert_speed_s3_result(result, specified_snr_db)
    expected = policy_maximum_updates(specified_snr_db)
    result.trace.iterations_requested == expected || error(
        "SPEED-S3 trace requested another update budget")
    hasproperty(result, :workspace_counters) || error("SPEED-S3 workspace audit absent")
    counters = result.workspace_counters
    counters.bit_workspace_builds == 1 || error(
        "SPEED-S3 did not build exactly one solve-local bit workspace")
    counters.bit_workspace_refills == result.trace.update_attempts || error(
        "SPEED-S3 workspace refills differ from update attempts")
    result.trace.update_attempts <= expected || error(
        "SPEED-S3 exceeded its selected update budget")
    true
end

function config_path(id)
    spec = CONFIGS[id]
    path = realpath(joinpath(config_root(), spec.file))
    sha_file(path) == spec.config_sha256 || error("$id configuration changed")
    path
end

function curves()
    rows = NamedTuple[]
    add(rate, id, capture, hydrophone) = push!(rows, (;
        attempt_id=rate == "1/4" ? ATTEMPT_R14 : ATTEMPT_R12,
        rate, config=id, capture, hydrophone,
        curve_id="$id-red$capture-h$hydrophone", cases=47 * 16))
    for capture in 1:4, hydrophone in 1:3
        add("1/4", "n1024-p20", capture, hydrophone)
        for suffix in ("p025", "p05", "p075", "p12", "p15")
            add("1/4", "n2048-$suffix", capture, hydrophone)
        end
    end
    for capture in 1:4, hydrophone in (1, 3)
        add("1/4", "n2048-p20", capture, hydrophone)
    end
    for capture in 3:4, suffix in ("p025", "p05", "p075")
        add("1/2", "n1024-r05-$suffix", capture, 2)
    end
    for capture in 2:4
        add("1/2", "n1024-r05-p12", capture, 2)
    end
    for capture in 1:4, suffix in ("p15", "p20")
        add("1/2", "n1024-r05-$suffix", capture, 2)
    end
    for capture in 1:4, suffix in ("p025", "p05", "p075", "p12")
        add("1/2", "n2048-r05-$suffix", capture, 2)
    end
    for capture in 1:4, suffix in ("p025", "p05", "p075")
        add("1/2", "n2048-r05-$suffix", capture, 1)
    end
    for capture in 1:4, suffix in ("p025", "p05", "p075", "p12", "p15")
        add("1/2", "n2048-r05-$suffix", capture, 3)
    end
    count(row -> row.rate == "1/4", rows) == 80 || error("rate-1/4 plan changed")
    count(row -> row.rate == "1/2", rows) == 65 || error("rate-1/2 plan changed")
    length(unique(row.curve_id for row in rows)) == 145 || error("duplicate curve")
    rows
end

function verify_registered_plan(manifest)
    get(manifest, "campaign", "") == "R3-CAJODE-PAPER-FILL-005" ||
        error("successor campaign identity changed")
    get(manifest, "implementation", "") == "cajode_speed_s3" &&
        get(manifest, "implementation_attempt_id", "") == SPEED_S3_ATTEMPT_ID ||
        error("SPEED-S3 implementation identity changed")
    get(manifest, "predecessor_plan_sha256", "") ==
        PREDECESSOR_PLAN_SHA256 ||
        error("predecessor plan identity changed")
    get(manifest, "imported_predecessor_curves", -1) == 0 &&
        get(manifest, "imported_predecessor_cases", -1) == 0 &&
        get(manifest, "dispatchable_speed_s3_curves", 0) == 145 &&
        get(manifest, "dispatchable_speed_s3_cases", 0) == 109_040 ||
        error("successor import/dispatch population changed")
    assert_stopping_policy(manifest, "plan")
    jobs = get(manifest, "jobs", Any[])
    registered = curves()
    length(jobs) == length(registered) || error("plan curve count changed")
    catalog_lines = String[]
    policy_counts = Dict(SIGNAL_POLICY_EXACT => 0, SIGNAL_POLICY_AUDIT => 0)
    for (job, expected) in zip(jobs, registered)
        String(job["attempt_id"]) == expected.attempt_id &&
            String(job["rate"]) == expected.rate &&
            String(job["configuration"]) == expected.config &&
            Int(job["capture"]) == expected.capture &&
            Int(job["hydrophone"]) == expected.hydrophone &&
            String(job["curve_id"]) == expected.curve_id &&
            Int(job["cases"]) == expected.cases || error(
                "plan differs from registered curve $(expected.curve_id)")
        policy = String(job["baseline_signal_policy"])
        haskey(policy_counts, policy) || error(
            "unknown baseline signal policy for $(expected.curve_id)")
        policy_counts[policy] += 1
        hashes = Dict{String,Any}(job["baseline_hashes"])
        for name in sort!(collect(keys(hashes)))
            push!(catalog_lines, "$(expected.curve_id)\t$name\t$(hashes[name])")
        end
    end
    catalog = bytes2hex(SHA.sha256(join(catalog_lines, "\n")))
    catalog == get(manifest, "baseline_catalog_sha256", "") ==
        BASELINE_CATALOG_SHA256 || error("plan baseline catalog does not authenticate")
    get(manifest, "standard_payload_identity_oracle", false) == true || error(
        "Standard payload identity oracle changed")
    get(manifest, "standard_signal_policy", "") ==
        "per_packet_physical_input" || error(
        "Standard signal policy changed")
    get(manifest, "partial_fft_identity_oracle", true) == false || error(
        "Partial FFT identity boundary changed")
    policy_counts == Dict(SIGNAL_POLICY_EXACT => 80, SIGNAL_POLICY_AUDIT => 65) ||
        error("baseline signal-policy population changed")
    get(manifest, "exact_received_input_curves", 0) == 80 || error(
        "exact received-input population changed")
    get(manifest, "historical_signal_audit_curves", 0) == 65 || error(
        "historical signal-audit population changed")
    true
end

function receiver_state(id, paper, backend)
    spec = CONFIGS[id]
    settings = paper.support.read_configuration(config_path(id))
    backend.R.check_geometry(settings)
    settings.nbits == spec.payload || error("$id payload changed")
    settings.frames == 47 && settings.seed == 4 || error("$id campaign changed")
    receivers = Base.invokelatest(backend.R.build_receivers_for_case, settings)
    code = receivers.code
    code.n == spec.n && code.k == spec.k && code.seed == 169_616_412 &&
        code.method == "frame_sparse" && code.npc == 14 || error("$id code changed")
    graph = backend.R.paper_graph_evidence(code)
    graph.parity_sha256 == spec.graph_sha256 || error("$id graph changed")
    layouts = Base.invokelatest(
        backend.R.CORE._frame_layouts, receivers.candidate, settings.fs)
    length(layouts) == spec.symbols || error("$id OFDM-symbol count changed")
    sum(length(layout.pilot_idx) for layout in layouts) == spec.tones ||
        error("$id pilot-tone count changed")
    layout = Frozen.direct_pilot_layout_hashes(
        backend.R.CORE, receivers.candidate, code, layouts)
    layout.bit_indices_sha256 == spec.bits || error("$id bit layout changed")
    layout.message_mask_sha256 == spec.message || error("$id message mask changed")
    layout.codeword_mask_sha256 == spec.codeword || error("$id codeword mask changed")
    (; settings, receivers, code, graph, layouts, layout)
end

function create_output(path)
    target = abspath(path)
    ispath(target) && error("refusing to overwrite output: $target")
    mkpath(dirname(target)); mkdir(target)
    target
end

function generated_preflight(manifest_path, output_path)
    source = source_record()
    plan_path = realpath(manifest_path)
    manifest = TOML.parsefile(plan_path)
    same_source(manifest["source"], source)
    verify_registered_plan(manifest)
    get(manifest, "baseline_catalog_sha256", "") == BASELINE_CATALOG_SHA256 ||
        error("baseline catalog changed before generated preflight")
    plan_sha256 = sha_file(plan_path)
    with_paper_fill_route3_lock() do
        backend = Base.invokelatest(load_speed_s3_backend)
        paper = Base.invokelatest(load_paper_support, backend)
        Base.invokelatest(generated_preflight_loaded, output_path, source,
            plan_sha256, backend, paper)
    end
end

function generated_preflight_loaded(output_path, source, plan_sha256, backend, paper)
    output = create_output(output_path)
    records = Dict{String,Any}[]
    for id in sort!(collect(keys(CONFIGS)))
        spec = CONFIGS[id]
        state = receiver_state(id, paper, backend)
        payload = rand(MersenneTwister(93_000 + spec.payload), Bool, spec.payload)
        corrected = JadeJcade.modulate(state.receivers.jade, payload,
            state.settings.fc, state.settings.fs)
        noise_power = mean(abs2, corrected) /
            10.0^(PREFLIGHT_SPECIFIED_SNR_DB / 10.0)
        corrected = corrected .+ sqrt(noise_power) .* randn(
            MersenneTwister(193_000 + spec.payload), ComplexF64, length(corrected))
        problem = Support.make_problem(backend, state, corrected, spec.known)
        maximum_updates = policy_maximum_updates(PREFLIGHT_SPECIFIED_SNR_DB)
        solved = Support.solve_problem(backend, state, problem, noise_power,
            spec.payload; updates=maximum_updates,
            specified_snr_db=PREFLIGHT_SPECIFIED_SNR_DB)
        assert_speed_s3_result(solved.result, PREFLIGHT_SPECIFIED_SNR_DB)
        solved.result.numerical_status === :passed || error(
            "$id SPEED-S3 preflight solve failed")
        1 <= solved.result.trace.update_attempts <= maximum_updates || error(
            "$id SPEED-S3 preflight attempted an invalid number of updates")
        push!(records, Dict(
            "configuration" => id, "rate" => spec.rate, "fft_length" => spec.fft,
            "payload_bits" => spec.payload, "known_coordinates" => count(problem.fixed),
            "pilot_tones" => spec.tones, "coded_bits" => spec.n,
            "graph_sha256" => state.graph.parity_sha256,
            "bit_indices_sha256" => state.layout.bit_indices_sha256,
            "message_mask_sha256" => state.layout.message_mask_sha256,
            "codeword_mask_sha256" => state.layout.codeword_mask_sha256,
            "symbol_bit_indices_sha256" => state.layout.symbol_bit_indices_sha256,
            "stopping_policy_input" => STOPPING_POLICY_INPUT,
            "specified_snr_db" => PREFLIGHT_SPECIFIED_SNR_DB,
            "maximum_updates" => maximum_updates,
            "update_attempts" => solved.result.trace.update_attempts,
            "numerical_status" => string(solved.result.numerical_status),
            "bit_workspace_builds" =>
                solved.result.workspace_counters.bit_workspace_builds,
            "bit_workspace_refills" =>
                solved.result.workspace_counters.bit_workspace_refills,
            "prior_active" => backend.C.JT.active_prior(solved.registered.prior),
            "cache_valid" => solved.cache_valid,
            "forbidden_call_audit_zero" => solved.audit.zero))
    end
    completion = merge(Dict{String,Any}(
        "schema_version" => 1, "stage" => "generated_preflight",
        "status" => "complete", "gate_passed" => true,
        "red_capture_data_opened" => false,
        "attempt_ids" => [ATTEMPT_R14, ATTEMPT_R12],
        "specified_snr_db" => PREFLIGHT_SPECIFIED_SNR_DB,
        "maximum_updates" => policy_maximum_updates(PREFLIGHT_SPECIFIED_SNR_DB),
        "plan_manifest_sha256" => plan_sha256,
        "configuration_count" => length(CONFIGS), "source" => source_dict(source),
        "records" => records, "finished_utc" => utc()), stopping_policy_record())
    source_record() == source || error("source changed during generated preflight")
    runner_copy = joinpath(output, "run_paper_curve_completion.jl")
    cp(@__FILE__, runner_copy)
    sha_file(runner_copy) == source.runner_sha256 || error(
        "generated preflight runner copy failed authentication")
    atomic_terminal_toml(joinpath(output, "completion.toml"), completion)
    println("PAPER-FILL-GENERATED-PREFLIGHT-PASSED $output")
    output
end

function baseline_job(row)
    joinpath(v7_root(), "experiments", "v7_baselines",
        startswith(row.config, "n1024") ? "n1024" : "n2048", "jobs", row.curve_id)
end

function baseline_signal_policy(root)
    manifest_path = joinpath(root, "manifest.json")
    isfile(manifest_path) || error("baseline manifest is missing: $root")
    manifest = read(manifest_path, String)
    has_config = isfile(joinpath(root, "config.toml"))
    linux = occursin(r"\"kernel\"\s*:\s*\"Linux\"", manifest) &&
        occursin(r"\"machine\"\s*:\s*\"x86_64-linux-gnu\"", manifest)
    windows = occursin(r"\"kernel\"\s*:\s*\"NT\"", manifest) &&
        occursin(r"\"machine\"\s*:\s*\"x86_64-w64-mingw32\"", manifest)
    compact = !has_config && occursin(r"\"scope\"\s*:\s*\"standard_partial_fft_only\"",
        manifest) && occursin(r"\"source_reference\"\s*:", manifest)
    linux && has_config && return SIGNAL_POLICY_EXACT
    (windows && has_config) || compact || error(
        "baseline packet platform class is not registered: $root")
    SIGNAL_POLICY_AUDIT
end

function verify_baseline_packet(row, root)
    files = Dict(name => joinpath(root, name) for name in
        ("frames.csv", "manifest.json", "completion.json"))
    all(isfile, values(files)) || error("incomplete V7 packet: $root")
    occursin(r"\"status\"\s*:\s*\"complete\"",
        read(files["completion.json"], String)) || error(
        "V7 packet completion is not complete: $(row.curve_id)")
    config = joinpath(root, "config.toml")
    if isfile(config)
        sha_file(config) == CONFIGS[row.config].config_sha256 ||
            error("V7 packet has another configuration: $(row.curve_id)")
        files["config.toml"] = config
    else
        # Twenty N=2048/H2 V7 packets are compact authenticated wrappers.  They
        # intentionally retain frames/manifest/completion only, so bind their
        # selector to this planned curve and use the separately pinned config.
        manifest = read(files["manifest.json"], String)
        occursin("\"configuration\": \"$(row.config)\"", manifest) &&
            occursin("\"capture\": $(row.capture)", manifest) &&
            occursin("\"hydrophone\": $(row.hydrophone)", manifest) ||
            error("compact V7 wrapper selector changed: $(row.curve_id)")
    end
    rows = Frozen.read_csv(files["frames.csv"])
    length(rows) == 1504 || error("V7 packet row count changed: $(row.curve_id)")
    standard = [item for item in rows if item["receiver"] == "standard"]
    partial = [item for item in rows if item["receiver"] == "partial_fft"]
    length(standard) == length(partial) == 752 || error(
        "V7 packet receiver counts changed: $(row.curve_id)")
    keys = Set((parse(Int, item["frame"]), parse(Float64, item["snr_db"]))
        for item in standard)
    keys == Set((frame, Float64(snr)) for frame in 1:47 for snr in 0:2:30) ||
        error("V7 Standard identity grid changed: $(row.curve_id)")
    all(item -> all(field -> length(item[field]) == 64,
        HASH_FIELDS[1:3]), standard) || error(
        "V7 Standard payload/transmitted/replayed identity hashes missing: " *
        row.curve_id)
    all(item -> all(field -> length(item[field]) in (0, 64),
        HASH_FIELDS[4:6]), standard) || error(
        "V7 Standard optional signal identity is malformed: $(row.curve_id)")
    Dict(name * "_sha256" => sha_file(path) for (name, path) in files)
end

function approved_baseline_catalog()
    lines = String[]
    approved = Dict{String,Dict{String,String}}()
    for row in curves()
        hashes = verify_baseline_packet(row, baseline_job(row))
        approved[row.curve_id] = hashes
        for name in sort!(collect(keys(hashes)))
            push!(lines, "$(row.curve_id)\t$name\t$(hashes[name])")
        end
    end
    (; sha256=bytes2hex(SHA.sha256(join(lines, "\n"))), approved)
end

function write_plan(output_path; snapshot=true)
    source_identity = source_record()
    v7_commit = strip(read(Cmd(["git", "-C", v7_root(), "rev-parse", "HEAD"]), String))
    v7_commit == V7_SOURCE_COMMIT || error("V7 source commit changed")
    catalog = approved_baseline_catalog()
    catalog_sha256 = catalog.sha256
    catalog_sha256 == BASELINE_CATALOG_SHA256 || error(
        "selected V7 baseline packet catalog changed")
    output = create_output(output_path)
    snapshot_root = joinpath(output, "baseline_packets")
    snapshot && mkdir(snapshot_root)
    jobs = Dict{String,Any}[]
    for row in curves()
        live = baseline_job(row)
        hashes = verify_baseline_packet(row, live)
        signal_policy = baseline_signal_policy(live)
        hashes == catalog.approved[row.curve_id] || error(
            "selected V7 packet changed while planning: $(row.curve_id)")
        packet = live
        if snapshot
            packet = joinpath(snapshot_root, row.curve_id)
            mkdir(packet)
            for name in ("frames.csv", "manifest.json", "completion.json", "config.toml")
                source_path = joinpath(live, name)
                isfile(source_path) && cp(source_path, joinpath(packet, name))
            end
            verify_baseline_packet(row, packet) == hashes || error(
                "snapshot digest mismatch: $(row.curve_id)")
            baseline_signal_policy(packet) == signal_policy || error(
                "snapshot platform class mismatch: $(row.curve_id)")
        end
        push!(jobs, Dict("attempt_id" => row.attempt_id, "rate" => row.rate,
            "configuration" => row.config, "capture" => row.capture,
            "hydrophone" => row.hydrophone, "curve_id" => row.curve_id,
            "cases" => row.cases, "baseline_packet" => packet,
            "baseline_live_source" => live, "baseline_hashes" => hashes,
            "baseline_signal_policy" => signal_policy))
    end
    manifest = merge(Dict{String,Any}(
        "schema_version" => 1, "status" => "planned",
        "campaign" => "R3-CAJODE-PAPER-FILL-005",
        "attempt_ids" => [ATTEMPT_R14, ATTEMPT_R12],
        "implementation" => "cajode_speed_s3",
        "implementation_attempt_id" => SPEED_S3_ATTEMPT_ID,
        "predecessor_campaign" => "R3-CAJODE-PAPER-FILL-004",
        "predecessor_plan_sha256" => PREDECESSOR_PLAN_SHA256,
        "imported_predecessor_curves" => 0,
        "imported_predecessor_cases" => 0,
        "dispatchable_speed_s3_curves" => 145,
        "dispatchable_speed_s3_cases" => 109_040,
        "source" => source_dict(source_identity),
        "standard_payload_identity_oracle" => true,
        "standard_signal_policy" => "per_packet_physical_input",
        "baseline_source_commit" => v7_commit,
        "baseline_catalog_sha256" => catalog_sha256,
        "partial_fft_identity_oracle" => false,
        "exact_received_input_curves" => 80,
        "historical_signal_audit_curves" => 65,
        "baseline_packets_snapshotted" => snapshot,
        "rate_1_4_curves" => 80, "rate_1_4_cases" => 60_160,
        "rate_1_2_curves" => 65, "rate_1_2_cases" => 48_880,
        "new_curves" => 145, "new_cases" => 109_040,
        "existing_imports_kept_separate" => 67,
        "jobs" => jobs, "created_utc" => utc()), stopping_policy_record())
    verify_registered_plan(manifest)
    open(joinpath(output, "manifest.toml"), "w") do io
        TOML.print(io, manifest; sorted=true)
    end
    println("PAPER-FILL-PLAN-COMPLETE $output")
    output
end

function same_source(manifest_source, observed)
    for key in ("commit", "runner_sha256", "base_runner_sha256", "cajode_commit",
                "cajode_facade_sha256", "speed_s1_sha256", "speed_s2_sha256",
                "speed_s3_sha256", "implementation_attempt_id")
        string(manifest_source[key]) == string(getproperty(observed, Symbol(key))) ||
            error("plan source changed at $key")
    end
    true
end

function standard_references(packet)
    rows = Frozen.read_csv(joinpath(packet, "frames.csv"))
    standard = [row for row in rows if row["receiver"] == "standard"]
    length(standard) == 752 || error("baseline Standard row count changed")
    Dict((parse(Float64, row["snr_db"]), parse(Int, row["frame"])) => row
        for row in standard)
end

function assert_baseline_identity(reference, observed, signal_policy)
    for field in (:payload_sha256, :snapshot, :payload_seed, :noise_seed, :payload_bits)
        reference[string(field)] == string(getproperty(observed, field)) || error(
            "V7 Standard semantic identity mismatch at $(field)")
    end
    signal_policy in (SIGNAL_POLICY_EXACT, SIGNAL_POLICY_AUDIT) || error(
        "unregistered baseline signal policy")
    if signal_policy == SIGNAL_POLICY_EXACT
        for field in PHYSICAL_INPUT_HASH_FIELDS
            expected = reference[field]
            isempty(expected) && continue
            expected == string(getproperty(observed, Symbol(field))) || error(
                "V7 Standard Linux physical-input identity mismatch at $(field)")
        end
    end
    true
end

function with_paper_fill_route3_lock(body::Function)
    inherited = get(ENV, "PAPER_FILL_ROUTE3_LOCK_FD", "")
    isempty(inherited) && return Frozen.with_route3_lock(body)
    lock_fd = tryparse(Int, inherited)
    lock_fd === nothing && error("invalid inherited Route-3 lock descriptor")
    realpath("/proc/self/fd/$lock_fd") == ROUTE3_LOCK_PATH || error(
        "inherited Route-3 lock descriptor points elsewhere")
    result = ccall(:flock, Cint, (Cint, Cint), lock_fd, 2 | 4)
    result == 0 || error("inherited Route-3 lock is not held")
    Frozen.ROUTE3_LOCK_HELD[] && error("nested inherited Route-3 lock state")
    Frozen.ROUTE3_LOCK_HELD[] = true
    try
        body()
    finally
        Frozen.ROUTE3_LOCK_HELD[] = false
    end
end

function run_job(manifest_path, curve_id, data_root, output_path; anchor=false)
    source = source_record()
    with_paper_fill_route3_lock() do
        backend = Base.invokelatest(load_speed_s3_backend)
        paper = Base.invokelatest(load_paper_support, backend)
        Base.invokelatest(run_job_loaded, manifest_path, curve_id, data_root,
            output_path, source, backend, paper; anchor)
    end
end

function run_job_loaded(manifest_path, curve_id, data_root, output_path,
                        source, backend, paper; anchor=false)
    plan_path = realpath(manifest_path)
    plan_sha256 = sha_file(plan_path)
    manifest = TOML.parsefile(plan_path)
    same_source(manifest["source"], source)
    verify_registered_plan(manifest)
    get(manifest, "baseline_catalog_sha256", "") == BASELINE_CATALOG_SHA256 ||
        error("plan baseline catalog changed")
    get(manifest, "baseline_source_commit", "") == V7_SOURCE_COMMIT ||
        error("plan V7 source context changed")
    selected = [job for job in manifest["jobs"] if job["curve_id"] == curve_id]
    length(selected) == 1 || error("curve is absent or duplicated in plan: $curve_id")
    job = only(selected)
    registered = [row for row in curves() if row.curve_id == curve_id]
    length(registered) == 1 || error("curve is not in the registered scientific set")
    expected = only(registered)
    String(job["attempt_id"]) == expected.attempt_id &&
        String(job["rate"]) == expected.rate &&
        String(job["configuration"]) == expected.config &&
        Int(job["capture"]) == expected.capture &&
        Int(job["hydrophone"]) == expected.hydrophone &&
        Int(job["cases"]) == expected.cases || error(
            "selected plan row differs from the registered scientific curve")
    id = String(job["configuration"])
    capture = Int(job["capture"]); hydrophone = Int(job["hydrophone"])
    row = (; config=id, capture, hydrophone, curve_id, cases=47 * 16)
    packet = realpath(String(job["baseline_packet"]))
    hashes = verify_baseline_packet(row, packet)
    Dict{String,Any}(job["baseline_hashes"]) == hashes ||
        error("snapshotted baseline packet changed: $curve_id")
    signal_policy = baseline_signal_policy(packet)
    String(job["baseline_signal_policy"]) == signal_policy || error(
        "baseline signal policy changed: $curve_id")
    references = standard_references(packet)

    state = receiver_state(id, paper, backend)
    spec = CONFIGS[id]
    support, lfm = paper.support, paper.lfm
    capture_entry = backend.R.selected_capture(data_root, capture, support)
    capture_entry.sha256 == CAPTURE_SHA256[capture] || error(
        "Red capture digest changed: $curve_id")
    lfm_config = state.settings.config["lfm"]
    geometry = lfm.Geometry(fs=state.settings.fs,
        chirp_samples=Int(lfm_config["chirp_samples"]),
        guard_samples=Int(lfm_config["guard_samples"]),
        bandwidth=Float64(lfm_config["bandwidth_fraction"]))
    pilot_guard = backend.R.acquisition_guard(
        state.receivers.jade, state.settings, lfm)
    data = support.capture_data(capture_entry.path)
    measured = support.capture_from_dict(data; receiver=hydrophone,
        name="red_$(capture)")
    probe = lfm.wrap(JadeJcade.modulate(state.receivers.jade,
        falses(state.settings.nbits), state.settings.fc, state.settings.fs), geometry)
    channel_samples = length(support.channel_input(
        probe, measured.fs, state.settings.fs))
    schedule = support.snapshots(measured, channel_samples, state.settings.frames)

    output = create_output(output_path)
    mkdir(joinpath(output, "traces"))
    cp(config_path(id), joinpath(output, "config.toml"))
    run_frames = anchor ? [1] : collect(1:47)
    run_snrs = anchor ? [18.0] : collect(0.0:2.0:30.0)
    expected_cases = length(run_frames) * length(run_snrs)
    run_manifest = merge(Dict{String,Any}(
        "schema_version" => 1, "attempt_id" => job["attempt_id"],
        "curve_id" => curve_id, "configuration" => id,
        "configuration_sha256" => spec.config_sha256,
        "capture" => capture, "hydrophone" => hydrophone,
        "capture_sha256" => capture_entry.sha256,
        "stage" => anchor ? "measured_anchor" : "measured_curve",
        "frames" => run_frames, "snr_db" => run_snrs,
        "expected_rows" => expected_cases,
        "standard_payload_identity_oracle" => true,
        "baseline_signal_policy" => signal_policy,
        "baseline_packet" => packet, "baseline_hashes" => hashes,
        "plan_manifest_sha256" => plan_sha256,
        "source" => source_dict(source),
        "created_utc" => utc()), stopping_policy_record())
    if anchor
        run_manifest["maximum_updates"] = policy_maximum_updates(only(run_snrs))
    end
    open(joinpath(output, "manifest.toml"), "w") do io
        TOML.print(io, run_manifest; sorted=true)
    end

    columns = (:configuration, :capture, :hydrophone, :snr_db, :frame,
        :receiver, :source_receiver_id, :snapshot, :payload_seed, :noise_seed,
        :payload_bits,
        :payload_sha256, :transmitted_sha256, :replayed_sha256, :noise_sha256,
        :received_sha256, :corrected_sha256, :bit_errors, :decoded_bits,
        :payload_ber, :frame_success, :crc_valid, :syndrome_valid,
        :known_bits_valid, :receiver_accepted, :strict_accepted,
        :stopping_policy_input,
        :maximum_updates, :updates,
        :update_attempts, :numerical_status, :numerical_reason,
        :termination_reason, :decode_seconds, :allocated_bytes,
        :cache_valid, :bit_workspace_builds, :bit_workspace_refills,
        :decoder_calls, :baseline_signal_policy,
        :baseline_reference_complete, :baseline_physical_input_hashes_match,
        :baseline_corrected_hash_status,
        :baseline_transmitted_sha256, :baseline_replayed_sha256,
        :baseline_noise_sha256, :baseline_received_sha256,
        :baseline_corrected_sha256,
        :trace, :trace_sha256)
    rows = NamedTuple[]
    physical = Dict{Int,Any}()
    frames_path = joinpath(output, "frames.csv")
    open(frames_path, "w") do io
        support.write_row(io, columns)
        for snr in run_snrs, frame in run_frames
            case_maximum_updates = policy_maximum_updates(snr)
            base = get!(physical, frame) do
                payload_seed = 4 + 100_000 * capture + frame
                noise_seed = 4 + 10_000_000 + 100_000 * capture +
                    1_000 * hydrophone + frame
                payload = rand(MersenneTwister(payload_seed), Bool,
                    state.settings.nbits)
                transmitted = lfm.wrap(JadeJcade.modulate(state.receivers.jade,
                    payload, state.settings.fc, state.settings.fs), geometry)
                channel_input = support.channel_input(
                    transmitted, measured.fs, state.settings.fs)
                guarded = support.apply_capture(measured, channel_input;
                    snapshot=schedule.starts[frame])
                replayed = support.modem_output(
                    guarded, measured.fs, state.settings.fs)
                unit_noise = randn(MersenneTwister(noise_seed), ComplexF64,
                    length(replayed))
                (; payload_seed, noise_seed, payload, transmitted, replayed,
                   unit_noise, snapshot=schedule.starts[frame],
                   reference_power=mean(abs2, replayed),
                   payload_sha256=support.sha_payload(payload),
                   transmitted_sha256=support.sha_signal(transmitted),
                   replayed_sha256=support.sha_signal(replayed))
            end
            noise_power = base.reference_power / 10.0^(snr / 10.0)
            noise = sqrt(noise_power) .* base.unit_noise
            received = base.replayed + noise
            acquired = lfm.acquire(received, geometry;
                fc=state.settings.fc, pilot_guard)
            acquired.diagnostics.acquired || error(
                "$curve_id frame=$frame snr=$snr acquisition failed")
            corrected = acquired.waveform
            identity = (; payload_sha256=base.payload_sha256,
                transmitted_sha256=base.transmitted_sha256,
                replayed_sha256=base.replayed_sha256,
                noise_sha256=support.sha_signal(noise),
                received_sha256=support.sha_signal(received),
                corrected_sha256=support.sha_signal(corrected),
                snapshot=base.snapshot, payload_seed=base.payload_seed,
                noise_seed=base.noise_seed, payload_bits=spec.payload)
            reference = references[(snr, frame)]
            assert_baseline_identity(reference, identity, signal_policy)
            reference_complete = all(field -> !isempty(reference[field]), HASH_FIELDS)
            physical_input_hashes_match = all(field -> isempty(reference[field]) ||
                reference[field] == string(getproperty(identity, Symbol(field))),
                PHYSICAL_INPUT_HASH_FIELDS)
            corrected_hash_status = if isempty(reference["corrected_sha256"])
                "unavailable"
            elseif reference["corrected_sha256"] == identity.corrected_sha256
                "match"
            else
                "mismatch"
            end

            problem = Support.make_problem(
                backend, state, corrected, spec.known)
            solved = Support.solve_problem(backend, state, problem, noise_power,
                spec.payload; updates=case_maximum_updates,
                specified_snr_db=snr)
            result = solved.result
            assert_speed_s3_result(result, snr)
            truth = backend.R.full_codeword(
                state.receivers.candidate, state.code, base.payload).word
            decoded = backend.R.payload_and_framed(state.receivers.candidate,
                state.code, result.word, spec.payload)
            truth_decoded = backend.R.payload_and_framed(state.receivers.candidate,
                state.code, truth, spec.payload)
            errors = count(decoded.payload .!= truth_decoded.payload)
            crc = backend.R.acceptance_predicate(state.receivers.candidate,
                state.code, result.word, spec.payload)
            fixed = all(result.word[problem.fixed] .==
                problem.fixed_bits[problem.fixed])
            strict = errors == 0 && crc && result.syndrome == 0 && fixed &&
                result.numerical_status === :passed
            trace = joinpath("traces", "f$(frame)_s$(round(Int, snr)).json")
            trace_record = merge(result.trace, (;
                stopping_policy_input=STOPPING_POLICY_INPUT,
                specified_snr_db=snr,
                low_snr_threshold_db=LOW_SNR_THRESHOLD_DB,
                low_snr_maximum_updates=LOW_SNR_MAXIMUM_UPDATES,
                normal_maximum_updates=NORMAL_MAXIMUM_UPDATES,
                maximum_updates=case_maximum_updates,
                strict_acceptance_early_stopping=true))
            support.write_json(joinpath(output, trace), Support.json_safe(trace_record))
            values = (; configuration=id, capture, hydrophone, snr_db=snr,
                frame, receiver="cajode", source_receiver_id="cajode_speed_s3",
                snapshot=base.snapshot,
                payload_seed=base.payload_seed, noise_seed=base.noise_seed,
                payload_bits=spec.payload, identity.payload_sha256,
                identity.transmitted_sha256, identity.replayed_sha256,
                identity.noise_sha256, identity.received_sha256,
                identity.corrected_sha256, bit_errors=errors,
                decoded_bits=spec.payload, payload_ber=errors / spec.payload,
                frame_success=errors == 0, crc_valid=crc,
                syndrome_valid=result.syndrome == 0, known_bits_valid=fixed,
                receiver_accepted=result.accepted, strict_accepted=strict,
                stopping_policy_input=STOPPING_POLICY_INPUT,
                maximum_updates=case_maximum_updates,
                updates=result.trace.iterations_run,
                update_attempts=result.trace.update_attempts,
                numerical_status=string(result.numerical_status),
                numerical_reason=string(result.numerical_reason),
                termination_reason=string(result.termination_reason),
                decode_seconds=solved.seconds, allocated_bytes=solved.bytes,
                cache_valid=solved.cache_valid,
                bit_workspace_builds=
                    result.workspace_counters.bit_workspace_builds,
                bit_workspace_refills=
                    result.workspace_counters.bit_workspace_refills,
                decoder_calls=0,
                baseline_signal_policy=signal_policy,
                baseline_reference_complete=reference_complete,
                baseline_physical_input_hashes_match=physical_input_hashes_match,
                baseline_corrected_hash_status=corrected_hash_status,
                baseline_transmitted_sha256=reference["transmitted_sha256"],
                baseline_replayed_sha256=reference["replayed_sha256"],
                baseline_noise_sha256=reference["noise_sha256"],
                baseline_received_sha256=reference["received_sha256"],
                baseline_corrected_sha256=reference["corrected_sha256"], trace,
                trace_sha256=sha_file(joinpath(output, trace)))
            support.write_row(io,
                Tuple(getproperty(values, column) for column in columns))
            push!(rows, values)
            println("sapphire $curve_id frame=$frame snr=$(round(Int, snr)); " *
                "$(length(rows))/$expected_cases")
            flush(stdout)
        end
    end
    length(rows) == expected_cases || error("job row count changed")
    source_record() == source || error("source changed during curve")
    verify_baseline_packet(row, packet) == hashes || error(
        "baseline packet changed during curve")
    artifacts = Dict{String,String}(
        "config.toml" => sha_file(joinpath(output, "config.toml")),
        "frames.csv" => sha_file(frames_path),
        "manifest.toml" => sha_file(joinpath(output, "manifest.toml")))
    for item in rows
        artifacts[item.trace] = item.trace_sha256
    end
    completion = merge(Dict{String,Any}(
        "schema_version" => 1, "status" => "complete",
        "attempt_id" => job["attempt_id"], "curve_id" => curve_id,
        "rate" => job["rate"], "configuration" => id,
        "stage" => anchor ? "measured_anchor" : "measured_curve",
        "capture" => capture, "hydrophone" => hydrophone,
        "cases" => expected_cases,
        "plan_manifest_sha256" => plan_sha256,
        "manifest_sha256" => artifacts["manifest.toml"],
        "artifacts" => artifacts,
        "finished_utc" => utc()), stopping_policy_record())
    if anchor
        completion["maximum_updates"] = policy_maximum_updates(only(run_snrs))
    end
    atomic_terminal_toml(joinpath(output, "completion.toml"), completion)
    println(anchor ? "PAPER-FILL-ANCHOR-COMPLETE $output" :
        "PAPER-FILL-CURVE-COMPLETE $output")
    output
end

function usage(io=stdout)
    println(io, "usage:")
    println(io, "  run_paper_curve_completion.jl preflight MANIFEST OUTPUT")
    println(io, "  run_paper_curve_completion.jl plan OUTPUT [--no-snapshot]")
    println(io, "  run_paper_curve_completion.jl run-job MANIFEST CURVE_ID DATA_ROOT OUTPUT")
    println(io, "  run_paper_curve_completion.jl run-anchor MANIFEST CURVE_ID DATA_ROOT OUTPUT")
end

function main(args=ARGS)
    isempty(args) && (usage(stderr); return 2)
    if args[1] == "preflight" && length(args) == 3
        generated_preflight(args[2], args[3]); return 0
    elseif args[1] == "plan" && length(args) in (2, 3)
        length(args) == 2 || args[3] == "--no-snapshot" || error("unknown option")
        write_plan(args[2]; snapshot=length(args) == 2); return 0
    elseif args[1] == "run-job" && length(args) == 5
        run_job(args[2], args[3], args[4], args[5]); return 0
    elseif args[1] == "run-anchor" && length(args) == 5
        run_job(args[2], args[3], args[4], args[5]; anchor=true); return 0
    elseif args[1] in ("-h", "--help")
        usage(); return 0
    end
    usage(stderr); 2
end

end # module

if abspath(PROGRAM_FILE) == @__FILE__
    exit(PaperCurveCompletion.main())
end
