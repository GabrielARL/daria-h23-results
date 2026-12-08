#!/usr/bin/env bash
set -u

parent_pid="${1:?launcher PID is required}"
while kill -0 "$parent_pid" 2>/dev/null; do
    sleep 30
done

exec python3 \
    /mnt/c/Users/ARL/Documents/Codex/2026-12-03/run-this/work/N2048_CAMPAIGN.py \
    run >>/opt/daria-n2048-optgc-deadline-results/launcher-resume.log 2>&1
