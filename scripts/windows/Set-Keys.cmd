@echo off
rem Set-Keys.cmd - add several provider API keys in one run (one passphrase prompt)
rem Pick from a menu or type any NAME, then value is entered masked.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Set-Keys.ps1"
