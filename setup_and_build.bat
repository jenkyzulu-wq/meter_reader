@echo off
rem Meter reader - telepites es forditas. Dupla kattintas elegendo.
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup_and_build.ps1"
echo.
pause
