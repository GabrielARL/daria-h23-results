param([int]$Seconds = 1800,
      [string]$RunFolder = 'campaign-results-windows-008',
      [string]$LogName = 'daria-cpu-monitor.jsonl',
      [int]$TargetPid = 0)
$ErrorActionPreference = 'Stop'
$bundle = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\outputs\daria-windows'))
$run = Join-Path $bundle $RunFolder
$smokeLog = Join-Path $run 'h1\campaign\logs\ordinal-0001-0188.log'
$smokeReceipt = Join-Path $run 'h1\campaign\chunks\ordinal-0001-0188.toml'
$monitorLog = Join-Path $PSScriptRoot $LogName
$watch = [Diagnostics.Stopwatch]::StartNew()
$previous = @{}
$previousTime = $watch.Elapsed.TotalSeconds
$samples = [Collections.Generic.List[double]]::new()
$lastReport = -30.0
$lastPhase = ''
while ($watch.Elapsed.TotalSeconds -lt $Seconds) {
    $processes = @(Get-Process -Name julia -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($bundle) -and ($TargetPid -eq 0 -or $_.Id -eq $TargetPid) })
    if ($TargetPid -ne 0 -and $processes.Count -eq 0) { break }
    $now = $watch.Elapsed.TotalSeconds
    $delta = 0.0
    foreach ($p in $processes) {
        if ($previous.ContainsKey($p.Id)) { $delta += [Math]::Max(0, $p.CPU - $previous[$p.Id]) }
    }
    if ($now -gt $previousTime -and $previous.Count -gt 0) { $samples.Add($delta / ($now - $previousTime)) }
    $previous = @{}
    foreach ($p in $processes) { $previous[$p.Id] = $p.CPU }
    $previousTime = $now
    $job = if ($TargetPid -ne 0) { [pscustomobject]@{ status='validation'; phase='case-parallel'; compute_threads='8,0' } }
           else { Get-Content -Raw -LiteralPath (Join-Path $run 'job-status.json') | ConvertFrom-Json }
    $phase = "$($job.status)/$($job.phase)"
    if ($now - $lastReport -ge 30 -or $phase -ne $lastPhase) {
        $tail = @(Get-Content -LiteralPath $smokeLog -Tail 30)
        $ordinal = 0
        foreach ($line in $tail) {
            if ($line -match 'worker=\d+ .*?ordinal=(\d+) .*status=') { $ordinal = [Math]::Max($ordinal,[int]$Matches[1]) }
        }
        $cpu = $samples | Measure-Object -Average -Maximum
        $record = [ordered]@{
            timeUtc = [DateTime]::UtcNow.ToString('o')
            phase = $phase
            smokeReceipt = (Test-Path -LiteralPath $smokeReceipt)
            smokeOrdinal = $ordinal
            juliaPids = @($processes | ForEach-Object { $_.Id })
            configuredThreadsPerWorker = $job.compute_threads
            averageCoreEquivalents = if ($samples.Count) { [Math]::Round($cpu.Average, 2) } else { 0 }
            peakOneSecondCoreEquivalents = if ($samples.Count) { [Math]::Round($cpu.Maximum, 2) } else { 0 }
            workingSetMiB = @($processes | ForEach-Object { [int]($_.WorkingSet64 / 1MB) })
        }
        $line = $record | ConvertTo-Json -Compress
        $line | Add-Content -LiteralPath $monitorLog
        Write-Output $line
        $samples.Clear()
        $lastReport = $now
        $lastPhase = $phase
        if ($job.status -in @('blocked', 'paused', 'complete')) { break }
    }
    Start-Sleep -Seconds 1
}
