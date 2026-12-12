@echo off
setlocal
where ffmpeg.exe >nul 2>nul
if errorlevel 1 (
    echo FFmpeg was not found on PATH.
    exit /b 1
)
if /i "%~1"=="--devices" goto devices
set "COOP_CONFIG=%~dp0VPS-Coop-Radio-source.json"
set "COOP_DEVICE=CABLE Output (VB-Audio Virtual Cable)"
if not "%~1"=="" set "COOP_DEVICE=%~1"
if not exist "%COOP_CONFIG%" (
    echo Put VPS-Coop-Radio-source.json next to this script.
    exit /b 1
)
powershell.exe -NoProfile -Command ^
    "$ErrorActionPreference = 'Stop';" ^
    "$config = Get-Content -LiteralPath $env:COOP_CONFIG -Raw | ConvertFrom-Json;" ^
    "if ($config.mount -cnotmatch '^/coop-[0-9a-f]{32}\.mp3$' -or $config.password -cnotmatch '^[0-9a-f]{48}$') { throw 'Invalid source configuration' };" ^
    "Write-Host 'Broadcasting the cable input via the SSH tunnel on port 18765. Press Ctrl+C to stop.';" ^
    "& ffmpeg.exe -nostdin -hide_banner -loglevel warning -f dshow -i ('audio=' + $env:COOP_DEVICE) -map 0:a:0 -ar 44100 -ac 2 -c:a libmp3lame -b:a 128k -reservoir 0 -id3v2_version 0 -write_xing 0 -f mp3 -content_type audio/mpeg -ice_public 0 -password $config.password ('icecast://source@127.0.0.1:18765' + $config.mount); exit $LASTEXITCODE"
exit /b %errorlevel%
:devices
ffmpeg.exe -hide_banner -list_devices true -f dshow -i dummy
