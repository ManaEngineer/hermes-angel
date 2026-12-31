@echo off
setlocal
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\launch-win.ps1" -Ephemeral %*
endlocal
