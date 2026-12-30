<#
.SYNOPSIS
    Räumt Windows 11 auf, richtet es ein und bereitet Sticks und ISOs für die automatische Installation vor.
.PARAMETER Preset
    Profil für den Lauf ohne Fenster: minimal, recommended oder thorough (auch: empfohlen, gruendlich).
.PARAMETER DryRun
    Zeigt nur, was passieren würde (zusammen mit -Preset).
.PARAMETER Undo
    Setzt die Einstellungen des letzten Laufs zurück.
.PARAMETER NoRestorePoint
    Legt keinen Wiederherstellungspunkt an.
.PARAMETER FirstLogon
    Nur intern: Einrichtung bei der ersten Anmeldung nach der automatischen Installation.
.PARAMETER Resume
    Nur intern: holt offene Schritte bei einer späteren Anmeldung nach.
.EXAMPLE
    .\ZeroTouchWin.ps1 -Preset recommended -DryRun
#>
[CmdletBinding()]
param(
    [ValidateSet('minimal', 'recommended', 'thorough', 'empfohlen', 'gruendlich')][string]$Preset,
    [switch]$DryRun,
    [switch]$Undo,
    [switch]$NoRestorePoint,
    [switch]$FirstLogon,
    [switch]$Resume
)

$ErrorActionPreference = 'Stop'
foreach ($file in 'Core', 'Language', 'Steps', 'Engine', 'Commands', 'Media', 'Drivers', 'Stick', 'FirstLogon', 'Theme', 'Gui', 'Settings', 'IsoCheck', 'Download', 'DriverWindow', 'Wizard', 'Welcome', 'Update', 'Cleanup') { . (Join-Path $PSScriptRoot "src/$file.ps1") }
# Kennungen in den Dateien bleiben deutsch, damit gespeicherte Einstellungen weiter passen.
$presetId = switch ($Preset) { 'recommended' { 'empfohlen' } 'thorough' { 'gruendlich' } default { $Preset } }
$headless = $Preset -or $Undo -or $FirstLogon -or $Resume

function Show-ZtFatal {
    param([string]$Text)
    if ($headless) { Write-Host $Text -ForegroundColor Red }
    else {
        Add-Type -AssemblyName PresentationFramework
        $null = [Windows.MessageBox]::Show($Text, 'ZeroTouchWin', 'OK', 'Error')
    }
}

try {
    Set-ZtLanguage -Root $PSScriptRoot
    # Die Appx-Befehle laufen zuverlässig nur in Windows PowerShell 5.1.
    if ($PSVersionTable.PSEdition -eq 'Core' -or -not (Test-ZtAdmin)) {
        $arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$PSCommandPath`""
        if ($Preset) { $arguments += " -Preset $Preset" }
        foreach ($switch in 'DryRun', 'Undo', 'NoRestorePoint', 'FirstLogon', 'Resume') {
            if ($PSBoundParameters[$switch]) { $arguments += " -$switch" }
        }
        $style = if ($headless) { 'Normal' } else { 'Hidden' }
        $process = Start-Process "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList $arguments -Verb RunAs -WindowStyle $style -PassThru -Wait:$headless
        if ($headless) {
            Write-Host (Get-ZtText 'app.exit' $process.ExitCode $env:LOCALAPPDATA)
            exit $process.ExitCode
        }
        exit 0
    }

    $blocker = Get-ZtBlocker
    if ($blocker) { throw $blocker }
    Initialize-Zt -Root $PSScriptRoot

    if ($FirstLogon -or $Resume) {
        $Host.UI.RawUI.WindowTitle = (Get-ZtText 'app.setupTitle')
        if ($FirstLogon) { Invoke-ZtFirstLogon } else { Invoke-ZtResume }
        Start-Sleep -Seconds 10
        Start-ZtCleanup -Root $PSScriptRoot -DataDir $script:ZtDataDir -Finished ([bool]$script:ZtSetupFinished)
        exit 0
    }
    if ($Undo) { $result = Invoke-ZtUndo }
    elseif ($Preset) {
        $ids = @((Get-ZtPresets | Where-Object { $_.id -eq $presetId }).actions)
        $result = Invoke-ZtRun -ActionIds $ids -DryRun:$DryRun -NoRestorePoint:$NoRestorePoint
    }
    else { Show-ZtWindow }

    Start-ZtCleanup -Root $PSScriptRoot -DataDir $script:ZtDataDir
    if (-not $headless) { exit 0 }
    if ($result.Failed -gt 0) { exit 2 }
    exit 0
}
catch {
    if ($script:ZtLogPath) { Write-Zt $_.Exception.Message -Level error }
    Show-ZtFatal $_.Exception.Message
    if ($FirstLogon -or $Resume) { Start-Sleep -Seconds 60 }
    else { Start-ZtCleanup -Root $PSScriptRoot -DataDir $script:ZtDataDir }
    exit 1
}
