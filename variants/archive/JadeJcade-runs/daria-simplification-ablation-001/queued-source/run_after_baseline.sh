#!/usr/bin/env bash
# Run the preregistered simplification ablations only after the baseline's
# authenticated terminal aggregation exists and the Route-3 lock is released.
set -euo pipefail
umask 027

readonly card_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
readonly baseline=/home/gabiel/Documents/GitHub/JadeJcade-runs/r3-pilot-temporal-robust-frequency-inactive-noise-major-red-h1-001/execution-001/campaign-exec-002
readonly snapshot="$baseline/source-snapshot"
readonly scaffold=/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/rebecca-fast-full-red-h1-curve-001-a3
readonly julia=/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia
readonly python=/usr/bin/python3.11
readonly source_sha=9930455301136f8bd4f6f9125698248f07bb909daaed2b89281ee086629821d2
readonly runner_sha=35b225f457459c7abe7446e0f66ef06796499b6e76af8d9c496bd7a798c9acec
readonly adapter_sha=ef68aab2e83366269c2cdf51211b1f09def65c066ba3354d421ef3fa1bc7525e
readonly cases_sha=a6c4680a08c7b0b0695c4e27b6f7007586493c1b18fb06cacca1e88218d32d64
readonly run_root=/home/gabiel/Documents/GitHub/JadeJcade-runs/daria-simplification-ablation-001
readonly cases="$run_root/frozen-cases.toml"
readonly lock=/tmp/jadejcade-r3-exclusive.lock

mkdir -p "$run_root"
exec > >(tee -a "$run_root/suite.log") 2>&1
echo "suite invoked at $(date --iso-8601=seconds)"

# The final completion file is the path-unit trigger.  Still acquire the same
# global lock: aggregation is written before the controller releases it.
exec 9>"$lock"
flock 9
echo "exclusive Route-3 lock acquired at $(date --iso-8601=seconds)"

readonly completion="$baseline/aggregation/final/completion.json"
readonly status="$baseline/controller/status.json"
if ! grep -Eq '"status": "complete_(passed|failed)"' "$completion"; then
  echo "baseline aggregation is not terminal"
  exit 70
fi
if ! grep -Eq '"state": "complete_(passed|failed)"' "$status" ||
   ! grep -Eq '"completed_cases": 9024' "$status" ||
   ! grep -Eq '"completed_chunks": 48' "$status"; then
  echo "baseline controller status is not the authenticated terminal population"
  exit 71
fi

readonly check_json="$run_root/baseline-check.json"
"$python" -B "$snapshot/campaign_controller.py" check --campaign "$baseline" > "$check_json"
if ! grep -Eq '"valid_atomic_cases": 9024' "$check_json" ||
   ! grep -Eq '"finished_chunks": 48' "$check_json" ||
   ! grep -Eq '"invalid_cases": \[\]' "$check_json" ||
   ! grep -Eq '"invalid_chunk_receipts": \[\]' "$check_json"; then
  echo "baseline controller integrity check failed"
  exit 72
fi

for artifact in summary.json frames.csv cells.csv diagnostics.json; do
  expected=$(sed -n "s/.*\"$artifact\": \"\([0-9a-f]\{64\}\)\".*/\1/p" "$completion")
  actual=$(sha256sum "$baseline/aggregation/final/$artifact" | cut -d ' ' -f 1)
  if [[ -z "$expected" || "$actual" != "$expected" ]]; then
    echo "baseline aggregation hash failed for $artifact"
    exit 73
  fi
done
echo "baseline terminal aggregation authenticated"

if [[ ! -e "$cases" ]]; then
  "$python" -B "$card_root/generate_cases.py" \
    --base "$snapshot/cases.toml" --out "$cases"
  chmod 0444 "$cases"
fi
if [[ "$(sha256sum "$cases" | cut -d ' ' -f 1)" != "$cases_sha" ]]; then
  echo "frozen ablation case registry differs"
  exit 74
fi

