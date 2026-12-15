# Linux/H1 admission around the unchanged published N2048 receiver worker.
using SHA, TOML

length(ARGS) == 6 || error("usage: RUN RUN_SHA RECEIVER OUTPUT INDICES MODE")
const ADMISSION_RUN_PATH = abspath(ARGS[1])
const ADMISSION_RUN_SHA = ARGS[2]
bytes2hex(open(sha256, ADMISSION_RUN_PATH)) == ADMISSION_RUN_SHA || error("Run hash changed")
const ADMISSION = TOML.parsefile(ADMISSION_RUN_PATH)
const EXPECTED_LOCK = "/tmp/jadejcade-r3-exclusive.lock"

function verify_linux_admission()
    Sys.islinux() || error("Linux adapter used on another platform")
    ADMISSION["N"] == 2048 && ADMISSION["rate"] == "1/2" &&
        ADMISSION["hydrophone"] == 1 || error("Foreign receiver registration")
    ARGS[3] == "daria" || error("Only the next queued DARIA job is authorized here")
    get(ENV, "DARIA_IRIS_NUMERICAL_LOCK", "") == EXPECTED_LOCK ==
        ADMISSION["numerical_lock"] || error("Explicit numerical lock differs")
    fd = parse(Int, ENV["DARIA_NUMERICAL_LOCK_FD"])
    controller = parse(Int, ENV["DARIA_CONTROLLER_PID"])
    route = stat(EXPECTED_LOCK)
    inherited = stat("/proc/self/fd/$fd")
    route.device == inherited.device && route.inode == inherited.inode ||
        error("Inherited descriptor is not the registered numerical lock")
    owned = any(eachline("/proc/locks")) do line
        x = split(line)
        length(x) >= 6 && x[2] == "FLOCK" && x[4] == "WRITE" &&
            x[5] == string(controller) && last(split(x[6], ':')) == string(route.inode)
    end
    owned || error("Controller does not own the inherited numerical flock")
    ccall(:flock, Cint, (Cint, Cint), fd, 2 | 4) == 0 ||
        error("Inherited numerical lock is no longer exclusive")
    Threads.nthreads() == 1 || error("Multiple Julia threads")
    for name in ("JULIA_NUM_THREADS", "OPENBLAS_NUM_THREADS", "OMP_NUM_THREADS", "FFTW_NUM_THREADS", "MKL_NUM_THREADS")
        get(ENV, name, "") == "1" || error("Numerical thread environment changed: $name")
    end
    for file in ADMISSION["files"]
        isfile(file["path"]) && bytes2hex(open(sha256, file["path"])) == file["sha256"] ||
            error("Frozen source changed: $(file["path"])")
    end
    get(ADMISSION, "newly_registered_inputs", false) &&
        !get(ADMISSION, "historical_reference_equivalence_claimed", true) ||
        error("Prospective input provenance changed")
    nothing
end

verify_linux_admission()
const WORKER_PATH = ADMISSION["worker_path"]
const WORKER_BYTES = read(WORKER_PATH)
bytes2hex(sha256(WORKER_BYTES)) == ADMISSION["worker_sha256"] || error("Published worker changed")
const WINDOWS_DISK = """function disk_free()
    free=Ref{UInt64}(0);total=Ref{UInt64}(0);unused=Ref{UInt64}(0)
    ok=ccall((:GetDiskFreeSpaceExW,"kernel32"),stdcall,Int32,
      (Cwstring,Ref{UInt64},Ref{UInt64},Ref{UInt64}),OUTPUT,free,total,unused)
    ok!=0 || error("Cannot measure free disk space")
    free[]
end"""
const LINUX_DISK = """function disk_free()
    Base.Filesystem.diskstat(OUTPUT).available
end"""
const INPUT_INCLUDE = "include(\"input_bundle.jl\")"
const H1_INCLUDE = INPUT_INCLUDE * "\n" *
    "N2048InputBundle.PINS[1] = (ADMISSION[\"input_completion_sha256\"], " *
    "ADMISSION[\"input_provenance_sha256\"], ADMISSION[\"input_reference_sha256\"])"
const FIXTURE_LINE = "    fixture=acquired.value"
const PROSPECTIVE_FIXTURE = FIXTURE_LINE * "\n" *
    "    fixture.identity[\"prospective_new_inputs\"] = true\n" *
    "    fixture.identity[\"historical_reference_equivalence_claimed\"] = false"
const WORKER_TEXT = String(WORKER_BYTES)
count(WINDOWS_DISK, WORKER_TEXT) == 1 || error("Published Windows disk function does not match")
count(INPUT_INCLUDE, WORKER_TEXT) == 1 || error("Published input include does not match")
count(FIXTURE_LINE, WORKER_TEXT) == 1 || error("Published fixture admission does not match")
const ADAPTED_WORKER = replace(replace(replace(WORKER_TEXT, WINDOWS_DISK => LINUX_DISK),
    INPUT_INCLUDE => H1_INCLUDE), FIXTURE_LINE => PROSPECTIVE_FIXTURE)
# Exactly three bounded changes: Linux disk measurement, external H1 admission,
# and two provenance metadata fields. Scientific math, input arrays, full state
# persistence, native equivalence and scoring operations remain unchanged.
# Scope relative includes to the original worker, not this adapter directory.
# include_string supplies a diagnostic filename but does not set SOURCE_PATH.
const HAD_SOURCE_PATH = haskey(task_local_storage(), :SOURCE_PATH)
const PREVIOUS_SOURCE_PATH = get(task_local_storage(), :SOURCE_PATH, nothing)
task_local_storage(:SOURCE_PATH, WORKER_PATH)
try
    Base.include_string(Main, ADAPTED_WORKER, WORKER_PATH)
finally
    if HAD_SOURCE_PATH
        task_local_storage(:SOURCE_PATH, PREVIOUS_SOURCE_PATH)
    else
        delete!(task_local_storage(), :SOURCE_PATH)
    end
end
