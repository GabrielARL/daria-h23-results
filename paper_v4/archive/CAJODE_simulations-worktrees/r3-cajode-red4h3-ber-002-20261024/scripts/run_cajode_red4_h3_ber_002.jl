#!/usr/bin/env julia

"""
Resumable CAJODE evaluation for Red 4, hydrophone 3.

The historical Standard rows are read only as input-identity oracles.  This
runner never constructs or calls Standard, Partial FFT, JADE, or JADE-P as a
receiver.  The only measured solve is the frozen CAJODE implementation pinned
by the repository's submodule and campaign manifest.
"""
module CAJODERed4H3BER002

using Dates
using FFTW
using LinearAlgebra
using Printf
using Random
using Serialization
using SHA
using Statistics
using TOML
import JadeJcade

const ROOT = normpath(joinpath(@__DIR__, ".."))
const MANIFEST_PATH = joinpath(ROOT, "config", "red4_h3_ber_002.toml")
const PROTOCOL_PATH = joinpath(ROOT, "protocol", "R3-CAJODE-RED4-H3-BER-002.md")
const RESULT_ROOT = joinpath(ROOT, "results", "cajode-red4-h3-ber-002")
const ATTEMPT_ID = "R3-CAJODE-RED4-H3-BER-002"
const APPROVAL_ID = "APP-RED4H3-BER-01"
const SCHEMA_VERSION = 1
const EXPECTED_CASES = 3_760
const EXPECTED_SHARDS = 5
const EXPECTED_ATTEMPTS_PER_CELL = 47
const EXPECTED_JULIA = v"1.12.6"
const EXPECTED_MANIFEST_SHA256 =
    "2feb8e51931dde541ca044f19f99c750bbfdac47361dde94307ba09e0e66f80b"
const EXPECTED_PROTOCOL_SHA256 =
    "f4a4948b0e010e4ee445f62bf87b39d5d6cb43c440b5b2d51c88c813290679b5"
const EXPECTED_GRAPH_SHA256 =
    "fd8a50fb12c3206cbed2df604168bc2aa7d338b5a4317efdc4974a7c913bf9e7"
const EXPECTED_SOURCE_ARCHIVE_SHA256 =
    "af36e75a876f0a99f379dc8e6efed817400de5120cc719257ac7fbbd44e76181"
const EXPECTED_RECONSTRUCTION_RUNNER_SHA256 =
    "cd2cc7dfd9bd4fea565d93e18b5b8b004bce1e66f02a73a3907c6556e3e499b8"
const EXPECTED_ANCHOR_SHA256 =
    "aedca6399256bc790cf0388893e57730d41bfd57ac682c92b89019c7697967ad"
const EXPECTED_ANCHOR_EQUIVALENCE_SHA256 =
    "f3764c8bb609a885c6fc70e76faf4f40bf3d60852ac0cb10cdbf41130689c60d"
const DEFAULT_RUNTIME_ROOT =
    "/home/gabiel/Documents/GitHub/BP/sonique-worktrees/jcade-paper-590347-20261004"
const DEFAULT_BASELINE_ROOT =
    "/home/gabiel/Documents/GitHub/BP/sonique-worktrees/jade-results-preview"
const DEFAULT_CAPTURE_ROOT =
    "/home/gabiel/Documents/GitHub/Juna/JunaCore/experiments/2026-08-01-red-lite-search/data"
const DEFAULT_SOURCE_ROOT =
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-temporal-speed-s1-002/timing-48/source"
const DEFAULT_SPEED_ROOT =
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-parity-admm-temporal-speed-s1-002"
const DEFAULT_SLIDE09_ATTEMPT_001_ROOT =
    "/home/gabiel/Documents/GitHub/CAJODE_simulations-worktrees/r3-cajode-p0-slides-002-20261018"
const DEFAULT_SLIDE09_ATTEMPT_002_ROOT =
    "/home/gabiel/Documents/GitHub/CAJODE_simulations-worktrees/r3-cajode-p0-slide-009-002-20261018"
const DEFAULT_SLIDE09_ATTEMPT_003_ROOT =
    "/home/gabiel/Documents/GitHub/CAJODE_simulations-worktrees/r3-cajode-p0-slide-009-003-20261018"
const DEFAULT_CANONICAL_RED4_H3_ROOT =
    "/home/gabiel/Documents/GitHub/JunaV2-publish-n1024r5-h1"
const DEFAULT_LINUX_RED4_H3_CANARY_ROOT =
    "/home/gabiel/Documents/GitHub/JadeJcade-runs"
const DEFAULT_RED4_H3_ATTEMPT_001_ROOT =
    "/home/gabiel/Documents/GitHub/CAJODE_simulations-worktrees/r3-cajode-red4h3-ber-001-20261024"
const ATTEMPT_001_COMMIT = "d46059b0c91146243d09368e0c8ae8d92a04cc2a"
const SLIDE09_ATTEMPT_001_COMMIT = "9bcff5b7d8efe97075d8780cd0d5dd89925f1205"
const SLIDE09_ATTEMPT_002_COMMIT = "4f279fcdfb72b2c9e904280da7685f9be14cde24"
const SLIDE09_ATTEMPT_003_COMMIT = "02da893cd7f1100d934ac04509d287819477c682"
const CANONICAL_RED4_H3_COMMIT = "e3b2406a8f37543041f04b412051a0a6978167cf"
const RED4_H3_ATTEMPT_001_COMMIT = "9be256831d3370b31fc17b3cf976c1cce6931d07"
const ROUTE3_LOCK_PATH = "/tmp/jadejcade-r3-exclusive.lock"
const ROUTE3_LOCK_HELD = Ref(false)
const DEFAULT_RED4_H2_CONTROLLER_COMPLETE =
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/supervisors/" *
    "red4h2-after-red4h1-002/COMPLETE.toml"
const EXPECTED_RED4_H2_CONTROLLER_COMPLETE_SHA256 = "06fbe90f0cd460fef11b2e94fdaf993bbf04cf7b0e5203063d01a82894757b28"
const DEFAULT_H2_CAJODE_COMPLETION =
    "/home/gabiel/Documents/GitHub/CAJODE_simulations-worktrees/" *
    "r3-cajode-red4h2-ber-001-20261024/results/cajode-red4-h2-ber-001/completion.toml"
const EXPECTED_H2_CAJODE_COMPLETION_SHA256 = "fa5092183bf63560b3ca7194ac9235972a2e1be98b15ab30aadb8955240888e6"
const DEFAULT_H2_JADE_COMPLETION =
    "/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-jade-red4h2-ber-001/completion.toml"
const EXPECTED_H2_JADE_COMPLETION_SHA256 = "1c6ed1b79d65961def2ea6ce597114e0a689174d00912e3e1e6cb65c2cdc689f"
const EXPECTED_ATTEMPT_001_RUNNER_SHA256 =
    "26fbc07992fd564a3acfb38044b61723c23533b338e7476c4b01eec792863cd3"
const EXPECTED_ATTEMPT_001_FAILURE_SHA256 =
    "6a174f66c6fa44d6387fd096833e624daa94a06258f3da64afb074a1d395dd23"
const EXPECTED_SLIDE09_ATTEMPT_001_RUNNER_SHA256 =
    "6d1fbebcd329a9efbf84e8ce0dec9421449068c3331de2ac29ee3fcab9f93a76"
const EXPECTED_SLIDE09_ATTEMPT_002_RUNNER_SHA256 =
    "6170438002dda3bcf633a43a02adc2fb911d1413ec9765794f97080dfb680c81"
const EXPECTED_SLIDE09_ATTEMPT_002_TREE_SHA256 =
    "fc398b44c922aa516dde287fe340ff239089376e4e6af44aa87b8ea959409639"
const EXPECTED_SLIDE09_ATTEMPT_002_FILE_COUNT = 197
const EXPECTED_SLIDE09_ATTEMPT_003_TREE_SHA256 =
    "20ccb246d0f2f1a857df8c70b25f4fad88b9b49a630de6fe2b5cf56d07cd2ef0"
const EXPECTED_SLIDE09_ATTEMPT_003_FILE_COUNT = 7_550
const EXPECTED_SLIDE09_ATTEMPT_003_COMPLETION_SHA256 =
    "c93c5b41e78fd22497160746231f8b344215f6706a9fb886118a30ba1ea4aa4d"
const EXPECTED_RED4_H3_ATTEMPT_001_RUNNER_SHA256 =
    "659cbe9f9b9b2cae964bf24100f5f5f34326939ad5223ec6d77e1d1a3e30cd06"
const EXPECTED_RED4_H3_ATTEMPT_001_PROTOCOL_SHA256 =
    "a886c4b755e4b3e73a5bbbec27951e6d72fe55bd661e32c6c8f913751d9e2b3c"
const EXPECTED_RED4_H3_ATTEMPT_001_TREE_SHA256 =
    "3b78f15ab49e879922b4d996eb02878c7dbf106b24d138514bf77183931f405d"
const EXPECTED_RED4_H3_ATTEMPT_001_FILE_COUNT = 120
const EXPECTED_RED4_H3_ATTEMPT_001_COMPLETED_CASES = 52
const EXPECTED_RED4_H3_ATTEMPT_001_STARTED_CASES = 53
const EXPECTED_RED4_H3_ATTEMPT_001_ORPHAN_CASE = "p025-snr02-red4-h3-f06"
const EXPECTED_RED4_H3_ATTEMPT_001_ORPHAN_SHA256 =
    "8342bb50daf6ad411575287d59f14e698658405de2f66de96440bfe1ea4c8dee"
const EXPECTED_RED4_H3_ATTEMPT_001_PREFLIGHT_SHA256 =
    "5d9c67102121b908864a7fc89f8eec75a89cce90a72c49ad7bd20bd37bb3f3f0"
const EXPECTED_RED4_H3_ATTEMPT_001_INPUT_GATE_SHA256 =
    "5eff2d4294e475076f94c04643c09d96c91d5ea6f983a575ecbe83b3dcac55df"
const EXPECTED_RED4_H3_ATTEMPT_001_ANCHOR_SHA256 =
    "a94fb6c93167c118364035e16fb54082edf8c1ef3fb7636d956c287e106b14ed"
const CANONICAL_RED4_H3_JOB = Dict(
    "p025" => (directory=joinpath("experiments", "two_lfm", "results",
        "20260911-desktop-biiaja2-n1024-red234-fixed-h3", "jobs", "n1024-p025-red4-h3"),
        source_commit="2722a7586b4020596cf5661e7f23476036a6b628",
        manifest="9c7f998f55304c41a8470df0a55893e3657e6876d0550dda8e2105f7a2aac83f",
        config="d8cfafc81d4dd6fbfd835d3649ad4c42a632794eebf6b2e304aea99884205f51",
        frames="1b01918be46b5acfffb8a427cbfdb5818e8226ac5fcc999cdd6bcc6db5f16641",
        completion="32fa33dd7fbf04425cebf69ffd0196ba8e1db35f2f101406125f8d745cae97ba"),
    "p05" => (directory=joinpath("experiments", "two_lfm", "results",
        "20260911-desktop-biiaja2-n1024-red234-fixed-h3", "jobs", "n1024-p05-red4-h3"),
        source_commit="2722a7586b4020596cf5661e7f23476036a6b628",
        manifest="766d79a9d8a9615dc2ef0b90cb3c5b364484741fb0d66bf05e8cd4f67e547643",
        config="7ff269a658430ceb78870f864df0d48f73a6788907ea90b2043919905b2f0952",
        frames="56bfef234a8740a00f28027f6ace21776a98e033c4e4f9ced501d4a6a73224c8",
        completion="a6db741347515729d5419e10a588ba95b6e49ae16bb7625f22c0e2fc0d107ba4"),
    "p075" => (directory=joinpath("experiments", "two_lfm", "results",
        "20260911-desktop-biiaja2-n1024-red234-fixed-h3", "jobs", "n1024-p075-red4-h3"),
        source_commit="2722a7586b4020596cf5661e7f23476036a6b628",
        manifest="b5dce0bc50a0f7ee1b7b1c51a424e325979376bb07bf7543e0c8a1af0d993fd7",
        config="4454ca56da8d35df045de481248bb8b411aa1bc6a2797b6f6f66296654f47b23",
        frames="9fcad7f124dfc6c12267b5bc10d3b79f2d8ba9420175bda60feb7e4af8c9edd0",
        completion="5bbb1c90e5420f95a9ff8507f239d75ed98d35bc3e132b5182826cb75fd34736"),
    "p12" => (directory=joinpath("experiments", "two_lfm", "results",
        "20260911-desktop-biiaja2-n1024-red234-fixed-h3", "jobs", "n1024-p12-red4-h3"),
        source_commit="2722a7586b4020596cf5661e7f23476036a6b628",
        manifest="653f33861e0162df7ab3dbda621226db83b61de700df338788349a8381406220",
        config="632ce788a327061d75a8136f4a83608d928b532a4354e2a53cdb99f9936aa799",
        frames="3d4ff81f7ddc44610d85b844ec4e376c636f6d89ff5e439e6f80320bc0eedf10",
        completion="25e948b2e49553f3b81cdfa73cb40515ae9a4fdab3f6f67076c3ea86bc472adc"),
    "p15" => (directory=joinpath("experiments", "two_lfm", "results",
        "20260911-desktop-biiaja2-n1024-red234-fixed-h3", "jobs", "n1024-p15-red4-h3"),
        source_commit="2722a7586b4020596cf5661e7f23476036a6b628",
        manifest="971d366465e7f2d87b7119052794eb79b96e4bd2dce2deaa46d05853f00d3cfb",
        config="63949b0e022b4b6f88fec460406fed4d2ae0a5f1a79b99d25abb901bd8043933",
        frames="9d455b2a7e1f3332f702db6f349aa6ef1974363ad97eea7440a1b04af76595e0",
        completion="9f06d0f5b8c6b5d4b520ea6122d46bc46e22e654d0f87c2005fd4a4abd4591e0"),
)
const EXPECTED_RED4_H3_BASELINE_SHA256 = Dict(
    "p025" => "1202a4c81f56eb6f776ab781cc97c694b5955b478dd0d72cfd9d875981617cf6",
    "p05" => "0dacf9297fb14a1f73e0813b7543670f22a1baf82b5d25acca1091fbb3503148",
    "p075" => "844efb825e0c4d1424f4b559518ced7c2bdf0004fe12824eb7bafd0779ec6a82",
    "p12" => "ab2774947d89a3ecc48d67eb959b2d605693271726f88f2bdd824497a90df38d",
    "p15" => "dfd4e691f91c40287774ec626ce763b992524030a53f7c70f579c691f9f46d44",
)
const LINUX_RED4_H3_CANARY_JOB = Dict(
    "p025" => (directory="jcade-paper-graph-n1024-p025-red4-h3-0-18-linux-20261009",
        manifest="f2fcf455838be039190ea0f93313e9b2db87030ba532dd088d707021acd94ab1",
        frames="08298fdeeb8bad7e42749ab0f3bdcac004cfa47d1aad56554d43d078ebeb74f1",
        completion="13e54fd843d78754974f3d27a4c9fd122c3bec72f113a22402ef9de3f7b4b7da"),
    "p05" => (directory="jcade-paper-graph-n1024-p05-red4-h3-0-18-linux-20261009",
        manifest="f9d5654d44180fbc4f6a0ff02f061f59a09220ae5255b208b2d259724c6234f2",
        frames="b3586028bafc6add139f0cc28367a32a014697b36f1abd5e96bd66a52424db92",
        completion="47a0c1862ee478b99ab39112322a3081cd73cbdd5ea146ca11b3602572f738f5"),
    "p075" => (directory="jcade-paper-graph-n1024-p075-red4-h3-0-18-linux-20261009",
        manifest="1f7d9256af4daeb85a1e6cdd18abffeffd7c2efe1204124b183e0d8272e3b3c5",
        frames="35c9653f8a3856f46b5779631dcfeb0d4e40e4cad032931d2f6738fb4164fc2b",
        completion="9b27a9f96b6a0f1bf95bd4545bd788b00e52d4918672510a512b83f6fddafffc"),
    "p12" => (directory="jcade-paper-graph-n1024-p12-red4-h3-0-18-linux-20261009",
        manifest="2f4f426569c8d87bef7ad3848d5543cefcb050ffc53af527fa904b8d7da04876",
        frames="e9258cb202bbdf100e90e0947d258ce5acde6d6c0bfce81976dd690f7828772e",
        completion="618dcec3e905e8db7079ae0c77b85975d56a84d8da1b51039e92f2bf741af628"),
    "p15" => (directory="jcade-paper-graph-n1024-p15-red4-h3-0-18-linux-20261009",
        manifest="ec569ee2c9aa0ab21df14a74253ac3d157d9ecdd9073701dc4f4d58c203328a7",
        frames="0ca4fdc2ba6678b6f321a0e912891a3e5f173fb6bf35857d9a285e4f033d7ff6",
        completion="a639148e7edc18eb404d39ab67cd3acc156985b0d9ca028da2f84433dd6d8fe1"),
)
const EXPECTED_ANCHOR_BASELINE_SHA256 =
    "01169213703556b1e0d1ad37a817ad5f039f27d3f4b0da4dc9ebdb209084481b"