if [[ "$(sha256sum "$snapshot/candidate.jl" | cut -d ' ' -f 1)" != "$source_sha" ]]; then
  echo "frozen candidate source changed"
  exit 74
fi

readonly -a common_env=(
  JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1
  FFTW_NUM_THREADS=1 MKL_NUM_THREADS=1 BLIS_NUM_THREADS=1
  GOTO_NUM_THREADS=1 VECLIB_MAXIMUM_THREADS=1 NUMEXPR_NUM_THREADS=1
  OMP_DYNAMIC=FALSE MKL_DYNAMIC=FALSE
)
readonly -a common_config=(
  --config lambda=4 --config beta=0.8 --config rho=3
  --config temporal_weight=1 --config delta=0.926
  --config noise_subtraction=1
)

run_profile() {
  local attempt_id=$1
  local variant_root=$2
  local profile=$3
  local expected_variance=$4
  local frequency=$5
  local out="$variant_root/$profile"
  mkdir -p "$variant_root"
  if [[ -f "$out/completion.toml" ]]; then
    if ! "$python" -B - "$out/completion.toml" "$attempt_id" "$profile" \
        "$source_sha" "$expected_variance" "$frequency" <<'PY'
import sys, tomllib
path, attempt, profile, source, expected_variance, frequency = sys.argv[1:]
with open(path, "rb") as handle:
    completion = tomllib.load(handle)
expected_config = {
    "beta": 0.8,
    "delta": 0.926,
    "expected_variance_weight": float(expected_variance),
    "frequency_weight": float(frequency),
    "lambda": 4.0,
    "noise_subtraction": 1.0,
    "rho": 3.0,
    "temporal_weight": 1.0,
}
required = {
    "attempt_id": attempt,
    "profile": profile,
    "candidate_source_sha256": source,
    "candidate_config": expected_config,
}
if completion.get("status") not in ("complete_passed", "complete_rejected"):
    raise SystemExit(1)
if any(completion.get(key) != value for key, value in required.items()):
    raise SystemExit(1)
PY
    then
      echo "terminal profile identity differs: $out"
      return 76
    fi
    echo "reusing authenticated terminal profile $out"
    return 0
  fi
  if [[ -e "$out" ]]; then
    echo "refusing to replace nonterminal profile $out"
    return 75
  fi
  env "${common_env[@]}" \
    "$julia" --startup-file=no --history-file=no \
    --project="$scaffold/frozen/environment" \
    "$snapshot/run_profile.jl" \
    --campaign "$scaffold" \
    --candidate-source "$snapshot/candidate.jl" \
    --source-sha256 "$source_sha" \
    --attempt-id "$attempt_id" \
    "${common_config[@]}" \
    --config "expected_variance_weight=$expected_variance" \
    --config "frequency_weight=$frequency" \
    --cases "$cases" --profile "$profile" --out "$out" \
    > "$variant_root/$profile.log" 2>&1
  local code=$?
  # The frozen runner returns 2 when its older per-case DARIA gate rejects.
  # Our preregistered scorer uses the durable outputs and the explicit <=5%
  # simplification gates, so a terminal completion remains scoreable.
  if [[ $code -ne 0 && $code -ne 2 ]]; then
    echo "profile infrastructure failure: $attempt_id $profile exit=$code"
    return "$code"
  fi
  [[ -f "$out/completion.toml" ]]
}

