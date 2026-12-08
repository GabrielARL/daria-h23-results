#!/usr/bin/env bash
set -euo pipefail

unset BASH_ENV ENV CDPATH GLOBIGNORE
umask 077

upstream_service=gbpe-r3-cajode-rho-beta-coded-curve-red-013r1.service
upstream_run=/home/gabiel/Documents/GitHub/GBPE/runs/R3-CAJODE-RHO-BETA-CODED-CURVE-013R1
snapshot_root="$upstream_run/source-snapshot"
runner="$snapshot_root/source/experiments/cajode_rho_beta_coded_curve_red_013/run_curve_red_013.jl"
project=/home/gabiel/Documents/GitHub/CAJODE_simulations-worktrees/rq3-gbpe-1111-joint-c-red-curve-005-20261117
julia=/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia
speed_launcher=/home/gabiel/Documents/GitHub/CAJODE_simulations-worktrees/r3-cajode-paper-fill-speed-s3-005-20261121/scripts/launch_paper_curve_completion_s3.sh
lock_path=/tmp/jadejcade-r3-exclusive.lock
lock_identity=2051:5268617

[[ -f "$lock_path" && ! -L "$lock_path" ]]
[[ "$(/usr/bin/stat -Lc '%d:%i' "$lock_path")" == "$lock_identity" ]]
exec 9<>"$lock_path"
[[ "$(/usr/bin/stat -Lc '%d:%i' /proc/self/fd/9)" == "$lock_identity" ]]

/usr/bin/printf 'Queued behind %s at %s\n' \
    "$upstream_service" "$(/usr/bin/date --iso-8601=seconds)"
/usr/bin/flock --exclusive 9
/usr/bin/printf 'Acquired Route-3 handoff lock at %s\n' \
    "$(/usr/bin/date --iso-8601=seconds)"

# The upstream wrapper holds this same lock through aggregation and plotting.
# Give systemd a short interval to publish its terminal state after the lock
# closes; the immutable terminal artifacts remain the authoritative fallback
# if the transient upstream unit has already been collected.
for _ in $(/usr/bin/seq 1 30); do
    active=$(/usr/bin/systemctl --user show "$upstream_service" \
        --property=ActiveState --value 2>/dev/null || true)
    case "$active" in
        active|activating|deactivating|reloading)
            /usr/bin/sleep 1
            ;;
        *)
            break
            ;;
    esac
done

load=$(/usr/bin/systemctl --user show "$upstream_service" \
    --property=LoadState --value 2>/dev/null || true)
active=$(/usr/bin/systemctl --user show "$upstream_service" \
    --property=ActiveState --value 2>/dev/null || true)
if [[ "$load" == loaded ]]; then
    result=$(/usr/bin/systemctl --user show "$upstream_service" \
        --property=Result --value)
    exit_status=$(/usr/bin/systemctl --user show "$upstream_service" \
        --property=ExecMainStatus --value)
    [[ "$active" == inactive && "$result" == success && "$exit_status" == 0 ]]
else
    [[ "$load" == not-found ]]
fi

artifacts=(
    "$upstream_run/COMPLETED.toml"
    "$upstream_run/aggregate.toml"
    "$upstream_run/aggregate_pooled.csv"
    "$upstream_run/aggregate_by_path.csv"
    "$upstream_run/trained_vs_untrained_ber.pdf"
    "$upstream_run/trained_vs_untrained_ber.png"
)
for artifact in "${artifacts[@]}"; do
    [[ -f "$artifact" && ! -L "$artifact" && -s "$artifact" ]]
done

[[ -f "$snapshot_root/MANIFEST.sha256" && \
   ! -L "$snapshot_root/MANIFEST.sha256" ]]
[[ "$(/usr/bin/sha256sum "$snapshot_root/MANIFEST.sha256" | \
    /usr/bin/cut -d' ' -f1)" == \
   8f72ec5e15ab99b771f200cf2e56516d121dbce3f2fdfeecdbbbe43e9c05c5ca ]]
(
    cd "$snapshot_root"
    /usr/bin/sha256sum -c MANIFEST.sha256
)

export GBPE_ROOT=/home/gabiel/Documents/GitHub/GBPE
export RED013R1_PRELAUNCH_BINDING_SHA256=c74958f7c9261c7d7a775c8c68d83e1b6d01d1e9b755cf02e0aa86fd22a3b7f9
export RED013R1_SOURCE_MANIFEST_SHA256=8f72ec5e15ab99b771f200cf2e56516d121dbce3f2fdfeecdbbbe43e9c05c5ca
export JULIA_NUM_THREADS=1
export OPENBLAS_NUM_THREADS=1
export OMP_NUM_THREADS=1
export MKL_NUM_THREADS=1
export FFTW_NUM_THREADS=1

"$julia" --threads=1 --startup-file=no --depwarn=no \
    --project="$project" "$runner" aggregate "$upstream_run"
[[ "$(/usr/bin/file --brief --mime-type \
    "$upstream_run/trained_vs_untrained_ber.png")" == image/png ]]
/usr/bin/pdfinfo "$upstream_run/trained_vs_untrained_ber.pdf" >/dev/null

[[ -f "$speed_launcher" && ! -L "$speed_launcher" && -x "$speed_launcher" ]]
/usr/bin/printf 'RED-013R1 authenticated; releasing handoff lock at %s\n' \
    "$(/usr/bin/date --iso-8601=seconds)"
/usr/bin/flock --unlock 9
exec 9>&-
exec "$speed_launcher"
