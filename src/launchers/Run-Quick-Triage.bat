@echo off
setlocal
set "USB_ROOT=%~dp0"
if "%USB_ROOT:~-1%"=="\" set "USB_ROOT=%USB_ROOT:~0,-1%"
set "ANGEL_USB_ROOT=%USB_ROOT%"
set "ANGEL_REPORTS_DIR=%USB_ROOT%\HermesAngel\reports"
powershell -NoProfile -ExecutionPolicy Bypass -File "%USB_ROOT%\HermesAngel\diagnostics\angel-diag.ps1" -OpenReport
echo.
pause
endlocal
