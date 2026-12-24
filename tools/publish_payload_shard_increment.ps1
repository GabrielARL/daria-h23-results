[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Output,
    [ValidateSet('biiaja2', 'acer')][string]$HostAlias = 'biiaja2',
    [string]$PublicationName = '',
    [string]$Repo = $PSScriptRoot,
    [switch]$Push
)

$ErrorActionPreference = 'Stop'
$QueueId = 'PAYLOAD-PILOT-FILL-3HOSTS-20261224-001'
$QueueRoot = Join-Path $Repo 'experiments\payload-pilot-fill-3hosts-20261224-001'
$Output = [System.IO.Path]::GetFullPath($Output)
$Repo = [System.IO.Path]::GetFullPath($Repo)
if ([string]::IsNullOrWhiteSpace($PublicationName)) {
    $PublicationName = $HostAlias
}
$SourceCases = Join-Path $Output 'cases'
$Destination = Join-Path $Repo ("results\payload-pilot-fill-3hosts-20261224\" + $PublicationName)
$DestinationCases = Join-Path $Destination 'cases'
$Required = @('input.toml', 'standard_ofdm.toml', 'partial_fft.toml', 'complete.toml')

function Hash-File([string]$Path) {
    return (Get-FileHash -Algorithm SHA256 -LiteralPath $Path).Hash.ToLowerInvariant()
}

function Read-CaseIds([string]$Path) {
    return @(Select-String -LiteralPath $Path -Pattern '^case_id\s*=\s*"([^"]+)"$' |
        ForEach-Object { $_.Matches[0].Groups[1].Value })
}

if (-not (Test-Path (Join-Path $Output 'status.json'))) {
    if (Test-Path $Output) {
        [pscustomobject]@{ status = 'waiting_for_worker_status'; output = $Output; publication = $PublicationName } |
            ConvertTo-Json -Compress
        exit 0
    }
    throw "Missing worker output: $Output"
}
if (Test-Path (Join-Path $Output 'hold.json')) { throw "Worker is held; review hold.json before publishing" }
if (-not (Test-Path $SourceCases)) { throw "Missing cases directory: $SourceCases" }

$initialDirty = @(git -C $Repo status --porcelain)
if ($initialDirty.Count -gt 0) {
    throw "Refusing to publish over a dirty checkout: $($initialDirty -join '; ')"
}

$closedAttempts = @(Get-ChildItem (Join-Path $Output 'attempts') -Directory |
    Where-Object { Test-Path (Join-Path $_.FullName 'finished.json') } | Sort-Object Name)
$allClosedIds = @()
foreach ($Attempt in $closedAttempts) {
    $allClosedIds += Read-CaseIds (Join-Path $Attempt.FullName 'cases.toml')
}
$allClosedIds = @($allClosedIds | Sort-Object -Unique)
$publishedIds = @()
if (Test-Path $DestinationCases) {
    $publishedIds = @(Get-ChildItem $DestinationCases -Directory | ForEach-Object Name)
}
$newIds = @()
foreach ($CaseId in $allClosedIds) {
    $CaseDir = Join-Path $SourceCases $CaseId
    if ((Test-Path (Join-Path $CaseDir 'complete.toml')) -and ($CaseId -notin $publishedIds)) {
        $newIds += $CaseId
    }
}
if ($newIds.Count -eq 0) {
    [pscustomobject]@{ status = 'no_new_closed_cases'; host_alias = $HostAlias; publication = $PublicationName; closed_attempts = $closedAttempts.Count } |
        ConvertTo-Json -Compress
    exit 0
}

New-Item -ItemType Directory -Force -Path $DestinationCases | Out-Null
foreach ($CaseId in $newIds) {
    $SourceCase = Join-Path $SourceCases $CaseId
    $TargetCase = Join-Path $DestinationCases $CaseId
    New-Item -ItemType Directory -Force -Path $TargetCase | Out-Null
    foreach ($FileName in $Required) {
        $SourceFile = Join-Path $SourceCase $FileName
        if (-not (Test-Path $SourceFile)) { throw "Missing compact record: $CaseId/$FileName" }
        Copy-Item -LiteralPath $SourceFile -Destination (Join-Path $TargetCase $FileName) -Force
    }
    if (-not (Test-Path (Join-Path $SourceCase 'state.jls'))) { throw "Missing local saved state: $CaseId/state.jls" }
}

foreach ($Attempt in $closedAttempts) {
    $TargetAttempt = Join-Path (Join-Path $Destination 'attempts') $Attempt.Name
    New-Item -ItemType Directory -Force -Path $TargetAttempt | Out-Null
    foreach ($FileName in @('cases.toml', 'started.json', 'finished.json')) {
        $SourceFile = Join-Path $Attempt.FullName $FileName
        if (Test-Path $SourceFile) { Copy-Item -LiteralPath $SourceFile -Destination (Join-Path $TargetAttempt $FileName) -Force }
    }
}

# Copy scalar run bindings when they exist. Physical recordings and state arrays never enter the repository.
foreach ($FileName in @('authorization.json', 'registration.toml', 'host-ack.json', 'cross-host-witness.json',
        'preflight.json', 'current-disk-budget.json', 'status.json')) {
    $SourceFile = Join-Path $Output $FileName
    if (Test-Path $SourceFile) { Copy-Item -LiteralPath $SourceFile -Destination (Join-Path $Destination $FileName) -Force }
}
if ((Test-Path (Join-Path $Output 'diagnostics')) -and -not (Test-Path (Join-Path $Destination 'diagnostics'))) {
    Copy-Item -LiteralPath (Join-Path $Output 'diagnostics') -Destination $Destination -Recurse -Force
}

$CaseRecords = @()
$AuditCases = @()
$Mismatches = @()
foreach ($CaseId in $newIds) {
    $TargetCase = Join-Path $DestinationCases $CaseId
    $Files = @()
    foreach ($FileName in $Required) {
        $TargetFile = Join-Path $TargetCase $FileName
        $Files += [ordered]@{ path = "cases/$CaseId/$FileName"; bytes = (Get-Item $TargetFile).Length; sha256 = (Hash-File $TargetFile) }
    }
    $Complete = Get-Content -Raw (Join-Path $TargetCase 'complete.toml')
    $RecordedState = $null
    $StateMatch = $false
    $StateMatchResult = [regex]::Match($Complete, '"state\.jls"\s*=\s*"([0-9a-fA-F]{64})"')
    if ($StateMatchResult.Success) { $RecordedState = $StateMatchResult.Groups[1].Value.ToLowerInvariant() }
    $StatePath = Join-Path (Join-Path $SourceCases $CaseId) 'state.jls'
    $ActualState = Hash-File $StatePath
    $StateMatch = ($null -ne $RecordedState -and $RecordedState -eq $ActualState)
    $AuditCases += [ordered]@{ case_id = $CaseId; state_path = "local-only/$CaseId/state.jls"; bytes = (Get-Item $StatePath).Length; recorded_sha256 = $RecordedState; actual_sha256 = $ActualState; matches_completion_marker = $StateMatch }
    if (-not $StateMatch) { $Mismatches += $CaseId }
    $CaseRecords += [ordered]@{ case_id = $CaseId; files = $Files; saved_state_audit = $AuditCases[-1] }
}

$UtcStamp = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')
$ManifestName = "increment-$UtcStamp-manifest.json"
$ManifestPath = Join-Path $Destination $ManifestName
$Manifest = [ordered]@{
    schema_version = 1; queue_id = $QueueId; owner = $HostAlias; publication_kind = 'incremental_closed_attempt_batch'
    closed_attempts = @($closedAttempts | ForEach-Object Name); new_inputs = $newIds.Count; new_receiver_evaluations = $newIds.Count * 2
    files_per_input = $Required; cases = $CaseRecords
}
$Manifest | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $ManifestPath -Encoding utf8
$ManifestHash = Hash-File $ManifestPath
$AuditName = "saved-state-audit-$UtcStamp.json"
$AuditPath = Join-Path $Destination $AuditName
$Audit = [ordered]@{ schema_version = 1; queue_id = $QueueId; owner = $HostAlias; audit_kind = 'local_saved_state_hash_audit';
    cases = $AuditCases; mismatch_count = $Mismatches.Count; mismatches = $Mismatches; status = $(if ($Mismatches.Count) { 'mismatch_requires_review' } else { 'passed' }) }
$Audit | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $AuditPath -Encoding utf8
$AuditHash = Hash-File $AuditPath
$SourceStatus = Get-Content -Raw (Join-Path $Output 'status.json') | ConvertFrom-Json
$Cumulative = $publishedIds.Count + $newIds.Count
$PartialName = "partial-publish-$UtcStamp.json"
$Partial = [ordered]@{
    schema_version = 1; queue_id = $QueueId; owner = $HostAlias; publication_kind = 'incremental'; source_status_observed_utc = $SourceStatus.observed_utc
    incremental_inputs = $newIds.Count; incremental_receiver_evaluations = $newIds.Count * 2; cumulative_published_inputs = $Cumulative; cumulative_published_receiver_evaluations = $Cumulative * 2
    closed_attempts = @($closedAttempts | ForEach-Object Name); compact_manifest = $ManifestName; compact_manifest_sha256 = $ManifestHash
    saved_state_audit = $AuditName; saved_state_audit_sha256 = $AuditHash; saved_state_mismatch_count = $Mismatches.Count
    receiver_state_arrays_published = $false; automatic_retry = $false; published_utc = (Get-Date).ToUniversalTime().ToString('o')
}
$Partial | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $Destination $PartialName) -Encoding utf8

if ($Push) {
    git -C $Repo -c maintenance.auto=false -c gc.auto=0 add -- $Destination
    $Message = "Publish $HostAlias shard checkpoint at $Cumulative inputs"
    $Body = "Publish $Destination with $($newIds.Count) newly closed inputs and $($newIds.Count * 2) paired receiver evaluations. Compact manifest $ManifestName SHA-256 $ManifestHash; saved-state audit $AuditName SHA-256 $AuditHash; state mismatches $($Mismatches.Count). Publish original per-frame receipts and closed attempts only; keep recordings and state arrays local."
    git -C $Repo -c maintenance.auto=false -c gc.auto=0 commit -m $Message -m $Body
    git -C $Repo fetch origin
    git -C $Repo rebase origin/main
    git -C $Repo push origin HEAD:main
}
[pscustomobject]@{ status = 'published'; host_alias = $HostAlias; publication = $PublicationName; incremental_inputs = $newIds.Count; cumulative_inputs = $Cumulative; manifest = $ManifestName; manifest_sha256 = $ManifestHash; state_audit = $AuditName; state_mismatch_count = $Mismatches.Count } |
    ConvertTo-Json -Compress
