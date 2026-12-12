param(
    [string]$GameDirectory = (Join-Path ${env:ProgramFiles(x86)} 'Steam\steamapps\common\Cyberpunk 2077'),
    [string]$AudioDevice = 'CABLE Output (VB-Audio Virtual Cable)'
)

$ErrorActionPreference = 'Stop'
$stationRelativePath = 'bin\x64\plugins\cyber_engine_tweaks\mods\radioExt\radios\CoopRadio\metadata.json'
$sourceConfigPath = Join-Path $PSScriptRoot 'VPS-Coop-Radio-source.json'
$launcherSettingsPath = Join-Path $PSScriptRoot 'Coop-Radio-launcher.json'
$senderPort = 18765

function Test-LocalPort([int]$Port) {
    $client = [System.Net.Sockets.TcpClient]::new()
    try {
        $client.Connect('127.0.0.1', $Port)
        return $true
    } catch {
        return $false
    } finally {
        $client.Dispose()
    }
}

function Assert-ProcessRunning($Process, [string]$Label) {
    if ($Process.HasExited) {
        throw "$Label exited (code $($Process.ExitCode)). Check the output in its window."
    }
}

$tunnel = $null
$sender = $null
try {
    $ssh = (Get-Command ssh.exe -CommandType Application | Select-Object -First 1).Source
    $ffmpeg = (Get-Command ffmpeg.exe -CommandType Application | Select-Object -First 1).Source

    if (-not (Test-Path -LiteralPath $sourceConfigPath -PathType Leaf)) {
        throw 'Put VPS-Coop-Radio-source.json next to this launcher.'
    }
    $source = Get-Content -LiteralPath $sourceConfigPath -Raw | ConvertFrom-Json
    if ($source.mount -cnotmatch '^/coop-[0-9a-f]{32}\.mp3$' -or
        $source.password -cnotmatch '^[0-9a-f]{48}$') {
        throw 'Invalid sender configuration.'
    }
    if ($AudioDevice -match '["\r\n]' -or $AudioDevice.EndsWith('\')) {
        throw 'Invalid audio device name.'
    }

    $gameExe = Join-Path $GameDirectory 'bin\x64\Cyberpunk2077.exe'
    if (-not (Test-Path -LiteralPath $gameExe -PathType Leaf)) {
        throw 'Cyberpunk2077.exe was not found. Set the Steam game folder using -GameDirectory.'
    }
    $stationPath = Join-Path $GameDirectory $stationRelativePath
    if (-not (Test-Path -LiteralPath $stationPath -PathType Leaf)) {
        throw 'Coop Radio metadata.json was not found. Set the Steam game folder using -GameDirectory.'
    }
    $station = Get-Content -LiteralPath $stationPath -Raw | ConvertFrom-Json
    $stationUrl = [uri]$station.streamInfo.streamURL
    if (-not $stationUrl.IsAbsoluteUri -or $stationUrl.Scheme -notin @('http', 'https')) {
        throw 'Invalid stream URL in the installed station.'
    }

    $ports = @($senderPort)
    if ($stationUrl.IsLoopback -and $stationUrl.Port -ne $senderPort) {
        $ports += $stationUrl.Port
    }
    foreach ($port in $ports) {
        if (Test-LocalPort $port) {
            throw "Local port $port is in use. Close the previous radio launcher or SSH tunnel and try again."
        }
    }

    if (Test-Path -LiteralPath $launcherSettingsPath -PathType Leaf) {
        $settings = Get-Content -LiteralPath $launcherSettingsPath -Raw | ConvertFrom-Json
    } else {
        $settings = @{
            sshTarget = (Read-Host 'VPS SSH login, for example user@203.0.113.10').Trim()
            remotePort = Read-Host 'VPS radio port (Enter for 8765)'
        }
        if ([string]::IsNullOrWhiteSpace($settings.remotePort)) {
            $settings.remotePort = 8765
        }
    }
    $remotePort = 0
    if ($settings.sshTarget -cnotmatch '^[a-zA-Z0-9_][a-zA-Z0-9._-]*@[a-zA-Z0-9][a-zA-Z0-9.-]*$' -or
        -not [int]::TryParse([string]$settings.remotePort, [ref]$remotePort) -or
        $remotePort -lt 1 -or $remotePort -gt 65535) {
        throw 'Use an SSH login in user@host form and a VPS radio port from 1 to 65535.'
    }

    $sshArgs = @('-N', '-o', 'ExitOnForwardFailure=yes', '-o', 'ServerAliveInterval=30', '-o', 'ServerAliveCountMax=3')
    foreach ($port in $ports) {
        $sshArgs += @('-L', "127.0.0.1:${port}:127.0.0.1:$remotePort")
    }
    $sshArgs += $settings.sshTarget

    Write-Host 'Opening SSH. If prompted, enter your VPS password in the SSH window.'
    $tunnel = Start-Process -FilePath $ssh -ArgumentList $sshArgs -PassThru
    $tunnelDeadline = [datetime]::UtcNow.AddMinutes(2)
    do {
        Assert-ProcessRunning $tunnel 'SSH'
        $pending = @($ports | Where-Object { -not (Test-LocalPort $_) })
        if ($pending.Count -eq 0) { break }
        Start-Sleep -Milliseconds 400
    } while ([datetime]::UtcNow -lt $tunnelDeadline)
    if ($pending.Count -gt 0) {
        throw 'SSH tunnel did not open. Check the SSH window.'
    }
    $settings | ConvertTo-Json | Set-Content -LiteralPath $launcherSettingsPath -Encoding ASCII

    $musicShortcut = Join-Path $PSScriptRoot 'Music.lnk'
    if (Test-Path -LiteralPath $musicShortcut -PathType Leaf) {
        Start-Process -FilePath $musicShortcut
    }
    Write-Host 'Starting live audio. Play music in the app routed to CABLE Input.'
    $audioInput = '"audio=' + $AudioDevice + '"'
    $senderArgs = @(
        '-nostdin', '-hide_banner', '-loglevel', 'warning',
        '-f', 'dshow', '-i', $audioInput, '-map', '0:a:0',
        '-ar', '44100', '-ac', '2', '-c:a', 'libmp3lame', '-b:a', '128k', '-reservoir', '0',
        '-id3v2_version', '0', '-write_xing', '0', '-f', 'mp3', '-content_type', 'audio/mpeg',
        '-ice_public', '0', '-password', $source.password, "icecast://source@127.0.0.1:$senderPort$($source.mount)"
    )
    $sender = Start-Process -FilePath $ffmpeg -ArgumentList $senderArgs -NoNewWindow -PassThru
    Start-Sleep -Seconds 2
    Assert-ProcessRunning $sender 'FFmpeg'
    Assert-ProcessRunning $tunnel 'SSH'

    if (-not (Get-Process -Name Cyberpunk2077 -ErrorAction SilentlyContinue)) {
        Start-Process -FilePath $gameExe -WorkingDirectory (Split-Path -Parent $gameExe)
    }
    Write-Host 'Waiting for Cyberpunk.'
    $gameDeadline = [datetime]::UtcNow.AddMinutes(5)
    while (-not (Get-Process -Name Cyberpunk2077 -ErrorAction SilentlyContinue)) {
        Assert-ProcessRunning $sender 'FFmpeg'
        Assert-ProcessRunning $tunnel 'SSH'
        if ([datetime]::UtcNow -ge $gameDeadline) {
            throw 'Cyberpunk did not start within five minutes.'
        }
        Start-Sleep -Seconds 1
    }
    Write-Host 'Choose 90.1 Coop Radio in the game. Closing the game stops this session.'
    while (Get-Process -Name Cyberpunk2077 -ErrorAction SilentlyContinue) {
        Assert-ProcessRunning $sender 'FFmpeg'
        Assert-ProcessRunning $tunnel 'SSH'
        Start-Sleep -Seconds 1
    }
} catch {
    Write-Host $_.Exception.Message -ForegroundColor Red
    exit 1
} finally {
    foreach ($process in @($sender, $tunnel)) {
        if ($null -ne $process -and -not $process.HasExited) {
            Stop-Process -InputObject $process -ErrorAction SilentlyContinue
        }
    }
}
