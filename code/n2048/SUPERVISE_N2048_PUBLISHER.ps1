$ErrorActionPreference = 'Continue'

$Python = 'C:\DARIA_H23\runtime\python\python.exe'
$Publisher = 'C:\Users\ARL\Documents\Codex\2026-12-03\run-this\work\PUBLISH_N2048_RESULTS.py'
$ResultsRoot = 'C:\DARIA_N2048_OPTGC_DEADLINE_RESULTS'
$SupervisorLog = Join-Path $ResultsRoot 'publisher-supervisor.log'
$PublisherLog = Join-Path $ResultsRoot 'publisher-supervised.log'

New-Item -ItemType Directory -Force -Path $ResultsRoot | Out-Null

while ($true) {
    $Complete = $true
    foreach ($Hydrophone in 1..3) {
        if (-not (Test-Path -LiteralPath (
            Join-Path $ResultsRoot ("published-h{0}.json" -f $Hydrophone)
        ))) {
            $Complete = $false
        }
    }
    if ($Complete) {
        Add-Content -LiteralPath $SupervisorLog -Value (
            '{0:o} H1-H3 published; supervisor exiting' -f [DateTime]::UtcNow
        )
        exit 0
    }

    Add-Content -LiteralPath $SupervisorLog -Value (
        '{0:o} starting/resuming N=2048 publisher' -f [DateTime]::UtcNow
    )
    & $Python $Publisher --watch --interval 60 *>> $PublisherLog
    $Code = $LASTEXITCODE
    Add-Content -LiteralPath $SupervisorLog -Value (
        '{0:o} publisher exited {1}' -f [DateTime]::UtcNow, $Code
    )
    if (-not $Complete) {
        Start-Sleep -Seconds 30
    }
}
