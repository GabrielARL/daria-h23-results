@echo off
setlocal
set "ROOT=%~dp0"
set "PYTHON=%ROOT%runtime\python\python.exe"
set "PUBLISHER=%ROOT%PUBLISH_COMPLETED_RUN.py"
set "LOG=%ROOT%results\publisher.log"
start "" /b "%PYTHON%" "%PUBLISHER%" --watch >> "%LOG%" 2>&1
endlocal