score_profile() {
  local stage=$1
  local variant_root=$2
  local profile=$3
  local attempt_id=$4
  local expected_variance=$5
  local frequency=$6
  local report="$variant_root/$stage-score.json"
  if [[ -e "$report" ]]; then
    "$python" -B - "$report" "$variant_root/$profile/completion.toml" \
        "$attempt_id" <<'PY'
import hashlib, json, sys
report_path, completion_path, attempt = sys.argv[1:]
with open(report_path, encoding="utf-8") as handle:
    report = json.load(handle)
with open(completion_path, "rb") as handle:
    completion_hash = hashlib.sha256(handle.read()).hexdigest()
if report.get("passed") is not True:
    raise SystemExit(2)
if report.get("attempt_id") != attempt:
    raise SystemExit(76)
if report.get("profile_completion_sha256") != completion_hash:
    raise SystemExit(76)
PY
    return $?
  fi
  local -a baseline_arg=()
  if [[ "$stage" == slab376 ]]; then
    baseline_arg=(--baseline-campaign "$baseline")
  fi
  "$python" -B "$card_root/score_stage.py" \
    --stage "$stage" --profile "$variant_root/$profile" \
    --attempt-id "$attempt_id" --source-sha256 "$source_sha" \
    --runner-sha256 "$runner_sha" --adapter-sha256 "$adapter_sha" \
    --cases-sha256 "$cases_sha" \
    --expected-variance-weight "$expected_variance" \
    --frequency-weight "$frequency" \
    "${baseline_arg[@]}" --out "$report"
}

run_variant() {
  local label=$1
  local attempt_id=$2
  local expected_variance=$3
  local frequency=$4
  local variant_root="$run_root/$label"
  echo "starting $attempt_id"

  run_profile "$attempt_id" "$variant_root" ablation_anchor \
    "$expected_variance" "$frequency" || return $?
  score_profile anchor "$variant_root" ablation_anchor "$attempt_id" \
    "$expected_variance" "$frequency"
  local score_code=$?
  if [[ $score_code -ne 0 ]]; then
    echo "$attempt_id rejected at anchor"
    [[ $score_code -eq 2 ]] && return 2
    return "$score_code"
  fi

  run_profile "$attempt_id" "$variant_root" ablation_screen \
    "$expected_variance" "$frequency" || return $?
  score_profile screen "$variant_root" ablation_screen "$attempt_id" \
    "$expected_variance" "$frequency"
  score_code=$?
  if [[ $score_code -ne 0 ]]; then
    echo "$attempt_id rejected at screen"
    [[ $score_code -eq 2 ]] && return 2
    return "$score_code"
  fi

  run_profile "$attempt_id" "$variant_root" ablation_slab376 \
    "$expected_variance" "$frequency" || return $?
  score_profile slab376 "$variant_root" ablation_slab376 "$attempt_id" \
    "$expected_variance" "$frequency"
  score_code=$?
  if [[ $score_code -ne 0 ]]; then
    echo "$attempt_id rejected at 376-case slab"
    [[ $score_code -eq 2 ]] && return 2
    return "$score_code"
  fi
  echo "$attempt_id passed all simplification stages"
  return 0
}

set +e
run_variant no_frequency DARIA-SIMP-FREQ-001 1 0
freq_code=$?
run_variant no_expected_variance DARIA-SIMP-EV-001 0 0.2
ev_code=$?
if [[ $freq_code -ne 0 && $freq_code -ne 2 ]]; then
  echo "no-frequency infrastructure failure: exit=$freq_code"
  exit "$freq_code"
fi
if [[ $ev_code -ne 0 && $ev_code -ne 2 ]]; then
  echo "no-expected-variance infrastructure failure: exit=$ev_code"
  exit "$ev_code"
fi
combined_code=99
if [[ $freq_code -eq 0 && $ev_code -eq 0 ]]; then
  run_variant no_frequency_no_expected_variance DARIA-SIMP-FREQ-EV-001 0 0
  combined_code=$?
  if [[ $combined_code -ne 0 && $combined_code -ne 2 ]]; then
    echo "combined infrastructure failure: exit=$combined_code"
    exit "$combined_code"
  fi
fi
set -e

selected_label=baseline
selected_attempt=BASELINE-RETAINED
selected_expected_variance=1
selected_frequency=0.2
if [[ $combined_code -eq 0 ]]; then
  selected_label=no_frequency_no_expected_variance
  selected_attempt=DARIA-SIMP-FREQ-EV-001
  selected_expected_variance=0
  selected_frequency=0
