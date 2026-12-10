$ErrorActionPreference = 'Continue'

$WslDistribution = 'Ubuntu'
$Launcher = '/mnt/c/Users/ARL/Documents/Codex/2026-12-03/run-this/work/N2048_CAMPAIGN.py'
$Completion = '/opt/daria-n2048-optgc-deadline-results/campaign-completion.json'
$WindowsLogRoot = 'C:\DARIA_N2048_OPTGC_DEADLINE_RESULTS'
$SupervisorLog = Join-Path $WindowsLogRoot 'campaign-supervisor.log'
$LauncherLog = Join-Path $WindowsLogRoot 'campaign-launcher.log'

New-Item -ItemType Directory -Force -Path $WindowsLogRoot | Out-Null

while ($true) {
    & wsl.exe -d $WslDistribution -- test -f $Completion
    if ($LASTEXITCODE -eq 0) {
        Add-Content -LiteralPath $SupervisorLog -Value (
            '{0:o} campaign complete; supervisor exiting' -f [DateTime]::UtcNow
        )
        exit 0
    }

    Add-Content -LiteralPath $SupervisorLog -Value (
        '{0:o} starting/resuming N=2048 campaign' -f [DateTime]::UtcNow
    )
    & wsl.exe -d $WslDistribution -- python3 $Launcher run *>> $LauncherLog
    $Code = $LASTEXITCODE
    Add-Content -LiteralPath $SupervisorLog -Value (
        '{0:o} launcher exited {1}' -f [DateTime]::UtcNow, $Code
    )
    & wsl.exe -d $WslDistribution -- test -f $Completion
    if ($LASTEXITCODE -eq 0) {
        exit 0
    }
    Start-Sleep -Seconds 30
}
