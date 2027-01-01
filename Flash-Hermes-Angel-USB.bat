@echo off
setlocal
for /f "delims=" %%P in ('where python 2^>nul') do (
  set "PY_EXE=%%P"
  goto :found_py
)
set "PY_EXE=python"
:found_py
powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process powershell -Verb RunAs -Wait -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File','\"%~dp0scripts\Flash-Hermes-Angel-Native-USB.ps1\"','-PythonExe','\"%PY_EXE%\"'"
endlocal
