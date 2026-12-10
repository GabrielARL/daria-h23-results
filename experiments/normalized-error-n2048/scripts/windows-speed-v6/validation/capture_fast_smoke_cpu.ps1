$ErrorActionPreference = 'Stop'
$bundle = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\outputs\daria-windows'))
$run = Join-Path $bundle 'validation-fast-frontend/smoke-run'
$log = Join-Path $run 'h1\campaign\logs\ordinal-0001-0188.log'
$deadline = [DateTime]::UtcNow.AddMinutes(15)
do {
    $state = Get-Content (Join-Path $run 'job-status.json') -Raw | ConvertFrom-Json
    if ($state.status -ne 'running') { throw "Campaign stopped: $($state.status)" }
    if (Select-String -LiteralPath $log -Pattern 'case parallelism ready' -Quiet) { break }
    if ([DateTime]::UtcNow -gt $deadline) { throw 'Timed out waiting for campaign case execution' }
    Start-Sleep -Seconds 1
} while ($true)
$taskProcess = @(Get-Process -Name julia | Where-Object { $_.Path -and $_.Path.StartsWith($bundle) })
if ($taskProcess.Count -ne 1) { throw 'Expected exactly one Julia campaign process' }
$target = $taskProcess[0].Id
$before = @{}
foreach ($thread in $taskProcess[0].Threads) { $before[$thread.Id] = $thread.TotalProcessorTime.TotalSeconds }
$initialCpu = $taskProcess[0].CPU
$watch = [Diagnostics.Stopwatch]::StartNew()
$samples = [Collections.Generic.List[double]]::new()
$previousCpu = $initialCpu
$previousTime = 0.0
for ($sample=0; $sample -lt 20; $sample++) {
    Start-Sleep -Seconds 1
    $process = Get-Process -Id $target
    $elapsed = $watch.Elapsed.TotalSeconds
    $samples.Add(($process.CPU - $previousCpu) / ($elapsed - $previousTime))
    $previousTime = $elapsed
    $previousCpu = $process.CPU
}
$elapsed = $watch.Elapsed.TotalSeconds
$threads = @($process.Threads | ForEach-Object {
    if ($before.ContainsKey($_.Id)) {
        [pscustomobject]@{ threadId=$_.Id; cpuSeconds=[Math]::Round($_.TotalProcessorTime.TotalSeconds - $before[$_.Id],3) }
    }
} | Sort-Object cpuSeconds -Descending)
$lanes = @(Select-String -LiteralPath $log -Pattern 'lane=(\d+) thread=(\d+)' | ForEach-Object {
    [int]$_.Matches[0].Groups[1].Value
} | Sort-Object -Unique)
$record = [ordered]@{
    observedUtc = [DateTime]::UtcNow.ToString('o')
    pid = $target
    phase = $state.phase
    windowSeconds = [Math]::Round($elapsed,3)
    averageCoreEquivalents = [Math]::Round(($process.CPU - $initialCpu) / $elapsed,3)
    peakOneSecondCoreEquivalents = [Math]::Round(($samples | Measure-Object -Maximum).Maximum,3)
    affinityMask = $process.ProcessorAffinity.ToInt64()
    workingSetMiB = [int]($process.WorkingSet64/1MB)
    lanesWithCompletedCases = $lanes
    activeThreadsOverHalfCpuSecond = @($threads | Where-Object { $_.cpuSeconds -gt 0.5 }).Count
    threads = $threads
}
$json = $record | ConvertTo-Json -Depth 5
$json | Set-Content -LiteralPath (Join-Path $PSScriptRoot 'fast-frontend-thread-cpu.json')
Write-Output $json