const HISTORICAL_LINUX_SOURCE_SHA256 = Dict(
    "JunaCore/Project.toml" =>
        "21d7f00a926051dd77d92eb204e6e3cb1c425fd38b97f84caefb29ad9a78f4fd",
    "JunaCore/src/LDPC.jl" =>
        "e7bd15a6f42f3319245c661a28b25a545071256c1f8d46263808f52b6da846d0",
    "JunaCore/src/Modulations.jl" =>
        "50abaec021f07c8f9aba8063b5186ab1dcc9ad92b0ae5bb1b79bb567eb5f9c5a",
    "experiments/two_lfm/frontend.jl" =>
        "db295a170df6bd3f20e2d676d879030f2b3d2383514b03df018c62abe237471e",
)
# Observed before this attempt from authenticated 2026-10-09 Linux runs. These
# are frame-1, 0-dB physical-input records. Historical receiver decisions are
# not reused; the production gate calls neither a decoder nor a CAJODE solve.
const LINUX_RED4_H3_CANARIES = Dict(
    "p025" => (payload="eb8a7d3a4f4570c142517c30a05d5cbcdfdef23b66a14a832ab80729e0e09dc0",
        transmitted="5598f65f4f13b8bae4e335b8efddef110d80a0d81800b6fdfb8b3f6ab655c1ed",
        replayed="80dafaa2da4348d7ef29b3fab86efcd0c9b594dc1302af3f0a207ee1c1124cbe",
        noise="06d56adbd0c1c9330cc6fae4ebca0a0ee0b6c1cb4a9cec63521f641e6281cf7d",
        received="8382b251064f76cb1617ca6194c80676e0095178264d597cceff5c3b7a4c92e0",
        corrected="dc5866b6c2f62dc51091952722370c0455b3842c7967d53e5574a5b7d4601e87",
        snapshot=1, reference_power=0.9585043741732469, acquired=true),
    "p05" => (payload="33b89ecdad318efc491f6525c9bf6dbe2c6b7a23dd4f5a438b7fcc798f13760d",
        transmitted="dcdc3358dd1fa1114236209dc9fb359150d303a4bcdb8df47bffccdee17bf18c",
        replayed="0df795b249b08e3c88f7bc47b56258fbe02def4f0ca78ab8ffe2e633f863eadc",
        noise="4500d7a4f400e2e79ac4de0e65814a5ab2ee02bf14add7bd9a128ed7ea8a4b73",
        received="d01d3af145e8325121e23bdbdc947532446deb3b3900fdf6fa7ca7da42b94462",
        corrected="6990142c2fb417af6befde9bfde168dc7ec14905faaf75ef5b88fa3a86f0f4aa",
        snapshot=1, reference_power=0.9489545539572612, acquired=true),
    "p075" => (payload="89e62ce850e9c56dcd47b973f4dbcea3a9cc3415caf895b0348483667baa4901",
        transmitted="531133d17e6909bef1a46d613ce2e4aaff43649b94ab56bdc38dad9c8473605d",
        replayed="beacfb3287c8ad7c697378aecaeb4252c86d6bda0d36a765f388e83bdc6adb28",
        noise="d3833e1224ced89b6706fd864da69791b9effae53d47c81d54c5be7b73a222ec",
        received="9489a78bafd818f361f4b9cdf3a2916e20b74518fd2d19481c435da21c0dd01b",
        corrected="6f79b533d2fabbb2bc908156023993c7c3f32f49fb82c6c5bcdf148fed32b162",
        snapshot=1, reference_power=0.9540299953507871, acquired=true),
    "p12" => (payload="d511b7c753c72507f5c105288aec089dfb546ce6eb552bdee93f69ed31edbb35",
        transmitted="42ebe363452bd32f30b15fa12b49ebd36bd40f695d29709a34d2c69024df6d18",
        replayed="5a74dfc5aa71e966e07ce6e30c25b05871f1430be3a302d6a847cecd39bd4a18",
        noise="bc8702d719f64f322e8c73199acf5e131c0d124e1dfc3b40377d7cbb6e3e3e30",
        received="d393e3adc843948b03a407ea95d9f26388c81901a7a2baf60d5b3dfb90e6a6c6",
        corrected="c78cddf866f4f3652f6187c046b0ac9707d2ec755e4230ba6ac839665f5e4faf",
        snapshot=1, reference_power=0.9621973293507313, acquired=true),
    "p15" => (payload="f1c5740bbb7156dc07b19dbaf5e4227f590efecf504a504f9ce98647afd72aba",
        transmitted="a85162545663bd9f4c8883bdf488b43c837a9663548cf83554a09fa6763ea476",
        replayed="49ffc1bfbeda6fb72869af6ce79412e8b25829c985a05af0a861e337d0c7f030",
        noise="067c6241457abd18da37e018f7ea0a4c2431972a25effb19830998bd486cf9b6",
        received="3d570a7642c8f3a2a0627a6a8ab53bb366e95012451933d28332cde4dc91ee21",
        corrected="84290553dc1cc11510a1c142d1ec6f0123af979ce9eb1dca24114be9b04d668f",
        snapshot=1, reference_power=0.9500340251116156, acquired=true),
)
const LINUX_RED4_H3_CANARIES_REGISTERED = true
const EXPECTED_PILOT_LAYOUT_SHA256 = Dict(
    "p025" => (bits="621999bfc4099a4c3421452b6ea6fe24283be178fad82fd8002bd7e1fdb08fab",
        message="d5c7ec5b4fccd1a30b73e29ceac3e1ae6bcc31845d48c7abccd0f4b26b35805f",
        codeword="ff6da454f53e1ff1c9b81e2ae048ad0a383a6da0393ea028b920b1cce62f4026",
        symbols=["33ad8d3fef73b0241cba1604585e8ea796e5c6c26471115591d43236440e08eb",
            "d72e6b2f00c00db9bf8abd18bbfc57d9ff81f738889dd6a2ee96420c8d4b2181",
            "29f02a7aa85c95de55e7aa5b9a6ac3240ae85b01a3f5cf349d3552074d149c8e",
            "e833a8e18c514db99a90ba8197cb2d2c1e466e907127b174552b266117aba741",
            "0f63cc307d2303c73cd5bcd7d4089899d8a7cf1e77e946599c2383b1d62267df"]),
    "p05" => (bits="157cdb7f82e6713ce40f8848dbc5d6b3c3b646ec685685e710451341cfa6fcbd",
        message="9a14dcc1104faef3e20d64a5246848e0674395057c91cf95fabe1f54810cd2be",
        codeword="a7b685ec2ea971e08289977b6d67396a2f8c133b4e1d25ea76e2985d0621f7a7",
        symbols=["4f94d690aa8879dc50ddb04ae71335bba7e3b87b833b93b16764f4fb6141248f",
            "6868f5a25da2266a54a659557b42c112d381f4d2fe861f3b76fc1f1ccd2de73a",
            "10c0b4a40030428dddb0a9cbdb31c036344eaa7450cc8a1c913accc2ffd48115",
            "ad8446ba78fee28fe366f54c77637bd66e5a85a0205cdd691f4191a5acade5c0",
            "e0c1d6de0e4299a1d9056fcc17af9175372a337465fe0a408ee0227a72dd169b"]),
    "p075" => (bits="ca5538e67f9a57a25a01d9499e89b70c13d5172b45497cac2b22e470fa95729e",
        message="3d6471c3e9d9c99b085801453d10d4e8ea7366f64e23322d508775e15725ad89",
        codeword="47a61216c9225e03a57a40923b9f6dd2e883a6ed944b5d7f12cee808dcc3c193",
        symbols=["6cc630d97822f4616abc4330cae803f0cbd7a8b09903058588c1a010ee631d37",
            "39ef06657a5c020f3ec41cbd1e8013b8cd55d835b61404ccc6426b4330938645",
            "e3bc8228bdba1e38c935687af8f8530c6b2de7969b4de23017179feff87dcdf2",
            "67acbf8cc9c154263a55e4a8c867631a325d2b08eee887d259b1df8ce66cb8dd",
            "b4069c1c0342b82c179f7b7dd7919df2a47d060255db52c7fd67a8b653baad99"]),
    "p12" => (bits="d2687fc591b71d263acc2d6b5c16f2dd488793e259b69f54c59c01d07ce5b6c0",
        message="736c4007957083b4221840f535702518ba98b1cfddf082f379d925ebe3bfbce0",
        codeword="f487bec57da83a6138b2421883ecb0776f9add8238f88c6ba1647a1cebe44e00",
        symbols=["7e926d4aa52b7023dfdc9f1bd5047631899669f5f6bf8bd41a1ac1a62087b574",
            "2208be55e8f2b36d550a3312fe35be8714a4ebc1463d26b5d8650a7e8d5370d1",
            "20b1395535132f87c88f5ee25a669a35640f3ed35f98303893d1eefc899de298",
            "30e58cd27a5f7e98eb5b70847fd4c95d65610681a9f912738607049ffe1221c9",
            "af49fc83e06788106f64c0c51de80e91f6c37d49aff4e3e8ffc01ea9cafd46f2"]),
    "p15" => (bits="4d4166cb106bec303b8be02c69f8b6f3c8bafab50a5f2ddfcc76e565b7c7ac16",
        message="110116beb25e46c774dcb9b8516749ea81bec84ff839192ac1c02e193f5ebd47",
        codeword="920b3a61a5d545c6baa72dc3c6def303506df2a23590e59a3ba1768fb21f7208",
        symbols=["b80d8214745a3b58158fe8cdba3395004c1e8f5d4f51d9da4b2afd37981e9f43",
            "9e32e7eb7f41121de91baa7445f71c074f5f5fd9831e5f9f6c5b8acb78d391bb",
            "3c43a69080dd1cba1613499730f77cd828d6ad5369ba9f50e42bf4194fbf5f7d",
            "5cc24618dbf0e4c9f84ffdf1128c85dc6c13f088593beb63d55d2bc8c2c6082a",
            "872d650a98d25e6997d4d86766185f4f6d4eaadada7701bf8a42eaaac364c71b"]),
)
const EXPECTED_SLIDE09_ATTEMPT_002_FILES = Dict(
    joinpath("preflight", "completion.toml") =>
        "114ebf052612276b166f2cc2d4d435c63e7d658f9efc8435876b3acd4c48e0f8",
    joinpath("anchor", "completion.toml") =>
        "2e326e91d25da7fa275bf76b73088c924e1b74c80bc778198cd15e51b1e086e6",
    joinpath("shards", "p025-red1-h1", "cases",
        "p025-snr02-red1-h1-f46.toml") =>
        "9a9f2e731db6ff24f0a14b193fa538a5c2e6338cd137b883b7e0db1b6826e3c6",
    joinpath("shards", "p025-red1-h1", "cases",
        "p025-snr02-red1-h1-f47.started.toml") =>
        "a1888d942a0cf1879edfc47828be88745f9fafc7dd44fd67fc00f27d358dfd3c",
)
const EXPECTED_SLIDE09_ATTEMPT_001_FILES = Dict(
    ".gitkeep" => "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
    joinpath(".locks", "anchor.lock") =>
        "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
    joinpath(".locks", "campaign.lock") =>
        "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
    joinpath("preflight", "completion.toml") =>
        "55af786b6fa36e754983825827135c5b927674d158f925db6b181d014dac8040",
    joinpath("anchor", "stage-started.toml") =>
        "d7f9a70843036df97fa64ecdaf639ad0e182147058a3c007a4998a2c953a6953",
    joinpath("anchor", "case", "shards", "p075-red1-h1", "cases",
        "p075-snr18-red1-h1-f02.started.toml") =>
        "d2095a95705ba22ae19432a9a3ca885be7c0f5f14b514e03564ec1fded6997bc",
    joinpath("anchor", "case", "shards", "p075-red1-h1", "cases",
        "p075-snr18-red1-h1-f02.failure.toml") =>
        "43b18250af36277450bc009cfe4c1290752e283b08f202ecab6495518921fcc4",
    joinpath("anchor", "terminal-failure.toml") =>
        "68c5b9937a25825ed9cd1025067b42657fcfe966b85ba5c81459e6d86f583b99",
)
const SCIENTIFIC_MAX_UPDATES = 50
const ANCHOR_MAX_UPDATES = 200
const TOLERANCE = 1e-10
const SCORABLE_NUMERICAL_FAILURES = Set((
    :bit_objective_nonfinite, :bit_surrogate_increase, :bit_objective_increase,
    :channel_objective_nonfinite, :channel_kkt_and_monotonicity_not_met,
    :channel_relative_kkt_not_met, :channel_objective_increase))

const FRAME_COLUMNS = [
    "attempt_id", "receiver", "case_id", "shard_id", "pilot_id",
    "pilot_percent", "fft_length", "snr_db", "capture", "hydrophone",
    "frame", "snapshot", "payload_seed", "noise_seed", "payload_bits",
    "known_coordinates", "pilot_tones", "coded_bits", "code_rate",
    "baseline_manifest_sha256", "capture_sha256", "payload_sha256",
    "transmitted_sha256", "replayed_sha256", "noise_sha256",
    "received_sha256", "corrected_sha256", "baseline_acquisition_succeeded",
    "historical_baseline_transmitted_sha256",
    "historical_baseline_replayed_sha256", "historical_baseline_noise_sha256",
    "historical_baseline_received_sha256", "input_identity_gate",
    "acquisition_succeeded",
    "returned_word", "scored", "payload_errors", "ber", "payload_exact",
    "coded_errors", "codeword_exact", "crc_valid", "syndrome",
    "syndrome_valid", "known_bits_valid", "strict_packet_success",
    "receiver_accepted", "maximum_updates", "iterations_requested", "updates",
    "update_attempts", "numerical_status",
    "numerical_reason", "termination_reason", "failure_class",
    "decoder_calls", "decoder_feedback_to_channel", "elapsed_seconds",
    "allocated_bytes", "truth_word_sha256", "returned_word_sha256",
    "prior_active", "prior_precision_min", "prior_precision_max",
    "cache_valid", "completed_utc",
]

struct IntegrityError <: Exception
    message::String
end
Base.showerror(io::IO, error::IntegrityError) = print(io, error.message)

struct PilotSpec
    id::String
    label_percent::Float64
    known_coordinates::Int
    pilot_tones::Int
    payload_bits::Int
    path::String
    sha256::String
end

struct CaptureSpec
    index::Int
    name::String
    bytes::Int
    sha256::String
    path::String
end

struct ShardSpec
    pilot::PilotSpec
    capture::CaptureSpec
    hydrophone::Int
    id::String
end

struct CaseSpec
    shard::ShardSpec
    snr_db::Float64
    frame::Int
    payload_seed::Int
    noise_seed::Int
    case_id::String
end

module Backend end
const BACKEND_LOADED = Ref(false)
const BACKEND_MODULES = Ref{Any}()

sha_file(path::AbstractString) = open(path, "r") do io
    bytes2hex(sha256(io))
end
sha_text(text::AbstractString) = bytes2hex(sha256(codeunits(text)))
utc() = Dates.format(Dates.now(Dates.UTC), dateformat"yyyy-mm-ddTHH:MM:SS.sssZ")
git(root, args...) = readchomp(Cmd(String["/usr/bin/git", "-C", root, string.(args)...]))
git_blob(commit::AbstractString, path::AbstractString) =
    read(Cmd(String["/usr/bin/git", "-C", ROOT, "show", "$commit:$path"]), String)
git_blob_at(root::AbstractString, commit::AbstractString, path::AbstractString) =
    read(Cmd(String["/usr/bin/git", "-C", root, "show", "$commit:$path"]), String)
attempt_001_blob(path::AbstractString) = git_blob(ATTEMPT_001_COMMIT, path)
slide09_attempt_001_blob(path::AbstractString) =
    git_blob(SLIDE09_ATTEMPT_001_COMMIT, path)

function archive_regular_files(root::AbstractString)
    isdir(root) || throw(IntegrityError("source archive directory is absent: $root"))
    files = String[]
    for (directory, directories, names) in walkdir(root; follow_symlinks=false)
        for name in directories
            path = joinpath(directory, name)
            islink(path) && throw(IntegrityError(
                "source archive contains a directory symlink: $path"))
        end
        for name in names
            path = joinpath(directory, name)
            isfile(path) && !islink(path) || throw(IntegrityError(
                "source archive contains a non-regular file: $path"))
            push!(files, relpath(path, root))
        end
    end
    sort!(files)
end

function hash_map_sha256(entries::AbstractDict)
    io = IOBuffer()
    for path in sort!(collect(keys(entries)); by=string)
        println(io, entries[path], "  ", path)
    end
    bytes2hex(sha256(take!(io)))
end

function source_archive_record(stage::AbstractString)
    hashes = Dict{String,String}()
    for prefix in (joinpath(stage, "source"), joinpath(stage, "runtime", "JadeJcade"))
        for relative in archive_regular_files(prefix)
            path = joinpath(prefix, relative)
            hashes[relpath(path, stage)] = sha_file(path)
        end
    end
    (; hashes, sha256=hash_map_sha256(hashes), file_count=length(hashes))
end

function verify_source_archive(stage::AbstractString, expected_sha256::AbstractString;
                               expected_file_count::Union{Nothing,Integer}=nothing)
    observed = source_archive_record(stage)
    observed.sha256 == expected_sha256 || throw(IntegrityError(
        "frozen transitive source archive changed at $stage"))
    expected_file_count === nothing || observed.file_count == expected_file_count ||
        throw(IntegrityError("frozen source archive file count changed at $stage"))
    observed
end

function env_path(name::AbstractString, fallback::AbstractString)
    path = get(ENV, name, fallback)
    ispath(path) ? realpath(path) : abspath(path)
end

runtime_root() = env_path("CAJODE_SIM_SONIQUE_ROOT", DEFAULT_RUNTIME_ROOT)
baseline_root() = env_path("CAJODE_SIM_BASELINE_ROOT", DEFAULT_BASELINE_ROOT)
capture_root() = env_path("CAJODE_SIM_CAPTURE_ROOT", DEFAULT_CAPTURE_ROOT)
source_root() = env_path("CAJODE_SIM_SOURCE_ROOT", DEFAULT_SOURCE_ROOT)
speed_root() = env_path("CAJODE_SIM_SPEED_ROOT", DEFAULT_SPEED_ROOT)
slide09_attempt_001_root() = env_path(
    "CAJODE_SIM_SLIDE09_ATTEMPT_001_ROOT", DEFAULT_SLIDE09_ATTEMPT_001_ROOT)
slide09_attempt_002_root() = env_path(
    "CAJODE_SIM_SLIDE09_ATTEMPT_002_ROOT", DEFAULT_SLIDE09_ATTEMPT_002_ROOT)
slide09_attempt_003_root() = env_path(
    "CAJODE_SIM_SLIDE09_ATTEMPT_003_ROOT", DEFAULT_SLIDE09_ATTEMPT_003_ROOT)
canonical_red4_h3_root() = env_path(
    "CAJODE_SIM_CANONICAL_RED4_H3_ROOT", DEFAULT_CANONICAL_RED4_H3_ROOT)
linux_red4_h3_canary_root() = env_path(
    "CAJODE_SIM_LINUX_RED4_H3_CANARY_ROOT", DEFAULT_LINUX_RED4_H3_CANARY_ROOT)
red4_h3_attempt_001_root() = env_path(
    "CAJODE_SIM_RED4_H3_ATTEMPT_001_ROOT", DEFAULT_RED4_H3_ATTEMPT_001_ROOT)
red4_h2_controller_complete_path() = abspath(get(ENV,
    "CAJODE_SIM_RED4_H2_CONTROLLER_COMPLETE", DEFAULT_RED4_H2_CONTROLLER_COMPLETE))
h2_cajode_completion_path() = abspath(get(ENV,
    "CAJODE_SIM_H2_CAJODE_COMPLETION", DEFAULT_H2_CAJODE_COMPLETION))
h2_jade_completion_path() = abspath(get(ENV,
    "CAJODE_SIM_H2_JADE_COMPLETION", DEFAULT_H2_JADE_COMPLETION))

predecessor_receipts_registered() =
    occursin(r"^[0-9a-f]{64}$", EXPECTED_RED4_H2_CONTROLLER_COMPLETE_SHA256) &&
    occursin(r"^[0-9a-f]{64}$", EXPECTED_H2_CAJODE_COMPLETION_SHA256) &&
    occursin(r"^[0-9a-f]{64}$", EXPECTED_H2_JADE_COMPLETION_SHA256)

function require_predecessor_receipts_registered()
    predecessor_receipts_registered() || throw(IntegrityError(
        "Red-4/H2 controller and receiver completion digests are not registered"))
    true
end

function verify_h2_completed_before_red4_h3(;
        controller_path=red4_h2_controller_complete_path(),
        cajode_path=h2_cajode_completion_path(),
        jade_path=h2_jade_completion_path())
    require_predecessor_receipts_registered()
    isfile(controller_path) && !islink(controller_path) || throw(IntegrityError(
        "Red-4/H2 successor-controller completion is absent: $controller_path"))
    sha_file(controller_path) == EXPECTED_RED4_H2_CONTROLLER_COMPLETE_SHA256 ||
        throw(IntegrityError("Red-4/H2 successor-controller completion changed"))
    isfile(cajode_path) && !islink(cajode_path) || throw(IntegrityError(
        "completed Red-4/H2 CAJODE receipt is absent: $cajode_path"))
    sha_file(cajode_path) == EXPECTED_H2_CAJODE_COMPLETION_SHA256 ||
        throw(IntegrityError("completed Red-4/H2 CAJODE receipt changed"))
    cajode = TOML.parsefile(cajode_path)
    cajode["attempt_id"] == "R3-CAJODE-RED4-H2-BER-001" &&
        cajode["approval_id"] == "APP-RED4H2-BER-01" &&
        cajode["status"] == "complete" && cajode["gate_passed"] === true &&
        cajode["completed_cases"] == 3_760 && cajode["completed_shards"] == 5 &&
        cajode["missing_cases"] == 0 && cajode["missing_shards"] == 0 &&
        Int.(cajode["captures"]) == [4] && Int.(cajode["hydrophones"]) == [2] &&
        cajode["scientific_maximum_updates"] == 50 ||
        throw(IntegrityError("Red-4/H2 CAJODE campaign is not complete"))

    isfile(jade_path) && !islink(jade_path) || throw(IntegrityError(
        "completed Red-4/H2 JADE receipt is absent: $jade_path"))
    sha_file(jade_path) == EXPECTED_H2_JADE_COMPLETION_SHA256 ||
        throw(IntegrityError("completed Red-4/H2 JADE receipt changed"))
    jade = TOML.parsefile(jade_path)
    jade["attempt_id"] == "R3-JADE-RED4H2-BER-001" &&
        jade["approval_id"] == "APP-RED4H2-BER-01" &&
        jade["status"] == "complete" &&
        jade["case_count"] == 3_760 &&
        String.(jade["pilot_ids"]) == ["p025", "p05", "p075", "p12", "p15"] &&
        Int.(jade["snr_db"]) == collect(0:2:30) &&
        jade["frames_per_cell"] == 47 ||
        throw(IntegrityError("Red-4/H2 JADE campaign is not complete"))
    controller = TOML.parsefile(controller_path)
    controller["schema_version"] == 1 &&
        controller["approval_id"] == "APP-RED4H2-BER-RECOVERY-01" &&
        controller["scientific_approval_id"] == "APP-RED4H2-BER-01" &&
        controller["status"] == "complete" &&
        controller["cajode_attempt_id"] == "R3-CAJODE-RED4-H2-BER-001" &&
        controller["jade_attempt_id"] == "R3-JADE-RED4H2-BER-001" &&
        controller["cajode_completion_path"] == cajode_path &&
        controller["jade_completion_path"] == jade_path &&
        controller["cajode_completion_sha256"] == sha_file(cajode_path) &&
        controller["jade_completion_sha256"] == sha_file(jade_path) ||
        throw(IntegrityError("Red-4/H2 successor-controller completion is invalid"))
    (; controller_sha256=sha_file(controller_path),
       cajode_sha256=sha_file(cajode_path), jade_sha256=sha_file(jade_path))
end

function verify_slide09_attempt_001()
    root = slide09_attempt_001_root()
    verify_git_checkout(root, SLIDE09_ATTEMPT_001_COMMIT;
        label="terminal slide-9 attempt 001", allow_untracked=true)
    sha_file(joinpath(root, "scripts", "run_cajode.jl")) ==
        EXPECTED_SLIDE09_ATTEMPT_001_RUNNER_SHA256 || throw(IntegrityError(
            "terminal slide-9 attempt 001 runner changed"))
    result_root = joinpath(root, "results", "cajode-slide09-001")
    isdir(result_root) || throw(IntegrityError(
        "terminal slide-9 attempt 001 result root is absent"))
    actual = Set(archive_regular_files(result_root))
    expected = Set(keys(EXPECTED_SLIDE09_ATTEMPT_001_FILES))
    actual == expected || throw(IntegrityError(
        "terminal slide-9 attempt 001 artifact inventory changed"))
    for (relative, digest) in EXPECTED_SLIDE09_ATTEMPT_001_FILES
        sha_file(joinpath(result_root, relative)) == digest || throw(IntegrityError(
            "terminal slide-9 attempt 001 artifact changed: $relative"))
    end
    ispath(joinpath(result_root, "anchor", "completion.toml")) && throw(
        IntegrityError("terminal slide-9 attempt 001 unexpectedly has an anchor completion"))
    (; root, result_root, files=copy(EXPECTED_SLIDE09_ATTEMPT_001_FILES))
end

function sha256sum_tree(root::AbstractString)
    files = archive_regular_files(root)
    io = IOBuffer()
    for relative in files
        # Reproduce `find . -type f -print0 | sort -z | xargs -0 sha256sum`
        # without invoking a shell or depending on the process locale.
        println(io, sha_file(joinpath(root, relative)), "  ./", relative)
    end
    (; files, sha256=bytes2hex(sha256(take!(io))), file_count=length(files))
end

function verify_red4_h3_attempt_001()
    root = red4_h3_attempt_001_root()
    verify_git_checkout(root, RED4_H3_ATTEMPT_001_COMMIT;
        label="superseded Red4/H3 CAJODE attempt 001", allow_untracked=true)
    runner = joinpath(root, "scripts", "run_cajode_red4_h3_ber_001.jl")
    protocol = joinpath(root, "protocol", "R3-CAJODE-RED4-H3-BER-001.md")
    isfile(runner) && !islink(runner) &&
        sha_file(runner) == EXPECTED_RED4_H3_ATTEMPT_001_RUNNER_SHA256 ||
        throw(IntegrityError("superseded Red4/H3 attempt-001 runner changed"))
    isfile(protocol) && !islink(protocol) &&
        sha_file(protocol) == EXPECTED_RED4_H3_ATTEMPT_001_PROTOCOL_SHA256 ||
        throw(IntegrityError("superseded Red4/H3 attempt-001 protocol changed"))
    result_root = joinpath(root, "results", "cajode-red4-h3-ber-001")
    isdir(result_root) && !islink(result_root) || throw(IntegrityError(
        "superseded Red4/H3 attempt-001 result root is absent or linked"))
    tree = sha256sum_tree(result_root)
    tree.file_count == EXPECTED_RED4_H3_ATTEMPT_001_FILE_COUNT ||
        throw(IntegrityError("superseded Red4/H3 attempt-001 file count changed"))
    tree.sha256 == EXPECTED_RED4_H3_ATTEMPT_001_TREE_SHA256 ||
        throw(IntegrityError("superseded Red4/H3 attempt-001 result tree changed"))

    critical = Dict(
        joinpath("preflight", "completion.toml") =>
            EXPECTED_RED4_H3_ATTEMPT_001_PREFLIGHT_SHA256,
        joinpath("input-gate", "completion.toml") =>
            EXPECTED_RED4_H3_ATTEMPT_001_INPUT_GATE_SHA256,
        joinpath("anchor", "completion.toml") =>
            EXPECTED_RED4_H3_ATTEMPT_001_ANCHOR_SHA256,
        joinpath("shards", "p025-red4-h3", "cases",
            EXPECTED_RED4_H3_ATTEMPT_001_ORPHAN_CASE * ".started.toml") =>
            EXPECTED_RED4_H3_ATTEMPT_001_ORPHAN_SHA256,
    )
    for (relative, digest) in critical
        path = joinpath(result_root, relative)
        isfile(path) && !islink(path) && sha_file(path) == digest ||
            throw(IntegrityError(
                "superseded Red4/H3 attempt-001 critical artifact changed: $relative"))
    end

    case_prefix = joinpath("shards", "p025-red4-h3", "cases") * "/"
    completions = [relative for relative in tree.files
        if startswith(relative, case_prefix) && endswith(relative, ".toml") &&
           !endswith(relative, ".started.toml") &&
           !endswith(relative, ".failure.toml")]
    starts = [relative for relative in tree.files
        if startswith(relative, case_prefix) && endswith(relative, ".started.toml")]
    failures = [relative for relative in tree.files
        if endswith(relative, ".failure.toml") || endswith(relative, "terminal-failure.toml")]
    length(completions) == EXPECTED_RED4_H3_ATTEMPT_001_COMPLETED_CASES ||
        throw(IntegrityError("superseded Red4/H3 attempt-001 completion count changed"))
    length(starts) == EXPECTED_RED4_H3_ATTEMPT_001_STARTED_CASES ||
        throw(IntegrityError("superseded Red4/H3 attempt-001 started count changed"))
    isempty(failures) || throw(IntegrityError(
        "superseded Red4/H3 attempt-001 unexpectedly acquired a failure receipt"))
    completion_ids = Set(replace(basename(path), r"\.toml$" => "") for path in completions)
    started_ids = Set(replace(basename(path), r"\.started\.toml$" => "") for path in starts)
    setdiff(started_ids, completion_ids) ==
        Set((EXPECTED_RED4_H3_ATTEMPT_001_ORPHAN_CASE,)) ||
        throw(IntegrityError("superseded Red4/H3 attempt-001 orphan set changed"))
    isempty(setdiff(completion_ids, started_ids)) || throw(IntegrityError(
        "superseded Red4/H3 attempt-001 completion lacks a started receipt"))
    ispath(joinpath(result_root, "completion.toml")) && throw(IntegrityError(
        "superseded Red4/H3 attempt 001 unexpectedly completed"))

    orphan = TOML.parsefile(joinpath(result_root, "shards", "p025-red4-h3", "cases",
        EXPECTED_RED4_H3_ATTEMPT_001_ORPHAN_CASE * ".started.toml"))
    orphan["attempt_id"] == "R3-CAJODE-RED4-H3-BER-001" &&
        orphan["approval_id"] == APPROVAL_ID &&
        orphan["case_id"] == EXPECTED_RED4_H3_ATTEMPT_001_ORPHAN_CASE &&
        orphan["shard_id"] == "p025-red4-h3" && orphan["snr_db"] == 2.0 &&
        orphan["frame"] == 6 && orphan["maximum_updates"] == 50 &&
        orphan["status"] == "started_measured_attempt" || throw(IntegrityError(
            "superseded Red4/H3 attempt-001 orphan identity changed"))
    (; root, result_root, tree, completions=length(completions),
       starts=length(starts), orphan=EXPECTED_RED4_H3_ATTEMPT_001_ORPHAN_CASE)
