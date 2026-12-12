$ErrorActionPreference = 'Stop'
$taskRoot = Split-Path -Parent $PSScriptRoot
$repo = Join-Path $taskRoot 'work/daria-h23-results'
$runtime = Join-Path $taskRoot 'outputs/daria-windows/runtime'
$project = Join-Path $repo 'experiments/receiver-compatibility-n1024'
$env:GIT_CONFIG_COUNT = '1'
$env:GIT_CONFIG_KEY_0 = 'safe.directory'
$env:GIT_CONFIG_VALUE_0 = $repo
$env:JULIA_DEPOT_PATH = Join-Path $runtime 'depot'
$env:JULIA_LOAD_PATH = '@;@stdlib'
$env:JULIA_PKG_OFFLINE = 'true'
$env:JULIA_PKG_PRECOMPILE_AUTO = '0'
$env:JULIA_NUM_THREADS = '1'
$env:OPENBLAS_NUM_THREADS = '1'
$env:OMP_NUM_THREADS = '1'
$env:MKL_NUM_THREADS = '1'
$env:FFTW_NUM_THREADS = '1'
$env:DARIA_PACKAGE_ROOT = Join-Path $taskRoot 'outputs/daria-s2log-h3-scaffold-20261211-001/package'
$env:DARIA_REPO_ROOT = $repo
$env:DARIA_PYTHON = Join-Path $runtime 'python/python.exe'
$env:DARIA_H3_REPAIR_REGISTRATION = Join-Path $taskRoot 'outputs/daria-s2log-h3-reference-repair-20261212-001/registration.toml'
$env:TEMP = Join-Path $runtime 'tmp'
$env:TMP = $env:TEMP
$lockPath = Join-Path $taskRoot 'work/h3-reference-repair.lock'
$lock = [System.IO.File]::Open($lockPath, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
try {
    & (Join-Path $runtime 'julia-1.12.6/bin/julia.exe') --startup-file=no --compiled-modules=no "--project=$project" (Join-Path $PSScriptRoot 'h3_reference_continuation.jl')
    if ($LASTEXITCODE -ne 0) { throw 'Continuation stopped; inspect preserved failure evidence.' }
    & $env:DARIA_PYTHON -B (Join-Path $PSScriptRoot 'publish_h3_repair.py') --require-target --publish --retry-network
    if ($LASTEXITCODE -ne 0) { throw 'Target publication did not complete; local snapshot retained.' }
} finally {
    $lock.Dispose()
}
