@echo off
setlocal
start "" powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "%~dp0..\vault\vault.ps1" -Action menu -HermesHome "%~dp0..\data\hermes-home" %*
endlocal
