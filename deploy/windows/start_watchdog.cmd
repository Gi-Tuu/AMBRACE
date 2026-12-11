@echo off
setlocal
set "APP=%~dp0"
set "AMBRACE_SERVER_DIR=%APP%backend"
if exist "%APP%runtime\pythonw.exe" (set "AMBRACE_PYTHONW=%APP%runtime\pythonw.exe") else (set "AMBRACE_PYTHONW=%APP%runtime\python.exe")
set "PWA_STATIC_DIR=%APP%pwa"
start "" "%AMBRACE_PYTHONW%" "%APP%scripts\watchdog.py"
