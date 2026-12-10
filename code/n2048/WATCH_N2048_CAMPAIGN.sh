#!/usr/bin/env bash
set -u

parent_pid="${1:-}"
if [[ -n "$parent_pid" ]]; then
    while kill -0 "$parent_pid" 2>/dev/null; do
        sleep 30
    done
fi

log=/opt/daria-n2048-optgc-deadline-results/launcher-resume.log
while [[ ! -f /opt/daria-n2048-optgc-deadline-results/campaign-completion.json ]]; do
    printf '%s restarting N=2048 launcher\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >>"$log"
    python3 \
        /mnt/c/Users/ARL/Documents/Codex/2026-12-03/run-this/work/N2048_CAMPAIGN.py \
        run >>"$log" 2>&1
    code=$?
    printf '%s launcher exited %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$code" >>"$log"
    [[ -f /opt/daria-n2048-optgc-deadline-results/campaign-completion.json ]] && exit 0
    sleep 30
done
