"""Run the independent input reconstruction canary under the numerical lock."""
import argparse
import os
from pathlib import Path
import subprocess

import controller as C


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    output = args.output.absolute()
    with C.numerical_lock() as fd:
        r = C.registration(output)
        directory = output / "reconstruction-canary"
        directory.mkdir()  # Preserve any prior attempt; never automatically retry.
        environment = os.environ.copy()
        environment.update({key: "1" for key in C.THREAD_KEYS})
        environment.update(PILOT_BASELINE_LOCK_FD=str(fd), JULIA_PKG_OFFLINE="true",
                           JULIA_PKG_PRECOMPILE_AUTO="0")
        command = [r["julia"], "--startup-file=no", "--threads=1", "--gcthreads=1",
                   "--project=" + r["project_root"],
                   str(Path(r["implementation_root"]) / "reconstruction_canary.jl"),
                   str(output / "registration.toml"), str(directory / "result.toml")]
        C.save_new(directory / "started.json", dict(status="started", run_sha256=r["_sha256"],
                    command=command, started_utc=C.utc(), automatic_retry=False))
        with (directory / "worker.log").open("xb") as log:
            process = subprocess.run(command, env=environment, pass_fds=(fd,),
                                     stdout=log, stderr=subprocess.STDOUT, check=False)
        result = dict(exit_code=process.returncode, completed_utc=C.utc(),
                      run_sha256=r["_sha256"], automatic_retry=False)
        if process.returncode == 0:
            record = C.toml(directory / "result.toml")
            C.need(record["status"] == "passed" and record["compared_hashes"] == 6 and
                   record["run_sha256"] == r["_sha256"], "Canary result identity differs")
            result.update(status="passed", result_sha256=C.sha(directory / "result.toml"))
        else:
            result.update(status="failed_requires_review")
        C.save_new(directory / "terminal.json", result)
        C.need(process.returncode == 0, "Canary failed; preserve evidence and review")
        print("CANARY_PASSED")


if __name__ == "__main__":
    main()
