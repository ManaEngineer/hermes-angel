@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\..\diagnostics\angel-diag.ps1" %*
