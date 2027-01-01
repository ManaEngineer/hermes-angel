@echo off
setlocal
for %%I in ("%~dp0..") do set "ANGEL_SCRIPT=%%~fI\launch-win.ps1"
powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -Command "$a = @('-NoProfile','-WindowStyle','Hidden','-ExecutionPolicy','Bypass','-File',('\"' + $env:ANGEL_SCRIPT + '\"')); Start-Process powershell -Verb RunAs -WindowStyle Hidden -ArgumentList $a"
endlocal