elif [[ $freq_code -eq 0 ]]; then
  selected_label=no_frequency
  selected_attempt=DARIA-SIMP-FREQ-001
  selected_expected_variance=1
  selected_frequency=0
elif [[ $ev_code -eq 0 ]]; then
  selected_label=no_expected_variance
  selected_attempt=DARIA-SIMP-EV-001
  selected_expected_variance=0
  selected_frequency=0.2
fi

stage_tmp=$(mktemp "$run_root/.stage-completion.XXXXXX")
cat > "$stage_tmp" <<EOF
finished_utc=$(date --utc --iso-8601=seconds)
baseline_completion_sha256=$(sha256sum "$completion" | cut -d ' ' -f 1)
cases_sha256=$(sha256sum "$cases" | cut -d ' ' -f 1)
candidate_source_sha256=$source_sha
no_frequency_exit=$freq_code
no_expected_variance_exit=$ev_code
combined_exit=$combined_code
selected_label=$selected_label
selected_attempt=$selected_attempt
EOF
chmod 0444 "$stage_tmp"
mv -f "$stage_tmp" "$run_root/stage-completion.txt"
echo "stage selection: $selected_attempt"

if [[ "$selected_label" == baseline ]]; then
  suite_tmp=$(mktemp "$run_root/.suite-completion.XXXXXX")
  cat > "$suite_tmp" <<EOF
finished_utc=$(date --utc --iso-8601=seconds)
status=no_simplification_passed
selected_attempt=$selected_attempt
full_campaign=not_run
EOF
  chmod 0444 "$suite_tmp"
  mv -f "$suite_tmp" "$run_root/suite-completion.txt"
  echo "no simplification passed; retained baseline"
  exit 0
fi

readonly selected_root="$run_root/$selected_label"
readonly full_campaign="$run_root/full-campaign"
if [[ ! -e "$full_campaign" ]]; then
  "$python" -B "$card_root/prepare_selected_campaign.py" \
    --baseline-campaign "$baseline" \
    --variant-root "$selected_root" \
    --attempt-id "$selected_attempt" \
    --source-sha256 "$source_sha" \
    --expected-variance-weight "$selected_expected_variance" \
    --frequency-weight "$selected_frequency" \
    --experiment-card "$card_root/EXPERIMENT_CARD.md" \
    --out "$full_campaign"
else
  "$python" -B - "$full_campaign/campaign.toml" "$selected_attempt" \
      "$source_sha" "$selected_expected_variance" "$selected_frequency" <<'PY'
import sys, tomllib
path, attempt, source, expected_variance, frequency = sys.argv[1:]
with open(path, "rb") as handle:
    manifest = tomllib.load(handle)
expected_config = {
    "beta": 0.8,
    "delta": 0.926,
    "expected_variance_weight": float(expected_variance),
    "frequency_weight": float(frequency),
    "lambda": 4.0,
    "noise_subtraction": 1.0,
    "rho": 3.0,
    "temporal_weight": 1.0,
}
if manifest.get("attempt_id") != attempt:
    raise SystemExit("prepared full-campaign attempt differs")
if manifest.get("candidate", {}).get("sha256") != source:
    raise SystemExit("prepared full-campaign source differs")
if manifest.get("candidate", {}).get("config") != expected_config:
    raise SystemExit("prepared full-campaign configuration differs")
PY
fi

# The frozen controller acquires this same lock nonblockingly.  Release the
# suite's staging lock immediately before handing ownership to the controller.
flock -u 9
exec 9>&-
echo "released suite lock; handing off to selected full campaign"

full_completion="$full_campaign/aggregation/final/completion.json"
if [[ ! -f "$full_completion" ]]; then
  controller_command=run
  [[ -f "$full_campaign/controller/plan.json" ]] && controller_command=resume
  set +e
  "$python" -B "$full_campaign/source-snapshot/campaign_controller.py" \
    "$controller_command" --campaign "$full_campaign" \
    > "$run_root/full-controller.log" 2>&1
  controller_code=$?
  set -e
  if [[ $controller_code -ne 0 && $controller_code -ne 2 ]]; then
    echo "selected full-campaign infrastructure failure: exit=$controller_code"
    exit "$controller_code"
  fi
  if [[ ! -f "$full_completion" ]]; then
    echo "selected full campaign ended without terminal aggregation"
    exit 77
  fi
