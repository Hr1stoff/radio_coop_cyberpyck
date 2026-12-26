param(
    [string]$GameDirectory = (Join-Path ${env:ProgramFiles(x86)} 'Steam\steamapps\common\Cyberpunk 2077')
)

$ErrorActionPreference = 'Stop'

try {
    $gameExe = Join-Path $GameDirectory 'bin\x64\Cyberpunk2077.exe'
    $gameRunning = Get-Process -Name Cyberpunk2077 -ErrorAction SilentlyContinue
    if (-not $gameRunning -and -not (Test-Path -LiteralPath $gameExe -PathType Leaf)) {
        throw 'Cyberpunk2077.exe was not found. Use -GameDirectory with the game folder.'
    }

    $invite = (Read-Host 'Paste a Spotify Jam invite link, or press Enter to host').Trim()
    if ($invite) {
        $jamUri = $null
        if (-not [uri]::TryCreate($invite, [UriKind]::Absolute, [ref]$jamUri) -or
            $jamUri.Scheme -ne 'https' -or -not $jamUri.IsDefaultPort -or $jamUri.UserInfo -or
            $jamUri.Host -notin @('spotify.link', 'open.spotify.com')) {
            throw 'Paste the HTTPS invite link copied from Spotify Jam.'
        }
        Start-Process -FilePath $jamUri.AbsoluteUri
    } else {
        Start-Process -FilePath 'spotify:'
    }

    if (-not $gameRunning -and -not (Get-Process -Name Cyberpunk2077 -ErrorAction SilentlyContinue)) {
        Start-Process -FilePath $gameExe -WorkingDirectory (Split-Path -Parent $gameExe)
    }
} catch {
    Write-Host $_.Exception.Message -ForegroundColor Red
    exit 1
}
