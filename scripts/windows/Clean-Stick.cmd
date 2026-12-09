@echo off
setlocal
rem Clean-Stick.cmd - remove personal traces from this portable drive before handing it over
rem
rem Removes: session history, bot team state, telemetry, logs, temp files, recycle bin.
rem Keeps:   runtime, profiles, bin, workspace (your files), README.
rem
rem Run Stop-DSH.cmd first (this script tries anyway).

echo === Clean-Stick: removing personal traces from %~d0 ===
echo.

rem --- stop the server if it is still running ---
if exist "%~dp0state\logs\dsh.pid" (
    set /p PID=<"%~dp0state\logs\dsh.pid"
    if defined PID taskkill /PID %PID% /T /F >nul 2>&1
)
if exist "%~dp0Stop-DSH.cmd" call "%~dp0Stop-DSH.cmd" >nul 2>&1
timeout /t 2 /nobreak >nul

set "PERSONAL=state\dsh\sessions state\dsh\logs state\dsh\storages state\dsh\bot\logs"

for %%D in (%PERSONAL%) do (
    if exist "%~dp0%%D" rd /s /q "%~dp0%%D"
)
if exist "%~dp0state\dsh\bot\state.json" del /f /q "%~dp0state\dsh\bot\state.json"
if exist "%~dp0state\dsh\bot\telemetry.json" del /f /q "%~dp0state\dsh\bot\telemetry.json"
if exist "%~dp0state\dsh\bot\state.lock" del /f /q "%~dp0state\dsh\bot\state.lock"
if exist "%~dp0state\dsh\.anonymous-user-id" del /f /q "%~dp0state\dsh\.anonymous-user-id"

if exist "%~dp0state\logs" rd /s /q "%~dp0state\logs"
if exist "%~dp0tmp" rd /s /q "%~dp0tmp"
if exist "%~dp0cache\npm\_logs" rd /s /q "%~dp0cache\npm\_logs"

rem --- recycle bin on this drive ---
if exist "%~d0\$RECYCLE.BIN" rd /s /q "%~d0\$RECYCLE.BIN" >nul 2>&1

echo.
echo Done. Removed:
echo   state\dsh\sessions      (chat history)
echo   state\dsh\storages      (session caches, workspace list)
echo   state\dsh\bot\*         (bot team state, telemetry, logs)
echo   state\dsh\.anonymous-user-id
echo   state\logs, tmp, cache\npm\_logs, $RECYCLE.BIN
echo.
echo Kept: runtime, profiles, bin, workspace, README, scripts.
echo Next launch creates a fresh empty team and a new session list.
echo.
pause
