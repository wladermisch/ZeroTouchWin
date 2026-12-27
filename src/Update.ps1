# Sucht beim Start nach einer neuen Version. Es bleibt bei einem Hinweis, geladen oder ersetzt wird nichts.

$script:ZtReleaseApi = 'https://api.github.com/repos/wladermisch/ZeroTouchWin/releases/latest'
$script:ZtReleasePage = 'https://github.com/wladermisch/ZeroTouchWin/releases/latest'

function Test-ZtUpdateWanted {
    $file = Join-Path $script:ZtDataDir 'update.txt'
    return -not ((Test-Path -LiteralPath $file) -and ([string](Get-Content -LiteralPath $file -TotalCount 1)).Trim() -eq 'off')
}

function Save-ZtUpdateWanted {
    param([bool]$Wanted)
    [IO.File]::WriteAllText((Join-Path $script:ZtDataDir 'update.txt'), $(if ($Wanted) { 'on' } else { 'off' }))
}

# Gibt die Versionsnummer zurück, wenn sie neuer ist als diese hier.
function Get-ZtNewerVersion {
    param([string]$Tag, [string]$Current = $script:ZtVersion)
    if ($Tag -notmatch '^v(\d{1,4}\.\d{1,4}\.\d{1,4})$') { return '' }
    if ([version]$Matches[1] -gt [version]$Current) { return $Matches[1] }
    return ''
}

function Start-ZtUpdateCheck {
    $ps = [powershell]::Create()
    $null = $ps.AddScript({
        param($uri)
        $ErrorActionPreference = 'Stop'
        $ProgressPreference = 'SilentlyContinue'
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        [string](Invoke-RestMethod -Uri $uri -UseBasicParsing -TimeoutSec 20).tag_name
    }.ToString()).AddArgument($script:ZtReleaseApi)
    return @{ Ps = $ps; Async = $ps.BeginInvoke() }
}

# Ohne Internet oder bei einer Störung bleibt es still, das steht dann nur im Protokoll.
function Receive-ZtUpdateCheck {
    param([hashtable]$Check)
    try { return Get-ZtNewerVersion ([string]@($Check.Ps.EndInvoke($Check.Async))[0]) }
    catch { Add-Content -LiteralPath $script:ZtLogPath -Value "Update: $($_.Exception.Message)" -Encoding UTF8; return '' }
    finally { $Check.Ps.Dispose() }
}
