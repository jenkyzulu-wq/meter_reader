@echo off
rem Meter reader - gyors fordito.
rem   build.bat                 release APK
rem   build.bat debug           debug APK
rem   build.bat release clean   tiszta forditas
rem   build.bat release install forditas + telepites USB-s telefonra
rem   build.bat analyze         csak elemzes
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0build.ps1" %*
echo.
pause