end

function verify_slide09_attempt_002()
    root = slide09_attempt_002_root()
    verify_git_checkout(root, SLIDE09_ATTEMPT_002_COMMIT;
        label="superseded slide-9 attempt 002", allow_untracked=true)
    sha_file(joinpath(root, "scripts", "run_cajode.jl")) ==
        EXPECTED_SLIDE09_ATTEMPT_002_RUNNER_SHA256 || throw(IntegrityError(
            "superseded slide-9 attempt 002 runner changed"))
    result_root = joinpath(root, "results", "cajode-slide09-002")
    isdir(result_root) || throw(IntegrityError(
        "superseded slide-9 attempt 002 result root is absent"))
    tree = sha256sum_tree(result_root)
    tree.file_count == EXPECTED_SLIDE09_ATTEMPT_002_FILE_COUNT ||
        throw(IntegrityError("superseded slide-9 attempt 002 file count changed"))
    tree.sha256 == EXPECTED_SLIDE09_ATTEMPT_002_TREE_SHA256 ||
        throw(IntegrityError("superseded slide-9 attempt 002 result tree changed"))
    for (relative, digest) in EXPECTED_SLIDE09_ATTEMPT_002_FILES
        path = joinpath(result_root, relative)
        isfile(path) && sha_file(path) == digest || throw(IntegrityError(
            "superseded slide-9 attempt 002 artifact changed: $relative"))
    end
    unresolved = joinpath(result_root, "shards", "p025-red1-h1", "cases",
        "p025-snr02-red1-h1-f47.toml")
    ispath(unresolved) && throw(IntegrityError(
        "superseded slide-9 attempt 002 unresolved case unexpectedly completed"))
    ispath(joinpath(result_root, "completion.toml")) && throw(IntegrityError(
        "superseded slide-9 attempt 002 unexpectedly has an aggregate completion"))
    scientific_completions = count(relative ->
        startswith(relative, joinpath("shards", "p025-red1-h1", "cases")) &&
        endswith(relative, ".toml") && !endswith(relative, ".started.toml") &&
        !endswith(relative, ".failure.toml"), tree.files)
    scientific_completions == 93 || throw(IntegrityError(
        "superseded slide-9 attempt 002 completed-case count changed"))
    (; root, result_root, tree, scientific_completions,
       files=copy(EXPECTED_SLIDE09_ATTEMPT_002_FILES))
end

function verify_slide09_attempt_003()
    root = slide09_attempt_003_root()
    verify_git_checkout(root, SLIDE09_ATTEMPT_003_COMMIT;
        label="completed Red 1/hydrophone 1 attempt 003", allow_untracked=true)
    result_root = joinpath(root, "results", "cajode-slide09-003")
    isdir(result_root) || throw(IntegrityError(
        "completed Red 1/hydrophone 1 result root is absent"))
    completion_path = joinpath(result_root, "completion.toml")
    isfile(completion_path) &&
        sha_file(completion_path) == EXPECTED_SLIDE09_ATTEMPT_003_COMPLETION_SHA256 ||
        throw(IntegrityError("completed Red 1/hydrophone 1 receipt changed"))
    completion = TOML.parsefile(completion_path)
    completion["attempt_id"] == "R3-CAJODE-P0-SLIDE-009-003" &&
        completion["status"] == "complete" && completion["gate_passed"] === true &&
        completion["completed_cases"] == 3_760 &&
        Int.(completion["captures"]) == [1] && Int.(completion["hydrophones"]) == [1] ||
        throw(IntegrityError("completed Red 1/hydrophone 1 receipt is invalid"))
    tree = sha256sum_tree(result_root)
    tree.file_count == EXPECTED_SLIDE09_ATTEMPT_003_FILE_COUNT ||
        throw(IntegrityError("completed Red 1/hydrophone 1 file count changed"))
    tree.sha256 == EXPECTED_SLIDE09_ATTEMPT_003_TREE_SHA256 ||
        throw(IntegrityError("completed Red 1/hydrophone 1 result tree changed"))
    (; root, result_root, tree, completion)
end

function shared_waveform_config(config::AbstractDict)
    modem = config["modem"]
    shared_modem_keys = sort!(collect(setdiff(Set(keys(modem)), Set((
        "joint_steps", "joint_step_size", "joint_max_backtracks",
        "joint_logit_clip", "joint_ici_half_width", "joint_parity_weight",
        "jade_ici_half_width")))))
    Dict(
        "campaign" => config["campaign"],
        "lfm" => config["lfm"],
        "modem" => Dict(key => modem[key] for key in shared_modem_keys),
        "ici_half_width" => get(modem, "joint_ici_half_width",
            get(modem, "jade_ici_half_width", nothing)),
    )
end

function verify_canonical_red4_h3(plan=campaign())
    root = canonical_red4_h3_root()
    verify_git_checkout(root, CANONICAL_RED4_H3_COMMIT;
        label="canonical Windows Red 4/hydrophone 3 evidence", allow_untracked=true)
    for source_commit in unique(row.source_commit for row in values(CANONICAL_RED4_H3_JOB))
        for (path, digest) in HISTORICAL_LINUX_SOURCE_SHA256
            blob = git_blob_at(root, source_commit, path)
            sha_text(blob) == digest || throw(IntegrityError(
                "historical Linux source changed at $source_commit:$path"))
        end
    end
    records = Dict{String,Any}()
    for pilot in plan.pilots
        expected = CANONICAL_RED4_H3_JOB[pilot.id]
        directory = joinpath(root, expected.directory)
        paths = Dict(
            "manifest" => joinpath(directory, "manifest.json"),
            "config" => joinpath(directory, "config.toml"),
            "frames" => joinpath(directory, "frames.csv"),
            "completion" => joinpath(directory, "completion.json"),
        )
        for (name, path) in paths
            digest = getproperty(expected, Symbol(name))
            isfile(path) && sha_file(path) == digest || throw(IntegrityError(
                "canonical Red4/h3 $(pilot.id) $name changed"))
        end
        manifest_text = read(paths["manifest"], String)
        occursin("\"machine\":\"x86_64-w64-mingw32\"", manifest_text) &&
            occursin("\"julia\":\"1.12.6\"", manifest_text) &&
            occursin(expected.source_commit, manifest_text) || throw(IntegrityError(
                "canonical Red4/h3 $(pilot.id) platform/source identity changed"))
        historical = TOML.parsefile(paths["config"])
        current = TOML.parsefile(pilot.path)
        shared_waveform_config(historical) == shared_waveform_config(current) ||
            throw(IntegrityError(
                "canonical Red4/h3 $(pilot.id) waveform semantics changed"))
        shard = only(item for item in plan.shards if item.pilot.id == pilot.id)
        baseline = baseline_references(shard, plan)
        canonical_rows = [row for row in read_csv(paths["frames"])
            if lowercase(row["receiver"]) == "standard"]
        length(canonical_rows) == 752 || throw(IntegrityError(
            "canonical Red4/h3 $(pilot.id) Standard row count changed"))
        canonical_references = Dict(
            (parse(Float64, row["snr_db"]), parse(Int, row["frame"])) => row
            for row in canonical_rows)
        canonical_references == baseline.references || throw(IntegrityError(
            "canonical Red4/h3 $(pilot.id) Standard rows differ from frozen baseline"))
        completion_text = read(paths["completion"], String)
        occursin("\"status\":\"complete\"", completion_text) &&
            occursin("\"frame_rows\":3008", completion_text) &&
            occursin("\"frames_sha256\":\"$(expected.frames)\"", completion_text) ||
            throw(IntegrityError(
                "canonical Red4/h3 $(pilot.id) completion status or row count changed"))
        records[pilot.id] = Dict(
            "directory" => expected.directory,
            "source_commit" => expected.source_commit,
            "manifest_sha256" => expected.manifest,
            "config_sha256" => expected.config,
            "frames_sha256" => expected.frames,
            "completion_sha256" => expected.completion,
            "platform" => "x86_64-w64-mingw32",
            "configuration_semantics_match" => true,
            "standard_rows_match_frozen_baseline" => true,
        )
    end
    (; root, records)
end

verify_common_red4_h3_provenance(plan=campaign()) = verify_canonical_red4_h3(plan)

function verify_linux_red4_h3_canary_sources(plan=campaign())
    root = linux_red4_h3_canary_root()
    records = Dict{String,Any}()
    for pilot in plan.pilots
        expected = LINUX_RED4_H3_CANARY_JOB[pilot.id]
        directory = joinpath(root, expected.directory)
        paths = Dict(
            "manifest" => joinpath(directory, "manifest.json"),
            "frames" => joinpath(directory, "frames.csv"),
            "completion" => joinpath(directory, "completion.json"),
        )
        for (name, path) in paths
            digest = getproperty(expected, Symbol(name))
            isfile(path) && !islink(path) && sha_file(path) == digest ||
                throw(IntegrityError(
                    "Linux Red4/h3 canary source changed for $(pilot.id) at $name"))
        end
        manifest_text = read(paths["manifest"], String)
        occursin("\"machine\":\"x86_64-linux-gnu\"", manifest_text) &&
            occursin("\"capture\":4", manifest_text) &&
            occursin("\"hydrophone\":3", manifest_text) &&
            occursin("\"base_configuration_sha256\":\"$(pilot.sha256)\"",
                manifest_text) || throw(IntegrityError(
                    "Linux Red4/h3 canary manifest identity changed for $(pilot.id)"))
        completion_text = read(paths["completion"], String)
        occursin("\"status\":\"complete\"", completion_text) &&
            occursin("\"frames_sha256\":\"$(expected.frames)\"",
                completion_text) || throw(IntegrityError(
                    "Linux Red4/h3 canary completion changed for $(pilot.id)"))
        matches = [row for row in read_csv(paths["frames"])
            if row["receiver"] == "jcade_regularized_power" &&
               parse(Float64, row["snr_db"]) == 0.0 &&
               parse(Int, row["frame"]) == 1]
        length(matches) == 1 || throw(IntegrityError(
            "Linux Red4/h3 frame-1 0-dB canary is absent or repeated for $(pilot.id)"))
        row = only(matches)
        canary = LINUX_RED4_H3_CANARIES[pilot.id]
        fields = (
            "payload_sha256" => canary.payload,
            "transmitted_sha256" => canary.transmitted,
            "replayed_sha256" => canary.replayed,
            "noise_sha256" => canary.noise,
            "received_sha256" => canary.received,
            "corrected_sha256" => canary.corrected,
        )
        all(row[key] == value for (key, value) in fields) &&
            parse(Int, row["capture"]) == 4 &&
            parse(Int, row["hydrophone"]) == 3 &&
            parse(Int, row["snapshot"]) == canary.snapshot &&
            parse(Int, row["payload_seed"]) == 400_005 &&
            parse(Int, row["noise_seed"]) == 10_403_005 &&
            isequal(parse(Float64, row["reference_power"]),
                canary.reference_power) &&
            (lowercase(row["acquired"]) == "true") === canary.acquired ||
                throw(IntegrityError(
                    "Linux Red4/h3 canary row changed for $(pilot.id)"))
        records[pilot.id] = Dict(
            "directory" => expected.directory,
            "manifest_sha256" => expected.manifest,
            "frames_sha256" => expected.frames,
            "completion_sha256" => expected.completion,
            "receiver_decisions_reused" => false,
        )
    end
    (; root, records)
end

function manifest()
    sha_file(MANIFEST_PATH) == EXPECTED_MANIFEST_SHA256 ||
        throw(IntegrityError("registered campaign manifest changed"))
    sha_file(PROTOCOL_PATH) == EXPECTED_PROTOCOL_SHA256 ||
        throw(IntegrityError("registered protocol card changed"))
    raw = TOML.parsefile(MANIFEST_PATH)
    raw["attempt_id"] == ATTEMPT_ID || error("campaign attempt ID changed")
    raw["approval_id"] == APPROVAL_ID || error("campaign approval ID changed")
    raw["case_count"] == EXPECTED_CASES || error("campaign case count changed")
    raw["shard_count"] == EXPECTED_SHARDS || error("campaign shard count changed")
    raw["fft_length"] == 1024 && raw["ofdm_symbols"] == 5 &&
        raw["code_k"] == 2550 && raw["code_n"] == 10200 &&
        raw["frames_per_path"] == 47 || error("campaign geometry changed")
    Int.(raw["snr_db"]) == collect(0:2:30) || error("campaign SNR grid changed")
    Int.(raw["captures"]) == [4] &&
        Int.(raw["hydrophones"]) == [3] ||
        error("campaign path set changed")
    String.(raw["campaign_pilot_ids"]) == ["p025", "p05", "p075", "p12", "p15"] ||
        error("campaign pilot IDs changed")
    Float64.(raw["pilot_labels_percent"]) == [2.5, 5.0, 7.5, 12.0, 15.0] ||
        error("campaign pilot labels changed")
    raw["anchor_pilot_id"] == "p075" || error("anchor pilot changed")
    solver = raw["solver"]
    solver["scientific_maximum_updates"] == SCIENTIFIC_MAX_UPDATES &&
        solver["anchor_maximum_updates"] == ANCHOR_MAX_UPDATES &&
        solver["robust_scale"] == 0.926 &&
        solver["expected_variance"] == 1.0 && solver["anchor_weight"] == 4.0 &&
        solver["smooth_weight"] == 0.2 && solver["beta"] == 0.8 &&
        solver["rho"] == 3.0 && solver["channel_kkt_tolerance"] == 1e-10 &&
        solver["nonincrease_tolerance"] == 1e-10 || error("solver profile changed")
    raw
end

function campaign(raw=manifest())
    pilot_catalog = PilotSpec[]
    for row in raw["pilot_configuration"]
        path = normpath(joinpath(ROOT, String(row["file"])))
        push!(pilot_catalog, PilotSpec(String(row["id"]), Float64(row["label_percent"]),
            Int(row["known_coordinates"]), Int(row["pilot_tones"]),
            Int(row["payload_bits"]), path, String(row["sha256"])))
    end
    by_id = Dict(pilot.id => pilot for pilot in pilot_catalog)
    length(by_id) == length(pilot_catalog) || error("pilot configuration IDs repeat")
    campaign_ids = String.(raw["campaign_pilot_ids"])
    all(haskey(by_id, id) for id in campaign_ids) || error("campaign pilot is absent")
    pilots = [by_id[id] for id in campaign_ids]
    anchor_id = String(raw["anchor_pilot_id"])
    haskey(by_id, anchor_id) || error("anchor pilot is absent")
    anchor_pilot = by_id[anchor_id]
    # p075 is intentionally present twice in the overall experiment: once as
    # the separately gated 200-update anchor and once as an ordinary 50-update
    # scientific-grid configuration under the shard result tree.
    captures = CaptureSpec[]
    for row in raw["capture"]
        index = Int(row["index"])
        push!(captures, CaptureSpec(index, String(row["name"]), Int(row["bytes"]),
            String(row["sha256"]), joinpath(capture_root(), "red_$(index).mat")))
    end
    hydrophones = Int.(raw["hydrophones"])
    snrs = Float64.(raw["snr_db"])
    frames = collect(1:Int(raw["frames_per_path"]))
    shards = ShardSpec[]
    for pilot in pilots, capture in captures, hydrophone in hydrophones
        id = @sprintf("%s-red%d-h%d", pilot.id, capture.index, hydrophone)
        push!(shards, ShardSpec(pilot, capture, hydrophone, id))
    end
    cases = CaseSpec[]
    for shard in shards, snr in snrs, frame in frames
        payload_seed = 4 + 100_000 * shard.capture.index + frame
        noise_seed = 4 + 10_000_000 + 100_000 * shard.capture.index +
            1_000 * shard.hydrophone + frame
        id = @sprintf("%s-snr%02d-red%d-h%d-f%02d", shard.pilot.id,
            round(Int, snr), shard.capture.index, shard.hydrophone, frame)
        push!(cases, CaseSpec(shard, snr, frame, payload_seed, noise_seed, id))
    end
    length(shards) == EXPECTED_SHARDS || error(
        "the campaign does not contain $EXPECTED_SHARDS shards")
    length(cases) == EXPECTED_CASES || error(
        "the campaign does not contain $EXPECTED_CASES cases")
    length(unique(case.case_id for case in cases)) == length(cases) ||
        error("campaign case IDs repeat")
    (; raw, pilot_catalog, pilots, anchor_pilot, captures, hydrophones, snrs,
       frames, shards, cases)
end

cases_for(shard::ShardSpec, plan=campaign()) =
    [case for case in plan.cases if case.shard.id == shard.id]

function select_shard(pilot_id::AbstractString, capture_text::AbstractString,
                      hydrophone_text::AbstractString, plan=campaign())
    capture = parse(Int, replace(lowercase(capture_text), "red" => ""))
    hydrophone = parse(Int, replace(lowercase(hydrophone_text), "h" => ""))
    matches = [shard for shard in plan.shards if shard.pilot.id == pilot_id &&
        shard.capture.index == capture && shard.hydrophone == hydrophone]
    length(matches) == 1 || error("unknown shard: $pilot_id $capture_text $hydrophone_text")
    only(matches)
end

shard_directory(shard::ShardSpec; root=RESULT_ROOT) =
    joinpath(root, "shards", shard.id)
shard_completion_path(shard::ShardSpec; root=RESULT_ROOT) =
    joinpath(shard_directory(shard; root), "completion.toml")
case_completion_path(case::CaseSpec; root=RESULT_ROOT) =
    joinpath(shard_directory(case.shard; root), "cases", case.case_id * ".toml")
case_started_path(case::CaseSpec; root=RESULT_ROOT) =
    joinpath(shard_directory(case.shard; root), "cases", case.case_id * ".started.toml")
case_failure_path(case::CaseSpec; root=RESULT_ROOT) =
    joinpath(shard_directory(case.shard; root), "cases", case.case_id * ".failure.toml")
preflight_completion_path(; root=RESULT_ROOT) =
    joinpath(root, "preflight", "completion.toml")
preflight_stage_started_path(; root=RESULT_ROOT) =
    joinpath(root, "preflight", "stage-started.toml")
preflight_stage_failure_path(; root=RESULT_ROOT) =
    joinpath(root, "preflight", "terminal-failure.toml")
input_gate_completion_path(; root=RESULT_ROOT) =
    joinpath(root, "input-gate", "completion.toml")
input_gate_stage_started_path(; root=RESULT_ROOT) =
    joinpath(root, "input-gate", "stage-started.toml")
input_gate_stage_failure_path(; root=RESULT_ROOT) =
    joinpath(root, "input-gate", "terminal-failure.toml")
anchor_stage_started_path(; root=RESULT_ROOT) =
    joinpath(root, "anchor", "stage-started.toml")
anchor_stage_failure_path(; root=RESULT_ROOT) =
    joinpath(root, "anchor", "terminal-failure.toml")
anchor_case_result_root(; root=RESULT_ROOT) =
    joinpath(root, "anchor", "case")
shard_stage_started_path(shard::ShardSpec; root=RESULT_ROOT) =
    joinpath(shard_directory(shard; root), "stage-started.toml")
shard_stage_failure_path(shard::ShardSpec; root=RESULT_ROOT) =
    joinpath(shard_directory(shard; root), "terminal-failure.toml")

artifact_exists(path::AbstractString) = ispath(path) || islink(path)

function reject_terminal_failure(failure::AbstractString,
                                 completion::AbstractString,
                                 label::AbstractString)
    artifact_exists(failure) || return nothing
    artifact_exists(completion) && throw(IntegrityError(
        "$label has both completion and terminal-failure receipts"))
    throw(IntegrityError("$label has a terminal failure receipt; refusing to rerun"))
end

function parse_csv_line(line::AbstractString)
    cells = String[]
    buffer = IOBuffer()
    quoted = false
    index = firstindex(line)
    while index <= lastindex(line)
        character = line[index]
        if quoted
            if character == '"'
                next = nextind(line, index)
                if next <= lastindex(line) && line[next] == '"'
                    write(buffer, '"'); index = next
                else
                    quoted = false
                end
            else
                write(buffer, character)
            end
        elseif character == '"'
            quoted = true
        elseif character == ','
            push!(cells, String(take!(buffer)))
        else
            write(buffer, character)
        end
        index = nextind(line, index)
    end
    quoted && error("unterminated quoted CSV field")
    push!(cells, String(take!(buffer)))
    cells
end

