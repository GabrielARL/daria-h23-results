[CmdletBinding()]
param(
    [string]$BiiOutput = 'C:\payload-biiaja2-20261224',
    [string]$AcerOutput = 'C:\payload-acer-takeover-20261224',
    [string]$Repo = $PSScriptRoot,
    [switch]$Foreground
)

$ErrorActionPreference = 'Stop'
$Finished = Join-Path $BiiOutput 'campaign-finished.json'
$Hold = Join-Path $BiiOutput 'hold.json'
if (-not (Test-Path $Finished)) {
    [pscustomobject]@{ status = 'queued_waiting_for_biiaja2'; predecessor = $BiiOutput } | ConvertTo-Json -Compress
    exit 10
}
if (Test-Path $Hold) { throw "BIIA predecessor is held; Acer takeover will not launch" }
$FinishedRecord = Get-Content -Raw $Finished | ConvertFrom-Json
if ($FinishedRecord.status -ne 'complete') { throw "BIIA predecessor is not complete" }

$AcerFinished = Join-Path $AcerOutput 'campaign-finished.json'
$AcerHold = Join-Path $AcerOutput 'hold.json'
$AcerStatus = Join-Path $AcerOutput 'status.json'
if (Test-Path $AcerHold) { throw "Acer takeover is held; automatic retry is disabled" }
if (Test-Path $AcerFinished) {
    [pscustomobject]@{ status = 'acer_already_complete'; output = $AcerOutput; automatic_retry = $false } | ConvertTo-Json -Compress
    exit 0
}
if (Test-Path $AcerStatus) {
    $CurrentAcerStatus = Get-Content -Raw $AcerStatus | ConvertFrom-Json
    if ($CurrentAcerStatus.status -eq 'running') {
        [pscustomobject]@{ status = 'acer_already_running'; output = $AcerOutput; automatic_retry = $false } | ConvertTo-Json -Compress
        exit 0
    }
    throw "Acer output has a nonterminal status without a completion marker; review before relaunch"
}

$Consumer = Join-Path $Repo 'tools\payload_shard_consumer.py'
$Queue = Join-Path $Repo 'experiments\payload-pilot-fill-3hosts-20261224-001'
$WslOutput = '/mnt/c/payload-acer-takeover-20261224'
$WslQueue = '/mnt/c/' + ($Queue.Substring(3) -replace '\\', '/')
$PrepareArgs = @('-B', $Consumer, 'windows', '--wsl-action', 'prepare', '--output', $WslOutput,
    '--queue', $WslQueue, '--capsule', '/mnt/c/payload-host', '--data', '/mnt/c/DARIA_H23/inputs/data',
    '--julia', '/mnt/c/DARIA_H23/runtime/julia-linux/bin/julia', '--host-alias', 'acer',
    '--authorization', 'User-authorized local takeover of the sealed Acer shard after BIIAJA2 completion; preserve all gates and publish original receipts.')
if (-not (Test-Path $AcerOutput)) {
    & python @PrepareArgs
    if ($LASTEXITCODE -ne 0) { throw "Acer preparation failed with exit code $LASTEXITCODE" }
}

$RunArgs = @('-B', $Consumer, 'windows', '--wsl-action', 'run', '--output', $WslOutput, '--host-alias', 'acer')
if ($Foreground) {
    & python @RunArgs
    exit $LASTEXITCODE
}
$Process = Start-Process -FilePath (Get-Command python).Source -ArgumentList $RunArgs -WindowStyle Hidden -PassThru
[pscustomobject]@{ status = 'acer_launched_after_biiaja2'; pid = $Process.Id; output = $AcerOutput; host_alias = 'acer'; automatic_retry = $false } | ConvertTo-Json -Compress
