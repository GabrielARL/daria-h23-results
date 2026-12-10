#!/usr/bin/env python3
"""Publish a completed speed run to main, independently of its offline worker.

Run in WSL after review. This watcher waits for a validated completed run,
packages only its result artifacts, and stages/commits only the output folder.
It waits while other checkout changes exist. Merge conflicts or unexpected Git
state require review; network/authentication failures retry without affecting
the benchmark. No GUI, messaging, package installation, or force push is used.
"""
from __future__ import annotations

import argparse
from datetime import datetime, timezone
import hashlib
import json
import math
import os
from pathlib import Path
import re
import subprocess
import sys
import time

REPO = Path(__file__).resolve().parents[1]
EXPECTED_ORIGIN = "https://github.com/GabrielARL/daria-h23-results.git"


class NeedsReview(RuntimeError):
    pass


class RetryNetwork(RuntimeError):
    pass


def utc_now():
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def atomic_json(path, value):
    temporary = path.with_name(path.name + ".tmp")
    with temporary.open("w", encoding="utf-8", newline="\n") as stream:
        json.dump(value, stream, indent=2, sort_keys=True)
        stream.write("\n")
        stream.flush()
        os.fsync(stream.fileno())
    temporary.replace(path)


def read_json(path):
    return json.loads(path.read_bytes())


def git_changes(raw):
    """Parse porcelain-v1 NUL records, including both paths of renames/copies."""
    chunks = raw.split(b"\0")
    changes = []
    index = 0
    while index < len(chunks):
        record = chunks[index]
        index += 1
        if not record:
            continue
        if len(record) < 4 or record[2:3] != b" ":
            raise NeedsReview("Unrecognized Git status output")
        code = record[:2].decode("ascii")
        paths = [record[3:].decode("utf-8", errors="surrogateescape")]
        if "R" in code or "C" in code:
            if index >= len(chunks) or not chunks[index]:
                raise NeedsReview("Incomplete Git rename status")
            paths.append(chunks[index].decode("utf-8", errors="surrogateescape"))
            index += 1
        changes.append((code, paths))
    return changes


def is_output_path(path, relative_output):
    return path == relative_output or path.startswith(relative_output + "/")


def result_commit_message(summary, source_head):
    """Describe actual validated results, including ties, in the result commit."""
    variants = ("speed_s1", "speed_s2", "speed_s5", "speed_s6")
    if (summary.get("winner_eligible") is not True or summary.get("valid_complete_cases") != 36
            or summary.get("measured_rows_used") != 576):
        raise NeedsReview("Result commit requires the complete validated 36-case summary")
    ranking = []
    for variant in variants:
        values = summary.get("variants", {}).get(variant, {})
        seconds = values.get("geometric_mean_case_median_seconds")
        if isinstance(seconds, bool) or not isinstance(seconds, (int, float)) or not math.isfinite(seconds) or seconds <= 0:
            raise NeedsReview(f"Validated summary lacks a usable elapsed time for {variant}")
        ranking.append((seconds, variant, values.get("display_name", variant)))
    ranking.sort()
    lines = ["Publish completed N1024 paper-DARIA speed comparison", "",
             f"Run: {summary['run_id']}",
             "36 validated cases; 576 measured decodes for S1, S2, S5 and S6.", "",
             "Observed speed order (geometric mean of per-case median elapsed seconds):"]
    for rank, (seconds, variant, label) in enumerate(ranking, 1):
        display = variant if label == variant else f"{label} ({variant})"
        lines.append(f"{rank}. {display}: {seconds:.6f} s")
    winner = summary.get("unique_winner")
    if winner is not None:
        if winner not in variants:
            raise NeedsReview("Validated summary names an unknown speed winner")
        lines.append(f"Statistically separated winner on this screen: {winner}.")
    else:
        joint_best = summary.get("joint_best", [])
        lines.append("No statistically separated unique winner; joint best: "
                     + (", ".join(joint_best) if joint_best else "see paired confidence intervals") + ".")
    lines += ["", "Scope: " + summary.get("scope", "N=1024, rate 1/4; fixed 50 updates; early exit disabled."),
              "Objective: same paper-DARIA cost function for all four implementations.",
              "Boundary: common post-acquisition per-frame frontend plus decoder; one Julia/BLAS/FFTW thread.",
              "Explicit pre-arm GC/allocator trim is excluded; natural timed GC is included.",
              "Include the immutable plan, complete analysis, compact raw receipts and artifact hashes.",
              f"Source commit: {source_head}", ""]
    return "\n".join(lines)


