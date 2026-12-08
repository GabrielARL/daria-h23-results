$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
$runRoot = $PSScriptRoot
$sourceRoot = Join-Path $runRoot 'JunaV2'
$experimentRoot = Join-Path $sourceRoot 'experiments/red12_four_receivers'
$outputPath = Join-Path $runRoot 'n1024_rate025_sync'
$juliaPath = 'C:\Users\ARL\AppData\Local\Programs\Julia-1.12.6\bin\julia.exe'
$pythonPath = 'C:\Users\ARL\AppData\Local\Programs\Python\Python312\python.exe'
$env:JULIA_NUM_THREADS = '1'
$env:OPENBLAS_NUM_THREADS = '1'
$env:OMP_NUM_THREADS = '1'
$env:MKL_NUM_THREADS = '1'
$env:JULIA_NUM_PRECOMPILE_TASKS = '1'
$env:TEMP = Join-Path $runRoot 'runtime-temp'
$env:TMP = $env:TEMP
$env:JUNA_LDPC_RAND_FILE = Join-Path $sourceRoot 'JunaCore/tools/ldpc/src/randfile'
$juliaArguments = @('--startup-file=no', '--threads=1', '--gcthreads=1', ('--project=' + (Join-Path $runRoot 'environment')))
$campaignArguments = @('--config', (Join-Path $experimentRoot 'n1024_rate025_sync.toml'), '--data-dir', 'C:/Users/ARL/Documents/juna/runs/junav2-red12-10292a0-n2048-20260908/inputs')
$stage = 'starting'
Add-Type -TypeDefinition @'
using System.Runtime.InteropServices;
public static class JunaBatchPower {
    [DllImport("kernel32.dll")]
    public static extern uint SetThreadExecutionState(uint flags);
}
'@

function Write-RunState([string] $Status, [string] $Detail = '') {
    [ordered]@{
        status = $Status
        stage = $script:stage
        updated_utc = [DateTime]::UtcNow.ToString('o')
        wrapper_pid = $PID
        computer_name = 'DESKTOP-BIIAJA2'
        source_commit = '3927c47650d29c7783e806bfe075eaf12149ae05'
        configuration = 'n1024_rate025_sync.toml'
        expected_frame_rows = 15792
        expected_aggregate_rows = 336
        output = $outputPath
        detail = $Detail
    } | ConvertTo-Json | Set-Content -Encoding utf8NoBOM -LiteralPath (Join-Path $runRoot 'run-state.json')
}

