@echo off
setlocal
rem Add-Exclusion.cmd - stop Windows Defender from scanning the portable drive
rem
rem Why: DSH loads thousands of .js files at startup. With real-time protection on,
rem Defender scans every first-touch file (~20ms each on .js), which costs 60-80s.
rem Excluding the portable drive removes that scan cost and also stops the system
rem from touching the files on the stick.
rem
rem Scope: the whole portable drive letter of this script. Change EXCLUDE below if
rem you only want runtime/profile folders (e.g. D:\runtime;D:\state\dsh\profiles).
rem
rem Undo: run Remove-Exclusion.cmd

set "EXCLUDE=%~d0"
set "SELF=%~f0"

rem --- require admin; re-launch elevated if needed ---
net session >nul 2>&1
if errorlevel 1 (
    echo Requesting administrator rights...
    powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

echo Adding Defender exclusion for: %EXCLUDE%
powershell -NoProfile -ExecutionPolicy Bypass -Command ^
  "Add-MpPreference -ExclusionPath '%EXCLUDE%' -ErrorAction Stop; Write-Host 'OK: exclusion added.'"

echo.
echo Current exclusions:
powershell -NoProfile -ExecutionPolicy Bypass -Command ^
  "$p = Get-MpPreference; if ($p.ExclusionPath) { $p.ExclusionPath } else { '(none)' }; if ($p.ExclusionProcess) { 'Processes: ' + ($p.ExclusionProcess -join '; ') }"

echo.
echo Next: run Measure-Start.cmd again and compare the number.
echo Undo later with Remove-Exclusion.cmd
pause
