@echo off
setlocal
rem Fix-Clock-Windows.cmd - make Windows read the RTC as UTC (dual-boot fix)
rem
rem Situation: Ubuntu keeps the hardware clock in UTC (the normal Linux default),
rem Windows assumes that clock holds local time, so Windows shows a time that is
rem off by the time-zone offset (8 hours for China). Ubuntu is the one that's right.
rem
rem This sets RealTimeIsUniversal=1 once, restarts the time service and resyncs.
rem Undo: Remove-ClockFix.cmd (run it if you later switch Ubuntu to local RTC).

set "SELF=%~f0"

net session >nul 2>&1
if errorlevel 1 (
    echo Requesting administrator rights...
    powershell -NoProfile -Command "Start-Process -FilePath '%SELF%' -Verb RunAs"
    exit /b
)

echo === before ===
powershell -NoProfile -Command "Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz'"

echo.
echo [1/3] RealTimeIsUniversal = 1
reg add "HKLM\SYSTEM\CurrentControlSet\Control\TimeZoneInformation" /v RealTimeIsUniversal /t REG_DWORD /d 1 /f

echo [2/3] restart time service
net stop w32time >nul 2>&1
net start w32time >nul 2>&1

echo [3/3] resync from network
w32tm /resync >nul 2>&1
if errorlevel 1 (
    echo     resync failed ^(offline or server unreachable^). Time will still be
    echo     correct after the next boot because the RTC is now read as UTC.
)

echo.
echo === after ===
powershell -NoProfile -Command "Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz'"
echo.
echo If this number is still wrong, open Settings - Time ^& language and turn
echo "Set time automatically" on, then reboot once.
echo.
pause
