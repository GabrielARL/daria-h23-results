$ErrorActionPreference = 'Stop'
$bundle = $PSScriptRoot
$python = Join-Path $bundle 'runtime\python\python.exe'
$runner = Join-Path $bundle 'background_case_parallel.py'
if (-not (Test-Path -LiteralPath $python)) { throw 'Portable Python is missing' }
& $python -B $runner
