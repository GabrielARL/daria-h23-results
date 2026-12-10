@echo off
setlocal
cd /d "%~dp0"
if "%~1"=="" (
  runtime\python\python.exe -B runner_fast_frontend.py status
) else (
  runtime\python\python.exe -B runner_fast_frontend.py %*
)
exit /b %errorlevel%