function read_csv(path::AbstractString)
    lines = readlines(path)
    isempty(lines) && error("CSV is empty: $path")
    header = parse_csv_line(first(lines))
    rows = Dict{String,String}[]
    for line in Iterators.drop(lines, 1)
        isempty(line) && continue
        cells = parse_csv_line(line)
        length(cells) == length(header) || error("malformed CSV row in $path")
        push!(rows, Dict(header[index] => cells[index] for index in eachindex(header)))
    end
    rows
end

function baseline_manifest_path(shard::ShardSpec)
    joinpath(baseline_root(), "research", "jade", "reports", "campaign", "jobs",
        "n1024-$(shard.pilot.id)-red$(shard.capture.index)-h$(shard.hydrophone)",
        "frames.csv")
end

function baseline_references(shard::ShardSpec, plan=campaign())
    path = baseline_manifest_path(shard)
    isfile(path) || throw(IntegrityError("baseline packet manifest is missing: $path"))
    expected_sha256 = if shard.capture.index == 4 && shard.hydrophone == 3
        EXPECTED_RED4_H3_BASELINE_SHA256[shard.pilot.id]
    elseif shard.capture.index == 1 && shard.hydrophone == 1 &&
            shard.pilot.id == "p075"
        EXPECTED_ANCHOR_BASELINE_SHA256
    else
        throw(IntegrityError("Red4/h3 baseline requested for another path"))
    end
    sha_file(path) == expected_sha256 ||
        throw(IntegrityError("historical input baseline changed: $(shard.id)"))
    rows = [row for row in read_csv(path) if row["receiver"] == "standard"]
    length(rows) == 752 || throw(IntegrityError(
        "$(shard.id) must have 752 Standard identity rows, found $(length(rows))"))
    references = Dict{Tuple{Float64,Int},Dict{String,String}}()
    for row in rows
        key = (parse(Float64, row["snr_db"]), parse(Int, row["frame"]))
        haskey(references, key) && throw(IntegrityError("duplicate baseline identity row $key"))
        parse(Int, row["capture"]) == shard.capture.index ||
            throw(IntegrityError("baseline capture identity changed"))
        parse(Int, row["hydrophone"]) == shard.hydrophone ||
            throw(IntegrityError("baseline hydrophone identity changed"))
        parse(Int, row["payload_bits"]) == shard.pilot.payload_bits ||
            throw(IntegrityError("baseline payload denominator changed"))
        references[key] = row
    end
    expected = Set((snr, frame) for snr in plan.snrs for frame in plan.frames)
    Set(keys(references)) == expected || throw(IntegrityError(
        "baseline identity rows do not cover the complete shard"))
    (; path, sha256=sha_file(path), references)
end

function git_untracked_including_ignored(root::AbstractString)
    ordinary = split(git(root, "ls-files", "--others", "--exclude-standard"), '\n';
        keepempty=false)
    ignored = split(git(root, "ls-files", "--others", "--ignored", "--exclude-standard"),
        '\n'; keepempty=false)
    sort!(unique(vcat(ordinary, ignored)))
end

function verify_git_checkout(path, expected_head; label, allow_untracked=true)
    isdir(joinpath(path, ".git")) || isfile(joinpath(path, ".git")) ||
        throw(IntegrityError("$label is not a Git checkout: $path"))
    git(path, "rev-parse", "HEAD") == expected_head ||
        throw(IntegrityError("$label is not at $expected_head"))
    tracked = git(path, "status", "--porcelain", "--untracked-files=no")
    isempty(tracked) || throw(IntegrityError("$label has tracked changes"))
    allow_untracked || isempty(git_untracked_including_ignored(path)) ||
        throw(IntegrityError("$label has untracked or ignored files"))
    true
end

function verify_execution_checkout()
    status = git(ROOT, "status", "--porcelain", "--untracked-files=normal")
    isempty(status) || throw(IntegrityError(
        "CAJODE_simulations execution checkout has uncommitted source changes"))
    git(ROOT, "rev-parse", "HEAD")
end

function verify_registered_platform()
    Sys.islinux() && Sys.MACHINE == "x86_64-linux-gnu" && Sys.ARCH == :x86_64 ||
        throw(IntegrityError(
            "Red4/h3 requires x86_64-linux-gnu, found $(Sys.MACHINE) ($(Sys.ARCH))"))
    true
end

function verify_static_provenance(; verify_captures=false,
                                  verify_cajode_predecessors=false)
    verify_captures && !ROUTE3_LOCK_HELD[] && throw(IntegrityError(
        "Red capture verification requires the global Route-3 lock"))
    raw = manifest()
    plan = campaign(raw)
    verify_registered_platform()
    VERSION == EXPECTED_JULIA || throw(IntegrityError("Julia $EXPECTED_JULIA required"))
    Base.JLOptions().startupfile == 2 || throw(IntegrityError("--startup-file=no required"))
    Threads.nthreads() == 1 || throw(IntegrityError("one Julia thread required"))
    BLAS.set_num_threads(1); FFTW.set_num_threads(1)
    verify_cajode_predecessors && verify_h2_completed_before_red4_h3()
    red4_h3_attempt_001 = verify_red4_h3_attempt_001()
    canonical_red4_h3 = verify_common_red4_h3_provenance(plan)
    linux_red4_h3_canaries = verify_linux_red4_h3_canary_sources(plan)
    source_commit = verify_execution_checkout()
    for pilot in plan.pilot_catalog
        isfile(pilot.path) && sha_file(pilot.path) == pilot.sha256 ||
            throw(IntegrityError("configuration changed: $(pilot.id)"))
    end
    cajode = joinpath(ROOT, "vendor", "CAJODE")
    verify_git_checkout(cajode, raw["upstream"]["cajode_commit"];
        label="CAJODE submodule", allow_untracked=false)
    sha_file(joinpath(cajode, "src", "CAJODE.jl")) ==
        raw["upstream"]["cajode_facade_sha256"] ||
        throw(IntegrityError("CAJODE facade changed"))
    sha_file(joinpath(cajode, "src", "current_routemap",
        "joint_cbz_temporal_speed_s1.jl")) == raw["upstream"]["cajode_core_sha256"] ||
        throw(IntegrityError("CAJODE numerical core changed"))
    jade_root = realpath(dirname(dirname(pathof(JadeJcade))))
    verify_git_checkout(jade_root, raw["upstream"]["jadejcade_commit"];
        label="JadeJcade runtime")
    verify_git_checkout(runtime_root(), raw["upstream"]["sonique_runtime_commit"];
        label="Sonique runtime")
    verify_git_checkout(baseline_root(), raw["upstream"]["sonique_baseline_commit"];
        label="Sonique baseline")
    archive_stage = dirname(source_root())
    basename(source_root()) == "source" || throw(IntegrityError(
        "CAJODE_SIM_SOURCE_ROOT must name the frozen timing-48/source directory"))
    source_manifest = joinpath(archive_stage, "manifest.toml")
    isfile(source_manifest) || throw(IntegrityError("SPEED-S1-002 manifest is missing"))
    archived = TOML.parsefile(source_manifest)
    archived["source_archive_sha256"] == EXPECTED_SOURCE_ARCHIVE_SHA256 ||
        throw(IntegrityError("SPEED-S1-002 source archive identity changed"))
    archived["source_archive_file_count"] == 167 || throw(IntegrityError(
        "SPEED-S1-002 source archive count changed"))
    verified_archive = verify_source_archive(archive_stage,
        EXPECTED_SOURCE_ARCHIVE_SHA256; expected_file_count=167)
    reconstruction = joinpath(source_root(), "EVAL-001", "experiments",
        "current_routemap", "run_joint_cbz_temporal_receiver_eval_001.jl")
    isfile(reconstruction) && sha_file(reconstruction) ==
        EXPECTED_RECONSTRUCTION_RUNNER_SHA256 ||
        throw(IntegrityError("frozen reconstruction runner changed"))
    archived["sources"]["EVAL-001/experiments/current_routemap/run_joint_cbz_temporal_receiver_eval_001.jl"] ==
        EXPECTED_RECONSTRUCTION_RUNNER_SHA256 ||
        throw(IntegrityError("source manifest names another reconstruction runner"))
    sha_file(joinpath(ROOT, "Project.toml")) ==
        raw["upstream"]["environment_project_sha256"] ||
        throw(IntegrityError("committed Project.toml changed"))
    sha_file(joinpath(ROOT, "Manifest.toml")) ==
        raw["upstream"]["environment_manifest_sha256"] ||
        throw(IntegrityError("committed Manifest.toml changed"))
    if verify_captures
        for capture in plan.captures
            isfile(capture.path) || throw(IntegrityError("capture is missing: $(capture.path)"))
            filesize(capture.path) == capture.bytes ||
                throw(IntegrityError("capture size changed: $(capture.name)"))
            sha_file(capture.path) == capture.sha256 ||
                throw(IntegrityError("capture digest changed: $(capture.name)"))
        end
    end
    (; raw, plan, source_commit, jade_root, reconstruction, verified_archive,
       red4_h3_attempt_001,
       canonical_red4_h3, linux_red4_h3_canaries,
       captures_verified=verify_captures)
end

function load_backend()
    BACKEND_LOADED[] && return BACKEND_MODULES[]
    # Backend construction depends only on common source/input provenance.
    # CAJODE attempt receipts are authenticated explicitly by CAJODE stage
    # entrypoints and never selected through mutable backend-cache state.
    provenance = verify_static_provenance(; verify_cajode_predecessors=false)
    Base.include(Backend, provenance.reconstruction)
    # Match the frozen SPEED-S1 runner: inject EVAL's exact receiver module
    # before including the byte-identical vendored speed core.  Including the
    # facade here would create a duplicate RX/JT/JC type stack.
    Core.eval(Backend, :(const RX = TEMPORALRXEVAL001Runner.RX))
    Base.include(Backend, joinpath(ROOT, "vendor", "CAJODE", "src",
        "current_routemap", "joint_cbz_temporal_speed_s1.jl"))
    factory = Core.eval(Backend, :(()->begin
        evaluation = TEMPORALRXEVAL001Runner
        cached = JointCBZTemporalSpeedS1
        (; R=evaluation.R, EVAL=evaluation, C=cached,
           shared=(cached.RX === evaluation.RX && cached.JT === evaluation.JT &&
                   cached.JC === evaluation.JC))
    end))
    loaded = Base.invokelatest(factory)
    loaded.shared ||
        throw(IntegrityError("CAJODE did not reuse the frozen EVAL module stack"))
    BACKEND_MODULES[] = (R=loaded.R, EVAL=loaded.EVAL, C=loaded.C)
    BACKEND_LOADED[] = true
    BACKEND_MODULES[]
end

function canonical_toml(value)
    io = IOBuffer()
    TOML.print(io, value; sorted=true)
    String(take!(io))
end

linux_canaries_registered() = LINUX_RED4_H3_CANARIES_REGISTERED &&
    Set(keys(LINUX_RED4_H3_CANARIES)) == Set(("p025", "p05", "p075", "p12", "p15"))

function require_linux_canaries_registered()
    linux_canaries_registered() || throw(IntegrityError(
        "the registered Linux Red4/h3 canary set is incomplete"))
    true
end

linux_canary_records() = (require_linux_canaries_registered(); Dict(id => Dict(
    "payload_sha256" => row.payload,
    "transmitted_sha256" => row.transmitted,
    "replayed_sha256" => row.replayed,
    "noise_sha256" => row.noise,
    "received_sha256" => row.received,
    "corrected_sha256" => row.corrected,
    "snapshot" => row.snapshot,
    "reference_power" => row.reference_power,
    "acquired" => row.acquired,
) for (id, row) in LINUX_RED4_H3_CANARIES))

linux_canary_set_sha256() = sha_text(canonical_toml(Dict(
    "platform" => "x86_64-linux-gnu",
    "julia" => string(EXPECTED_JULIA),
    "canaries" => linux_canary_records(),
)))

pilot_layout_records() = Dict(id => Dict(
    "bit_indices_sha256" => row.bits,
    "message_mask_sha256" => row.message,
    "codeword_mask_sha256" => row.codeword,
    "symbol_bit_indices_sha256" => row.symbols,
) for (id, row) in EXPECTED_PILOT_LAYOUT_SHA256)

pilot_layout_set_sha256() = sha_text(canonical_toml(Dict(
    "encoding" => "historical two_lfm pilot_evidence hashes",
    "pilots" => pilot_layout_records(),
)))

execution_identity() = sha_text(canonical_toml(Dict(
    "attempt_id" => ATTEMPT_ID,
    "approval_id" => APPROVAL_ID,
    "expected_cases" => EXPECTED_CASES,
    "expected_shards" => EXPECTED_SHARDS,
    "expected_attempts_per_cell" => EXPECTED_ATTEMPTS_PER_CELL,
    "scientific_maximum_updates" => SCIENTIFIC_MAX_UPDATES,
    "anchor_maximum_updates" => ANCHOR_MAX_UPDATES,
    "captures" => [4],
    "hydrophones" => [3],
    "historical_red4_h3_platform" => "x86_64-w64-mingw32",
    "linux_canary_platform" => "x86_64-linux-gnu",
    "canonical_red4_h3_commit" => CANONICAL_RED4_H3_COMMIT,
    "canonical_red4_h3_jobs" => Dict(id => Dict(
        "source_commit" => row.source_commit,
        "manifest_sha256" => row.manifest,
        "config_sha256" => row.config,
        "frames_sha256" => row.frames,
        "completion_sha256" => row.completion,
    ) for (id, row) in CANONICAL_RED4_H3_JOB),
    "historical_red4_h3_baseline_sha256" => EXPECTED_RED4_H3_BASELINE_SHA256,
    "linux_red4_h3_canary_jobs" => Dict(id => Dict(
        "manifest_sha256" => row.manifest,
        "frames_sha256" => row.frames,
        "completion_sha256" => row.completion,
    ) for (id, row) in LINUX_RED4_H3_CANARY_JOB),
    "red4_h2_controller_complete_sha256" =>
        EXPECTED_RED4_H2_CONTROLLER_COMPLETE_SHA256,
    "h2_cajode_completion_sha256" => EXPECTED_H2_CAJODE_COMPLETION_SHA256,
    "h2_jade_completion_sha256" => EXPECTED_H2_JADE_COMPLETION_SHA256,
    "superseded_red4_h3_attempt_001_tree_sha256" =>
        EXPECTED_RED4_H3_ATTEMPT_001_TREE_SHA256,
    "linux_canary_set_sha256" => linux_canary_set_sha256(),
    "pilot_layout_set_sha256" => pilot_layout_set_sha256(),
    "source_commit" => git(ROOT, "rev-parse", "HEAD"),
    "runner_sha256" => sha_file(@__FILE__),
    "manifest_sha256" => sha_file(MANIFEST_PATH),
    "protocol_sha256" => sha_file(PROTOCOL_PATH),
    "renderer_sha256" => sha_file(joinpath(ROOT, "scripts", "render_panels.py")),
    "scatter_renderer_sha256" => sha_file(joinpath(ROOT, "scripts", "scatter_panels.py")),
    "julia_tests_sha256" => sha_file(joinpath(ROOT, "test", "runtests.jl")),
    "red4_h3_control_tests_sha256" =>
        sha_file(joinpath(ROOT, "test", "cajode_red4_h3_attempt_002_control.jl")),
    "python_tests_sha256" => sha_file(joinpath(ROOT, "test", "test_plot_pipeline.py")),
    "project_sha256" => sha_file(joinpath(ROOT, "Project.toml")),
    "environment_manifest_sha256" => sha_file(joinpath(ROOT, "Manifest.toml")),
    "cajode_commit" => manifest()["upstream"]["cajode_commit"],
    "cajode_core_sha256" => manifest()["upstream"]["cajode_core_sha256"],
    "source_archive_sha256" => EXPECTED_SOURCE_ARCHIVE_SHA256,
)))

function atomic_toml(path::AbstractString, value; refuse_existing=false)
    mkpath(dirname(path))
    refuse_existing && (ispath(path) || islink(path)) &&
        throw(IntegrityError("refusing to overwrite $path"))
    temporary, io = mktemp(dirname(path); cleanup=false)
    try
        TOML.print(io, value; sorted=true); flush(io); close(io)
        refuse_existing && (ispath(path) || islink(path)) &&
            throw(IntegrityError("another process created $path"))
        mv(temporary, path; force=!refuse_existing)
    catch
        isopen(io) && close(io)
        ispath(temporary) && rm(temporary; force=true)
        rethrow()
    end
    path
end

function ensure_stage_started(path::AbstractString, stage::AbstractString,
                              fields::AbstractDict=Dict{String,Any}())
    identity = execution_identity()
    if isfile(path)
        record = TOML.parsefile(path)
        record["schema_version"] == SCHEMA_VERSION &&
            record["attempt_id"] == ATTEMPT_ID &&
            record["approval_id"] == APPROVAL_ID &&
            record["stage"] == stage &&
            record["status"] == "started" &&
            record["execution_identity_sha256"] == identity ||
            throw(IntegrityError("stage-started receipt is invalid or stale: $path"))
        for (key, value) in fields
            get(record, string(key), nothing) == value || throw(IntegrityError(
                "stage-started receipt differs at $(string(key)): $path"))
        end
        return record
    elseif ispath(path) || islink(path)
        throw(IntegrityError("invalid stage-started target: $path"))
    end
    record = Dict{String,Any}(
        "schema_version" => SCHEMA_VERSION, "attempt_id" => ATTEMPT_ID,
        "approval_id" => APPROVAL_ID,
        "stage" => stage, "status" => "started",
        "execution_identity_sha256" => identity, "started_utc" => utc(),
    )
    merge!(record, Dict{String,Any}(string(key) => value for (key, value) in fields))
    atomic_toml(path, record; refuse_existing=true)
    record
end

function write_stage_failure(path::AbstractString, stage::AbstractString, error,
                             started_path::AbstractString,
                             fields::AbstractDict=Dict{String,Any}())
    isfile(started_path) || throw(IntegrityError(
        "cannot record a stage failure without its started receipt: $started_path"))
    record = Dict{String,Any}(
        "schema_version" => SCHEMA_VERSION, "attempt_id" => ATTEMPT_ID,
        "approval_id" => APPROVAL_ID,
        "stage" => stage, "status" => "terminal_harness_failure",
        "rerun_authorized" => false,
        "stage_started_sha256" => sha_file(started_path),
        "execution_identity_sha256" => execution_identity(),
        "error" => first(sprint(showerror, error, catch_backtrace()), 20_000),
        "finished_utc" => utc(),
    )
    merge!(record, Dict{String,Any}(string(key) => value for (key, value) in fields))
    ispath(path) ? path : atomic_toml(path, record; refuse_existing=true)
end

row_digest(row::AbstractDict) = sha_text(canonical_toml(Dict("row" => row)))

function validate_row_identity(case::CaseSpec, row::AbstractDict;
                               maximum_updates=SCIENTIFIC_MAX_UPDATES)
    actual_columns = Set(string(key) for key in keys(row))
    expected_columns = Set(FRAME_COLUMNS)
    length(row) == length(FRAME_COLUMNS) &&
        all(key -> key isa AbstractString, keys(row)) &&
        actual_columns == expected_columns || throw(IntegrityError(
        "stored row schema differs for $(case.case_id): " *
        "missing=$(sort!(collect(setdiff(expected_columns, actual_columns)))) " *
        "extra=$(sort!(collect(setdiff(actual_columns, expected_columns))))"))
    expected = Dict{String,Any}(
        "attempt_id" => ATTEMPT_ID, "receiver" => "cajode",
        "case_id" => case.case_id, "shard_id" => case.shard.id,
        "pilot_id" => case.shard.pilot.id,
        "pilot_percent" => case.shard.pilot.label_percent,
        "fft_length" => 1024, "snr_db" => case.snr_db,
        "capture" => case.shard.capture.index,
        "hydrophone" => case.shard.hydrophone, "frame" => case.frame,
        "payload_seed" => case.payload_seed, "noise_seed" => case.noise_seed,
        "payload_bits" => case.shard.pilot.payload_bits,
        "known_coordinates" => case.shard.pilot.known_coordinates,
        "pilot_tones" => case.shard.pilot.pilot_tones,
        "coded_bits" => 10200, "code_rate" => 0.25,
        "maximum_updates" => maximum_updates,
        "input_identity_gate" => "linux-canary-v1",
    )
    for (key, value) in expected
        haskey(row, key) && isequal(row[key], value) || throw(IntegrityError(
            "stored row identity differs at $key for $(case.case_id)"))
    end
    for key in ("historical_baseline_transmitted_sha256",
                "historical_baseline_replayed_sha256",
                "historical_baseline_noise_sha256",
                "historical_baseline_received_sha256")
        value = row[key]
        value isa AbstractString && length(value) == 64 && all(isxdigit, value) ||
            throw(IntegrityError("stored historical digest differs at $key for " *
                case.case_id))
    end
    counters = (row["iterations_requested"], row["updates"], row["update_attempts"])
    all(value -> value isa Integer && !(value isa Bool) && value >= 0, counters) ||
        throw(IntegrityError("stored row has invalid update counters for $(case.case_id)"))
    requested, updates, attempts = Int.(counters)
    updates <= attempts || throw(IntegrityError(
        "stored row completed more updates than it attempted for $(case.case_id)"))
    if row["acquisition_succeeded"] === false
        requested == 0 && updates == 0 && attempts == 0 &&
            row["returned_word"] === false && row["scored"] === false ||
            throw(IntegrityError(
                "stored acquisition-failure row has solver work for $(case.case_id)"))
    elseif row["acquisition_succeeded"] === true
        requested == maximum_updates || throw(IntegrityError(
            "stored row requested $requested updates, expected $maximum_updates " *
            "for $(case.case_id)"))
        attempts <= requested || throw(IntegrityError(
            "stored row exceeded its update budget for $(case.case_id)"))
        row["returned_word"] === true && row["scored"] === true ||
            throw(IntegrityError(
                "stored acquired row lacks a scored hard word for $(case.case_id)"))
    else
        throw(IntegrityError(
            "stored row has invalid acquisition state for $(case.case_id)"))
    end
    true
end

function write_case_completion(case::CaseSpec, row::Dict{String,Any}; root=RESULT_ROOT,
                               maximum_updates=SCIENTIFIC_MAX_UPDATES)
    validate_row_identity(case, row; maximum_updates)
    path = case_completion_path(case; root)
    failure = case_failure_path(case; root)
    reject_terminal_failure(failure, path, "case $(case.case_id)")
    started = case_started_path(case; root)
    isfile(started) || throw(IntegrityError("case lacks an immutable started receipt"))
    completion = Dict{String,Any}(
        "schema_version" => SCHEMA_VERSION,
        "attempt_id" => ATTEMPT_ID,
        "approval_id" => APPROVAL_ID,
        "case_id" => case.case_id,
        "shard_id" => case.shard.id,
        "maximum_updates" => maximum_updates,
        "execution_identity_sha256" => execution_identity(),
        "started_receipt_sha256" => sha_file(started),
        "row_sha256" => row_digest(row),
        "row" => row,
    )
    atomic_toml(path, completion; refuse_existing=true)
end

