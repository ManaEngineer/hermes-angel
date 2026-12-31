@echo off
setlocal
for %%I in ("%~dp0..") do set "ANGEL_DIR=%%~fI"
for %%I in ("%~dp0..\..") do set "USB_ROOT=%%~fI"
set "ANGEL_USB_ROOT=%USB_ROOT%"
set "ANGEL_REPORTS_DIR=%ANGEL_DIR%\reports"
powershell -NoProfile -ExecutionPolicy Bypass -File "%ANGEL_DIR%\diagnostics\angel-diag.ps1" -OpenReport
echo.
pause
endlocal
