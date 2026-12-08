#!/usr/bin/env bash
set -euo pipefail

source_root=/home/gabiel/Documents/GitHub/CAJODE_simulations-worktrees/daria-n2048-r14-3pilot-speed02-001-20261130
run_root=/home/gabiel/Documents/GitHub/JadeJcade-runs/daria-n2048-r14-3pilot-speed02-001
plan_dir="$run_root/plan"
data_root=/home/gabiel/Documents/GitHub/Juna/JunaCore/experiments/2026-08-01-red-lite-search/data
julia=/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia
service=daria-n2048-r14-3pilot-speed02-001.service
controller="$source_root/scripts/daria_speed02_matrix_controller.py"

usage() {
    printf '%s\n' \
        'Usage: launch_daria_speed02_matrix.sh [options]' \
        '  --run-root PATH' \
        '  --plan-dir PATH' \
        '  --data-root PATH' \
        '  --julia PATH'
}

while [[ "$#" -gt 0 ]]; do
    case "$1" in
        --run-root)
            [[ "$#" -ge 2 ]] || { usage >&2; exit 2; }
            run_root=$2
            shift 2
            ;;
        --plan-dir)
            [[ "$#" -ge 2 ]] || { usage >&2; exit 2; }
            plan_dir=$2
            shift 2
            ;;
        --data-root)
            [[ "$#" -ge 2 ]] || { usage >&2; exit 2; }
            data_root=$2
            shift 2
            ;;
        --julia)
            [[ "$#" -ge 2 ]] || { usage >&2; exit 2; }
            julia=$2
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            printf 'Unknown option: %s\n' "$1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

state=$(systemctl --user show "$service" --property=ActiveState --value 2>/dev/null || true)
case "$state" in
    ""|inactive|failed) ;;
    *)
        printf 'Refusing to launch while %s is %s\n' "$service" "$state" >&2
        exit 1
        ;;
esac

/usr/bin/python3.11 "$controller" --status \
    --run-root "$run_root" --plan-dir "$plan_dir" \
    --data-root "$data_root" --julia "$julia"
install -d -m 700 "$run_root/_controller"

exec systemd-run --user \
    --unit="$service" \
    --description='Sequential DARIA SPEED-02 N2048 rate-1/4 12-pair three-pilot matrix' \
    --setenv=JULIA_NUM_THREADS=1 \
    --setenv=OPENBLAS_NUM_THREADS=1 \
    --setenv=OMP_NUM_THREADS=1 \
    --setenv=MKL_NUM_THREADS=1 \
    --setenv=FFTW_NUM_THREADS=1 \
    --setenv=JULIA_HEAP_SIZE_HINT=2G \
    --property=Type=exec \
    --property=Nice=5 \
    --property=Restart=no \
    --property=KillMode=control-group \
    --property=TimeoutStopSec=120 \
    --property=UMask=0077 \
    --property="WorkingDirectory=$source_root" \
    --property="StandardOutput=append:$run_root/_controller/service.log" \
    --property="StandardError=append:$run_root/_controller/service.log" \
    /usr/bin/python3.11 -u "$controller" --run \
    --run-root "$run_root" --plan-dir "$plan_dir" \
    --data-root "$data_root" --julia "$julia"
