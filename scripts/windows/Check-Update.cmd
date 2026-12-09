@echo off
setlocal
set "ROOT=%~dp0"
"%ROOT%runtime\win-x64\node\node.exe" "%ROOT%bin\version-check.mjs" --home "%ROOT%state\dsh" --text
pause
