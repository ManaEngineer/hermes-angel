@echo off
setlocal
start "" powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "%~dp0..\launch-win.ps1" -Ephemeral %*
endlocal