function validate_case_completion(case::CaseSpec; root=RESULT_ROOT,
                                  identity=execution_identity(),
                                  maximum_updates=SCIENTIFIC_MAX_UPDATES)
    path = case_completion_path(case; root)
    failure = case_failure_path(case; root)
    reject_terminal_failure(failure, path, "case $(case.case_id)")
    isfile(path) || throw(IntegrityError("case completion is missing: $(case.case_id)"))
    completion = TOML.parsefile(path)
    completion["schema_version"] == SCHEMA_VERSION &&
        completion["attempt_id"] == ATTEMPT_ID &&
        completion["approval_id"] == APPROVAL_ID &&
        completion["case_id"] == case.case_id &&
        completion["shard_id"] == case.shard.id &&
        completion["maximum_updates"] == maximum_updates ||
        throw(IntegrityError("case completion identity changed: $(case.case_id)"))
    completion["execution_identity_sha256"] == identity ||
        throw(IntegrityError("case execution identity changed: $(case.case_id)"))
    started = case_started_path(case; root)
    isfile(started) && completion["started_receipt_sha256"] == sha_file(started) ||
        throw(IntegrityError("case started receipt changed: $(case.case_id)"))
    row = Dict{String,Any}(string(k) => v for (k, v) in completion["row"])
    row_digest(row) == completion["row_sha256"] ||
        throw(IntegrityError("case row digest changed: $(case.case_id)"))
    validate_row_identity(case, row; maximum_updates)
    (; path, completion, row, sha256=sha_file(path))
end

function mark_case_started(case::CaseSpec; root=RESULT_ROOT,
                           maximum_updates=SCIENTIFIC_MAX_UPDATES)
    completion = case_completion_path(case; root)
    started = case_started_path(case; root)
    failure = case_failure_path(case; root)
    reject_terminal_failure(failure, completion, "case $(case.case_id)")
    artifact_exists(completion) &&
        throw(IntegrityError("case is already complete: $(case.case_id)"))
    artifact_exists(started) && throw(IntegrityError(
        "case has a started receipt without a completion; refusing to rerun $(case.case_id)"))
    record = Dict{String,Any}(
        "schema_version" => SCHEMA_VERSION, "attempt_id" => ATTEMPT_ID,
        "approval_id" => APPROVAL_ID,
        "case_id" => case.case_id, "shard_id" => case.shard.id,
        "pilot_id" => case.shard.pilot.id, "snr_db" => case.snr_db,
        "capture" => case.shard.capture.index, "hydrophone" => case.shard.hydrophone,
        "frame" => case.frame, "payload_seed" => case.payload_seed,
        "noise_seed" => case.noise_seed,
        "maximum_updates" => maximum_updates,
        "execution_identity_sha256" => execution_identity(),
        "status" => "started_measured_attempt", "started_utc" => utc(),
    )
    atomic_toml(started, record; refuse_existing=true)
end

function write_case_failure(case::CaseSpec, error; root=RESULT_ROOT,
                            maximum_updates=SCIENTIFIC_MAX_UPDATES)
    path = case_failure_path(case; root)
    completion = case_completion_path(case; root)
    artifact_exists(completion) && throw(IntegrityError(
        "refusing to create a case failure beside completion: $(case.case_id)"))
    record = Dict{String,Any}(
        "schema_version" => SCHEMA_VERSION, "attempt_id" => ATTEMPT_ID,
        "approval_id" => APPROVAL_ID,
        "case_id" => case.case_id, "shard_id" => case.shard.id,
        "maximum_updates" => maximum_updates,
        "status" => "terminal_harness_failure", "rerun_authorized" => false,
        "started_receipt_sha256" => sha_file(case_started_path(case; root)),
        "execution_identity_sha256" => execution_identity(),
        "error" => first(sprint(showerror, error, catch_backtrace()), 20_000),
        "finished_utc" => utc(),
    )
    ispath(path) ? path : atomic_toml(path, record; refuse_existing=true)
end

function assert_reference(case::CaseSpec, reference, observed)
    expected_int(key, value) = parse(Int, reference[key]) == value ||
        throw(IntegrityError("$(case.case_id): baseline $key changed"))
    expected_text(key, value) = reference[key] == value ||
        throw(IntegrityError("$(case.case_id): $key does not reproduce baseline"))
    expected_int("payload_seed", case.payload_seed)
    expected_int("noise_seed", case.noise_seed)
    expected_int("payload_bits", case.shard.pilot.payload_bits)
    expected_int("snapshot", observed.snapshot)
    expected_text("payload_sha256", observed.hashes.payload)
    for key in ("transmitted_sha256", "replayed_sha256", "noise_sha256",
                "received_sha256")
        value = reference[key]
        length(value) == 64 && all(isxdigit, value) || throw(IntegrityError(
            "$(case.case_id): historical baseline $key is not a SHA-256 digest"))
    end
    # The historical Standard rows were produced by Julia 1.12.6 on Windows.
    # Payload, seeds, snapshot, capture, LDPC, and configuration semantics are
    # exact cross-platform gates. Floating waveform bytes are audit fields;
    # Linux waveform identity is gated by LINUX_RED4_H3_CANARIES.
    lowercase(reference["acquired"]) == "true"
end

historical_hashes(reference) = (;
    transmitted=reference["transmitted_sha256"],
    replayed=reference["replayed_sha256"],
    noise=reference["noise_sha256"],
    received=reference["received_sha256"],
)

mutable struct ShardContext
    shard::ShardSpec
    reference_sha256::String
    references::Dict{Tuple{Float64,Int},Dict{String,String}}
    paper::Any
    support::Any
    lfm::Any
    settings::Any
    jade::Any
    candidate::Any
    code::Any
    graph::Any
    layouts::Any
    geometry::Any
    pilot_guard::Any
    capture_entry::Any
    capture::Any
    schedule::Any
    physical::Dict{Int,Any}
end

function load_paper_support_latest()
    backend = load_backend(); R = backend.R
    # The archived EVAL runner defines this loader at run time.  Attempt 001
    # called it directly and stopped on Julia's world-age guard before any Red
    # packet was reconstructed.  Resolve and invoke it in the latest world;
    # the receiver, case construction, and scientific protocol are unchanged.
    paper_loader = Base.invokelatest(getproperty, R, :load_paper_support)
    Base.invokelatest(paper_loader, runtime_root())
end

function make_shard_context(shard::ShardSpec, plan=campaign())
    refs = baseline_references(shard, plan)
    paper = load_paper_support_latest()
    Base.invokelatest(make_shard_context_loaded, shard, refs, paper)
end

function direct_pilot_layout_hashes(core, receiver, code, layouts)
    positions = Int.(core._message_pilot_positions(receiver, code.k))
    known = Int[code.invperm[code.n - code.k + position] for position in positions]
    message_mask = falses(code.k); message_mask[positions] .= true
    codeword_mask = falses(code.n); codeword_mask[known] .= true
    bit_indices = reduce(vcat, [Int.(vec(layout.bit_indices)) for layout in layouts])
    symbol_hashes = [sha_text(join(Int.(vec(layout.bit_indices)), ","))
        for layout in layouts]
    (; bit_indices_sha256=sha_text(join(bit_indices, ",")),
       message_mask_sha256=bytes2hex(sha256(UInt8.(message_mask))),
       codeword_mask_sha256=bytes2hex(sha256(UInt8.(codeword_mask))),
       symbol_bit_indices_sha256=symbol_hashes)
end

function verify_pilot_layout(pilot_id::AbstractString, evidence)
    expected = EXPECTED_PILOT_LAYOUT_SHA256[pilot_id]
    symbols = String.(evidence.symbol_bit_indices_sha256)
    evidence.bit_indices_sha256 == expected.bits &&
        evidence.message_mask_sha256 == expected.message &&
        evidence.codeword_mask_sha256 == expected.codeword &&
        symbols == expected.symbols || throw(IntegrityError(
            "$pilot_id: exact pilot layout hashes changed"))
    (; bit_indices_sha256=expected.bits,
       message_mask_sha256=expected.message,
       codeword_mask_sha256=expected.codeword,
       symbol_bit_indices_sha256=copy(expected.symbols))
end

function make_shard_context_loaded(shard, refs, paper)
    ROUTE3_LOCK_HELD[] || throw(IntegrityError(
        "Red capture loading requires the global Route-3 lock"))
    verify_registered_platform()
    backend = load_backend(); R = backend.R
    support, lfm = paper.support, paper.lfm
    settings = support.read_configuration(shard.pilot.path)
    R.check_geometry(settings)
    settings.seed == 4 && settings.frames == 47 &&
        settings.nbits == shard.pilot.payload_bits ||
        throw(IntegrityError("$(shard.pilot.id): configuration semantics changed"))
    receivers = R.build_receivers_for_case(settings)
    jade, candidate, code = receivers.jade, receivers.candidate, receivers.code
    graph = R.paper_graph_evidence(code)
    graph.parity_sha256 == EXPECTED_GRAPH_SHA256 ||
        throw(IntegrityError("LDPC graph changed"))
    code.k == 2550 && code.n == 10200 && code.seed == 169_616_412 &&
        code.method == "frame_sparse" && code.npc == 14 ||
        throw(IntegrityError("LDPC identity changed"))
    capture_entry = R.selected_capture(capture_root(), shard.capture.index, support)
    capture_entry.path == shard.capture.path &&
        capture_entry.sha256 == shard.capture.sha256 &&
        capture_entry.bytes == shard.capture.bytes ||
        throw(IntegrityError("capture identity changed: $(shard.capture.name)"))
    layouts = R.CORE._frame_layouts(candidate, settings.fs)
    verify_pilot_layout(shard.pilot.id,
        direct_pilot_layout_hashes(R.CORE, candidate, code, layouts))
    length(layouts) == 5 || throw(IntegrityError("OFDM-symbol count changed"))
    sum(length(layout.pilot_idx) for layout in layouts) == shard.pilot.pilot_tones ||
        throw(IntegrityError("pilot-tone count changed"))
    lfm_config = settings.config["lfm"]
    geometry = lfm.Geometry(fs=settings.fs,
        chirp_samples=Int(lfm_config["chirp_samples"]),
        guard_samples=Int(lfm_config["guard_samples"]),
        bandwidth=Float64(lfm_config["bandwidth_fraction"]))
    pilot_guard = R.acquisition_guard(jade, settings, lfm)
    data = support.capture_data(capture_entry.path)
    capture = support.capture_from_dict(data; receiver=shard.hydrophone,
        name=shard.capture.name)
    probe_payload = falses(settings.nbits)
    probe = lfm.wrap(JadeJcade.modulate(jade, probe_payload, settings.fc, settings.fs),
        geometry)
    channel_samples = length(support.channel_input(probe, capture.fs, settings.fs))
    schedule = support.snapshots(capture, channel_samples, settings.frames)
    if shard.capture.index == 4 && shard.hydrophone == 3
        for frame in 1:settings.frames
            historical = unique(parse(Int, row["snapshot"])
                for ((_, row_frame), row) in refs.references if row_frame == frame)
            length(historical) == 1 && only(historical) == schedule.starts[frame] ||
                throw(IntegrityError("$(shard.pilot.id): frame-$frame snapshot schedule " *
                    "does not reproduce the complete historical Red4/h3 baseline"))
        end
    end
    ShardContext(shard, refs.sha256, refs.references, paper, support, lfm, settings,
        jade, candidate, code, graph, layouts, geometry, pilot_guard, capture_entry,
        capture, schedule, Dict{Int,Any}())
end

function physical_frame!(context::ShardContext, case::CaseSpec)
    ROUTE3_LOCK_HELD[] || throw(IntegrityError(
        "Red waveform reconstruction requires the global Route-3 lock"))
    verify_registered_platform()
    get!(context.physical, case.frame) do
        payload = rand(MersenneTwister(case.payload_seed), Bool, context.settings.nbits)
        transmitted = context.lfm.wrap(JadeJcade.modulate(context.jade, payload,
            context.settings.fc, context.settings.fs), context.geometry)
        channel_input = context.support.channel_input(transmitted, context.capture.fs,
            context.settings.fs)
        guarded = context.support.apply_capture(context.capture, channel_input;
            snapshot=context.schedule.starts[case.frame])
        replayed = context.support.modem_output(guarded, context.capture.fs,
            context.settings.fs)
        normalized_noise = randn(MersenneTwister(case.noise_seed), ComplexF64,
            length(replayed))
        (; payload, transmitted, replayed, normalized_noise,
           snapshot=context.schedule.starts[case.frame],
           reference_power=mean(abs2, replayed),
           payload_sha256=context.support.sha_payload(payload),
           transmitted_sha256=context.support.sha_signal(transmitted),
           replayed_sha256=context.support.sha_signal(replayed))
    end
end

function reconstruct_case(context::ShardContext, case::CaseSpec)
    backend = load_backend(); R = backend.R
    physical = physical_frame!(context, case)
    noise_power = physical.reference_power / 10.0^(case.snr_db / 10.0)
    noise = sqrt(noise_power) .* physical.normalized_noise
    received = physical.replayed + noise
    acquired = context.lfm.acquire(received, context.geometry;
        fc=context.settings.fc, context.pilot_guard)
    hashes = (;
        payload=physical.payload_sha256,
        transmitted=physical.transmitted_sha256,
        replayed=physical.replayed_sha256,
        noise=context.support.sha_signal(noise),
        received=context.support.sha_signal(received),
        corrected="",
    )
    reference = context.references[(case.snr_db, case.frame)]
    common = (; acquisition_succeeded=acquired.diagnostics.acquired, context, case,
        payload=physical.payload, transmitted=physical.transmitted,
        replayed=physical.replayed, noise, received, acquired,
        snapshot=physical.snapshot, reference_power=physical.reference_power,
        noise_power, hashes, historical_hashes=historical_hashes(reference))
    if !acquired.diagnostics.acquired
        baseline_acquired = assert_reference(case, reference, common)
        return merge(common, (; baseline_acquisition_succeeded=baseline_acquired))
    end
    corrected = acquired.waveform
    audit = R.CORE._SolverDecoderAudit(strategy=:r3_cajode_p0_slides_construction)
    context.candidate.decoder_audit === nothing ||
        throw(IntegrityError("candidate decoder audit already active"))
    context.candidate.decoder_audit = audit
    observations = acquisition = problem = nothing
    selected_index = 0
    try
        observations = R.CORE._frame_observations(context.candidate, corrected,
            length(context.layouts))
        acquisition = R.CORE._joint_cz_acquisition_candidates(context.candidate,
            context.layouts, observations)
        selected_index = argmin([(item.pilot_score, abs(item.cfo), item.cfo)
                                 for item in acquisition])
        selected = acquisition[selected_index]
        problem = R.CORE._joint_cz_materialize_candidate(context.candidate,
            context.code, context.layouts, observations, R.CORE._joint_cz_problem,
            selected)
    finally
        context.candidate.decoder_audit = nothing
    end
    forbidden = R.audit_zero(audit)
    forbidden.zero || throw(IntegrityError("case construction invoked a decoder"))
    count(problem.fixed) == case.shard.pilot.known_coordinates ||
        throw(IntegrityError("known-coordinate count changed"))
    completed_hashes = merge(hashes, (; corrected=context.support.sha_signal(corrected)))
    completed = merge(common, (; corrected, observations, acquisition, selected_index,
        problem, hashes=completed_hashes, construction_forbidden_call_audit=forbidden))
    baseline_acquired = assert_reference(case, reference, completed)
    merge(completed, (; baseline_acquisition_succeeded=baseline_acquired))
end

function initial_bits(R, problem)
    Float64.(R.candidate_initialization(problem; materialize_state=false).b)
end

function registered_config(backend, problem, noise_power)
    registered = backend.EVAL.T.registered_prior(problem, noise_power)
    backend.C.JT.active_prior(registered.prior) ||
        throw(IntegrityError("registered temporal prior is inactive"))
    all(isfinite, registered.prior.gain) &&
        all(value -> isfinite(value) && value > 0, registered.prior.precision) ||
        throw(IntegrityError("registered temporal prior is invalid"))
    registered
end

function validate_cache(counters, channel_blocks::Integer)
    expected = channel_blocks > 0 ? 1 : 0
    counters.pattern_builds == expected && counters.symbolic_analyses == expected &&
        counters.symbolic_analysis_attempts == expected &&
        counters.symbolic_analysis_successes == expected &&
        counters.numeric_factorizations == channel_blocks &&
        counters.numeric_factorization_attempts == channel_blocks &&
        counters.numeric_factorization_successes == channel_blocks &&
        counters.linear_solves == channel_blocks &&
        counters.linear_solve_attempts == channel_blocks &&
        counters.linear_solve_successes == channel_blocks &&
        counters.numeric_refills == max(channel_blocks - expected, 0) &&
        counters.pattern_mismatches == 0 && counters.pattern_fallbacks == 0 &&
        counters.postbuild_triplet_rebuilds == 0 &&
        counters.postbuild_sparse_rebuilds == 0 && counters.postbuild_findnz_calls == 0 &&
        counters.pattern_intact && !counters.poisoned
end

function validate_numerical_failure(result, channel_blocks::Integer)
    counters = result.cache_counters
    result.numerical_status === :failed && !result.accepted &&
        result.numerical_reason in SCORABLE_NUMERICAL_FAILURES &&
        result.trace.exception === nothing &&
        result.numerical_failure_update !== nothing &&
        result.trace.termination_reason === :numerical_failure &&
        counters.pattern_builds in 0:1 && counters.symbolic_analyses in 0:1 &&
        counters.symbolic_analysis_attempts >= counters.symbolic_analysis_successes >= 0 &&
        counters.numeric_factorization_attempts >= counters.numeric_factorization_successes >= 0 &&
        counters.linear_solve_attempts >= counters.linear_solve_successes >= 0 &&
        counters.numeric_factorization_successes == channel_blocks &&
        counters.linear_solve_successes == channel_blocks &&
        counters.pattern_mismatches == 0 && counters.pattern_fallbacks == 0 &&
        counters.postbuild_triplet_rebuilds == 0 &&
        counters.postbuild_sparse_rebuilds == 0 && counters.postbuild_findnz_calls == 0
end

function terminal_integrity_error(result, audit_zero::Bool, cache_ok::Bool)
    exception_text = something(result.trace.exception, "not_available")
    !audit_zero ? "CAJODE invoked a forbidden decoder" :
    result.trace.exception !== nothing ?
        "CAJODE trace recorded a terminal exception: $exception_text" :
    !(result.numerical_status in (:passed, :failed)) ?
        "CAJODE returned an unregistered numerical status: $(result.numerical_status)" :
    result.numerical_status === :passed && !cache_ok ?
        "CAJODE success cache invariants failed" :
    result.numerical_status === :failed && !cache_ok ?
        "CAJODE returned an unregistered failure: reason=$(result.numerical_reason)" : nothing
end

function solve_cajode(reconstructed; iterations=SCIENTIFIC_MAX_UPDATES)
    backend = load_backend(); R, C = backend.R, backend.C
    problem = reconstructed.problem
    plan = C.JC.prepare(problem)
    registered = registered_config(backend, problem, reconstructed.noise_power)
    bits = initial_bits(R, problem)
    audit = R.CORE._SolverDecoderAudit(strategy=:r3_cajode_p0_slides)
    modem = reconstructed.context.candidate
    modem.decoder_audit === nothing || throw(IntegrityError("decoder audit already active"))
    modem.decoder_audit = audit
    timed = try
        @timed C.solve(problem, problem.C0, bits; plan, config=registered.config,
            iterations, channel_kkt_tolerance=TOLERANCE,
            nonincrease_tolerance=TOLERANCE,
            accept_word=word -> R.acceptance_predicate(modem,
                reconstructed.context.code, word,
                reconstructed.case.shard.pilot.payload_bits),
            early_stop_on_accepted=true, audit_systems=false)
    finally
        modem.decoder_audit = nothing
    end
    forbidden = R.audit_zero(audit)
    result = timed.value
    channel_blocks = count(update -> get(update, :channel_ran, false),
        result.trace.updates)
    valid_cache = result.numerical_status === :passed ?
        validate_cache(result.cache_counters, channel_blocks) :
        validate_numerical_failure(result, channel_blocks)
    terminal = terminal_integrity_error(result, forbidden.zero, valid_cache)
    terminal === nothing || throw(IntegrityError(terminal))
    (; result, seconds=timed.time, bytes=timed.bytes,
       gctime=timed.gctime, audit=forbidden, registered, cache_valid=valid_cache)
end

word_sha256(R, word) = R.word_sha256(word)

function acquisition_failure_row(reconstructed, reference_sha256,
                                 maximum_updates::Integer)
    case = reconstructed.case; shard = case.shard
    Dict{String,Any}(
        "attempt_id" => ATTEMPT_ID, "receiver" => "cajode",
        "case_id" => case.case_id, "shard_id" => shard.id,
        "pilot_id" => shard.pilot.id, "pilot_percent" => shard.pilot.label_percent,
        "fft_length" => 1024, "snr_db" => case.snr_db,
        "capture" => shard.capture.index, "hydrophone" => shard.hydrophone,
        "frame" => case.frame, "snapshot" => reconstructed.snapshot,
        "payload_seed" => case.payload_seed, "noise_seed" => case.noise_seed,
        "payload_bits" => shard.pilot.payload_bits,
        "known_coordinates" => shard.pilot.known_coordinates,
        "pilot_tones" => shard.pilot.pilot_tones, "coded_bits" => 10200,
        "code_rate" => 0.25, "baseline_manifest_sha256" => reference_sha256,
        "capture_sha256" => shard.capture.sha256,
        "payload_sha256" => reconstructed.hashes.payload,
        "transmitted_sha256" => reconstructed.hashes.transmitted,
        "replayed_sha256" => reconstructed.hashes.replayed,
        "noise_sha256" => reconstructed.hashes.noise,
        "received_sha256" => reconstructed.hashes.received,
        "corrected_sha256" => "",
        "baseline_acquisition_succeeded" => reconstructed.baseline_acquisition_succeeded,
        "historical_baseline_transmitted_sha256" =>
            reconstructed.historical_hashes.transmitted,
        "historical_baseline_replayed_sha256" =>
            reconstructed.historical_hashes.replayed,
        "historical_baseline_noise_sha256" => reconstructed.historical_hashes.noise,
        "historical_baseline_received_sha256" =>
            reconstructed.historical_hashes.received,
        "input_identity_gate" => "linux-canary-v1",
        "acquisition_succeeded" => false,
        "returned_word" => false, "scored" => false, "payload_errors" => "",
        "ber" => "", "payload_exact" => false, "coded_errors" => "",
        "codeword_exact" => "", "crc_valid" => "", "syndrome" => "",
        "syndrome_valid" => "", "known_bits_valid" => "",
        "strict_packet_success" => false, "receiver_accepted" => false,
        "maximum_updates" => maximum_updates,
        "iterations_requested" => 0, "updates" => 0, "update_attempts" => 0,
        "numerical_status" => "not_run", "numerical_reason" => "not_run",
        "termination_reason" => "cajode_acquisition_failure",
        "failure_class" => "cajode_acquisition_failure", "decoder_calls" => 0,
        "decoder_feedback_to_channel" => false, "elapsed_seconds" => "",
        "allocated_bytes" => "", "truth_word_sha256" => "",
        "returned_word_sha256" => "", "prior_active" => false,
        "prior_precision_min" => "", "prior_precision_max" => "",
        "cache_valid" => false, "completed_utc" => utc(),
    )
