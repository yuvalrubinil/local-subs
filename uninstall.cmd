@echo off
rem Removes local-subs from Windows. Run it in a terminal (options: see windows\uninstall.ps1).
rem The next line is one line on purpose: this file is deleted while it runs.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0windows\uninstall.ps1" %* & exit /b
