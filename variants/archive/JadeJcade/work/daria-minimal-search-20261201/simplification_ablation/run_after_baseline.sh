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

release_suite_lock() {
  flock -u 9
  exec 9>&-
}

acquire_suite_lock() {
  exec 9>"$lock"
  flock 9
}

receipt_has_fields() {
  local receipt=$1
  shift
  local field
  [[ -f "$receipt" ]] || return 1
  [[ $(wc -l < "$receipt") -eq $(($# + 1)) ]] || return 1
  grep -Eq '^finished_utc=[0-9]{4}-[0-9]{2}-[0-9]{2}T' "$receipt" || return 1
  for field in "$@"; do
    grep -Fxq -- "$field" "$receipt" || return 1
  done
}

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
  --config lambda=4 --config rho=3
)

run_profile() {
  local attempt_id=$1
  local variant_root=$2
  local profile=$3
  local beta=$4
  local expected_variance=$5
  local temporal=$6
  local delta=$7
  local frequency=$8
  local noise=$9
  local out="$variant_root/$profile"
  mkdir -p "$variant_root"
  if [[ -f "$out/completion.toml" ]]; then
    if ! "$python" -B - "$out/completion.toml" "$attempt_id" "$profile" \
        "$source_sha" "$beta" "$expected_variance" "$temporal" "$delta" \
        "$frequency" "$noise" <<'PY'
import sys, tomllib
path, attempt, profile, source, beta, expected_variance, temporal, delta, \
    frequency, noise = sys.argv[1:]
with open(path, "rb") as handle:
    completion = tomllib.load(handle)
expected_config = {
    "beta": float(beta),
    "expected_variance_weight": float(expected_variance),
    "frequency_weight": float(frequency),
    "lambda": 4.0,
    "noise_subtraction": float(noise),
    "rho": 3.0,
    "temporal_weight": float(temporal),
}
if delta != "default":
    expected_config["delta"] = float(delta)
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
  local -a delta_config=()
  if [[ "$delta" != default ]]; then
    delta_config=(--config "delta=$delta")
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
    --config "beta=$beta" \
    --config "expected_variance_weight=$expected_variance" \
    --config "temporal_weight=$temporal" \
    "${delta_config[@]}" \
    --config "frequency_weight=$frequency" \
    --config "noise_subtraction=$noise" \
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
  local beta=$5
  local expected_variance=$6
  local temporal=$7
  local delta=$8
  local frequency=$9
  local noise=${10}
  local report="$variant_root/$stage-score.json"
  if [[ -e "$report" ]]; then
    "$python" -B - "$report" "$variant_root/$profile/completion.toml" \
        "$attempt_id" "$profile" "$source_sha" "$beta" \
        "$expected_variance" "$temporal" "$delta" "$frequency" \
        "$noise" <<'PY'
import hashlib, json, sys
report_path, completion_path, attempt, profile, source, \
    beta, expected_variance, temporal, delta, frequency, noise = sys.argv[1:]
with open(report_path, encoding="utf-8") as handle:
    report = json.load(handle)
with open(completion_path, "rb") as handle:
    completion_hash = hashlib.sha256(handle.read()).hexdigest()
expected_config = {
    "beta": float(beta),
    "expected_variance_weight": float(expected_variance),
    "frequency_weight": float(frequency),
    "lambda": 4.0,
    "noise_subtraction": float(noise),
    "rho": 3.0,
    "temporal_weight": float(temporal),
}
if delta != "default":
    expected_config["delta"] = float(delta)
required = {
    "attempt_id": attempt,
    "profile": profile,
    "candidate_source_sha256": source,
    "candidate_config": expected_config,
    "profile_completion_sha256": completion_hash,
}
if any(report.get(key) != value for key, value in required.items()):
    raise SystemExit(76)
if report.get("passed") is True:
    raise SystemExit(0)
if report.get("passed") is False:
    raise SystemExit(2)
raise SystemExit(76)
PY
    return $?
  fi
  local -a baseline_arg=()
  if [[ "$stage" == slab376 ]]; then
    baseline_arg=(--baseline-campaign "$baseline")
  fi
  local -a delta_arg=()
  if [[ "$delta" != default ]]; then
    delta_arg=(--delta "$delta")
  fi
  "$python" -B "$card_root/score_stage.py" \
    --stage "$stage" --profile "$variant_root/$profile" \
    --attempt-id "$attempt_id" --source-sha256 "$source_sha" \
    --runner-sha256 "$runner_sha" --adapter-sha256 "$adapter_sha" \
    --cases-sha256 "$cases_sha" \
    --beta "$beta" \
    --expected-variance-weight "$expected_variance" \
    --temporal-weight "$temporal" \
    "${delta_arg[@]}" \
    --frequency-weight "$frequency" \
    --noise-subtraction "$noise" \
    "${baseline_arg[@]}" --out "$report"
}

run_variant() {
  local label=$1
  local attempt_id=$2
  local beta=$3
  local expected_variance=$4
  local temporal=$5
  local delta=$6
  local frequency=$7
  local noise=$8
  local variant_root="$run_root/$label"
  echo "starting $attempt_id"

  run_profile "$attempt_id" "$variant_root" ablation_anchor \
    "$beta" "$expected_variance" "$temporal" "$delta" "$frequency" \
    "$noise" || return $?
  score_profile anchor "$variant_root" ablation_anchor "$attempt_id" \
    "$beta" "$expected_variance" "$temporal" "$delta" "$frequency" \
    "$noise"
  local score_code=$?
  if [[ $score_code -ne 0 ]]; then
    echo "$attempt_id rejected at anchor"
    [[ $score_code -eq 2 ]] && return 2
    return "$score_code"
  fi

  run_profile "$attempt_id" "$variant_root" ablation_screen \
    "$beta" "$expected_variance" "$temporal" "$delta" "$frequency" \
    "$noise" || return $?
  score_profile screen "$variant_root" ablation_screen "$attempt_id" \
    "$beta" "$expected_variance" "$temporal" "$delta" "$frequency" \
    "$noise"
  score_code=$?
  if [[ $score_code -ne 0 ]]; then
    echo "$attempt_id rejected at screen"
    [[ $score_code -eq 2 ]] && return 2
    return "$score_code"
  fi

  run_profile "$attempt_id" "$variant_root" ablation_slab376 \
    "$beta" "$expected_variance" "$temporal" "$delta" "$frequency" \
    "$noise" || return $?
  score_profile slab376 "$variant_root" ablation_slab376 "$attempt_id" \
    "$beta" "$expected_variance" "$temporal" "$delta" "$frequency" \
    "$noise"
  score_code=$?
  if [[ $score_code -ne 0 && $score_code -ne 2 ]]; then
    echo "$attempt_id slab-scoring infrastructure failure: exit=$score_code"
    return "$score_code"
  fi
  if [[ $score_code -eq 0 ]]; then
    echo "$attempt_id met the diagnostic 376-case threshold"
  else
    echo "$attempt_id missed the diagnostic 376-case threshold; full-population eligibility is unchanged"
  fi
  echo "$attempt_id passed the integrity stages and is eligible for the full campaign"
  return 0
}

set +e
run_variant two_term DARIA-SIMP-TWO-TERM-001 0 0 0 default 0 0
two_term_code=$?
if [[ $two_term_code -ne 0 && $two_term_code -ne 2 ]]; then
  echo "two-term infrastructure failure: exit=$two_term_code"
  exit "$two_term_code"
fi
run_variant beta_only DARIA-SIMP-BETA-ONLY-001 0.8 0 0 default 0 0
beta_only_code=$?
if [[ $beta_only_code -ne 0 && $beta_only_code -ne 2 ]]; then
  echo "beta-only infrastructure failure: exit=$beta_only_code"
  exit "$beta_only_code"
fi
run_variant temporal_only DARIA-SIMP-TEMPORAL-ONLY-001 0 0 1 default 0 1
temporal_only_code=$?
if [[ $temporal_only_code -ne 0 && $temporal_only_code -ne 2 ]]; then
  echo "temporal-only infrastructure failure: exit=$temporal_only_code"
  exit "$temporal_only_code"
fi
run_variant quadratic_core DARIA-SIMP-QUADRATIC-CORE-001 \
  0.8 0 1 default 0 1
quadratic_core_code=$?
if [[ $quadratic_core_code -ne 0 && $quadratic_core_code -ne 2 ]]; then
  echo "quadratic-core infrastructure failure: exit=$quadratic_core_code"
  exit "$quadratic_core_code"
fi
run_variant robust_core DARIA-SIMP-FREQ-EV-001 0.8 0 1 0.926 0 1
robust_core_code=$?
if [[ $robust_core_code -ne 0 && $robust_core_code -ne 2 ]]; then
  echo "robust-core infrastructure failure: exit=$robust_core_code"
  exit "$robust_core_code"
fi
run_variant no_frequency DARIA-SIMP-FREQ-001 0.8 1 1 0.926 0 1
freq_code=$?
if [[ $freq_code -ne 0 && $freq_code -ne 2 ]]; then
  echo "no-frequency infrastructure failure: exit=$freq_code"
  exit "$freq_code"
fi
run_variant no_expected_variance DARIA-SIMP-EV-001 0.8 0 1 0.926 0.2 1
ev_code=$?
if [[ $ev_code -ne 0 && $ev_code -ne 2 ]]; then
  echo "no-expected-variance infrastructure failure: exit=$ev_code"
  exit "$ev_code"
fi
set -e

slab_diagnostic_state() {
  local report=$1
  if [[ ! -f "$report" ]]; then
    echo not_run
    return 0
  fi
  "$python" -B - "$report" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as handle:
    report = json.load(handle)
value = report.get("passed")
if value is True:
    print("true")
elif value is False:
    print("false")
else:
    raise SystemExit("slab score has no Boolean passed field")
PY
}

two_term_slab_diagnostic=$(slab_diagnostic_state \
  "$run_root/two_term/slab376-score.json")
beta_only_slab_diagnostic=$(slab_diagnostic_state \
  "$run_root/beta_only/slab376-score.json")
temporal_only_slab_diagnostic=$(slab_diagnostic_state \
  "$run_root/temporal_only/slab376-score.json")
quadratic_core_slab_diagnostic=$(slab_diagnostic_state \
  "$run_root/quadratic_core/slab376-score.json")
robust_core_slab_diagnostic=$(slab_diagnostic_state \
  "$run_root/robust_core/slab376-score.json")
no_frequency_slab_diagnostic=$(slab_diagnostic_state \
  "$run_root/no_frequency/slab376-score.json")
no_expected_variance_slab_diagnostic=$(slab_diagnostic_state \
  "$run_root/no_expected_variance/slab376-score.json")

declare -a qualified_labels=()
declare -a qualified_attempts=()
declare -a qualified_beta=()
declare -a qualified_expected_variance=()
declare -a qualified_temporal=()
declare -a qualified_delta=()
declare -a qualified_frequency=()
declare -a qualified_noise=()

append_qualified() {
  local code=$1
  local label=$2
  local attempt=$3
  local beta=$4
  local expected_variance=$5
  local temporal=$6
  local delta=$7
  local frequency=$8
  local noise=$9
  [[ $code -eq 0 ]] || return 0
  qualified_labels+=("$label")
  qualified_attempts+=("$attempt")
  qualified_beta+=("$beta")
  qualified_expected_variance+=("$expected_variance")
  qualified_temporal+=("$temporal")
  qualified_delta+=("$delta")
  qualified_frequency+=("$frequency")
  qualified_noise+=("$noise")
}

# This is the preregistered reader-facing simplicity order. Every candidate
# received its own independent 376-case slab before this list was constructed,
# but slab performance does not control full-population eligibility.
append_qualified "$two_term_code" two_term DARIA-SIMP-TWO-TERM-001 \
  0 0 0 default 0 0
append_qualified "$beta_only_code" beta_only DARIA-SIMP-BETA-ONLY-001 \
  0.8 0 0 default 0 0
append_qualified "$temporal_only_code" temporal_only \
  DARIA-SIMP-TEMPORAL-ONLY-001 0 0 1 default 0 1
append_qualified "$quadratic_core_code" quadratic_core \
  DARIA-SIMP-QUADRATIC-CORE-001 0.8 0 1 default 0 1
append_qualified "$robust_core_code" robust_core DARIA-SIMP-FREQ-EV-001 \
  0.8 0 1 0.926 0 1
append_qualified "$freq_code" no_frequency DARIA-SIMP-FREQ-001 \
  0.8 1 1 0.926 0 1
append_qualified "$ev_code" no_expected_variance DARIA-SIMP-EV-001 \
  0.8 0 1 0.926 0.2 1
qualified_csv=none
if [[ ${#qualified_attempts[@]} -gt 0 ]]; then
  qualified_csv=$(IFS=,; echo "${qualified_attempts[*]}")
fi

readonly stage_receipt="$run_root/stage-completion.txt"
readonly baseline_completion_sha=$(sha256sum "$completion" | cut -d ' ' -f 1)
readonly actual_cases_sha=$(sha256sum "$cases" | cut -d ' ' -f 1)
readonly -a stage_fields=(
  "baseline_completion_sha256=$baseline_completion_sha"
  "cases_sha256=$actual_cases_sha"
  "candidate_source_sha256=$source_sha"
  "two_term_exit=$two_term_code"
  "beta_only_exit=$beta_only_code"
  "temporal_only_exit=$temporal_only_code"
  "quadratic_core_exit=$quadratic_core_code"
  "robust_core_exit=$robust_core_code"
  "no_frequency_exit=$freq_code"
  "no_expected_variance_exit=$ev_code"
  "two_term_slab_within_five_percent=$two_term_slab_diagnostic"
  "beta_only_slab_within_five_percent=$beta_only_slab_diagnostic"
  "temporal_only_slab_within_five_percent=$temporal_only_slab_diagnostic"
  "quadratic_core_slab_within_five_percent=$quadratic_core_slab_diagnostic"
  "robust_core_slab_within_five_percent=$robust_core_slab_diagnostic"
  "no_frequency_slab_within_five_percent=$no_frequency_slab_diagnostic"
  "no_expected_variance_slab_within_five_percent=$no_expected_variance_slab_diagnostic"
  "slab_performance_controls_full_eligibility=false"
  "full_eligibility_basis=authenticated_anchor_screen_and_completed_slab"
  "qualified_full_candidates=$qualified_csv"
  "full_campaign_order=two_term_then_beta_only_then_temporal_only_then_quadratic_core_then_robust_core_then_no_frequency_then_no_expected_variance"
)
if [[ -e "$stage_receipt" ]]; then
  if ! receipt_has_fields "$stage_receipt" "${stage_fields[@]}"; then
    echo "existing stage receipt differs from the authenticated stage result"
    exit 76
  fi
  echo "reusing immutable stage receipt"
else
  stage_tmp=$(mktemp "$run_root/.stage-completion.XXXXXX")
  cat > "$stage_tmp" <<EOF
finished_utc=$(date --utc --iso-8601=seconds)
baseline_completion_sha256=$baseline_completion_sha
cases_sha256=$actual_cases_sha
candidate_source_sha256=$source_sha
two_term_exit=$two_term_code
beta_only_exit=$beta_only_code
temporal_only_exit=$temporal_only_code
quadratic_core_exit=$quadratic_core_code
robust_core_exit=$robust_core_code
no_frequency_exit=$freq_code
no_expected_variance_exit=$ev_code
two_term_slab_within_five_percent=$two_term_slab_diagnostic
beta_only_slab_within_five_percent=$beta_only_slab_diagnostic
temporal_only_slab_within_five_percent=$temporal_only_slab_diagnostic
quadratic_core_slab_within_five_percent=$quadratic_core_slab_diagnostic
robust_core_slab_within_five_percent=$robust_core_slab_diagnostic
no_frequency_slab_within_five_percent=$no_frequency_slab_diagnostic
no_expected_variance_slab_within_five_percent=$no_expected_variance_slab_diagnostic
slab_performance_controls_full_eligibility=false
full_eligibility_basis=authenticated_anchor_screen_and_completed_slab
qualified_full_candidates=$qualified_csv
full_campaign_order=two_term_then_beta_only_then_temporal_only_then_quadratic_core_then_robust_core_then_no_frequency_then_no_expected_variance
EOF
  chmod 0444 "$stage_tmp"
  mv "$stage_tmp" "$stage_receipt"
fi
echo "full-campaign eligibility order: $qualified_csv"

if [[ ${#qualified_attempts[@]} -eq 0 ]]; then
  readonly suite_receipt="$run_root/suite-completion.txt"
  readonly -a suite_fields=(
    "status=no_simplification_integrity_eligible"
    "selected_attempt=BASELINE-RETAINED"
    "full_campaign=not_run"
    "selected_completion_sha256=$baseline_completion_sha"
  )
  if [[ -e "$suite_receipt" ]]; then
    if ! receipt_has_fields "$suite_receipt" "${suite_fields[@]}"; then
      echo "existing suite receipt differs"
      exit 76
    fi
  else
    suite_tmp=$(mktemp "$run_root/.suite-completion.XXXXXX")
    cat > "$suite_tmp" <<EOF
finished_utc=$(date --utc --iso-8601=seconds)
status=no_simplification_integrity_eligible
selected_attempt=BASELINE-RETAINED
full_campaign=not_run
selected_completion_sha256=$baseline_completion_sha
EOF
    chmod 0444 "$suite_tmp"
    mv "$suite_tmp" "$suite_receipt"
  fi
  echo "no simplification passed the integrity stages; retained baseline"
  exit 0
fi

verify_prepared_campaign() {
  local campaign=$1
  local attempt=$2
  local beta=$3
  local expected_variance=$4
  local temporal=$5
  local delta=$6
  local frequency=$7
  local noise=$8
  "$python" -B - "$campaign/campaign.toml" "$attempt" \
      "$source_sha" "$beta" "$expected_variance" "$temporal" "$delta" \
      "$frequency" "$noise" <<'PY'
import sys, tomllib
path, attempt, source, beta, expected_variance, temporal, delta, frequency, \
    noise = sys.argv[1:]
with open(path, "rb") as handle:
    manifest = tomllib.load(handle)
expected_config = {
    "beta": float(beta),
    "expected_variance_weight": float(expected_variance),
    "frequency_weight": float(frequency),
    "lambda": 4.0,
    "noise_subtraction": float(noise),
    "rho": 3.0,
    "temporal_weight": float(temporal),
}
if delta != "default":
    expected_config["delta"] = float(delta)
if manifest.get("attempt_id") != attempt:
    raise SystemExit("prepared full-campaign attempt differs")
if manifest.get("candidate", {}).get("sha256") != source:
    raise SystemExit("prepared full-campaign source differs")
if manifest.get("candidate", {}).get("config") != expected_config:
    raise SystemExit("prepared full-campaign configuration differs")
PY
}

prepare_full_campaign() {
  local label=$1
  local attempt=$2
  local beta=$3
  local expected_variance=$4
  local temporal=$5
  local delta=$6
  local frequency=$7
  local noise=$8
  local campaign=$9
  local -a delta_arg=()
  if [[ "$delta" != default ]]; then
    delta_arg=(--delta "$delta")
  fi
  if [[ ! -e "$campaign" ]]; then
    "$python" -B "$card_root/prepare_selected_campaign.py" \
      --baseline-campaign "$baseline" \
      --variant-root "$run_root/$label" \
      --attempt-id "$attempt" \
      --source-sha256 "$source_sha" \
      --beta "$beta" \
      --expected-variance-weight "$expected_variance" \
      --temporal-weight "$temporal" \
      "${delta_arg[@]}" \
      --frequency-weight "$frequency" \
      --noise-subtraction "$noise" \
      --experiment-card "$card_root/EXPERIMENT_CARD.md" \
      --out "$campaign" || return $?
  fi
  verify_prepared_campaign "$campaign" "$attempt" \
    "$beta" "$expected_variance" "$temporal" "$delta" "$frequency" \
    "$noise"
}

score_or_reuse_full() {
  local report=$1
  local campaign_completion=$2
  local attempt=$3
  local beta=$4
  local expected_variance=$5
  local temporal=$6
  local delta=$7
  local frequency=$8
  local noise=$9
  local campaign=${10}
  if [[ -f "$report" ]]; then
    "$python" -B - "$report" "$campaign_completion" "$completion" \
        "$attempt" "$source_sha" "$beta" "$expected_variance" \
        "$temporal" "$delta" "$frequency" "$noise" <<'PY'
import hashlib, json, sys
report_path, candidate_completion, baseline_completion, attempt, source, \
    beta, expected_variance, temporal, delta, frequency, noise = sys.argv[1:]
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
    "beta": float(beta),
    "expected_variance_weight": float(expected_variance),
    "frequency_weight": float(frequency),
    "lambda": 4.0,
    "noise_subtraction": float(noise),
    "rho": 3.0,
    "temporal_weight": float(temporal),
}
if delta != "default":
    expected_config["delta"] = float(delta)
if report.get("attempt_id") != attempt:
    raise SystemExit(76)
if report.get("candidate_source_sha256") != source:
    raise SystemExit(76)
if report.get("candidate_config") != expected_config:
    raise SystemExit(76)
if report.get("passed") is True:
    raise SystemExit(0)
if report.get("passed") is False:
    raise SystemExit(2)
raise SystemExit(76)
PY
    return $?
  fi
  local -a delta_arg=()
  if [[ "$delta" != default ]]; then
    delta_arg=(--delta "$delta")
  fi
  "$python" -B "$card_root/score_full_campaign.py" \
    --candidate-campaign "$campaign" \
    --baseline-campaign "$baseline" \
    --attempt-id "$attempt" --source-sha256 "$source_sha" \
    --beta "$beta" \
    --expected-variance-weight "$expected_variance" \
    --temporal-weight "$temporal" \
    "${delta_arg[@]}" \
    --frequency-weight "$frequency" \
    --noise-subtraction "$noise" --out "$report"
}

run_full_candidate() {
  local label=$1
  local attempt=$2
  local beta=$3
  local expected_variance=$4
  local temporal=$5
  local delta=$6
  local frequency=$7
  local noise=$8
  local campaign="$run_root/full-campaign-$label"
  local candidate_completion="$campaign/aggregation/final/completion.json"
  local report="$run_root/full-score-$label.json"
  local check="$run_root/full-campaign-check-$label.json"
  local controller_log="$run_root/full-controller-$label.log"
  local controller_code=99

  prepare_full_campaign "$label" "$attempt" "$beta" "$expected_variance" \
    "$temporal" "$delta" "$frequency" "$noise" "$campaign" || return $?
  if [[ ! -f "$candidate_completion" ]]; then
    local controller_command=run
    [[ -f "$campaign/controller/plan.json" ]] && controller_command=resume
    release_suite_lock || return $?
    "$python" -B "$campaign/source-snapshot/campaign_controller.py" \
      "$controller_command" --campaign "$campaign" \
      >> "$controller_log" 2>&1
    controller_code=$?
    acquire_suite_lock || return $?
    if [[ $controller_code -ne 0 && $controller_code -ne 2 ]]; then
      echo "$attempt full-campaign infrastructure failure: exit=$controller_code"
      return "$controller_code"
    fi
    if [[ ! -f "$candidate_completion" ]]; then
      echo "$attempt full campaign ended without terminal aggregation"
      return 77
    fi
  else
    echo "reusing terminal full campaign for $attempt"
  fi

  "$python" -B "$campaign/source-snapshot/campaign_controller.py" \
    check --campaign "$campaign" > "$check" || return $?
  if ! grep -Eq '"valid_atomic_cases": 9024' "$check" ||
     ! grep -Eq '"finished_chunks": 48' "$check" ||
     ! grep -Eq '"invalid_cases": \[\]' "$check" ||
     ! grep -Eq '"invalid_chunk_receipts": \[\]' "$check"; then
    echo "$attempt full-campaign integrity check failed"
    return 78
  fi

  score_or_reuse_full "$report" "$candidate_completion" "$attempt" \
    "$beta" "$expected_variance" "$temporal" "$delta" "$frequency" \
    "$noise" "$campaign"
  local score_code=$?
  if [[ $score_code -ne 0 && $score_code -ne 2 ]]; then
    echo "$attempt full paired score infrastructure failure: exit=$score_code"
    return "$score_code"
  fi

  local outcome="$run_root/full-outcome-$label.txt"
  local campaign_completion_sha
  local full_score_sha
  campaign_completion_sha=$(sha256sum "$candidate_completion" | cut -d ' ' -f 1)
  full_score_sha=$(sha256sum "$report" | cut -d ' ' -f 1)
  local -a outcome_fields=(
    "attempt=$attempt"
    "label=$label"
    "full_score_exit=$score_code"
    "campaign=$campaign"
    "campaign_completion_sha256=$campaign_completion_sha"
    "full_score_sha256=$full_score_sha"
  )
  if [[ -e "$outcome" ]]; then
    local controller_field
    controller_field=$(grep -E '^controller_exit=(0|2|99)$' "$outcome") || return 76
    if ! receipt_has_fields "$outcome" "${outcome_fields[@]}" \
        "$controller_field"; then
      echo "$attempt existing full outcome differs"
      return 76
    fi
    echo "reusing immutable full outcome for $attempt"
    return "$score_code"
  fi

  local outcome_tmp
  outcome_tmp=$(mktemp "$run_root/.full-outcome-$label.XXXXXX") || return $?
  cat > "$outcome_tmp" <<EOF
finished_utc=$(date --utc --iso-8601=seconds)
attempt=$attempt
label=$label
controller_exit=$controller_code
full_score_exit=$score_code
campaign=$campaign
campaign_completion_sha256=$campaign_completion_sha
full_score_sha256=$full_score_sha
EOF
  chmod 0444 "$outcome_tmp" || return $?
  mv "$outcome_tmp" "$outcome" || return $?
  return "$score_code"
}

# Each frozen controller acquires the same lock nonblockingly. The suite holds
# it while preparing and scoring, releases it immediately before a controller,
# and reacquires it as soon as that controller returns. Thus each fallback is
# prepared only after the preceding full result is terminal and scored.
echo "starting fixed full-campaign fallback order under lock handoff"

best_label=baseline
best_attempt=BASELINE-RETAINED
best_campaign=not_run
declare -a attempted_full_attempts=()
declare -a attempted_full_outcome_hashes=()
for index in "${!qualified_attempts[@]}"; do
  label=${qualified_labels[$index]}
  attempt=${qualified_attempts[$index]}
  beta=${qualified_beta[$index]}
  expected_variance=${qualified_expected_variance[$index]}
  temporal=${qualified_temporal[$index]}
  delta=${qualified_delta[$index]}
  frequency=${qualified_frequency[$index]}
  noise=${qualified_noise[$index]}
  echo "starting eligible full campaign $attempt"
  set +e
  run_full_candidate "$label" "$attempt" "$beta" "$expected_variance" \
    "$temporal" "$delta" "$frequency" "$noise"
  full_candidate_code=$?
  set -e
  if [[ $full_candidate_code -eq 0 || $full_candidate_code -eq 2 ]]; then
    outcome="$run_root/full-outcome-$label.txt"
    attempted_full_attempts+=("$attempt")
    attempted_full_outcome_hashes+=(
      "$attempt:$(sha256sum "$outcome" | cut -d ' ' -f 1)"
    )
  fi
  if [[ $full_candidate_code -eq 0 ]]; then
    best_label=$label
    best_attempt=$attempt
    best_campaign="$run_root/full-campaign-$label"
    break
  fi
  if [[ $full_candidate_code -ne 2 ]]; then
    echo "$attempt full-campaign infrastructure failure: exit=$full_candidate_code"
    exit "$full_candidate_code"
  fi
  echo "$attempt failed the paired full-population gate; trying next eligible variant"
done

suite_status=no_simplification_passed_full_gate
[[ "$best_label" != baseline ]] && suite_status=selected_full_passed
attempted_full_csv=$(IFS=,; echo "${attempted_full_attempts[*]}")
outcome_hashes_csv=$(IFS=,; echo "${attempted_full_outcome_hashes[*]}")
selected_completion_sha=$baseline_completion_sha
selected_full_score_sha=not_applicable
if [[ "$best_label" != baseline ]]; then
  selected_completion_sha=$(sha256sum \
    "$best_campaign/aggregation/final/completion.json" | cut -d ' ' -f 1)
  selected_full_score_sha=$(sha256sum \
    "$run_root/full-score-$best_label.json" | cut -d ' ' -f 1)
fi
readonly suite_receipt="$run_root/suite-completion.txt"
readonly -a suite_fields=(
  "status=$suite_status"
  "selected_attempt=$best_attempt"
  "selected_label=$best_label"
  "selected_campaign=$best_campaign"
  "qualified_full_candidates=$qualified_csv"
  "attempted_full_candidates=$attempted_full_csv"
  "full_outcome_hashes=$outcome_hashes_csv"
  "selected_completion_sha256=$selected_completion_sha"
  "selected_full_score_sha256=$selected_full_score_sha"
)
if [[ -e "$suite_receipt" ]]; then
  if ! receipt_has_fields "$suite_receipt" "${suite_fields[@]}"; then
    echo "existing suite receipt differs from the authenticated selection"
    exit 76
  fi
  echo "reusing immutable suite receipt"
else
  suite_tmp=$(mktemp "$run_root/.suite-completion.XXXXXX")
  cat > "$suite_tmp" <<EOF
finished_utc=$(date --utc --iso-8601=seconds)
status=$suite_status
selected_attempt=$best_attempt
selected_label=$best_label
selected_campaign=$best_campaign
qualified_full_candidates=$qualified_csv
attempted_full_candidates=$attempted_full_csv
full_outcome_hashes=$outcome_hashes_csv
selected_completion_sha256=$selected_completion_sha
selected_full_score_sha256=$selected_full_score_sha
EOF
  chmod 0444 "$suite_tmp"
  mv "$suite_tmp" "$suite_receipt"
fi
echo "ablation suite finished with $suite_status at $(date --iso-8601=seconds)"
exit 0

