@echo off
rem Set-Key.cmd - store an API key in the on-stick encrypted vault
rem Use:  Set-Key.cmd                  (asks for the name, default DEEPSEEK_API_KEY)
rem       Set-Key.cmd OPENAI_API_KEY   (stores that name directly)
rem Values are typed into masked prompts: never echoed, never on a command line.

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Set-Key.ps1" %*
