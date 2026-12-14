$ErrorActionPreference = 'Stop'
$pythonExe = 'C:\Users\ARL\AppData\Local\Programs\Python\Python312\python.exe'
$controller = 'C:\Users\ARL\.codex\worktrees\n2048-h2-receiver\daria-h23-results\experiments\receiver-compatibility-n2048\receiver_controller.py'
$runRoot = 'C:\DARIA_N2048_RECEIVER_H2_20261214_004'
& $pythonExe -B $controller preflight --output $runRoot
if ($LASTEXITCODE -ne 0) { throw 'Preflight failed; production was not started' }
$readiness = Get-Content -Raw -LiteralPath (Join-Path $runRoot 'readiness.json') | ConvertFrom-Json
if ($readiness.status -ne 'passed') { throw 'Readiness receipt did not pass' }
Write-Output 'PREFLIGHT_PASSED_STARTING_OFFLINE_DARIA_THEN_IRIS'
& $pythonExe -B $controller campaign --output $runRoot
if ($LASTEXITCODE -ne 0) { throw 'Campaign stopped; inspect retained evidence before any retry' }
