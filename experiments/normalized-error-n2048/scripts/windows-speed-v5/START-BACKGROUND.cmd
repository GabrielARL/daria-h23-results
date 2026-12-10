@echo off
cd /d "%~dp0"
"runtime\python\python.exe" -B background_case_parallel.py
exit /b %errorlevel%