class Watcher:
    def __init__(self, args):
        self.args = args
        self.root = args.input.resolve()
        self.repo = args.repo.resolve()
        self.output = args.output.resolve()
        if self.output == self.repo or not self.output.is_relative_to(self.repo):
            raise ValueError("Output must be a result subdirectory within the selected repository")
        if self.root == self.output or self.root.is_relative_to(self.output) or self.output.is_relative_to(self.root):
            raise ValueError("Run and publication directories must not overlap")
        self.relative_output = self.output.relative_to(self.repo).as_posix()
        if os.name == "posix":
            parts = self.repo.parts
            if len(parts) < 4 or parts[1] != "mnt" or len(parts[2]) != 1:
                raise ValueError("Windows Git publication requires a repository mounted under /mnt/<drive>/")
            mapped_repo = parts[2].upper() + ":/" + "/".join(parts[3:])
            configured_repo = args.windows_repo.replace("\\", "/").rstrip("/")
            if mapped_repo.casefold() != configured_repo.casefold():
                raise ValueError("--repo and --windows-repo must identify the same checkout")
        self.plan_sha256 = hashlib.sha256((self.root / "plan.toml").read_bytes()).hexdigest()
        self.status_path = self.root / "publication-status.json"
        self.log_path = self.root / "publication.log"
        self.state = dict(run_directory=str(self.root), output_directory=str(self.output),
                          plan_sha256=self.plan_sha256, watcher_pid=os.getpid(),
                          started_utc=utc_now(), network_required_for_computation=False)
        self.git_prefix = [args.git_executable, "-C", args.windows_repo,
                           "-c", "maintenance.auto=false", "-c", "gc.auto=0",
                           "-c", "merge.autoStash=false",
                           "-c", "credential.username=GabrielARL",
                           "-c", "credential.interactive=never"]
        self.environment = os.environ.copy()
        self.environment.update(GIT_TERMINAL_PROMPT="0", GCM_INTERACTIVE="never", GCM_GUI_PROMPT="false")
        # Pass noninteractive credential settings into Windows git.exe from WSL.
        inherited = self.environment.get("WSLENV", "")
        self.environment["WSLENV"] = ":".join(filter(None, [inherited,
            "GIT_TERMINAL_PROMPT/w", "GCM_INTERACTIVE/w", "GCM_GUI_PROMPT/w"]))

    def status(self, status, **fields):
        self.state.update(status=status, updated_utc=utc_now(), **fields)
        atomic_json(self.status_path, self.state)

    def log(self, message):
        with self.log_path.open("a", encoding="utf-8", errors="backslashreplace") as stream:
            stream.write(f"[{utc_now()}] {message}\n")

    def command(self, argv, *, input_text=None, timeout=180):
        try:
            result = subprocess.run(argv, cwd=self.repo, env=self.environment,
                                    input=input_text.encode("utf-8") if input_text is not None else None,
                                    stdin=subprocess.DEVNULL if input_text is None else None,
                                    stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                    timeout=timeout, check=False)
        except subprocess.TimeoutExpired as error:
            self.log(f"Command timed out: {argv[-3:]}")
            raise RetryNetwork("Command timed out; see publication.log") from error
        self.log(f"exit={result.returncode} command={argv!r}\n"
                 + result.stdout.decode("utf-8", errors="replace")
                 + result.stderr.decode("utf-8", errors="replace"))
        return result

    def git(self, *arguments, input_text=None, network=False, allowed=(0,)):
        result = self.command(self.git_prefix + list(arguments), input_text=input_text)
        if result.returncode not in allowed:
            message = f"Git {arguments[0]} failed ({result.returncode}); see publication.log"
            if network:
                raise RetryNetwork(message)
            raise NeedsReview(message)
        return result

    def checkout_changes(self):
        changes = git_changes(self.git("status", "--porcelain=v1", "-z", "--untracked-files=all").stdout)
        if any("U" in code or code in ("AA", "DD") for code, _ in changes):
            raise NeedsReview("Checkout contains unresolved merge conflicts")
        return changes

    def check_git_state(self):
        actual_repo = self.git("rev-parse", "--show-toplevel").stdout.decode().strip().replace("\\", "/").rstrip("/")
        expected_repo = self.args.windows_repo.replace("\\", "/").rstrip("/")
        if actual_repo.casefold() != expected_repo.casefold():
            raise NeedsReview("Windows Git resolved a different checkout")
        branch = self.git("symbolic-ref", "--quiet", "--short", "HEAD", allowed=(0, 1)).stdout.decode().strip()
        if branch != "main":
            raise NeedsReview("Publication requires the main branch; no branch switch was attempted")
        origin = self.git("remote", "get-url", "origin").stdout.decode().strip()
        if origin != EXPECTED_ORIGIN:
            raise NeedsReview("Origin differs from the authorized GabrielARL repository")
        push_origin = self.git("remote", "get-url", "--push", "origin").stdout.decode().strip()
        if push_origin != EXPECTED_ORIGIN:
            raise NeedsReview("Origin push URL differs from the authorized GabrielARL repository")
        for marker in ("MERGE_HEAD", "CHERRY_PICK_HEAD", "REVERT_HEAD"):
            if self.git("rev-parse", "--quiet", "--verify", marker, allowed=(0, 1)).returncode == 0:
                raise NeedsReview(f"Checkout has an unfinished {marker} operation")
        changes = self.checkout_changes()
        outside = sorted({path for _, paths in changes for path in paths
                          if not is_output_path(path, self.relative_output)})
        if outside:
            self.status("awaiting_clean_checkout", outside_paths=outside,
                        message="Waiting for other checkout changes; none were staged or overwritten")
            return False
        return True

    def source_head(self):
        head = self.args.source_git_head
        if head is None:
            head = read_json(self.root / "hardware.json").get("source_git_head")
        if not isinstance(head, str) or not re.fullmatch(r"[0-9a-fA-F]{40}|[0-9a-fA-F]{64}", head):
            raise NeedsReview("A full source commit is required in hardware.json or --source-git-head")
        return head.lower()

    def benchmark_ready(self):
        if hashlib.sha256((self.root / "plan.toml").read_bytes()).hexdigest() != self.plan_sha256:
            raise NeedsReview("Benchmark plan changed while publication was waiting")
        try:
            progress = read_json(self.root / "status.json")
        except FileNotFoundError:
            self.status("awaiting_benchmark", message="Waiting for controller status")
            return False
        if progress.get("status") == "failed":
            raise NeedsReview("Benchmark controller failed; completed results were not published")
        if progress.get("status") != "complete":
            self.status("awaiting_benchmark", completed_cases=progress.get("completed_cases", 0),
                        message="Waiting for all benchmark cases and validation")
            return False
        summary = read_json(self.root / "summary.json")
        if (summary.get("winner_eligible") is not True or summary.get("valid_complete_cases") != 36
                or summary.get("plan_sha256") != self.plan_sha256):
            raise NeedsReview("Completed benchmark lacks an eligible, matching 36-case analysis")
        self.state.update(run_id=summary["run_id"], completed_cases=36)
        return True

    def publish_and_push(self):
        if not self.check_git_state():
            return False
        source_head = self.source_head()
        self.status("packaging", source_git_head=source_head, outside_paths=[])
        result = self.command([sys.executable, "-B", str(self.repo / "tools/publish_speed_comparison.py"),
                               "--input", str(self.root), "--output", str(self.output),
                               "--source-git-head", source_head])
        if result.returncode:
            raise NeedsReview("Strict result packaging failed; see publication.log")
        published_summary = read_json(self.output / "summary.json")
        if (published_summary.get("plan_sha256") != self.plan_sha256
                or published_summary.get("run_id") != self.state["run_id"]):
            raise NeedsReview("Published summary differs from the validated run")
        message = result_commit_message(published_summary, source_head)
        if not self.check_git_state():
            return False
        self.git("add", "--", self.relative_output)
        if not self.check_git_state():
            return False
        changed = self.git("diff", "--cached", "--quiet", "--", self.relative_output, allowed=(0, 1))
        if changed.returncode == 1:
            # --only constrains the commit even if another process stages an
            # unrelated file after our status check. No broad git add is used.
            self.git("commit", "--only", "--file=-", "--", self.relative_output, input_text=message)
        local_head = self.git("rev-parse", "HEAD").stdout.decode().strip()
        self.status("syncing", local_commit=local_head)
        if not self.check_git_state():
            return False
        if self.checkout_changes():
            self.status("awaiting_clean_checkout", message="Result files changed concurrently; retrying scoped publication")
            return False
        self.git("fetch", "origin", "main", network=True)
        if not self.check_git_state() or self.checkout_changes():
            self.status("awaiting_clean_checkout", message="Checkout changed during fetch; merge deferred")
            return False
        merge = self.git("merge", "--no-edit", "origin/main", allowed=(0, 1, 128))
        if merge.returncode:
            # Leave any merge conflict visible for review; do not abort/reset.
            raise NeedsReview("Merge of origin/main failed; no reset, rebase, or conflict overwrite was attempted")
        if not self.check_git_state() or self.checkout_changes():
            self.status("awaiting_clean_checkout", message="Checkout changed after merge; push deferred")
            return False
        pushed_head = self.git("rev-parse", "HEAD").stdout.decode().strip()
        self.git("push", "origin", "HEAD:main", network=True)
        remote_line = self.git("ls-remote", "origin", "refs/heads/main", network=True).stdout.decode().strip()
        remote_head = remote_line.split()[0] if remote_line else ""
        if remote_head != pushed_head:
            raise RetryNetwork("Remote main changed during verification; fetching and retrying")
        self.status("published", published_utc=utc_now(), local_commit=pushed_head,
                    remote_commit=remote_head, source_git_head=source_head,
                    message="Validated results committed and verified on origin/main")
        return True

    def run(self):
        import fcntl
        with (self.root / "publication.lock").open("a+") as lock:
            try:
                fcntl.flock(lock.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError as error:
                raise RuntimeError("Another publication watcher already owns this run") from error
            if self.status_path.exists():
                previous = read_json(self.status_path)
                if previous.get("status") == "published" and previous.get("plan_sha256") == self.plan_sha256:
                    return 0
                if previous.get("status") == "needs_review" and not self.args.resume_after_review:
                    raise RuntimeError("Publication requires review; relaunch with --resume-after-review once resolved")
            while True:
                try:
                    if self.benchmark_ready() and self.publish_and_push():
                        return 0
                    time.sleep(self.args.poll_seconds)
                except RetryNetwork as error:
                    self.status("retrying_sync", message=str(error), retry_seconds=self.args.retry_seconds)
                    time.sleep(self.args.retry_seconds)
                except (NeedsReview, ValueError, OSError, KeyError) as error:
                    self.status("needs_review", error=f"{type(error).__name__}: {error}")
                    self.log(f"Stopped for review: {error}")
                    return 2


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--repo", type=Path, default=REPO)
    parser.add_argument("--git-executable", default="/mnt/c/Program Files/Git/cmd/git.exe")
    parser.add_argument("--windows-repo", default="C:/DARIA_H23_PUBLISH")
    parser.add_argument("--source-git-head")
    parser.add_argument("--poll-seconds", type=int, default=30)
    parser.add_argument("--retry-seconds", type=int, default=60)
    parser.add_argument("--resume-after-review", action="store_true")
    args = parser.parse_args()
    if os.name != "posix":
        parser.error("Run this watcher inside WSL")
    if args.poll_seconds < 5 or args.retry_seconds < 30:
        parser.error("Polling must be at least 5 seconds and retries at least 30 seconds")
    return Watcher(args).run()


if __name__ == "__main__":
    raise SystemExit(main())
