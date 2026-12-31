@echo off
setlocal
for %%I in ("%~dp0..") do set "ANGEL_DIR=%%~fI"
powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process powershell -Verb RunAs -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File','\"%ANGEL_DIR%\launch-win.ps1\"'"
endlocal