else
  controller_code=99
  echo "reusing terminal selected full campaign"
fi

readonly full_check="$run_root/full-campaign-check.json"
"$python" -B "$full_campaign/source-snapshot/campaign_controller.py" \
  check --campaign "$full_campaign" > "$full_check"
if ! grep -Eq '"valid_atomic_cases": 9024' "$full_check" ||
   ! grep -Eq '"finished_chunks": 48' "$full_check" ||
   ! grep -Eq '"invalid_cases": \[\]' "$full_check" ||
   ! grep -Eq '"invalid_chunk_receipts": \[\]' "$full_check"; then
  echo "selected full-campaign integrity check failed"
  exit 78
fi

readonly full_score="$run_root/full-score.json"
set +e
if [[ -f "$full_score" ]]; then
  "$python" -B - "$full_score" "$full_completion" "$completion" \
      "$selected_attempt" "$source_sha" "$selected_expected_variance" \
      "$selected_frequency" <<'PY'
import hashlib, json, sys
report_path, candidate_completion, baseline_completion, attempt, source, \
    expected_variance, frequency = sys.argv[1:]
with open(report_path, encoding="utf-8") as handle:
    report = json.load(handle)
def digest(path):
    with open(path, "rb") as handle:
        return hashlib.sha256(handle.read()).hexdigest()
if report.get("candidate_completion_sha256") != digest(candidate_completion):
    raise SystemExit(76)
if report.get("baseline_completion_sha256") != digest(baseline_completion):
    raise SystemExit(76)
expected_config = {
    "beta": 0.8,
    "delta": 0.926,
    "expected_variance_weight": float(expected_variance),
    "frequency_weight": float(frequency),
    "lambda": 4.0,
    "noise_subtraction": 1.0,
    "rho": 3.0,
    "temporal_weight": 1.0,
}
if report.get("attempt_id") != attempt:
    raise SystemExit(76)
if report.get("candidate_source_sha256") != source:
    raise SystemExit(76)
if report.get("candidate_config") != expected_config:
    raise SystemExit(76)
raise SystemExit(0 if report.get("passed") is True else 2)
PY
  full_score_code=$?
else
  "$python" -B "$card_root/score_full_campaign.py" \
    --candidate-campaign "$full_campaign" \
    --baseline-campaign "$baseline" \
    --attempt-id "$selected_attempt" --source-sha256 "$source_sha" \
    --expected-variance-weight "$selected_expected_variance" \
    --frequency-weight "$selected_frequency" --out "$full_score"
  full_score_code=$?
fi
set -e
if [[ $full_score_code -ne 0 && $full_score_code -ne 2 ]]; then
  echo "full paired score infrastructure failure: exit=$full_score_code"
  exit "$full_score_code"
fi

suite_status=selected_full_failed_five_percent_gate
[[ $full_score_code -eq 0 ]] && suite_status=selected_full_passed
suite_tmp=$(mktemp "$run_root/.suite-completion.XXXXXX")
cat > "$suite_tmp" <<EOF
finished_utc=$(date --utc --iso-8601=seconds)
status=$suite_status
selected_attempt=$selected_attempt
selected_label=$selected_label
controller_exit=$controller_code
full_score_exit=$full_score_code
full_campaign=$full_campaign
full_completion_sha256=$(sha256sum "$full_completion" | cut -d ' ' -f 1)
full_score_sha256=$(sha256sum "$full_score" | cut -d ' ' -f 1)
EOF
chmod 0444 "$suite_tmp"
mv -f "$suite_tmp" "$run_root/suite-completion.txt"
echo "ablation suite finished with $suite_status at $(date --iso-8601=seconds)"
exit 0

