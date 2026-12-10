@echo off
setlocal
echo.
echo Check-Update.cmd now hands over to Update.cmd (check + update).
echo.
call "%~dp0Update.cmd"
exit /b %ERRORLEVEL%