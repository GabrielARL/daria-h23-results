param([ValidateSet('audit','replay')][string]$Mode='audit', [string]$Case='p05-snr00-red4-h3-f20')
$ErrorActionPreference='Stop'
$taskRoot=Split-Path -Parent $PSScriptRoot
$runtime=Join-Path $taskRoot 'outputs/daria-windows/runtime'
$repo=Join-Path $taskRoot 'work/daria-h23-results'
$env:DARIA_REPO_ROOT=$repo
$env:DARIA_PACKAGE_ROOT=Join-Path $taskRoot 'outputs/daria-s2log-h3-scaffold-20261211-001/package'
$env:JULIA_DEPOT_PATH=Join-Path $runtime 'depot'
$env:JULIA_LOAD_PATH='@;@stdlib'
$env:JULIA_PKG_OFFLINE='true'
$env:JULIA_PKG_PRECOMPILE_AUTO='0'
$env:JULIA_NUM_THREADS='1'
$env:OPENBLAS_NUM_THREADS='1'
$env:OMP_NUM_THREADS='1'
$env:MKL_NUM_THREADS='1'
$env:FFTW_NUM_THREADS='1'
$env:TEMP=Join-Path $runtime 'tmp'
$env:TMP=$env:TEMP
New-Item -ItemType Directory -Force -Path $env:TEMP | Out-Null
$project=Join-Path $repo 'experiments/receiver-compatibility-n1024'
$exe=Join-Path $runtime 'julia-1.12.6/bin/julia.exe'
if ($Mode -eq 'audit') {
    $env:DARIA_BUNDLE_AUDIT_OUTPUT=Join-Path $taskRoot ('audit-recheck-'+[DateTime]::UtcNow.ToString('yyyyMMddTHHmmssfffffffZ')+'.toml')
    & $exe --startup-file=no --compiled-modules=no "--project=$project" (Join-Path $PSScriptRoot 'audit_h3_quarter_bundle.jl')
} else {
    & $exe --startup-file=no --compiled-modules=no "--project=$project" (Join-Path $PSScriptRoot 'replay_h3_quarter_bundle.jl') $Case
}
exit $LASTEXITCODE
