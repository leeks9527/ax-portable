@echo off
setlocal enabledelayedexpansion
rem Repair-Sessions.cmd - fix "corrupt session log" / Bot team 404 after switching OS
rem
rem Symptom: the web UI shows "state: 请求失败（HTTP 404）" repeatedly and the Bot team
rem never starts; state\logs\dsh-start.err says "corrupt session log ... header id ... and
rem cwd identify ...".
rem
rem Cause: one session folder under state\dsh\sessions is named by a path from the other
rem operating system (e.g. --run-media-...-- instead of --AX_WORKSPACE_KEY-ax--), so the
rem workspace plugin refuses to load and every plugin behind it stays pending.
rem
rem Fix: move those folders to state\quarantine\ instead of deleting them.

echo === Repair-Sessions: checking %~d0\state\dsh\sessions ===
echo.

if exist "%~dp0Stop-DSH.cmd" (
    call "%~dp0Stop-DSH.cmd" >nul 2>&1
    timeout /t 2 /nobreak >nul
)

set "SESS=%~dp0state\dsh\sessions"
set "KEEP=--AX_WORKSPACE_KEY-ax--"
set "STAMP=%DATE:~0,4%%DATE:~5,2%%DATE:~8,2%-%TIME:~0,2%%TIME:~3,2%"
set "STAMP=%STAMP: =0%"
set "Q=%~dp0state\quarantine\%STAMP%"
set "MOVED=0"

if not exist "%SESS%" goto nothing

for /d %%D in ("%SESS%\*") do (
    if /i not "%%~nxD"=="%KEEP%" (
        if not exist "%Q%" mkdir "%Q%" >nul 2>&1
        move "%%D" "%Q%\%%~nxD" >nul 2>&1
        if exist "%Q%\%%~nxD" (
            echo moved to quarantine: %%~nxD
            set /a MOVED+=1
        )
    )
)

:nothing
if "%MOVED%"=="0" (
    echo Nothing to repair: all session folders look consistent.
) else (
    echo.
    echo Repaired: %MOVED% folder^(s^) moved to
    echo   %Q%
    echo Start again with Start-DSH.cmd. If the team still fails, run Clean-Stick.cmd
    echo and check state\logs\dsh-start.err for the exact plugin error.
)
echo.
pause
