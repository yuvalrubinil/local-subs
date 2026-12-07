@echo off
rem Manages local-subs on Windows: local-subs start ^| stop ^| restart ^| status ^| logs [llm^|api^|addon]
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0windows\local-subs.ps1" %*
