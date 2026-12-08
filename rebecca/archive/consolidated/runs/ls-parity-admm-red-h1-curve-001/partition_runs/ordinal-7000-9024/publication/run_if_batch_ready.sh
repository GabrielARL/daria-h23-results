#!/usr/bin/env bash
set -euo pipefail

source_cases=/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/ls-parity-admm-red-h1-curve-001/cases
published_cases=/home/gabiel/Documents/GitHub/ls-parity-admm-red-h1-repeat-001-results/cases
publisher=/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/ls-parity-admm-red-h1-curve-001/partition_runs/ordinal-7000-9024/publication/publish_results.py

source_count=$(find "$source_cases" -type f -name completion.toml -print | wc -l)
published_count=$(find "$published_cases" -type f -name completion.toml -print | wc -l)
unpublished_count=$(
    comm -23 \
        <(find "$source_cases" -type f -name completion.toml -printf '%P\n' | sort) \
        <(find "$published_cases" -type f -name completion.toml -printf '%P\n' | sort) \
        | wc -l
)

# The count is only a cheap idle gate. The Python publisher still authenticates
# every selected case and enforces the exact 20-case transaction boundary.
if (( unpublished_count >= 20 )); then
    exec /usr/bin/python3.11 "$publisher" run
fi

printf 'No full 20-case batch ready: source=%s published=%s unpublished-local=%s\n' \
    "$source_count" "$published_count" "$unpublished_count"