end

function scored_row(reconstructed, solve, reference_sha256,
                    maximum_updates::Integer)
    backend = load_backend(); R = backend.R
    case = reconstructed.case; shard = case.shard; result = solve.result
    # Truth is formed only after the CAJODE solve has returned.
    truth = R.full_codeword(reconstructed.context.candidate,
        reconstructed.context.code, reconstructed.payload).word
    decoded = R.payload_and_framed(reconstructed.context.candidate,
        reconstructed.context.code, result.word, shard.pilot.payload_bits)
    truth_decoded = R.payload_and_framed(reconstructed.context.candidate,
        reconstructed.context.code, truth, shard.pilot.payload_bits)
    payload_errors = count(decoded.payload .!= truth_decoded.payload)
    coded_errors = count(result.word .!= truth)
    crc = R.acceptance_predicate(reconstructed.context.candidate,
        reconstructed.context.code, result.word, shard.pilot.payload_bits)
    fixed = all(result.word[reconstructed.problem.fixed] .==
        reconstructed.problem.fixed_bits[reconstructed.problem.fixed])
    numerical = string(result.numerical_status)
    iterations_requested = result.trace.iterations_requested
    iterations_requested == maximum_updates || throw(IntegrityError(
        "CAJODE trace requested $iterations_requested updates, expected $maximum_updates"))
    0 <= result.trace.iterations_run <= result.trace.update_attempts <=
        iterations_requested || throw(IntegrityError(
            "CAJODE trace exceeded or contradicted its registered update budget"))
    strict = payload_errors == 0 && crc && result.syndrome == 0 && fixed &&
        numerical == "passed"
    failure = strict ? "success" : numerical != "passed" ? "numerical_failure" :
        result.trace.iterations_run >= maximum_updates ?
            "budget_exhausted_or_invalid_word" : "returned_wrong_or_invalid_word"
    precision = solve.registered.prior.precision
    Dict{String,Any}(
        "attempt_id" => ATTEMPT_ID, "receiver" => "cajode",
        "case_id" => case.case_id, "shard_id" => shard.id,
        "pilot_id" => shard.pilot.id, "pilot_percent" => shard.pilot.label_percent,
        "fft_length" => 1024, "snr_db" => case.snr_db,
        "capture" => shard.capture.index, "hydrophone" => shard.hydrophone,
        "frame" => case.frame, "snapshot" => reconstructed.snapshot,
        "payload_seed" => case.payload_seed, "noise_seed" => case.noise_seed,
        "payload_bits" => shard.pilot.payload_bits,
        "known_coordinates" => shard.pilot.known_coordinates,
        "pilot_tones" => shard.pilot.pilot_tones, "coded_bits" => 10200,
        "code_rate" => 0.25, "baseline_manifest_sha256" => reference_sha256,
        "capture_sha256" => shard.capture.sha256,
        "payload_sha256" => reconstructed.hashes.payload,
        "transmitted_sha256" => reconstructed.hashes.transmitted,
        "replayed_sha256" => reconstructed.hashes.replayed,
        "noise_sha256" => reconstructed.hashes.noise,
        "received_sha256" => reconstructed.hashes.received,
        "corrected_sha256" => reconstructed.hashes.corrected,
        "baseline_acquisition_succeeded" => reconstructed.baseline_acquisition_succeeded,
        "historical_baseline_transmitted_sha256" =>
            reconstructed.historical_hashes.transmitted,
        "historical_baseline_replayed_sha256" =>
            reconstructed.historical_hashes.replayed,
        "historical_baseline_noise_sha256" => reconstructed.historical_hashes.noise,
        "historical_baseline_received_sha256" =>
            reconstructed.historical_hashes.received,
        "input_identity_gate" => "linux-canary-v1",
        "acquisition_succeeded" => true, "returned_word" => true,
        "scored" => true, "payload_errors" => payload_errors,
        "ber" => payload_errors / shard.pilot.payload_bits,
        "payload_exact" => payload_errors == 0, "coded_errors" => coded_errors,
        "codeword_exact" => coded_errors == 0, "crc_valid" => crc,
        "syndrome" => result.syndrome, "syndrome_valid" => result.syndrome == 0,
        "known_bits_valid" => fixed, "strict_packet_success" => strict,
        "receiver_accepted" => result.accepted,
        "maximum_updates" => maximum_updates,
        "iterations_requested" => iterations_requested,
        "updates" => result.trace.iterations_run,
        "update_attempts" => result.trace.update_attempts,
        "numerical_status" => numerical,
        "numerical_reason" => string(result.numerical_reason),
        "termination_reason" => string(result.termination_reason),
        "failure_class" => failure, "decoder_calls" => 0,
        "decoder_feedback_to_channel" => false,
        "elapsed_seconds" => solve.seconds, "allocated_bytes" => solve.bytes,
        "truth_word_sha256" => word_sha256(R, truth),
        "returned_word_sha256" => word_sha256(R, result.word),
        "prior_active" => true, "prior_precision_min" => minimum(precision),
        "prior_precision_max" => maximum(precision),
        "cache_valid" => solve.cache_valid, "completed_utc" => utc(),
    )
end

function execute_case(context::ShardContext, case::CaseSpec;
                      iterations=SCIENTIFIC_MAX_UPDATES)
    reconstructed = Base.invokelatest(reconstruct_case, context, case)
    if !reconstructed.acquisition_succeeded
        return (; row=acquisition_failure_row(reconstructed, context.reference_sha256,
                iterations),
            reconstructed, solve=nothing)
    end
    solve = Base.invokelatest(solve_cajode, reconstructed; iterations)
    row = scored_row(reconstructed, solve, context.reference_sha256, iterations)
    (; row, reconstructed, solve)
end

function generated_preflight(; root=RESULT_ROOT)
    require_linux_canaries_registered()
    # The controller and two immutable H2 digests are source-registered here.
    # Refuse any primary-attempt receipt if either predecessor changes, while
    # still leaving preflight itself no-Red.
    require_predecessor_receipts_registered()
    with_named_lock("campaign"; root) do
        with_named_lock("preflight"; root) do
            target = preflight_completion_path(; root)
            failure = preflight_stage_failure_path(; root)
            reject_terminal_failure(failure, target, "generated preflight")
            if isfile(target)
                verify_generated_preflight(target; root)
                return target
            elseif artifact_exists(target)
                throw(IntegrityError("invalid generated-preflight completion target: $target"))
            end

            started = preflight_stage_started_path(; root)
            stage_fields = Dict{String,Any}(
                "scientific_maximum_updates" => SCIENTIFIC_MAX_UPDATES,
                "anchor_maximum_updates" => ANCHOR_MAX_UPDATES,
                "red_capture_data_permitted" => false,
                "predecessor_receipt_authentication_permitted" => false,
            )
            if artifact_exists(started)
                isfile(started) || throw(IntegrityError(
                    "invalid generated-preflight stage-started target: $started"))
                ensure_stage_started(started, "preflight", stage_fields)
                error = IntegrityError(
                    "generated preflight started previously without completion; refusing to rerun")
                write_stage_failure(failure, "preflight", error, started)
                throw(error)
            end
            ensure_stage_started(started, "preflight", stage_fields)

            try
                provenance = verify_static_provenance()
                backend = load_backend(); R = backend.R
                # The archived EVAL module is included at run time, so even property lookup
                # must enter the newest world before calling its dynamically defined loader.
                paper_loader = Base.invokelatest(getproperty, R, :load_paper_support)
                paper = Base.invokelatest(paper_loader, runtime_root())
                records = Dict{String,Any}[]
                preflight_pilots = provenance.plan.pilots
                for pilot in preflight_pilots
                    record = Base.invokelatest(generated_layout_check, pilot, paper)
                    push!(records, record)
                end
                completion = Dict{String,Any}(
                    "schema_version" => SCHEMA_VERSION, "attempt_id" => ATTEMPT_ID,
                    "approval_id" => APPROVAL_ID,
                    "status" => "complete", "gate_passed" => true,
                    "red_capture_data_opened" => false,
                    "predecessor_receipts_authenticated" => false,
                    "superseded_attempt_001_authenticated" => true,
                    "superseded_attempt_001_tree_sha256" =>
                        provenance.red4_h3_attempt_001.tree.sha256,
                    "superseded_attempt_001_completed_cases" =>
                        provenance.red4_h3_attempt_001.completions,
                    "superseded_attempt_001_started_cases" =>
                        provenance.red4_h3_attempt_001.starts,
                    "superseded_attempt_001_orphan_case" =>
                        provenance.red4_h3_attempt_001.orphan,
                    "canonical_red4_h3_evidence_authenticated" => true,
                    "historical_red4_h3_platform" => "x86_64-w64-mingw32",
                    "linux_canary_set_sha256" => linux_canary_set_sha256(),
                    "layouts" => records,
                    "scientific_maximum_updates" => SCIENTIFIC_MAX_UPDATES,
                    "anchor_maximum_updates" => ANCHOR_MAX_UPDATES,
                    "captures" => [capture.index for capture in provenance.plan.captures],
                    "hydrophones" => copy(provenance.plan.hydrophones),
                    "stage_started_sha256" => sha_file(started),
                    "execution_identity_sha256" => execution_identity(),
                    "finished_utc" => utc(),
                )
                atomic_toml(target, completion; refuse_existing=true)
                verify_generated_preflight(target; root)
                target
            catch error
                artifact_exists(target) ||
                    write_stage_failure(failure, "preflight", error, started)
                rethrow()
            end
        end
    end
end

function generated_layout_check(pilot::PilotSpec, paper)
    backend = load_backend(); R, C = backend.R, backend.C
    support = paper.support
    settings = support.read_configuration(pilot.path)
    R.check_geometry(settings)
    settings.seed == 4 && settings.frames == 47 && settings.nbits == pilot.payload_bits ||
        throw(IntegrityError("generated $(pilot.id) configuration semantics changed"))
    receivers = R.build_receivers_for_case(settings)
    layouts = R.CORE._frame_layouts(receivers.candidate, settings.fs)
    layout_hashes = verify_pilot_layout(pilot.id,
        direct_pilot_layout_hashes(
            R.CORE, receivers.candidate, receivers.code, layouts))
    payload = rand(MersenneTwister(9_300 + pilot.payload_bits), Bool, settings.nbits)
    corrected = JadeJcade.modulate(receivers.jade, payload, settings.fc, settings.fs)
    noise_power = mean(abs2, corrected) * 1e-4
    corrected = corrected .+ sqrt(noise_power) .* randn(
        MersenneTwister(19_300 + pilot.payload_bits), ComplexF64, length(corrected))
    audit = R.CORE._SolverDecoderAudit(strategy=:r3_cajode_generated_preflight)
    receivers.candidate.decoder_audit = audit
    problem = nothing
    try
        observations = R.CORE._frame_observations(receivers.candidate, corrected,
            length(layouts))
        acquisition = R.CORE._joint_cz_acquisition_candidates(receivers.candidate,
            layouts, observations)
        selected = acquisition[argmin([(item.pilot_score, abs(item.cfo), item.cfo)
                                       for item in acquisition])]
        problem = R.CORE._joint_cz_materialize_candidate(receivers.candidate,
            receivers.code, layouts, observations, R.CORE._joint_cz_problem, selected)
    finally
        receivers.candidate.decoder_audit = nothing
    end
    R.audit_zero(audit).zero || throw(IntegrityError("generated construction called decoder"))
    count(problem.fixed) == pilot.known_coordinates ||
        throw(IntegrityError("generated $(pilot.id) fixed-coordinate count changed"))
    pilot_tones = sum(length(layout.pilot_idx) for layout in layouts)
    pilot_tones == pilot.pilot_tones ||
        throw(IntegrityError("generated $(pilot.id) pilot-tone count changed"))
    plan = C.JC.prepare(problem)
    registered = registered_config(backend, problem, noise_power)
    bits = initial_bits(R, problem)
    solve_audit = R.CORE._SolverDecoderAudit(strategy=:r3_cajode_generated_short_solve)
    receivers.candidate.decoder_audit = solve_audit
    result = try
        C.solve(problem, problem.C0, bits; plan, config=registered.config,
            iterations=1, channel_kkt_tolerance=TOLERANCE,
            nonincrease_tolerance=TOLERANCE,
            accept_word=word -> false, early_stop_on_accepted=true,
            audit_systems=false)
    finally
        receivers.candidate.decoder_audit = nothing
    end
    solve_forbidden = R.audit_zero(solve_audit)
    solve_forbidden.zero || throw(IntegrityError("generated short solve called decoder"))
    result.trace.update_attempts == 1 ||
        throw(IntegrityError("generated $(pilot.id) short solve did not attempt one update"))
    result.numerical_status === :passed || throw(IntegrityError(
        "generated $(pilot.id) short solve failed numerically: $(result.numerical_reason)"))
    channel_blocks = count(update -> get(update, :channel_ran, false),
        result.trace.updates)
    cache_ok = validate_cache(result.cache_counters, channel_blocks)
    cache_ok || throw(IntegrityError("generated $(pilot.id) cache invariants failed"))
    Dict{String,Any}("pilot_id" => pilot.id, "payload_bits" => pilot.payload_bits,
        "known_coordinates" => count(problem.fixed),
        "pilot_tones" => pilot_tones,
        "bit_indices_sha256" => layout_hashes.bit_indices_sha256,
        "message_mask_sha256" => layout_hashes.message_mask_sha256,
        "codeword_mask_sha256" => layout_hashes.codeword_mask_sha256,
        "symbol_bit_indices_sha256" => layout_hashes.symbol_bit_indices_sha256,
        "update_attempts" => result.trace.update_attempts,
        "numerical_status" => string(result.numerical_status),
        "prior_active" => C.JT.active_prior(registered.prior),
        "prior_valid" => all(isfinite, registered.prior.gain) &&
            all(value -> isfinite(value) && value > 0, registered.prior.precision),
        "cache_valid" => cache_ok, "forbidden_call_audit_zero" => solve_forbidden.zero,
        "shared_rx_identity" => C.RX === backend.EVAL.RX,
        "shared_jt_identity" => C.JT === backend.EVAL.JT,
        "shared_jc_identity" => C.JC === backend.EVAL.JC)
end

function verify_generated_preflight(path=preflight_completion_path();
                                    root=normpath(joinpath(dirname(path), "..")))
    failure = preflight_stage_failure_path(; root)
    reject_terminal_failure(failure, path, "generated preflight")
    isfile(path) || throw(IntegrityError(
        "generated preflight is absent; run " *
        "`scripts/run_cajode_red4_h3_ber_002.jl preflight`"))
    record = TOML.parsefile(path)
    record["schema_version"] == SCHEMA_VERSION &&
        record["attempt_id"] == ATTEMPT_ID && record["approval_id"] == APPROVAL_ID &&
        record["status"] == "complete" &&
        record["gate_passed"] === true &&
        record["red_capture_data_opened"] === false &&
        record["predecessor_receipts_authenticated"] === false &&
        record["superseded_attempt_001_authenticated"] === true &&
        record["superseded_attempt_001_tree_sha256"] ==
            EXPECTED_RED4_H3_ATTEMPT_001_TREE_SHA256 &&
        record["superseded_attempt_001_completed_cases"] ==
            EXPECTED_RED4_H3_ATTEMPT_001_COMPLETED_CASES &&
        record["superseded_attempt_001_started_cases"] ==
            EXPECTED_RED4_H3_ATTEMPT_001_STARTED_CASES &&
        record["superseded_attempt_001_orphan_case"] ==
            EXPECTED_RED4_H3_ATTEMPT_001_ORPHAN_CASE &&
        record["canonical_red4_h3_evidence_authenticated"] === true &&
        record["historical_red4_h3_platform"] == "x86_64-w64-mingw32" &&
        record["linux_canary_set_sha256"] == linux_canary_set_sha256() &&
        record["scientific_maximum_updates"] == SCIENTIFIC_MAX_UPDATES &&
        record["anchor_maximum_updates"] == ANCHOR_MAX_UPDATES &&
        Int.(record["captures"]) == [4] && Int.(record["hydrophones"]) == [3] &&
        record["execution_identity_sha256"] == execution_identity() ||
        throw(IntegrityError("generated preflight is invalid or stale"))
    started = preflight_stage_started_path(; root)
    isfile(started) && record["stage_started_sha256"] == sha_file(started) ||
        throw(IntegrityError("generated preflight stage-started receipt changed"))
    layouts = record["layouts"]
    plan = campaign()
    expected_pilots = plan.pilots
    length(layouts) == length(expected_pilots) ||
        throw(IntegrityError("generated preflight is incomplete"))
    expected = Dict(pilot.id => pilot for pilot in expected_pilots)
    Set(String(row["pilot_id"]) for row in layouts) == Set(keys(expected)) ||
        throw(IntegrityError("generated preflight pilot IDs changed"))
    for row in layouts
        pilot = expected[String(row["pilot_id"])]
        row["payload_bits"] == pilot.payload_bits &&
            row["known_coordinates"] == pilot.known_coordinates &&
            row["pilot_tones"] == pilot.pilot_tones &&
            row["bit_indices_sha256"] == EXPECTED_PILOT_LAYOUT_SHA256[pilot.id].bits &&
            row["message_mask_sha256"] == EXPECTED_PILOT_LAYOUT_SHA256[pilot.id].message &&
            row["codeword_mask_sha256"] == EXPECTED_PILOT_LAYOUT_SHA256[pilot.id].codeword &&
            String.(row["symbol_bit_indices_sha256"]) ==
                EXPECTED_PILOT_LAYOUT_SHA256[pilot.id].symbols &&
            row["update_attempts"] == 1 && row["numerical_status"] == "passed" &&
            row["prior_active"] === true && row["prior_valid"] === true &&
            row["cache_valid"] === true && row["forbidden_call_audit_zero"] === true &&
            row["shared_rx_identity"] === true && row["shared_jt_identity"] === true &&
            row["shared_jc_identity"] === true || throw(IntegrityError(
                "generated preflight gate failed for $(pilot.id)"))
    end
    record
end

function linux_input_canary(shard::ShardSpec, plan=campaign(); verify_registered=true)
    case = only(item for item in cases_for(shard, plan)
        if item.snr_db == 0.0 && item.frame == 1)
    context = make_shard_context(shard, plan)
    physical = Base.invokelatest(physical_frame!, context, case)
    noise = sqrt(physical.reference_power) .* physical.normalized_noise
    received = physical.replayed + noise
    acquired = Base.invokelatest(context.lfm.acquire, received, context.geometry;
        fc=context.settings.fc, pilot_guard=context.pilot_guard)
    hashes = (;
        payload=physical.payload_sha256,
        transmitted=physical.transmitted_sha256,
        replayed=physical.replayed_sha256,
        noise=Base.invokelatest(context.support.sha_signal, noise),
        received=Base.invokelatest(context.support.sha_signal, received),
        corrected=acquired.diagnostics.acquired ?
            Base.invokelatest(context.support.sha_signal, acquired.waveform) : "",
    )
    observed = (; snapshot=physical.snapshot,
        reference_power=physical.reference_power,
        acquisition_succeeded=acquired.diagnostics.acquired, hashes)
    reference = context.references[(case.snr_db, case.frame)]
    historical_acquired = assert_reference(case, reference, observed)
    if verify_registered
        require_linux_canaries_registered()
        expected = LINUX_RED4_H3_CANARIES[shard.pilot.id]
        for key in (:payload, :transmitted, :replayed, :noise, :received, :corrected)
            getproperty(hashes, key) == getproperty(expected, key) || throw(IntegrityError(
                "Linux input canary changed for $(shard.pilot.id) at $key"))
        end
        physical.snapshot == expected.snapshot &&
            isequal(physical.reference_power, expected.reference_power) &&
            acquired.diagnostics.acquired === expected.acquired || throw(IntegrityError(
                "Linux input canary scalar identity changed for $(shard.pilot.id)"))
    end
    Dict{String,Any}(
        "pilot_id" => shard.pilot.id,
        "case_id" => case.case_id,
        "payload_seed" => case.payload_seed,
        "noise_seed" => case.noise_seed,
        "snapshot" => physical.snapshot,
        "reference_power" => physical.reference_power,
        "acquired" => acquired.diagnostics.acquired,
        "payload_sha256" => hashes.payload,
        "transmitted_sha256" => hashes.transmitted,
        "replayed_sha256" => hashes.replayed,
        "noise_sha256" => hashes.noise,
        "received_sha256" => hashes.received,
        "corrected_sha256" => hashes.corrected,
        "historical_baseline_transmitted_sha256" => reference["transmitted_sha256"],
        "historical_baseline_replayed_sha256" => reference["replayed_sha256"],
        "historical_baseline_noise_sha256" => reference["noise_sha256"],
        "historical_baseline_received_sha256" => reference["received_sha256"],
        "historical_baseline_acquired" => historical_acquired,
        "baseline_manifest_sha256" => context.reference_sha256,
    )
end

function recompute_linux_input_canaries(plan=campaign())
    require_linux_canaries_registered()
    verify_common_red4_h3_provenance(plan)
    [Base.invokelatest(linux_input_canary, shard, plan) for shard in plan.shards]
end

"""Refuse successor-runner canary observation.

The five Red4/h3 canaries are pinned from authenticated 2026-10-09 Linux runs.
Only the measured input gate may reconstruct them, after both H2 completions
authenticate and while the common Route-3 lock is held.
"""
function observe_linux_input_canaries()
    throw(IntegrityError(
        "successor-runner canary observation is disabled; use the registered " *
        "registered Linux canaries through run-input-gate"))
end

