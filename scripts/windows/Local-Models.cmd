@echo off
rem Local-Models.cmd - scan this computer for local LLM servers (Ollama, LM Studio, llama.cpp, vLLM)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Local-Models.ps1"
