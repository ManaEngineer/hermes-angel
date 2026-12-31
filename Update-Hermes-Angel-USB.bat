@echo off
setlocal
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\Update-Hermes-Angel-USB.ps1" -Latest %*
endlocal