function verify_linux_input_gate(path=input_gate_completion_path();
                                 root=normpath(joinpath(dirname(path), "..")))
    failure = input_gate_stage_failure_path(; root)
    reject_terminal_failure(failure, path, "Linux Red4/h3 input gate")
    isfile(path) || throw(IntegrityError(
        "Linux Red4/h3 input gate is absent; run " *
        "`scripts/run_cajode_red4_h3_ber_002.jl run-input-gate`"))
    record = TOML.parsefile(path)
    record["schema_version"] == SCHEMA_VERSION &&
        record["attempt_id"] == ATTEMPT_ID && record["approval_id"] == APPROVAL_ID &&
        record["status"] == "complete" && record["gate_passed"] === true &&
        record["red_capture_data_opened"] === true &&
        record["decoder_called"] === false &&
        record["platform"] == "x86_64-linux-gnu" &&
        record["julia"] == string(EXPECTED_JULIA) &&
        record["canary_set_sha256"] == linux_canary_set_sha256() &&
        record["red4_h2_controller_complete_sha256"] ==
            EXPECTED_RED4_H2_CONTROLLER_COMPLETE_SHA256 &&
        record["h2_cajode_completion_sha256"] ==
            EXPECTED_H2_CAJODE_COMPLETION_SHA256 &&
        record["h2_jade_completion_sha256"] ==
            EXPECTED_H2_JADE_COMPLETION_SHA256 &&
        record["execution_identity_sha256"] == execution_identity() ||
        throw(IntegrityError("Linux Red4/h3 input gate is invalid or stale"))
    started = input_gate_stage_started_path(; root)
    isfile(started) && record["stage_started_sha256"] == sha_file(started) ||
        throw(IntegrityError("Linux Red4/h3 input-gate stage-started receipt changed"))
    canaries = record["canaries"]
    ids = [String(item["pilot_id"]) for item in canaries]
    length(canaries) == 5 && length(unique(ids)) == 5 &&
        Set(ids) == Set(keys(LINUX_RED4_H3_CANARIES)) ||
        throw(IntegrityError("Linux Red4/h3 input gate does not cover all five pilots"))
    plan = campaign()
    expected_fields = Set((
        "pilot_id", "case_id", "payload_seed", "noise_seed", "snapshot",
        "reference_power", "acquired", "payload_sha256", "transmitted_sha256",
        "replayed_sha256", "noise_sha256", "received_sha256", "corrected_sha256",
        "historical_baseline_transmitted_sha256",
        "historical_baseline_replayed_sha256",
        "historical_baseline_noise_sha256",
        "historical_baseline_received_sha256", "historical_baseline_acquired",
        "baseline_manifest_sha256",
    ))
    for item in canaries
        Set(String.(keys(item))) == expected_fields || throw(IntegrityError(
            "Linux Red4/h3 input-gate row schema changed for $(item["pilot_id"])"))
        pilot_id = String(item["pilot_id"])
        expected = LINUX_RED4_H3_CANARIES[pilot_id]
        shard = select_shard(pilot_id, "red4", "h3", plan)
        case = only(candidate for candidate in cases_for(shard, plan)
            if candidate.snr_db == 0.0 && candidate.frame == 1)
        references = baseline_references(shard, plan)
        reference = references.references[(0.0, 1)]
        item["case_id"] == case.case_id &&
            item["payload_seed"] == case.payload_seed &&
            item["noise_seed"] == case.noise_seed &&
            item["baseline_manifest_sha256"] == references.sha256 &&
            item["payload_sha256"] == expected.payload &&
            item["transmitted_sha256"] == expected.transmitted &&
            item["replayed_sha256"] == expected.replayed &&
            item["noise_sha256"] == expected.noise &&
            item["received_sha256"] == expected.received &&
            item["corrected_sha256"] == expected.corrected &&
            item["snapshot"] == expected.snapshot &&
            isequal(item["reference_power"], expected.reference_power) &&
            item["acquired"] === expected.acquired &&
            item["historical_baseline_transmitted_sha256"] ==
                reference["transmitted_sha256"] &&
            item["historical_baseline_replayed_sha256"] ==
                reference["replayed_sha256"] &&
            item["historical_baseline_noise_sha256"] == reference["noise_sha256"] &&
            item["historical_baseline_received_sha256"] ==
                reference["received_sha256"] &&
            item["historical_baseline_acquired"] ===
                (lowercase(reference["acquired"]) == "true") ||
            throw(IntegrityError(
                "Linux Red4/h3 input gate changed for $(item["pilot_id"])"))
    end
    record
end

function run_linux_input_gate(; root=RESULT_ROOT)
    require_linux_canaries_registered()
    verify_h2_completed_before_red4_h3()
    verify_generated_preflight(preflight_completion_path(; root); root)
    with_route3_lock() do
        h2 = verify_h2_completed_before_red4_h3()
        verify_static_provenance(; verify_captures=true)
        with_named_lock("campaign"; root) do
            with_named_lock("input-gate"; root) do
            target = input_gate_completion_path(; root)
            failure = input_gate_stage_failure_path(; root)
            reject_terminal_failure(failure, target, "Linux Red4/h3 input gate")
            isfile(target) && return verify_linux_input_gate(target; root)
            artifact_exists(target) && throw(IntegrityError(
                "invalid Linux Red4/h3 input-gate completion target: $target"))
            started = input_gate_stage_started_path(; root)
            fields = Dict{String,Any}(
                "platform" => "x86_64-linux-gnu",
                "canary_set_sha256" => linux_canary_set_sha256(),
                "decoder_permitted" => false,
            )
            ensure_stage_started(started, "input-gate", fields)
            try
                plan = campaign()
                canaries = Base.invokelatest(recompute_linux_input_canaries, plan)
                completion = Dict{String,Any}(
                    "schema_version" => SCHEMA_VERSION,
                    "attempt_id" => ATTEMPT_ID, "approval_id" => APPROVAL_ID,
                    "status" => "complete", "gate_passed" => true,
                    "red_capture_data_opened" => true, "decoder_called" => false,
                    "platform" => "x86_64-linux-gnu",
                    "julia" => string(EXPECTED_JULIA),
                    "canary_set_sha256" => linux_canary_set_sha256(),
                    "red4_h2_controller_complete_sha256" =>
                        h2.controller_sha256,
                    "h2_cajode_completion_sha256" => h2.cajode_sha256,
                    "h2_jade_completion_sha256" => h2.jade_sha256,
                    "canaries" => canaries,
                    "stage_started_sha256" => sha_file(started),
                    "execution_identity_sha256" => execution_identity(),
                    "finished_utc" => utc(),
                )
                atomic_toml(target, completion; refuse_existing=true)
                verify_linux_input_gate(target; root)
            catch error
                artifact_exists(target) || write_stage_failure(
                    failure, "input-gate", error, started)
                rethrow()
            end
        end
    end
    end
end

function anchor_case(plan=campaign())
    capture = CaptureSpec(1, "red_1", 191_566_442,
        "09556b49e453a351f72b5c71435aab0048f68a80ab3b926ca4353dab47e89c45",
        joinpath(capture_root(), "red_1.mat"))
    shard = ShardSpec(plan.anchor_pilot, capture, 1,
        "$(plan.anchor_pilot.id)-red1-h1")
    frame = 2
    payload_seed = 4 + 100_000 * capture.index + frame
    noise_seed = 4 + 10_000_000 + 100_000 * capture.index +
        1_000 * shard.hydrophone + frame
    CaseSpec(shard, 18.0, frame, payload_seed, noise_seed,
        "$(plan.anchor_pilot.id)-snr18-red1-h1-f02")
end

function scientific_anchor_case(plan=campaign())
    matches = [case for case in plan.cases if case.shard.pilot.id == "p075" &&
        case.shard.capture.index == 4 && case.shard.hydrophone == 3 &&
        case.snr_db == 18.0 && case.frame == 2]
    length(matches) == 1 || throw(IntegrityError(
        "registered Red4/h3 scientific anchor case is absent or repeated"))
    only(matches)
end

function anchor_fingerprint(result)
    backend = load_backend(); R = backend.R
    state = result.state
    history_io = IOBuffer()
    for word in result.hard_word_history
        write(history_io, UInt64(length(word))); write(history_io, UInt8.(word))
    end
    Dict{String,Any}(
        "word_sha256" => R.word_sha256(result.word),
        "hard_word_history_sha256" => bytes2hex(sha256(take!(history_io))),
        "updates" => result.trace.iterations_run,
        "update_attempts" => result.trace.update_attempts,
        "accepted" => result.accepted, "syndrome" => result.syndrome,
        "known_bits_valid" => result.known_bits_valid,
        "numerical_status" => string(result.numerical_status),
        "numerical_reason" => string(result.numerical_reason),
        "numerical_failure_update" => something(result.numerical_failure_update, -1),
        "termination_reason" => string(result.termination_reason),
        "acceptance_checks" => result.trace.acceptance_checks,
        "first_valid_iteration" => something(result.trace.first_valid_iteration, -1),
        "first_accepted_iteration" => something(result.trace.first_accepted_iteration, -1),
        "state_steps" => state.steps,
        "parity_total_updates" => state.parity.total_updates,
        "parity_projection_calls" => state.parity.projection_calls,
        "parity_violated_facets" => state.parity.violated_facets,
        "parity_bisection_steps" => state.parity.bisection_steps,
    )
end

function scientific_counters(counters)
    excluded = Set((:audit_assemblies, :system_audits, :system_audits_passed,
                    :solve_claimed))
    names = Tuple(name for name in propertynames(counters) if !(name in excluded))
    NamedTuple{names}(Tuple(getproperty(counters, name) for name in names))
end

function terminal_expected(result)
    state = result.state
    (; decision=anchor_fingerprint(result), word=copy(result.word),
       hard_word_history=copy.(result.hard_word_history), trace=result.trace,
       state=(; C=copy(state.C), b=copy(state.b), x=copy(state.x),
           parity=(; q=copy(state.parity.q), z=copy(state.parity.z),
               dual=copy(state.parity.dual),
               total_updates=state.parity.total_updates,
               projection_calls=state.parity.projection_calls,
               violated_facets=state.parity.violated_facets,
               bisection_steps=state.parity.bisection_steps), steps=state.steps),
       scientific_counters=scientific_counters(result.cache_counters))
end

terminal_expected_latest(result) = Base.invokelatest(terminal_expected, result)

function verify_anchor_record(path=joinpath(RESULT_ROOT, "anchor", "completion.toml");
                              root=normpath(joinpath(dirname(path), "..")))
    failure = anchor_stage_failure_path(; root)
    reject_terminal_failure(failure, path, "anchor")
    isfile(path) || throw(IntegrityError(
        "measured anchor is absent; run " *
        "`scripts/run_cajode_red4_h3_ber_002.jl run-anchor`"))
    record = TOML.parsefile(path)
    case = anchor_case()
    record["schema_version"] == SCHEMA_VERSION &&
        record["attempt_id"] == ATTEMPT_ID && record["approval_id"] == APPROVAL_ID &&
        record["case_id"] == case.case_id &&
        record["status"] == "complete" &&
        record["gate_passed"] === true && record["full_terminal_reproduction"] === true &&
        record["scientific_maximum_updates"] == SCIENTIFIC_MAX_UPDATES &&
        record["anchor_maximum_updates"] == ANCHOR_MAX_UPDATES &&
        record["anchor_updates"] == 51 && record["anchor_update_attempts"] == 51 &&
        record["anchor_first_valid_iteration"] == 51 &&
        record["anchor_first_accepted_iteration"] == 51 &&
        record["scientific_budget_precedes_anchor_acceptance"] === true &&
        Int.(record["captures"]) == [1] && Int.(record["hydrophones"]) == [1] &&
        record["execution_identity_sha256"] == execution_identity() ||
        throw(IntegrityError("anchor record is invalid or stale"))
    decision = record["decision"]
    decision["updates"] == 51 && decision["update_attempts"] == 51 &&
        decision["first_valid_iteration"] == 51 &&
        decision["first_accepted_iteration"] == 51 &&
        decision["accepted"] === true && decision["syndrome"] == 0 &&
        decision["known_bits_valid"] === true &&
        decision["word_sha256"] ==
            "40b04204bf80c95a4bb3b1c58049d082fa948923f96795db2743cf8e24199633" &&
        record["archived_expected_sha256"] == EXPECTED_ANCHOR_SHA256 &&
        record["archived_equivalence_sha256"] == EXPECTED_ANCHOR_EQUIVALENCE_SHA256 &&
        record["input_gate_sha256"] == sha_file(input_gate_completion_path(; root)) ||
        throw(IntegrityError("anchor decision evidence changed"))
    case_root = anchor_case_result_root(; root)
    completion = validate_case_completion(case; root=case_root,
        maximum_updates=ANCHOR_MAX_UPDATES)
    record["case_completion_sha256"] == completion.sha256 ||
        throw(IntegrityError("anchor case completion changed"))
    started = anchor_stage_started_path(; root)
    isfile(started) && record["stage_started_sha256"] == sha_file(started) ||
        throw(IntegrityError("anchor stage-started receipt changed"))
    record
end

function run_anchor()
    verify_generated_preflight(); verify_linux_input_gate()
    with_route3_lock() do
        verify_h2_completed_before_red4_h3()
        verify_static_provenance(; verify_captures=true)
        with_named_lock("campaign") do
            with_named_lock("anchor") do
            target = joinpath(RESULT_ROOT, "anchor", "completion.toml")
            failure = anchor_stage_failure_path()
            reject_terminal_failure(failure, target, "anchor")
            isfile(target) && return verify_anchor_record(target)
            artifact_exists(target) && throw(IntegrityError(
                "invalid anchor-completion target: $target"))
            plan = campaign(); case = anchor_case(plan)
            started = anchor_stage_started_path()
            ensure_stage_started(started, "anchor", Dict("case_id" => case.case_id))
            try
                case_root = anchor_case_result_root()
                ispath(case_started_path(case; root=case_root)) && throw(IntegrityError(
                    "anchor has already started without a terminal gate; refusing to rerun"))
                context = make_shard_context(case.shard, plan)
                mark_case_started(case; root=case_root,
                    maximum_updates=ANCHOR_MAX_UPDATES)
                outcome = Base.invokelatest(execute_case, context, case;
                    iterations=ANCHOR_MAX_UPDATES)
                outcome.solve === nothing && throw(IntegrityError("anchor acquisition failed"))
                expected_path = joinpath(speed_root(), "equivalence-48", "cases",
                    "red1-h1-f02", "candidate-expected.bin")
                equivalence_path = joinpath(speed_root(), "equivalence-48", "cases",
                    "red1-h1-f02", "equivalence.toml")
                sha_file(expected_path) == EXPECTED_ANCHOR_SHA256 ||
                    throw(IntegrityError("archived anchor changed"))
                sha_file(equivalence_path) == EXPECTED_ANCHOR_EQUIVALENCE_SHA256 ||
                    throw(IntegrityError("archived anchor equivalence changed"))
                expected = open(deserialize, expected_path)
                observed_terminal = terminal_expected_latest(outcome.solve.result)
                isequal(observed_terminal, expected) || throw(IntegrityError(
                    "CAJODE anchor full state/trace does not reproduce SPEED-S1-002"))
                observed = observed_terminal.decision
                observed["updates"] == 51 && observed["update_attempts"] == 51 &&
                    observed["first_valid_iteration"] == 51 &&
                    observed["first_accepted_iteration"] == 51 || throw(IntegrityError(
                        "authenticated anchor no longer accepts exactly at update 51"))
                equivalence = TOML.parsefile(equivalence_path)
                observed == equivalence["candidate_decision"] || throw(IntegrityError(
                    "CAJODE anchor decision record differs from SPEED-S1-002"))
                case_path = write_case_completion(case, outcome.row; root=case_root,
                    maximum_updates=ANCHOR_MAX_UPDATES)
                record = Dict{String,Any}(
                    "schema_version" => SCHEMA_VERSION, "attempt_id" => ATTEMPT_ID,
                    "approval_id" => APPROVAL_ID,
                    "status" => "complete", "gate_passed" => true,
                    "full_terminal_reproduction" => true,
                    "scientific_maximum_updates" => SCIENTIFIC_MAX_UPDATES,
                    "anchor_maximum_updates" => ANCHOR_MAX_UPDATES,
                    "anchor_updates" => observed["updates"],
                    "anchor_update_attempts" => observed["update_attempts"],
                    "anchor_first_valid_iteration" =>
                        observed["first_valid_iteration"],
                    "anchor_first_accepted_iteration" =>
                        observed["first_accepted_iteration"],
                    "scientific_budget_precedes_anchor_acceptance" =>
                        SCIENTIFIC_MAX_UPDATES < observed["first_accepted_iteration"],
                    "captures" => [1], "hydrophones" => [1],
                    "case_id" => case.case_id,
                    "case_completion_sha256" => sha_file(case_path),
                    "archived_expected_sha256" => EXPECTED_ANCHOR_SHA256,
                    "archived_equivalence_sha256" => EXPECTED_ANCHOR_EQUIVALENCE_SHA256,
                    "input_gate_sha256" => sha_file(input_gate_completion_path()),
                    "decision" => observed,
                    "stage_started_sha256" => sha_file(started),
                    "execution_identity_sha256" => execution_identity(),
                    "finished_utc" => utc(),
                )
                atomic_toml(target, record; refuse_existing=true)
                record
            catch error
                case_root = anchor_case_result_root()
                if isfile(case_started_path(case; root=case_root)) &&
                        !artifact_exists(case_failure_path(case; root=case_root)) &&
                        !artifact_exists(case_completion_path(case; root=case_root))
                    write_case_failure(case, error; root=case_root,
                        maximum_updates=ANCHOR_MAX_UPDATES)
                end
                artifact_exists(target) || write_stage_failure(
                    failure, "anchor", error, started,
                    Dict("case_id" => case.case_id))
                rethrow()
            end
            end
        end
    end
end

function with_named_lock(body::Function, name::AbstractString; root=RESULT_ROOT)
    directory = joinpath(root, ".locks")
    mkpath(directory)
    path = joinpath(directory, name * ".lock")
    io = open(path, "w")
    operation = 2 | 4 # LOCK_EX | LOCK_NB
    result = ccall(:flock, Cint, (Cint, Cint), fd(io), operation)
    result == 0 || (close(io); throw(IntegrityError("execution target is already locked: $name")))
    try
        body()
    finally
        close(io)
    end
end


with_shard_lock(body::Function, shard::ShardSpec; root=RESULT_ROOT) =
    with_named_lock(body, shard.id; root)

function with_route3_lock(body::Function)
    ROUTE3_LOCK_HELD[] && throw(IntegrityError("nested Route-3 lock acquisition"))
    io = open(ROUTE3_LOCK_PATH, "w")
    operation = 2 | 4 # LOCK_EX | LOCK_NB
    result = ccall(:flock, Cint, (Cint, Cint), fd(io), operation)
    result == 0 || (close(io); throw(IntegrityError(
        "another Route-3 scientific receiver process holds $ROUTE3_LOCK_PATH")))
    ROUTE3_LOCK_HELD[] = true
    try
        body()
    finally
        ROUTE3_LOCK_HELD[] = false
        close(io)
    end
end

function case_set_sha256(cases, completion_sha256_by_case::AbstractDict)
    entries = String[]
    for case in cases
        haskey(completion_sha256_by_case, case.case_id) || throw(IntegrityError(
            "case digest is missing from shard set: $(case.case_id)"))
        push!(entries, "$(case.case_id)\t$(completion_sha256_by_case[case.case_id])")
    end
    sha_text(join(entries, '\n') * "\n")
end

function verified_case_set_sha256(cases; root=RESULT_ROOT,
                                  identity=execution_identity())
    digests = Dict{String,String}()
    for case in cases
        completion = validate_case_completion(case; root, identity)
        digests[case.case_id] = completion.sha256
    end
    case_set_sha256(cases, digests)
end

function validate_shard_completion_record(record::AbstractDict, shard::ShardSpec,
                                          cases, baseline_sha256::AbstractString,
                                          case_set_sha256::AbstractString;
                                          identity=execution_identity())
    record["schema_version"] == SCHEMA_VERSION &&
        record["attempt_id"] == ATTEMPT_ID &&
        record["approval_id"] == APPROVAL_ID &&
        record["shard_id"] == shard.id &&
        record["pilot_id"] == shard.pilot.id &&
        record["capture"] == shard.capture.index &&
        record["hydrophone"] == shard.hydrophone &&
        record["status"] == "complete" &&
        record["case_count"] == length(cases) && length(cases) == 752 &&
        record["scientific_maximum_updates"] == SCIENTIFIC_MAX_UPDATES &&
        record["baseline_manifest_sha256"] == baseline_sha256 &&
        get(record, "input_gate_sha256", nothing) isa AbstractString &&
        length(record["input_gate_sha256"]) == 64 &&
        record["case_completion_set_sha256"] == case_set_sha256 &&
        get(record, "stage_started_sha256", nothing) isa AbstractString &&
        length(record["stage_started_sha256"]) == 64 &&
        record["execution_identity_sha256"] == identity || throw(IntegrityError(
            "shard completion is invalid or stale: $(shard.id)"))
    true
end

function validate_shard_completion(shard::ShardSpec; plan=campaign(), root=RESULT_ROOT,
                                   identity=execution_identity())
    path = shard_completion_path(shard; root)
    failure = shard_stage_failure_path(shard; root)
    reject_terminal_failure(failure, path, "shard $(shard.id)")
    isfile(path) || throw(IntegrityError("shard completion is missing: $(shard.id)"))
    cases = cases_for(shard, plan)
    baseline_path = baseline_manifest_path(shard)
    isfile(baseline_path) || throw(IntegrityError(
        "baseline packet manifest is missing: $baseline_path"))
    baseline_sha256 = sha_file(baseline_path)
    case_set_sha256 = verified_case_set_sha256(cases; root, identity)
    record = TOML.parsefile(path)
    record["input_gate_sha256"] == sha_file(input_gate_completion_path(; root)) ||
        throw(IntegrityError("shard input gate changed: $(shard.id)"))
    started = shard_stage_started_path(shard; root)
    isfile(started) && record["stage_started_sha256"] == sha_file(started) ||
        throw(IntegrityError("shard stage-started receipt changed: $(shard.id)"))
    validate_shard_completion_record(record, shard, cases, baseline_sha256,
        case_set_sha256; identity)
    (; path, record, sha256=sha_file(path))
end

function run_shard(shard::ShardSpec)
    verify_generated_preflight(); verify_linux_input_gate(); verify_anchor_record()
    with_route3_lock() do
        verify_h2_completed_before_red4_h3()
        verify_static_provenance(; verify_captures=true)
        with_named_lock("campaign") do
            with_shard_lock(shard) do
            plan = campaign()
            target = shard_completion_path(shard)
            failure = shard_stage_failure_path(shard)
            reject_terminal_failure(failure, target, "shard $(shard.id)")
            if isfile(target)
                return validate_shard_completion(shard; plan).record
            elseif artifact_exists(target)
                throw(IntegrityError("invalid shard-completion target: $target"))
            end
            started = shard_stage_started_path(shard)
            ensure_stage_started(started, "shard", Dict(
                "shard_id" => shard.id,
                "scientific_maximum_updates" => SCIENTIFIC_MAX_UPDATES))
            cases = cases_for(shard, plan)
            identity = execution_identity()
            completed = 0
            try
                context = make_shard_context(shard, plan)
                for (index, case) in enumerate(cases)
                    path = case_completion_path(case)
                    case_failure = case_failure_path(case)
                    reject_terminal_failure(case_failure, path,
                        "case $(case.case_id)")
                    if isfile(path)
                        validate_case_completion(case; identity)
                        completed += 1
                        continue
                    elseif artifact_exists(path)
                        throw(IntegrityError(
                            "invalid case-completion target: $(case.case_id)"))
                    end
                    artifact_exists(case_started_path(case)) && throw(IntegrityError(
                        "$(case.case_id) started previously without completion; refusing to rerun"))
                    mark_case_started(case)
                    outcome = try
                        value = Base.invokelatest(execute_case, context, case;
                            iterations=SCIENTIFIC_MAX_UPDATES)
                        write_case_completion(case, value.row;
                            maximum_updates=SCIENTIFIC_MAX_UPDATES)
                        value
                    catch error
                        artifact_exists(case_completion_path(case)) ||
                            write_case_failure(case, error)
                        rethrow()
                    end
                    completed += 1
                    @printf("[%s] %d/%d %s %s\n", utc(), index, length(cases),
                        case.case_id, outcome.row["failure_class"])
                    flush(stdout)
                end
                record = Dict{String,Any}(
                    "schema_version" => SCHEMA_VERSION, "attempt_id" => ATTEMPT_ID,
                    "approval_id" => APPROVAL_ID,
                    "shard_id" => shard.id, "pilot_id" => shard.pilot.id,
                    "capture" => shard.capture.index, "hydrophone" => shard.hydrophone,
                    "status" => "complete", "case_count" => completed,
                    "scientific_maximum_updates" => SCIENTIFIC_MAX_UPDATES,
                    "baseline_manifest_sha256" => context.reference_sha256,
                    "input_gate_sha256" => sha_file(input_gate_completion_path()),
                    "case_completion_set_sha256" => verified_case_set_sha256(cases; identity),
                    "stage_started_sha256" => sha_file(started),
                    "execution_identity_sha256" => identity, "finished_utc" => utc(),
                )
                atomic_toml(target, record; refuse_existing=true)
                validate_shard_completion(shard; plan, identity).record
            catch error
                artifact_exists(target) || write_stage_failure(
                    failure, "shard", error, started,
                    Dict("shard_id" => shard.id))
                rethrow()
            end
            end
        end
    end
