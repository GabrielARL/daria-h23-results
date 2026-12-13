using SHA

const IRIS_FOLLOWUP_OUTPUT=abspath(get(ENV,"IRIS_SPEED_REVISION_FOLLOWUP_RECEIPT",
    joinpath(@__DIR__,"validation","iris_speed_revision_followup.toml")))
ispath(IRIS_FOLLOWUP_OUTPUT) && error("refusing to overwrite existing follow-up receipt: $IRIS_FOLLOWUP_OUTPUT")
const IRIS_FOLLOWUP_ORIGINAL=joinpath(@__DIR__,"iris_speed_revision_benchmark.jl")
const IRIS_FOLLOWUP_ORIGINAL_SHA="c5c13f731f4af4100b701e00ba5334384d5d1f3f454a3e97a57db2962526263e"
const IRIS_FOLLOWUP_ORIGINAL_SOURCE=read(IRIS_FOLLOWUP_ORIGINAL,String)
bytes2hex(sha256(IRIS_FOLLOWUP_ORIGINAL_SOURCE))==IRIS_FOLLOWUP_ORIGINAL_SHA ||
    error("original three-arm benchmark source changed")
const IRIS_FOLLOWUP_MAIN="\niris_speed_revision_benchmark()\n"
endswith(IRIS_FOLLOWUP_ORIGINAL_SOURCE,IRIS_FOLLOWUP_MAIN) ||
    error("original benchmark no longer ends with the exact registered main invocation")

# Load the preserved benchmark definitions with their original source filename.
# The sole omitted text is its checked final main invocation. In particular,
# revision_condition and revision_measure are not replaced or redefined here.
Base.include_string(@__MODULE__,
    chop(IRIS_FOLLOWUP_ORIGINAL_SOURCE;tail=length(IRIS_FOLLOWUP_MAIN)),IRIS_FOLLOWUP_ORIGINAL)

function iris_speed_revision_followup()
    Threads.nthreads()==1 || error("the registered follow-up requires one Julia thread")
    before_pins=revision_source_inventory(IRIS_REVISION_BEFORE_ROOT,IRISRevisionBefore.CompatibleIRIS.SOURCE_HASHES)
    current_pins=revision_source_inventory(@__DIR__,CompatibleIRIS.SOURCE_HASHES)
    isequal(before_pins["native"],current_pins["native"]) || error("native source pins differ")
    IRISRevisionBefore.CompatibleIRIS.verify_sources()
    CompatibleIRIS.verify_sources()
    condition=revision_condition(;noise=1.0,code_rate=1//4,likelihood=:legacy,repetitions=18)
    isequal(before_pins,revision_source_inventory(IRIS_REVISION_BEFORE_ROOT,IRISRevisionBefore.CompatibleIRIS.SOURCE_HASHES)) ||
        error("before source files changed during follow-up")
    isequal(current_pins,revision_source_inventory(@__DIR__,CompatibleIRIS.SOURCE_HASHES)) ||
        error("current source files changed during follow-up")
    bytes2hex(sha256(read(IRIS_FOLLOWUP_ORIGINAL)))==IRIS_FOLLOWUP_ORIGINAL_SHA ||
        error("original benchmark changed during follow-up")
    IRISRevisionBefore.CompatibleIRIS.verify_sources()
    CompatibleIRIS.verify_sources()
    report=Dict{String,Any}("schema"=>"iris-three-arm-targeted-followup-1",
        "purpose"=>"repeat the initially unfavorable and variable rate-1/4 legacy stress timing; preserve the original comparison unchanged",
        "julia_version"=>string(VERSION),"cpu"=>Sys.CPU_NAME,
        "julia_threads"=>Threads.nthreads(),"blas_threads"=>BLAS.get_num_threads(),
        "protocol"=>"two warm calls per arm; eighteen triplets covering all six arm permutations three times; GC once before each triplet; separate arm modems, context caches and BP scratch",
        "boundary"=>"unchanged original benchmark adapter boundary, measurement helper, exact comparisons and source-pin verification",
        "scope"=>"one synthetic implementation-timing condition; no BER, replay-throughput or peak-memory claim",
        "original_benchmark_path"=>IRIS_FOLLOWUP_ORIGINAL,
        "original_benchmark_sha256"=>IRIS_FOLLOWUP_ORIGINAL_SHA,
        "followup_sha256"=>bytes2hex(sha256(read(@__FILE__))),
        "fixture_sha256"=>bytes2hex(sha256(read(joinpath(@__DIR__,"iris_speed_receiver_fixture.jl")))),
        "before_sources"=>before_pins,"current_sources"=>current_pins,
        "condition"=>condition.report)
    revision_write_receipt(IRIS_FOLLOWUP_OUTPUT,report)
    println("IRIS targeted revision follow-up: ",IRIS_FOLLOWUP_OUTPUT)
end

iris_speed_revision_followup()
