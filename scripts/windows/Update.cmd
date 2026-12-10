@echo off
chcp 65001 >nul
title DS Bot Update
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Update.ps1" %*
set "RC=%ERRORLEVEL%"
echo.
pause
exit /b %RC%