end

function run_all()
    verify_generated_preflight(); verify_linux_input_gate(); verify_anchor_record()
    plan = campaign()
    for (index, shard) in enumerate(plan.shards)
        @printf("[%s] shard %d/%d %s\n", utc(), index, length(plan.shards), shard.id)
        flush(stdout)
        run_shard(shard)
    end
    aggregate()
end

csv_cell(value) = begin
    text = string(value)
    occursin(r"[,\"\n]", text) ? "\"" * replace(text, "\"" => "\"\"") * "\"" : text
end

function atomic_text(path::AbstractString, text::AbstractString)
    mkpath(dirname(path)); temporary, io = mktemp(dirname(path); cleanup=false)
    try
        write(io, text); flush(io); close(io); mv(temporary, path; force=true)
    catch
        isopen(io) && close(io); ispath(temporary) && rm(temporary; force=true); rethrow()
    end
    path
end

function csv_text(rows, columns)
    io = IOBuffer(); println(io, join(columns, ','))
    for row in rows
        println(io, join((csv_cell(get(row, column, "")) for column in columns), ','))
    end
    String(take!(io))
end

json_escape(text) = replace(string(text), '\\' => "\\\\", '"' => "\\\"",
    '\n' => "\\n", '\r' => "\\r", '\t' => "\\t")
function json_value(value)
    value isa AbstractDict && return "{" * join(("\"$(json_escape(key))\":" *
        json_value(value[key]) for key in sort!(collect(keys(value)); by=string)), ",") * "}"
    value isa AbstractVector && return "[" * join(json_value.(value), ",") * "]"
    value isa AbstractString && return "\"$(json_escape(value))\""
    value isa Bool && return value ? "true" : "false"
    value === nothing && return "null"
    value isa Number && return string(value)
    error("unsupported JSON value: $(typeof(value))")
end

function require_complete_production_aggregate(is_primary_root::Bool,
                                               complete::Bool,
                                               missing_cases,
                                               missing_shards)
    is_primary_root && !complete && throw(IntegrityError(
        "production aggregate is incomplete: " *
        "$(length(missing_cases)) case(s) and $(length(missing_shards)) shard(s) missing"))
    true
end

function aggregate_unlocked(; root=RESULT_ROOT)
    plan = campaign(); identity = execution_identity()
    is_primary_root = normpath(abspath(root)) == normpath(abspath(RESULT_ROOT))
    anchor_completion_sha256 = ""
    if is_primary_root
        verify_anchor_record()
        anchor_completion_sha256 = sha_file(joinpath(RESULT_ROOT, "anchor", "completion.toml"))
    end
    rows = Dict{String,Any}[]; missing = String[]
    case_completion_sha256 = Dict{String,String}()
    for case in plan.cases
        path = case_completion_path(case; root)
        failure = case_failure_path(case; root)
        reject_terminal_failure(failure, path, "case $(case.case_id)")
        if isfile(path)
            verified = validate_case_completion(case; root, identity)
            push!(rows, verified.row)
            case_completion_sha256[case.case_id] = verified.sha256
        elseif artifact_exists(path)
            throw(IntegrityError("invalid case-completion target: $path"))
        else
            started = case_started_path(case; root)
            artifact_exists(started) && throw(IntegrityError(
                "$(case.case_id) started without completion; aggregate refuses it"))
            push!(missing, case.case_id)
        end
    end
    shard_completion_sha256 = Dict{String,String}()
    missing_shards = String[]
    for shard in plan.shards
        path = shard_completion_path(shard; root)
        failure = shard_stage_failure_path(shard; root)
        reject_terminal_failure(failure, path, "shard $(shard.id)")
        if isfile(path)
            shard_cases = cases_for(shard, plan)
            case_set = case_set_sha256(shard_cases, case_completion_sha256)
            baseline_path = baseline_manifest_path(shard)
            isfile(baseline_path) || throw(IntegrityError(
                "baseline packet manifest is missing: $baseline_path"))
            record = TOML.parsefile(path)
            started = shard_stage_started_path(shard; root)
            isfile(started) && record["stage_started_sha256"] == sha_file(started) ||
                throw(IntegrityError("shard stage-started receipt changed: $(shard.id)"))
            validate_shard_completion_record(record, shard, shard_cases,
                sha_file(baseline_path), case_set; identity)
            shard_completion_sha256[shard.id] = sha_file(path)
        elseif artifact_exists(path)
            throw(IntegrityError("invalid shard-completion target: $path"))
        else
            push!(missing_shards, shard.id)
        end
    end
    shard_completion_set_sha256 = sha_text(join(
        ("$id\t$(shard_completion_sha256[id])" for id in sort!(collect(keys(
            shard_completion_sha256)))), '\n') * "\n")
    histogram = Dict{Tuple{Float64,Float64,Int},Int}()
    for row in rows
        row["scored"] === true || continue
        key = (Float64(row["pilot_percent"]), Float64(row["snr_db"]),
            Int(row["payload_errors"]))
        histogram[key] = get(histogram, key, 0) + 1
    end
    histogram_rows = Dict{String,Any}[]
    for ((pilot, snr, errors), count) in sort!(collect(histogram); by=first)
        payload = only(spec.payload_bits for spec in plan.pilots if spec.label_percent == pilot)
        push!(histogram_rows, Dict("receiver" => "cajode", "fft_length" => 1024,
            "pilot_percent" => pilot, "snr_db" => snr, "payload_bits" => payload,
            "bit_errors" => errors, "frames" => count))
    end
    histogram_columns = ["receiver", "fft_length", "pilot_percent", "snr_db",
        "payload_bits", "bit_errors", "frames"]
    histogram_path = joinpath(root, "receiver_frame_errors.csv")
    coverage_rows = Dict{String,Any}[]; cells = Dict{String,Any}()
    for pilot in plan.pilots
        attempted_map = Dict{String,Any}(); scored_map = Dict{String,Any}()
        unscored_map = Dict{String,Any}()
        for snr in plan.snrs
            selected = [row for row in rows if row["pilot_id"] == pilot.id &&
                row["snr_db"] == snr]
            attempted = length(selected); scored = count(row -> row["scored"] === true, selected)
            unscored = attempted - scored
            successes = count(row -> row["strict_packet_success"] === true, selected)
            snr_key = @sprintf("%g", snr)
            attempted_map[snr_key] = attempted; scored_map[snr_key] = scored
            unscored_map[snr_key] = unscored
            push!(coverage_rows, Dict("pilot_percent" => pilot.label_percent,
                "snr_db" => snr, "attempted" => attempted, "scored" => scored,
                "unscored" => unscored, "strict_packet_successes" => successes,
                "expected" => EXPECTED_ATTEMPTS_PER_CELL,
                "complete_cell" => attempted == EXPECTED_ATTEMPTS_PER_CELL))
        end
        key = "1024/$(@sprintf("%g", pilot.label_percent))/cajode"
        cells[key] = Dict("paths" => 1, "payload_bits" => pilot.payload_bits,
            "attempted_frames_per_snr" => attempted_map,
            "scored_frames_per_snr" => scored_map,
            "unscored_frames_per_snr" => unscored_map)
    end
    coverage_columns = ["pilot_percent", "snr_db", "attempted", "scored",
        "unscored", "strict_packet_successes", "expected", "complete_cell"]
    coverage_path = joinpath(root, "coverage.csv")
    scientific_anchor_case_id = scientific_anchor_case(plan).case_id
    scientific_anchor_case_included = count(
        row -> row["case_id"] == scientific_anchor_case_id, rows) == 1
    complete = isempty(missing) && isempty(missing_shards) &&
        length(shard_completion_sha256) == EXPECTED_SHARDS &&
        length(rows) == EXPECTED_CASES &&
        scientific_anchor_case_included &&
        all(row -> row["attempted"] == EXPECTED_ATTEMPTS_PER_CELL, coverage_rows)
    require_complete_production_aggregate(
        is_primary_root, complete, missing, missing_shards)

    # Nothing under the production aggregate namespace is written until the
    # complete case, shard, and per-cell coverage gate above has passed.
    frames_path = joinpath(root, "frames.csv")
    atomic_text(frames_path, csv_text(rows, FRAME_COLUMNS))
    atomic_text(histogram_path, csv_text(histogram_rows, histogram_columns))
    atomic_text(coverage_path, csv_text(coverage_rows, coverage_columns))
    metadata = Dict{String,Any}(
        "schema_version" => SCHEMA_VERSION, "receiver" => "cajode",
        "approval_id" => APPROVAL_ID,
        "run_status" => complete ? "complete" : "incomplete",
        "dry_run" => false, "case_identity_verified" => complete,
        "protocol_id" => ATTEMPT_ID, "expected_cases" => EXPECTED_CASES,
        "completed_cases" => length(rows), "missing_cases" => length(missing),
        "scientific_maximum_updates" => SCIENTIFIC_MAX_UPDATES,
        "anchor_maximum_updates" => ANCHOR_MAX_UPDATES,
        "captures" => [capture.index for capture in plan.captures],
        "hydrophones" => copy(plan.hydrophones),
        "expected_shards" => EXPECTED_SHARDS,
        "completed_shards" => length(shard_completion_sha256),
        "missing_shards" => length(missing_shards),
        "shard_completion_sha256" => shard_completion_sha256,
        "shard_completion_set_sha256" => shard_completion_set_sha256,
        "csv_sha256" => sha_file(histogram_path), "cells" => cells,
        "anchor_completion_sha256" => anchor_completion_sha256,
        "anchor_included_in_aggregate" => false,
        "scientific_anchor_case_id" => scientific_anchor_case_id,
        "scientific_anchor_case_included" => scientific_anchor_case_included,
        "execution_identity_sha256" => identity,
    )
    metadata_path = joinpath(root, "receiver_frame_errors.json")
    atomic_text(metadata_path, json_value(metadata) * "\n")
    completion = Dict{String,Any}(
        "schema_version" => SCHEMA_VERSION, "attempt_id" => ATTEMPT_ID,
        "approval_id" => APPROVAL_ID,
        "status" => complete ? "complete" : "incomplete",
        "gate_passed" => complete, "expected_cases" => EXPECTED_CASES,
        "completed_cases" => length(rows), "missing_cases" => length(missing),
        "scientific_maximum_updates" => SCIENTIFIC_MAX_UPDATES,
        "anchor_maximum_updates" => ANCHOR_MAX_UPDATES,
        "captures" => [capture.index for capture in plan.captures],
        "hydrophones" => copy(plan.hydrophones),
        "missing_case_sample" => first(missing, min(20, length(missing))),
        "expected_shards" => EXPECTED_SHARDS,
        "completed_shards" => length(shard_completion_sha256),
        "missing_shards" => length(missing_shards),
        "missing_shard_ids" => missing_shards,
        "shard_completion_sha256" => shard_completion_sha256,
        "shard_completion_set_sha256" => shard_completion_set_sha256,
        "frames_sha256" => sha_file(frames_path),
        "histogram_sha256" => sha_file(histogram_path),
        "metadata_sha256" => sha_file(metadata_path),
        "coverage_sha256" => sha_file(coverage_path),
        "anchor_completion_sha256" => anchor_completion_sha256,
        "anchor_included_in_aggregate" => false,
        "scientific_anchor_case_id" => scientific_anchor_case_id,
        "scientific_anchor_case_included" => scientific_anchor_case_included,
        "execution_identity_sha256" => identity, "finished_utc" => utc(),
    )
    atomic_toml(joinpath(root, "completion.toml"), completion)
    completion
end

function validate_terminal_aggregate(root::AbstractString, record::AbstractDict)
    record["schema_version"] == SCHEMA_VERSION &&
        record["attempt_id"] == ATTEMPT_ID &&
        record["approval_id"] == APPROVAL_ID &&
        record["status"] == "complete" && record["gate_passed"] === true &&
        record["expected_cases"] == EXPECTED_CASES &&
        record["completed_cases"] == EXPECTED_CASES && record["missing_cases"] == 0 &&
        record["expected_shards"] == EXPECTED_SHARDS &&
        record["completed_shards"] == EXPECTED_SHARDS && record["missing_shards"] == 0 &&
        record["scientific_maximum_updates"] == SCIENTIFIC_MAX_UPDATES &&
        record["anchor_maximum_updates"] == ANCHOR_MAX_UPDATES &&
        Int.(record["captures"]) == [4] && Int.(record["hydrophones"]) == [3] &&
        record["anchor_included_in_aggregate"] === false &&
        record["scientific_anchor_case_id"] == scientific_anchor_case().case_id &&
        record["scientific_anchor_case_included"] === true &&
        record["execution_identity_sha256"] == execution_identity() ||
        throw(IntegrityError("terminal aggregate record is invalid or stale"))
    expected_anchor = sha_file(joinpath(root, "anchor", "completion.toml"))
    record["anchor_completion_sha256"] == expected_anchor ||
        throw(IntegrityError("terminal aggregate anchor digest changed"))
    plan = campaign()
    identity = execution_identity()
    observed_shards = Dict{String,String}()
    for shard in plan.shards
        verified = validate_shard_completion(shard; plan, root, identity)
        observed_shards[shard.id] = verified.sha256
    end
    Dict{String,String}(record["shard_completion_sha256"]) == observed_shards ||
        throw(IntegrityError("terminal aggregate shard receipt map changed"))
    observed_shard_set = sha_text(join(
        ("$id\t$(observed_shards[id])" for id in sort!(collect(keys(observed_shards)))),
        '\n') * "\n")
    record["shard_completion_set_sha256"] == observed_shard_set ||
        throw(IntegrityError("terminal aggregate shard receipt set changed"))
    for (field, relative) in (
            ("frames_sha256", "frames.csv"),
            ("histogram_sha256", "receiver_frame_errors.csv"),
            ("metadata_sha256", "receiver_frame_errors.json"),
            ("coverage_sha256", "coverage.csv"))
        path = joinpath(root, relative)
        isfile(path) && record[field] == sha_file(path) || throw(IntegrityError(
            "terminal aggregate artifact changed: $relative"))
    end
    record
end

function aggregate(; root=RESULT_ROOT)
    require_predecessor_receipts_registered()
    with_named_lock("campaign"; root) do
        target = joinpath(root, "completion.toml")
        if isfile(target)
            previous = TOML.parsefile(target)
            if get(previous, "status", "") == "complete"
                return validate_terminal_aggregate(root, previous)
            end
            previous["attempt_id"] == ATTEMPT_ID &&
                previous["execution_identity_sha256"] == execution_identity() ||
                throw(IntegrityError("incomplete aggregate record is invalid or stale"))
        elseif ispath(target) || islink(target)
            throw(IntegrityError("invalid aggregate completion target: $target"))
        end
        aggregate_unlocked(; root)
    end
end

function usage(io=stdout)
    println(io, """usage:
  julia --startup-file=no --project=. scripts/run_cajode_red4_h3_ber_002.jl preflight
  julia --startup-file=no --project=. scripts/run_cajode_red4_h3_ber_002.jl run-input-gate
  julia --startup-file=no --project=. scripts/run_cajode_red4_h3_ber_002.jl list-shards
  julia --startup-file=no --project=. scripts/run_cajode_red4_h3_ber_002.jl run-anchor
  julia --startup-file=no --project=. scripts/run_cajode_red4_h3_ber_002.jl run-shard PILOT RED H
  julia --startup-file=no --project=. scripts/run_cajode_red4_h3_ber_002.jl run-all
  julia --startup-file=no --project=. scripts/run_cajode_red4_h3_ber_002.jl aggregate

Examples:
  scripts/run_cajode_red4_h3_ber_002.jl run-shard p025 red4 h3

Optional external roots:
  CAJODE_SIM_SONIQUE_ROOT   pinned Sonique runtime checkout
  CAJODE_SIM_BASELINE_ROOT  pinned Sonique baseline-result checkout
  CAJODE_SIM_CAPTURE_ROOT   directory containing red_1.mat and red_4.mat
  CAJODE_SIM_SOURCE_ROOT    frozen SPEED-S1-002 source archive
  CAJODE_SIM_SPEED_ROOT     frozen SPEED-S1-002 result root
  CAJODE_SIM_CANONICAL_RED4_H3_ROOT   canonical Windows Red4/h3 job checkout
  CAJODE_SIM_RED4_H2_CONTROLLER_COMPLETE  completed Red-4/H2 controller receipt
  CAJODE_SIM_H2_CAJODE_COMPLETION     completed Red-4/H2 CAJODE receipt
  CAJODE_SIM_H2_JADE_COMPLETION       completed Red-4/H2 JADE receipt
All five Red4/h3 canaries are registered from authenticated Linux evidence. Every
measured command fails closed until the Red-4/H2 controller and receiver digests are
registered and their receipts authenticate.
`run-shard` never calls a baseline receiver. It refuses measured work until
the five-layout generated preflight, five-pilot Linux input gate, and retained
200-update measured anchor pass.
Scientific shards use at most 50 updates; the excluded anchor uses at most 200.
""")
end

function main(args=ARGS)
    isempty(args) && (usage(stderr); return 2)
    command = first(args)
    if command in ("-h", "--help", "help")
        usage(); return 0
    elseif command == "list-shards"
        length(args) == 1 || error("list-shards takes no arguments")
        for shard in campaign().shards
            println(shard.id)
        end
    elseif command == "preflight"
        length(args) == 1 || error("preflight takes no arguments")
        path = generated_preflight(); println("PREFLIGHT-PASSED $path sha256=$(sha_file(path))")
    elseif command == "run-input-gate"
        length(args) == 1 || error("run-input-gate takes no arguments")
        record = run_linux_input_gate()
        println("INPUT-GATE-PASSED sha256=$(sha_file(input_gate_completion_path())) " *
            "canaries=$(length(record["canaries"]))")
    elseif command == "run-anchor"
        length(args) == 1 || error("run-anchor takes no arguments")
        record = run_anchor(); println("ANCHOR-PASSED $(record["case_id"])")
    elseif command == "run-shard"
        length(args) == 4 || error("run-shard requires PILOT RED H")
        shard = select_shard(args[2], args[3], args[4])
        record = run_shard(shard); println("SHARD-COMPLETE $(record["shard_id"])")
    elseif command == "run-all"
        length(args) == 1 || error("run-all takes no arguments")
        record = run_all(); println("CAMPAIGN-$(uppercase(record["status"])) " *
            "$(record["completed_cases"])/$(record["expected_cases"])")
    elseif command == "aggregate"
        length(args) == 1 || error("aggregate takes no arguments")
        record = aggregate(); println("AGGREGATE-$(uppercase(record["status"])) " *
            "$(record["completed_cases"])/$(record["expected_cases"])")
    else
        usage(stderr); error("unknown command: $command")
    end
    0
end

export PilotSpec, CaptureSpec, ShardSpec, CaseSpec, IntegrityError,
       manifest, campaign, cases_for, select_shard, parse_csv_line,
       baseline_manifest_path, baseline_references,
       git_untracked_including_ignored, source_archive_record,
       verify_source_archive, execution_identity,
       row_digest, write_case_completion, validate_case_completion,
       case_set_sha256, validate_shard_completion_record, validate_shard_completion,
       acquisition_failure_row, csv_text, json_value, aggregate,
       generated_preflight, verify_generated_preflight, anchor_case, scientific_anchor_case,
       run_linux_input_gate, verify_linux_input_gate, recompute_linux_input_canaries,
       observe_linux_input_canaries, verify_h2_completed_before_red4_h3,
       predecessor_receipts_registered, require_predecessor_receipts_registered,
       linux_input_canary, linux_canary_set_sha256, linux_canary_records,
       linux_canaries_registered, require_linux_canaries_registered,
       pilot_layout_set_sha256, pilot_layout_records, direct_pilot_layout_hashes,
       verify_pilot_layout,
       verify_common_red4_h3_provenance, verify_canonical_red4_h3,
       verify_anchor_record, load_paper_support_latest, run_all, main, ATTEMPT_ID,
       APPROVAL_ID,
       EXPECTED_CASES, EXPECTED_SHARDS, ATTEMPT_001_COMMIT, attempt_001_blob,
       SCIENTIFIC_MAX_UPDATES, ANCHOR_MAX_UPDATES,
       slide09_attempt_001_root, slide09_attempt_002_root, slide09_attempt_003_root,
       verify_slide09_attempt_001, verify_slide09_attempt_002,
       verify_slide09_attempt_003, sha256sum_tree,
       verify_red4_h3_attempt_001, red4_h3_attempt_001_root,
       EXPECTED_RED4_H3_ATTEMPT_001_TREE_SHA256,
       EXPECTED_RED4_H3_ATTEMPT_001_FILE_COUNT,
       EXPECTED_RED4_H3_ATTEMPT_001_ORPHAN_CASE,
       canonical_red4_h3_root,
       input_gate_completion_path, input_gate_stage_started_path,
       input_gate_stage_failure_path, LINUX_RED4_H3_CANARIES,
       LINUX_RED4_H3_CANARIES_REGISTERED, EXPECTED_PILOT_LAYOUT_SHA256,
       CANONICAL_RED4_H3_JOB, EXPECTED_RED4_H3_BASELINE_SHA256,
       EXPECTED_H2_CAJODE_COMPLETION_SHA256, EXPECTED_H2_JADE_COMPLETION_SHA256,
       FRAME_COLUMNS

end # module

if abspath(PROGRAM_FILE) == @__FILE__
    exit(CAJODERed4H3BER002.main())
end
