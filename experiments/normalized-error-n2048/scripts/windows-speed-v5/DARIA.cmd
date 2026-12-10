@echo off
setlocal
cd /d "%~dp0"
if not exist "runtime\python\python.exe" (
  echo Portable Python is missing.
  pause
  exit /b 2
)
if not "%~1"=="" (
  "runtime\python\python.exe" -B runner_case_parallel.py %*
  exit /b
)
:menu
cls
"runtime\python\python.exe" -B runner_case_parallel.py status
echo.
echo 1. Verify offline prerequisites
echo 2. Run smoke stage
echo 3. Run or resume full campaign
echo 4. Pause after active cases finish
echo 5. Exit
choice /c 12345 /n /m "Select: "
if errorlevel 5 exit /b
if errorlevel 4 goto stop
if errorlevel 3 goto run
if errorlevel 2 goto smoke
"runtime\python\python.exe" -B runner_case_parallel.py check
goto done
:stop
"runtime\python\python.exe" -B runner_case_parallel.py stop
goto done
:smoke
"runtime\python\python.exe" -B runner_case_parallel.py smoke
goto done
:run
"runtime\python\python.exe" -B runner_case_parallel.py run
:done
pause
goto menu
