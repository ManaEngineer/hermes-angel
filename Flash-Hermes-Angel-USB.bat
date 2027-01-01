@echo off
setlocal
set "ANGEL_SCRIPT=%~dp0scripts\Flash-Hermes-Angel-Native-USB.ps1"
set "ANGEL_PY=python"
for /f "delims=" %%P in ('where python 2^>nul') do (
  echo %%P | findstr /i "\\WindowsApps\\" >nul
  if errorlevel 1 (
    "%%P" -c "import sys" >nul 2>&1
    if not errorlevel 1 (
      set "ANGEL_PY=%%P"
      goto :found_py
    )
  )
)
:found_py
powershell -NoProfile -ExecutionPolicy Bypass -Command "$a = @('-NoProfile','-ExecutionPolicy','Bypass','-File',('\"' + $env:ANGEL_SCRIPT + '\"'),'-PythonExe',('\"' + $env:ANGEL_PY + '\"')); $p = Start-Process powershell -Verb RunAs -Wait -PassThru -ArgumentList $a; exit $p.ExitCode"
set "RC=%ERRORLEVEL%"
endlocal & exit /b %RC%
