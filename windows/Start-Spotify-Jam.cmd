@echo off
setlocal
set "COOP_JAM_SCRIPT=%~dp0start-spotify-jam.ps1"

powershell.exe -NoProfile -Command ^
    "$ErrorActionPreference = 'Stop';" ^
    "$scriptPath = $env:COOP_JAM_SCRIPT;" ^
    "if (-not (Test-Path -LiteralPath $scriptPath -PathType Leaf)) { throw 'Extract both launcher files into the same folder.'; }" ^
    "$zone = Get-Content -LiteralPath $scriptPath -Stream Zone.Identifier -ErrorAction SilentlyContinue;" ^
    "if ($zone -match '^ZoneId=[34]$') {" ^
    "    Write-Host 'Windows marked this launcher script as downloaded:';" ^
    "    Write-Host $scriptPath;" ^
    "    $answer = Read-Host 'If you trust this copy from Coop Radio GitHub, type Y to unblock it (Y/N)';" ^
    "    if ($answer -ne 'y') { exit 1 };" ^
    "    Unblock-File -LiteralPath $scriptPath;" ^
    "}" ^
    "exit 0"
set "COOP_EXIT=%errorlevel%"
if not "%COOP_EXIT%"=="0" goto done

powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File "%COOP_JAM_SCRIPT%" %*
set "COOP_EXIT=%errorlevel%"

:done
if not "%COOP_EXIT%"=="0" pause
exit /b %COOP_EXIT%
