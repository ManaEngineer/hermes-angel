@echo off
setlocal
set "USB_ROOT=%~dp0"
if "%USB_ROOT:~-1%"=="\" set "USB_ROOT=%USB_ROOT:~0,-1%"
start "" powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "%USB_ROOT%\HermesAngel\launch-win.ps1" %*
endlocal
