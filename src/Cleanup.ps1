# Räumt nach dem Beenden auf. Protokolle, Berichte, Sicherungen zum Zurücksetzen und gemerkte Einstellungen bleiben.

# Der eigene Programmordner, aber nur, wenn ihn der Startbefehl oder die automatische Installation angelegt hat.
# Eine selbst entpackte ZIP-Datei gehört dem Nutzer und bleibt unangetastet.
function Get-ZtOwnFolder {
    param([Parameter(Mandatory)][string]$Root, [bool]$Finished)
    if ($Root -match '[\\/]ZeroTouchWin[\\/]App[\\/][^\\/]+[\\/]ZeroTouchWin$') { return Split-Path $Root -Parent }
    if ($Finished -and $Root -eq (Join-Path $env:ProgramFiles 'ZeroTouchWin')) { return $Root }
}

# Arbeitsdateien, die sich jederzeit neu laden lassen, auch von abgebrochenen Läufen.
function Get-ZtLeftovers {
    param([Parameter(Mandatory)][string]$DataDir)
    foreach ($item in Get-ChildItem -LiteralPath $DataDir -Force -ErrorAction SilentlyContinue) {
        if ($item.PSIsContainer) { if ($item.Name -match '^(webview2$|treiber_|iso_)') { $item.FullName } }
        elseif ($item.Extension -in '.exe', '.msi') { $item.FullName }
    }
    # Ältere Programmordner. Einen frischen kann der Startbefehl gerade erst angelegt haben.
    Get-ChildItem -LiteralPath (Join-Path $DataDir 'App') -Directory -Force -ErrorAction SilentlyContinue |
        Where-Object { $_.CreationTime -lt (Get-Date).AddHours(-1) } | ForEach-Object { $_.FullName }
}

function Get-ZtCleanupScript {
    param([int]$ProcessId, [string[]]$Own = @(), [string[]]$Shared = @(), [string]$AppFolder)
    $list = { param($Paths) '@(' + (@($Paths | Where-Object { $_ } | ForEach-Object { "'" + $_.Replace("'", "''") + "'" }) -join ',') + ')' }
    $text = @'
$ErrorActionPreference = 'SilentlyContinue'
Set-Location $env:SystemRoot
Wait-Process -Id {0} -Timeout 60
$name = 'ZeroTouch' + 'Win.ps1'
$own = {1}; $shared = {2}; $app = {3}
foreach ($i in 1..30) {
    $others = @(Get-CimInstance Win32_Process | Where-Object { $_.Name -match '^(powershell|pwsh)' -and $_.CommandLine -like ('*' + $name + '*') })
    $paths = @($own) + $(if ($others.Count) { @() } else { $shared })
    foreach ($path in $paths) { if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Recurse -Force } }
    if (-not @(@($own) + @($shared) | Where-Object { Test-Path -LiteralPath $_ }).Count) { break }
    Start-Sleep -Seconds 1
}
foreach ($path in $app) { if ((Test-Path -LiteralPath $path) -and -not (Get-ChildItem -LiteralPath $path -Force)) { Remove-Item -LiteralPath $path } }
'@
    return $text.Replace('{0}', [string]$ProcessId).Replace('{1}', (& $list $Own)).Replace('{2}', (& $list $Shared)).Replace('{3}', (& $list $AppFolder))
}

# Geladene Bausteine sind gesperrt, solange das Programm läuft. Deshalb wartet ein kleiner Helfer auf dessen Ende.
# Läuft noch ein zweites Fenster, bleiben die gemeinsamen Dateien liegen, bis auch das geschlossen ist.
function Start-ZtCleanup {
    param([Parameter(Mandatory)][string]$Root, [string]$DataDir, [bool]$Finished)
    try {
        $own = @(Get-ZtOwnFolder -Root $Root -Finished $Finished)
        $shared = @(if ($DataDir) { Get-ZtLeftovers $DataDir }) | Where-Object { $own -notcontains $_ }
        if (-not $own.Count -and -not @($shared).Count) { return }
        $app = if ($own.Count -and (Split-Path (Split-Path $own[0] -Parent) -Leaf) -eq 'App') { Split-Path $own[0] -Parent } elseif ($DataDir) { Join-Path $DataDir 'App' } else { '' }
        $script = Get-ZtCleanupScript -ProcessId $PID -Own $own -Shared @($shared) -AppFolder $app
        Start-Process "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -WindowStyle Hidden -WorkingDirectory $env:SystemRoot -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"$($script -replace '\r?\n', '; ' -replace '\{; ', '{ ' -replace '; \s*\}', ' }')`""
    }
    catch { if ($script:ZtLogPath) { Add-Content -LiteralPath $script:ZtLogPath -Value "Cleanup: $($_.Exception.Message)" -Encoding UTF8 } }
}
