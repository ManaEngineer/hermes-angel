@echo off
setlocal
for %%I in ("%~dp0..") do set "ANGEL_DIR=%%~fI"
start "" powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "%ANGEL_DIR%\launch-win.ps1" -SafeGpu %*
endlocal
