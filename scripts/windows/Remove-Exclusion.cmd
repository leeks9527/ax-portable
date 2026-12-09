@echo off
setlocal
rem Remove-Exclusion.cmd - undo Add-Exclusion.cmd
rem Removes this drive from Windows Defender exclusions.

set "EXCLUDE=%~d0"

net session >nul 2>&1
if errorlevel 1 (
    echo Requesting administrator rights...
    powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

echo Removing Defender exclusion: %EXCLUDE%
powershell -NoProfile -ExecutionPolicy Bypass -Command ^
  "Remove-MpPreference -ExclusionPath '%EXCLUDE%' -ErrorAction SilentlyContinue; Write-Host 'Done.'"

echo.
echo Current exclusions:
powershell -NoProfile -ExecutionPolicy Bypass -Command ^
  "$p = Get-MpPreference; if ($p.ExclusionPath) { $p.ExclusionPath } else { '(none)' }"

pause