Set-Location -LiteralPath $sourceRoot
try {
    # Prevent idle sleep for this batch; Windows releases the request on exit.
    [JunaBatchPower]::SetThreadExecutionState([uint32]2147483649) | Out-Null
    if (Test-Path -LiteralPath $outputPath) { throw 'Output already exists; campaign does not resume or overwrite.' }
    New-Item -ItemType Directory -Path $env:TEMP -Force | Out-Null
    $revision = git rev-parse HEAD
    if ($revision -ne '3927c47650d29c7783e806bfe075eaf12149ae05') { throw 'Source revision changed.' }
    $dirty = git status --porcelain=v1 --untracked-files=all
    if ($dirty) { throw 'Tracked source snapshot is no longer clean.' }
    $stage = 'regression-tests'
    Write-RunState 'running'
    $env:JUNA_CORE_ROOT = Join-Path $sourceRoot 'JunaCore'
    & $juliaPath --startup-file=no --threads=1 --gcthreads=1 ('--project=' + (Join-Path $sourceRoot 'JunaTest')) (Join-Path $runRoot 'launch_tests.jl') (Join-Path $sourceRoot 'JunaTest/test/runtests.jl') all 2>&1 |
        Tee-Object -FilePath (Join-Path $runRoot 'logs/julia-regression.log')
    if ($LASTEXITCODE -ne 0) { throw "Julia regression tests failed with exit $LASTEXITCODE" }
    foreach ($testName in @('replay_test.jl', 'campaign_test.jl')) {
        & $juliaPath @juliaArguments (Join-Path $runRoot 'launch_tests.jl') (Join-Path $experimentRoot $testName) 2>&1 |
            Tee-Object -FilePath (Join-Path $runRoot ('logs/' + $testName + '.log'))
        if ($LASTEXITCODE -ne 0) { throw "$testName failed with exit $LASTEXITCODE" }
    }
    $stage = 'synchronization-body-check'
    Write-RunState 'running'
    & $juliaPath @juliaArguments (Join-Path $runRoot 'launch_tests.jl') (Join-Path $runRoot 'verify_sync.jl') 2>&1 |
        Tee-Object -FilePath (Join-Path $runRoot 'logs/synchronization-body-check.log')
    if ($LASTEXITCODE -ne 0) { throw 'Synchronized frame body differs from the baseline.' }
    $stage = 'preflight'
    Write-RunState 'running'
    & $juliaPath @juliaArguments (Join-Path $runRoot 'launch_campaign.jl') @campaignArguments --preflight 2>&1 |
        Tee-Object -FilePath (Join-Path $runRoot 'logs/preflight.log')
    if ($LASTEXITCODE -ne 0) { throw "Preflight failed with exit $LASTEXITCODE" }
    $stage = 'smoke'
    Write-RunState 'running'
    $smokePath = Join-Path $runRoot 'n1024_rate025_sync-smoke'
    & $juliaPath @juliaArguments (Join-Path $runRoot 'launch_campaign.jl') @campaignArguments --output $smokePath --smoke 2>&1 |
        Tee-Object -FilePath (Join-Path $runRoot 'logs/smoke.log')
    if ($LASTEXITCODE -ne 0) { throw "Measured-channel smoke run failed with exit $LASTEXITCODE" }
    & $pythonPath -B (Join-Path $experimentRoot 'validate.py') $smokePath --check-inputs --check-source 2>&1 |
        Tee-Object -FilePath (Join-Path $runRoot 'logs/smoke-validation.log')
    if ($LASTEXITCODE -ne 0) { throw "Smoke result validation failed with exit $LASTEXITCODE" }
    $smokeValidation = Get-Content -Raw -LiteralPath (Join-Path $runRoot 'logs/smoke-validation.log') | ConvertFrom-Json
    if ($smokeValidation.decode_errors -ne 0) { throw 'Smoke decoder errors require investigation before the full sweep.' }
    $stage = 'campaign'
    Write-RunState 'running'
    & $juliaPath @juliaArguments (Join-Path $runRoot 'launch_campaign.jl') @campaignArguments --output $outputPath 2>&1 |
        Tee-Object -FilePath (Join-Path $runRoot 'logs/campaign.log')
    if ($LASTEXITCODE -ne 0) { throw "Campaign failed with exit $LASTEXITCODE" }
    $stage = 'validation'
    Write-RunState 'running'
    & $pythonPath -B (Join-Path $experimentRoot 'validate.py') $outputPath --check-inputs --check-source 2>&1 |
        Tee-Object -FilePath (Join-Path $runRoot 'logs/validation.log')
    if ($LASTEXITCODE -ne 0) { throw "Result validation failed with exit $LASTEXITCODE" }
    $stage = 'plotting'
    Write-RunState 'running'
    & $pythonPath -B (Join-Path $experimentRoot 'plot.py') $outputPath 2>&1 |
        Tee-Object -FilePath (Join-Path $runRoot 'logs/plotting.log')
    if ($LASTEXITCODE -ne 0) { throw "Plot generation failed with exit $LASTEXITCODE" }
    $stage = 'complete'
    Write-RunState 'complete' 'Full synchronized N=1024 rate-1/4, 0:5:30 dB, 47-frame matrix independently validated; plots generated.'
} catch {
    Write-RunState 'failed' $_.ToString()
    Write-Error $_
    exit 1
} finally {
    [JunaBatchPower]::SetThreadExecutionState([uint32]2147483648) | Out-Null
}
