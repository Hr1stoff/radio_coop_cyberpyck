@echo off
setlocal
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File "%~dp0start-spotify-jam.ps1" %*
set "COOP_EXIT=%errorlevel%"
if not "%COOP_EXIT%"=="0" pause
exit /b %COOP_EXIT%
