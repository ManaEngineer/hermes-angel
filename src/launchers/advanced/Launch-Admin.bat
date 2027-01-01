@echo off
setlocal
for %%I in ("%~dp0..") do set "ANGEL_DIR=%%~fI"
powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -Command "Start-Process powershell -Verb RunAs -WindowStyle Hidden -ArgumentList '-NoProfile','-WindowStyle','Hidden','-ExecutionPolicy','Bypass','-File','\"%ANGEL_DIR%\launch-win.ps1\"'"
endlocal
