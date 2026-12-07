@echo off
rem Sets up local-subs on Windows. Double-click it, or run it in a terminal (options: see windows\setup.ps1).
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0windows\setup.ps1" %*
if errorlevel 1 pause
